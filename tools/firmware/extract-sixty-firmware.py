#!/usr/bin/env python3
"""Extract and de-obfuscate the Rane Sixty-series mixers' firmware images from Rane's official macOS
drivers.

Source  : Rane's driver packages "RaneSixtyOne_2.0.0b3.pkg", "RaneSixtyTwo_2.0.0b3.pkg",
          "RaneSixtyFour_2.0.0b3.pkg" and "RaneSixtyEight_2.0.0b3.pkg" (the drivers Serato DJ Pro 2.5.5
          bundles and offers to install, and Rane published), whose Api frameworks hold the images:
          Library/Frameworks/<Api>.framework/Versions/A/<Api>, with <Api> SixtyOneApi, SixtyTwoApi,
          SixtyFourApi or SIXTY-EIGHTApi. Give a package, an Api binary itself (universal or thin
          x86_64), or a folder holding any of them (expanded packages, a mounted disk, a folder of
          frameworks): every mixer's image found is extracted.
Output  : <model>_firmware_<maj>.<min>.bin per mixer, e.g. sixty-two_firmware_2.53.bin (the 0x40-byte
          Rane header and the flash sections; what sixtyflash writes)

Each image is embedded in the x86_64 slice of its mixer's Api framework, obfuscated with a 256-byte
repeating XOR key: out[i] = in[i] ^ key[i % 256]. It is the same key as the SL 2's, SL 3's and SL 4's.
Neither is found by a fixed offset: the key is the 256-byte block whose SHA-256 is KEY_SHA256, and the
image is where the key turns the bytes into the start of Rane's header ("Copyright 20") followed by a
Sixty-series mixer's test bytes. Its length comes from the de-obfuscated header. The result is then
checked exactly as Rane's IsValidFirmwareImage checks an image (header, length, CRC-32, every
summary-table entry), plus the layout the mixer's boot program and the write protocol rely on (seven
sections, whole pages, nothing outside 0x4000-0x7CFFF), and its SHA-256 is compared with the known
build's for that mixer. A different build, a damaged file, an image for another mixer than the
framework's, or a wrong match therefore stops here instead of producing an image that sixtyflash
could write.

The image format is in docs/SIXTY-COMMANDS.md ("Firmware images"). No vendor code is executed. Python 3
standard library only, plus macOS's pkgutil for a .pkg.

Usage:
  extract-sixty-firmware.py <RaneSixty*.pkg | Api binary | folder> [outdir]     (default outdir: sixty-fw-out)
"""
import hashlib, os, struct, subprocess, sys, tempfile, zlib

KEY_LEN = 0x100
# SHA-256 of the 256-byte XOR key (kKeyBytes in Rane's Api frameworks; the same key as the SL 2's,
# SL 3's and SL 4's).
KEY_SHA256 = "d47954d8038dda6cea66ddb8bd509ed66e6b4607f00d139aef8c4e03c370dc60"

# The mixers: USB product ID -> (sixtyflash's model name, the name people know it by, its Api
# framework's binary, the number of flash sections in its image). The product IDs are those in
# plugin/SixtyModels.h.
MODELS = {
    0x0011: ("sixty-one",   "Sixty-One",   "SixtyOneApi",    7),
    0x0009: ("sixty-two",   "Sixty-Two",   "SixtyTwoApi",    7),
    0x0017: ("sixty-four",  "Sixty-Four",  "SixtyFourApi",   7),
    0x0004: ("sixty-eight", "Sixty-Eight", "SIXTY-EIGHTApi", 7),
}
API_BINARIES = {m[2]: pid for pid, m in MODELS.items()}

