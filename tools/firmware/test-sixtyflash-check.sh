#!/bin/bash
# test-sixtyflash-check.sh: what `sixtyflash --check` says with a mixer connected, on builds with stand-ins for the USB
# registry and the driver (test-sixtyflash-check.m), so they can't reach a device, and with a made-up image:
# - an image --update would write (the second build takes the made-up image for Rane's known build): "would update",
#   exit 3;
# - the same image when it isn't Rane's known build, which --update refuses without --force: refused, with the reason,
#   exit 1, for a running mixer and for one in its updater.
# It runs sixtyflash only with --check, so it may run with a Rane device attached (AGENTS.md, "Safety first").
# Run by `make flashargstest`. Prints PASS or FAIL for each case, then the summary; exit status 0 = every case passed.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fails=0

# A made-up Sixty-Two image, 2.53, in Rane's format: the table and one section.
python3 -I - "$T/image.bin" <<'PY' || { echo "FAIL: the made-up image"; exit 1; }
import struct, sys, zlib
def raw_crc(d):
    return int(f"{zlib.crc32(d) ^ 0xFFFFFFFF:032b}"[::-1], 2)
PAGE, N = 0x100, 7
secs = [bytes((i * 7 + s) & 255 for i in range(PAGE)) for s in range(1, N)]
table = bytearray(b"\x00" * PAGE)
struct.pack_into("<III", table, 0, 0x4000, PAGE, 0)
for i, s in enumerate(secs, 1):
    struct.pack_into("<III", table, i * 12, 0x4000 + i * 0x1000, PAGE, raw_crc(s))
struct.pack_into("<I", table, 8, raw_crc(table[12:]))
body = bytes(table) + b"".join(secs)
hdr = bytearray(0x40)
hdr[:32] = b"Copyright 2011 Rane Corporation\0"
hdr[0x20:0x27] = bytes([2, 0x1C, 0xC5, 0, 9, 1, 0])
hdr[0x27], hdr[0x28] = 2, 53
struct.pack_into(">II", hdr, 0x38, len(body), zlib.crc32(body))
open(sys.argv[1], "wb").write(bytes(hdr) + body)
PY

# The flasher as it is, and one that takes the made-up image for Rane's known build of the Sixty-Two's firmware.
sha=$(shasum -a 256 "$T/image.bin" | cut -d' ' -f1)
known=$(sed -n '/"Sixty-Two"/{n;s/.*"\([0-9a-f]\{64\}\)".*/\1/p;}' "$ROOT/tools/firmware/sixtyflash.m")
[ ${#known} = 64 ] || { echo "FAIL: no known build for the Sixty-Two in sixtyflash.m"; exit 1; }
sed "s/$known/$sha/" "$ROOT/tools/firmware/sixtyflash.m" > "$T/known.m"
build() {   # <source> <output>
    clang -fobjc-arc -O0 -DSIXTY_VERSION=\"stand-in\" -I"$ROOT/tools" -I"$ROOT/plugin" \
        -DIOServiceGetMatchingServices=fake_match -DIOIteratorNext=fake_next -DIOObjectRelease=fake_release \
        -DIOObjectRetain=fake_retain -DIORegistryEntryGetRegistryEntryID=fake_id -DIORegistryEntryCreateCFProperty=fake_prop \
        -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost \
        "$1" "$ROOT/tools/firmware/test-sixtyflash-check.m" -o "$2" || { echo "FAIL: build with stand-ins"; exit 1; }
}
build "$ROOT/tools/firmware/sixtyflash.m" "$T/flash"
build "$T/known.m" "$T/flash-known"

# case_ <want exit> <the last line> <what> <mixer> <binary>
case_() {
    local out rc last
    out=$(cd "$T" && MIXER=$4 "$T/$5" --check --firmware "$T/image.bin" 2>&1 </dev/null); rc=$?
    last=$(tail -n 1 <<< "$out")
    if [ "$rc" = "$1" ] && [ "$last" = "$2" ]; then
        echo "PASS  $3  -> exit $rc: $last"
    else
        echo "FAIL  $3  -> exit $rc (want $1, \"$2\"), last line: $last"
        fails=$((fails + 1))
    fi
}
REFUSED="check: --update would not write it: it isn't Rane's known build for the Sixty-Two (--update --force writes it anyway)"
case_ 3 "check: would update 2.40 -> 2.53" "--check, a running mixer, Rane's known build" running flash-known
case_ 1 "$REFUSED" "--check, a running mixer, not Rane's known build" running flash
case_ 1 "$REFUSED" "--check, a mixer in its updater, not Rane's known build" updater flash

[ $fails = 0 ] && echo "test-sixtyflash-check: PASS" || { echo "test-sixtyflash-check: FAIL ($fails)"; exit 1; }