# The image in Rane's 2.0.0b3 driver for each mixer, as this script writes it: product ID ->
# (version, SHA-256). sixtyflash checks the same hashes.
KNOWN_IMAGES = {
    0x0011: ((1, 20), "1120d01897cbb28facd4e2429f35a2c86f247ffa1de39c107988b147eedd0511"),   # SixtyOneApi 2.0.0b3
    0x0009: ((2, 53), "79ed3bf655985be7a69a13ba61c573fc2a277f6180cc31f82921415bc96ba6fb"),   # SixtyTwoApi 2.0.0b3
    0x0017: ((1, 11), "48193a1bcdab747c48b38ef0c21609027a782b54b71192df97e74349b330c6c8"),   # SixtyFourApi 2.0.0b3
    0x0004: ((1, 40), "f2df36649d58d330d22c319d0b65c5f3e198eb66edcb499ce3448bd9fc8d1b59"),   # SIXTY-EIGHTApi 2.0.0b3
}

# The Rane header (IsValidFirmwareImage): copyright at 0x00 (bytes 12-13, the year, not compared),
# the test bytes at 0x20 (type 02, VID 1CC5, the mixer's PID, 01 00), the version at 0x27/0x28, the
# body length at 0x38 and its CRC-32 at 0x3C, both big-endian.
HDR_LEN = 0x40
COPYRIGHT = b"Copyright 20?? Rane Corporation\0"
VID = 0x1CC5


def test_bytes(pid):
    """The test bytes Rane's IsValidFirmwareImage requires at 0x20 in the image for this product ID."""
    return bytes([0x02, VID >> 8, VID & 0xFF, pid >> 8, pid & 0xFF, 0x01, 0x00])


# The summary table: section 0, at the start of the body, programmed at flash 0x4000. Entries are
# 12 bytes {flashAddr, length, rawCRC}, little-endian; entry 0 describes the table itself.
TABLE_FLASH = 0x4000
ENTRY_LEN = 12
PAGE = 0x100                  # the mixer programs whole 256-byte pages
FLASH_END = 0x7D000           # the LPC2148's flash ends where its ROM bootloader starts (the SL 4's
                              # ARM; the Sixties are the same platform, and their images end below it)

CPU_TYPE_X86_64 = 0x01000007


def raw_crc(data):
    """The table's CRC: CRC-32's register with no final reflection and no final xor (Rane's
    CalcChecksum(..., false); the mixer's boot program computes the same)."""
    reg = zlib.crc32(data) ^ 0xFFFFFFFF
    return int(f"{reg:032b}"[::-1], 2)


class Refused(Exception):
    """An image (or source) this script won't write; the message says why."""


def fail(msg):
    sys.exit(f"[!] {msg}")


def is_macho(path):
    """True if path is a Mach-O file (thin or universal)."""
    with open(path, "rb") as f:
        magic = f.read(4)
    return magic in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf", b"\xcf\xfa\xed\xfe", b"\xce\xfa\xed\xfe")


def find_sources(p):
    """The Api binaries or packages to read: the argument itself, or every Api binary under it (or,
    if there is none, every Rane Sixty-series package under it)."""
    if os.path.isfile(p):
        return [p]
    if not os.path.isdir(p):
        fail(f"no such file or folder: {p}")
    binaries, packages = [], []
    for root, dirs, files in os.walk(p):
        dirs.sort()
        for f in sorted(files):
            full = os.path.join(root, f)
            if f in API_BINARIES and not os.path.islink(full) and is_macho(full):
                binaries.append(full)
            elif f.endswith(".pkg") and "SIXTY" in f.upper() and os.path.isfile(full):
                packages.append(full)
    if binaries or packages:
        return binaries or packages
    fail(f"could not find a Sixty-series Api framework ({', '.join(API_BINARIES)}) or a RaneSixty .pkg under {p}")


def api_from_pkg(pkg, work):
    """Expand the package fully under `work` and return the path of the Api binary in it."""
    dest = os.path.join(work, os.path.basename(pkg) + ".expanded")
    r = subprocess.run(["pkgutil", "--expand-full", pkg, dest], capture_output=True, text=True)
    if r.returncode != 0:
        raise Refused(f"pkgutil could not expand {pkg}: {r.stderr.strip()}")
    for root, _, files in os.walk(dest):
        for name in API_BINARIES:
            if name in files and root.endswith(os.path.join(f"{name}.framework", "Versions", "A")):
                full = os.path.join(root, name)
                if not os.path.islink(full) and is_macho(full):
                    return full
    raise Refused(f"{pkg} holds no Sixty-series Api framework: not one of Rane's Sixty-series driver packages")


def x86_64_slice(blob):
    """The x86_64 Mach-O inside blob: blob itself if it is thin, else that slice of the universal
    file (read from its fat header, so lipo isn't needed)."""
    magic = blob[:4]
    if magic == b"\xcf\xfa\xed\xfe":
        cputype = struct.unpack_from("<I", blob, 4)[0]
        if cputype != CPU_TYPE_X86_64:
            raise Refused(f"the binary is a thin Mach-O for CPU type 0x{cputype:x}, not x86_64")
        return blob
    if magic in (b"\xca\xfe\xba\xbe", b"\xca\xfe\xba\xbf"):
        is64 = magic == b"\xca\xfe\xba\xbf"
        n = struct.unpack_from(">I", blob, 4)[0]
        pos = 8
        for _ in range(n):
            if is64:
                cputype, _, off, size, _, _ = struct.unpack_from(">IIQQII", blob, pos)
                pos += 32
            else:
                cputype, _, off, size, _ = struct.unpack_from(">IIIII", blob, pos)
                pos += 20
            if cputype == CPU_TYPE_X86_64:
                if off + size > len(blob):
                    raise Refused("the universal binary's x86_64 slice runs past the end of the file")
                return blob[off:off + size]
        raise Refused("the universal binary has no x86_64 slice")
    raise Refused("not a Mach-O binary (expected a Sixty-series Api framework, or Rane's .pkg)")


def find_key(sl):
    """The 256-byte XOR key: the block of the slice whose SHA-256 is the known key's."""
    for off in range(0, len(sl) - KEY_LEN + 1):
        if hashlib.sha256(sl[off:off + KEY_LEN]).hexdigest() == KEY_SHA256:
            return off, sl[off:off + KEY_LEN]
    raise Refused("the XOR key is not in this binary: not one of Rane's Sixty-series Api frameworks, or a "
                  "build this script doesn't know")


def deobfuscate(data, key):
    """Undo (or apply: it is symmetric) the repeating-XOR obfuscation."""
    return bytes(b ^ key[i % KEY_LEN] for i, b in enumerate(data))


def find_image(sl, key):
    """The file offset, product ID and de-obfuscated contents of the embedded image: the one place
    where the key turns the bytes into the header's fixed start and a Sixty-series mixer's test
    bytes, with the length the header gives."""
    known = COPYRIGHT[:12]                                   # "Copyright 20"
    needle = bytes(c ^ key[i] for i, c in enumerate(known))
    hits = []
    start = sl.find(needle)
    while start >= 0:
        hits.append(start)
        start = sl.find(needle, start + 1)
    found = []
    for off in hits:
        if off + HDR_LEN > len(sl):
            continue
        hdr = deobfuscate(sl[off:off + HDR_LEN], key)
        pid = int.from_bytes(hdr[0x23:0x25], "big")
        if pid not in MODELS or hdr[0x20:0x27] != test_bytes(pid):
            continue
        length = HDR_LEN + int.from_bytes(hdr[0x38:0x3C], "big")
        if off + length > len(sl):
            continue
        found.append((off, pid, deobfuscate(sl[off:off + length], key)))
    if not found:
        raise Refused("no embedded Sixty-series firmware image found in this binary")
    if len(found) > 1:
        raise Refused(f"{len(found)} candidate images found (at {', '.join(hex(o) for o, _, _ in found)}); expected one")
    return found[0]


def validate(img, pid):
    """Check the image as Rane's IsValidFirmwareImage does for this mixer, then the extra layout
    checks. Returns the table entries [(addr, length, crc, image offset)]."""
    name = MODELS[pid][1]
    # IsValidFirmwareImage: the minimum size, the copyright with the year skipped, the test bytes,
    # the length, and the CRC-32 of the body.
    if len(img) < 0x4C:
        raise Refused("the image is shorter than its header")
    for i, (got, want) in enumerate(zip(img[:0x20], COPYRIGHT)):
        if (i & ~1) != 0x0C and got != want:
            raise Refused("the image's copyright line is not Rane's")
    if img[0x20:0x27] != test_bytes(pid):
        raise Refused(f"the image is not for the {name} (header bytes 0x20-0x26 are not {test_bytes(pid).hex(' ').upper()})")
    body_len = int.from_bytes(img[0x38:0x3C], "big")
    if body_len + HDR_LEN != len(img):
        raise Refused(f"the header's body length 0x{body_len:x} + 0x40 is not the image's size 0x{len(img):x}")
    want = int.from_bytes(img[0x3C:0x40], "big")
    got = zlib.crc32(img[HDR_LEN:]) & 0xFFFFFFFF
    if got != want:
        raise Refused(f"the body's CRC-32 0x{got:08x} doesn't match the header's 0x{want:08x}")

    # IsValidFirmwareImage: the summary table. Entry 0 sets the table's size; entries run up to
    # the first with address 0; each section's data follows the previous one in the body and must
    # fit in the file; entry 0's CRC covers the table after itself, every other entry's its section.
    table_len = struct.unpack_from("<I", img, HDR_LEN + 4)[0]
    if table_len < ENTRY_LEN or HDR_LEN + table_len > len(img):
        raise Refused(f"the summary table's length 0x{table_len:x} doesn't fit the image")
    entries, off = [], HDR_LEN
    for i in range(table_len // ENTRY_LEN):
        addr, length, crc = struct.unpack_from("<III", img, HDR_LEN + i * ENTRY_LEN)
        if addr == 0:
            break
        if off + length > len(img):
            raise Refused(f"section {i} (flash 0x{addr:05x}, 0x{length:x} B) runs past the end of the image")
        data = img[HDR_LEN + ENTRY_LEN:HDR_LEN + table_len] if i == 0 else img[off:off + length]
        if raw_crc(data) != crc:
            raise Refused(f"section {i} (flash 0x{addr:05x}): CRC 0x{raw_crc(data):08x}, table says 0x{crc:08x}")
        entries.append((addr, length, crc, off))
        off += length
    else:
        raise Refused("the summary table has no terminating entry (address 0), which the mixer's boot program requires")

    # Not Rane's checks, but what the mixer's boot program and the write protocol rely on: the table
    # at 0x4000 and at most a sector long; the mixer's number of sections; whole pages; nothing in the
    # protected boot program (below 0x4000) or past the flash; sections in order without overlap;
    # the body exactly the sections.
    if entries[0][0] != TABLE_FLASH or table_len > 0x1000:
        raise Refused("the summary table is not at flash 0x4000 with at most 0x1000 bytes")
    if len(entries) != MODELS[pid][3]:
        raise Refused(f"the summary table lists {len(entries)} sections; the {name}'s images have {MODELS[pid][3]}")
    prev_end = 0
    for i, (addr, length, _, _) in enumerate(entries):
        if length == 0 or length % PAGE or addr % PAGE:
            raise Refused(f"section {i} (flash 0x{addr:05x}, 0x{length:x} B) is not whole 256-byte pages")
        if addr < TABLE_FLASH or addr + length > FLASH_END:
            raise Refused(f"section {i} (flash 0x{addr:05x}) is outside the writable flash 0x4000-0x7CFFF")
        if addr < prev_end:
            raise Refused(f"section {i} (flash 0x{addr:05x}) overlaps or precedes the previous section")
        prev_end = addr + length
    if off != len(img):
        raise Refused(f"the sections end at 0x{off:x}, not at the end of the image (0x{len(img):x})")
    return entries


def extract(binpath, label):
    """The mixer's product ID, version and image from one Api binary, checked; raises Refused."""
    with open(binpath, "rb") as f:
        blob = f.read()
    sl = x86_64_slice(blob)

    # Find the key and the image, and de-obfuscate the image.
    koff, key = find_key(sl)
    ioff, pid, img = find_image(sl, key)
    name = MODELS[pid][1]
    print(f"[*] {label}: the {name}'s image; x86_64 slice: XOR key at 0x{koff:x}, image at 0x{ioff:x} (0x{len(img):x} B)")

    # The framework's own mixer, if its name says which.
    want = API_BINARIES.get(os.path.basename(binpath))
    if want is not None and want != pid:
        raise Refused(f"{os.path.basename(binpath)} is the {MODELS[want][1]}'s framework, but holds the {name}'s image")

    # Validate it, then compare it with the known build.
    entries = validate(img, pid)
    ver = (img[0x27], img[0x28])
    sha = hashlib.sha256(img).hexdigest()
    if KNOWN_IMAGES.get(pid) != (ver, sha):
        raise Refused(f"the {name}'s image (firmware {ver[0]}.{ver[1]:02d}, SHA-256 {sha}) passes Rane's checks but is "
                      f"not a known build: not writing it")
    print(f"[*] valid: {name} firmware {ver[0]}.{ver[1]:02d}, body 0x{len(img) - HDR_LEN:x} B, header CRC-32 matches, "
          f"{len(entries)} sections with matching CRCs, SHA-256 matches Rane's build")
    for i, (addr, length, crc, off) in enumerate(entries):
        print(f"    section {i}: flash 0x{addr:05x}, 0x{length:05x} B, CRC 0x{crc:08x} (image 0x{off:05x})")
    return pid, ver, img


def main():
    # The sources and the output directory.
    if len(sys.argv) < 2 or sys.argv[1] in ("-h", "--help"):
        sys.exit(__doc__)
    sources = find_sources(sys.argv[1])
    out = sys.argv[2] if len(sys.argv) > 2 else "sixty-fw-out"

    # Read each Api binary (from a package, expanded into a temporary folder discarded on exit, so no
    # copy of the vendor binary is left behind) and take its mixer's image from it.
    images, failed = {}, 0
    with tempfile.TemporaryDirectory(prefix="sixtyfw.") as work:
        for src in sources:
            print(f"[*] source: {src}")
            try:
                binpath = api_from_pkg(src, work) if src.endswith(".pkg") else src
                pid, ver, img = extract(binpath, os.path.basename(binpath))
            except (Refused, OSError) as e:
                print(f"[!] {src}: {e}")
                failed += 1
                continue
            # The same mixer twice (a framework and a package holding it, say) is fine if it is the
            # same image.
            if pid in images and images[pid][1] != img:
                print(f"[!] two different images for the {MODELS[pid][1]}; give one source")
                failed += 1
                continue
            images[pid] = (ver, img)

    # Write them (firmware images; *.bin and sixty-fw-out/ are git-ignored), and stop on any refusal.
    if images:
        os.makedirs(out, exist_ok=True)
    for pid, (ver, img) in sorted(images.items(), key=lambda kv: MODELS[kv[0]][0]):
        path = os.path.join(out, f"{MODELS[pid][0]}_firmware_{ver[0]}.{ver[1]:02d}.bin")
        with open(path, "wb") as f:
            f.write(img)
        print(f"[+] wrote {path} ({len(img)} B)")
    if failed:
        fail(f"{failed} source(s) refused (above)")
    if not images:
        fail("no image extracted")


if __name__ == "__main__":
    main()
