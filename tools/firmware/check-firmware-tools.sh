#!/bin/bash
# check-firmware-tools.sh <Rane's frameworks> [work folder] — check the firmware tools without a mixer.
#
#   <Rane's frameworks>  a folder holding Rane's Sixty-series Api frameworks (SixtyOneApi, SixtyTwoApi,
#                        SixtyFourApi, SIXTY-EIGHTApi; from Rane's 2.0.0b3 driver packages, expanded), or
#                        the packages themselves, anywhere below it
#   [work folder]        where to make the temporary folder that holds the extracted images while the
#                        checks run (default: $TMPDIR); it is deleted at the end, whatever happens
#
# Run it from a checkout of this repository (it builds sixtyflash with make). It is not run by make: Rane's
# frameworks aren't in this repository. It checks:
#   1. extract-sixty-firmware.py finds the four mixers' images and reports versions 1.20 (Sixty-One),
#      2.53 (Sixty-Two), 1.11 (Sixty-Four) and 1.40 (Sixty-Eight), each with valid CRCs and Rane's
#      known SHA-256;
#   2. `sixtyflash --check --model MODEL IMAGE` passes for each image;
#   3. it fails, each time with its own message, for a corrupted copy, another model's image, a
#      truncated file, a file too short for a header, and an image that passes Rane's checks but isn't
#      Rane's build (which passes with --force);
#   4. --help works, and an IMAGE without --check or an unknown option is a usage error.
# sixtyflash is only ever run with --check and an image file, or with --help or bad arguments: in
# those modes it never looks for a mixer. Nothing touches USB. Prints PASS or FAIL for each check,
# and exits 1 if any failed.
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
FRAMEWORKS=${1:?usage: check-firmware-tools.sh <folder holding the Sixty-series Api frameworks of Rane> [work folder]}
[ -d "$FRAMEWORKS" ] || { echo "no such folder: $FRAMEWORKS" >&2; exit 2; }
BASE=${2:-${TMPDIR:-/tmp}}
[ -d "$BASE" ] || { echo "no such folder: $BASE" >&2; exit 2; }
WORK=$(mktemp -d "${BASE%/}/sixty-fw-check.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
FLASH="$ROOT/sixtyflash"
FAILS=0
pass() { echo "PASS: $*"; }
fail() { echo "FAIL: $*"; FAILS=$((FAILS + 1)); }

# sixtyflash --check ... IMAGE, and only that: the last argument must be an existing file, so that
# sixtyflash checks the file alone and never looks for a mixer. Prints its output; returns its status.
check_image() {
    local img=${*: -1}
    [ -f "$img" ] || { echo "check-firmware-tools.sh: internal error: no image file '$img'" >&2; exit 1; }
    "$FLASH" --check "$@"
}

# expect STATUS TEXT DESCRIPTION -- ARGS...: run check_image ARGS, and check its exit status and that its
# output holds TEXT.
expect() {
    local want=$1 text=$2 what=$3
    shift 4
    local out rc=0
    out=$(check_image "$@" 2>&1) || rc=$?
    if [ "$rc" = "$want" ] && grep -qF -- "$text" <<< "$out"; then
        pass "$what (exit $rc): $(grep -F -- "$text" <<< "$out" | head -n 1 | sed "s#$WORK/##g")"
    else
        fail "$what: expected exit $want and \"$text\", got exit $rc:"
        # shellcheck disable=SC2001  # two edits, the second on every line
        sed "s#$WORK/##g; s/^/    /" <<< "$out"
    fi
}

# Never with a Rane USB device attached (AGENTS.md, "Safety first": a script that exercises more of the flasher than
# its read-only --check refuses then): every run below returns before looking for a mixer, but the guard doesn't
# depend on that. The guard fails closed: if the USB tree can't be read, nothing runs (rane-attached.sh).
. "$(dirname "$0")/rane-attached.sh"
no_rane_attached check-firmware-tools || exit 1

# Build sixtyflash.
make -C "$ROOT" -s flash >/dev/null

# 1. The extractor, into the temporary folder.
mark=$FAILS
out=$(cd "$WORK" && python3 -I "$ROOT/tools/firmware/extract-sixty-firmware.py" "$FRAMEWORKS" "$WORK/images" 2>&1) || fail "the extractor refused a source or found nothing (exit $?)"
for mv in "Sixty-One 1.20" "Sixty-Two 2.53" "Sixty-Four 1.11" "Sixty-Eight 1.40"; do
    line=$(grep -F "valid: ${mv% *} firmware ${mv#* }," <<< "$out" || true)
    if [ -n "$line" ] && grep -qF "header CRC-32 matches, 7 sections with matching CRCs, SHA-256 matches Rane's build" <<< "$line"; then
        pass "extractor: ${line#\[\*\] valid: }"
    else
        fail "extractor: no valid ${mv% *} image, firmware ${mv#* }"
    fi
done
# shellcheck disable=SC2001  # two edits, the second on every line
[ "$FAILS" = "$mark" ] || sed "s#$WORK/##g; s/^/    /" <<< "$out"

# 2. sixtyflash --check on each image, for its model.
# shellcheck disable=SC2012  # the names are the extractor's own, with no odd characters
img() { ls "$WORK/images/$1"_firmware_*.bin 2>/dev/null | head -n 1; }
for m in sixty-one sixty-two sixty-four sixty-eight; do
    f=$(img "$m")
    if [ -z "$f" ]; then fail "no $m image to check"; continue; fi
    expect 0 "the image passes every check sixtyflash makes" "--check --model $m on its image" -- --model "$m" "$f"
done

# 3. What it refuses, each with its own message (the Sixty-Two's image, altered in copies).
SRC=$(img sixty-two)
if [ -n "$SRC" ]; then
    python3 -I - "$SRC" "$WORK" <<'EOF'
import struct, sys, zlib
src, work = sys.argv[1], sys.argv[2]
img = bytearray(open(src, "rb").read())
def raw_crc(d):
    return int(f"{zlib.crc32(d) ^ 0xFFFFFFFF:032b}"[::-1], 2)
# A corrupted copy: one byte of the body changed, nothing else.
bad = bytearray(img); bad[0x1000] ^= 0x01
open(f"{work}/corrupted.bin", "wb").write(bad)
# A truncated copy, and one too short for a header.
open(f"{work}/truncated.bin", "wb").write(img[:0x20000])
open(f"{work}/short.bin", "wb").write(img[:0x20])
# Not Rane's build: one byte of the last section changed, with its table entry's CRC, the table's own
# CRC and the header's CRC-32 made to match, so it passes every check but the known build's.
tlen = struct.unpack_from("<I", img, 0x44)[0]
entries, off = [], 0x40
for i in range(tlen // 12):
    a, n, c = struct.unpack_from("<III", img, 0x40 + i * 12)
    if a == 0:
        break
    entries.append((i, n, off)); off += n
i, n, o = entries[-1]
mod = bytearray(img); mod[o + n - 1] ^= 0x01
struct.pack_into("<I", mod, 0x40 + i * 12 + 8, raw_crc(mod[o:o + n]))
struct.pack_into("<I", mod, 0x48, raw_crc(mod[0x4C:0x40 + tlen]))
struct.pack_into(">I", mod, 0x3C, zlib.crc32(mod[0x40:]) & 0xFFFFFFFF)
open(f"{work}/unknown.bin", "wb").write(mod)
EOF
    expect 1 "does not match the header's" "a corrupted copy" -- --model sixty-two "$WORK/corrupted.bin"
    expect 1 "the Sixty-Two's image (header bytes 0x20-0x26), not the Sixty-One's" "another model's image" -- --model sixty-one "$SRC"
    expect 1 "body bytes, the file has" "a truncated file" -- --model sixty-two "$WORK/truncated.bin"
    expect 1 "too short for a firmware image" "a file too short for a header" -- --model sixty-two "$WORK/short.bin"
    expect 1 "it isn't Rane's known build for the Sixty-Two" "an image that isn't Rane's build" -- --model sixty-two "$WORK/unknown.bin"
    expect 2 "--force goes with --update only" "the same image with --force (a usage error: --force is for --update)" -- --model sixty-two --force "$WORK/unknown.bin"
else
    fail "no Sixty-Two image to alter"
fi

# 4. --help and usage errors (each returns before anything looks for a mixer).
rc=0; out=$("$FLASH" --help 2>&1) || rc=$?
if [ "$rc" = 0 ] && grep -qF "IT WRITES THE MIXER'S FLASH" <<< "$out"; then pass "--help (exit 0): IT WRITES THE MIXER'S FLASH"; else fail "--help: exit $rc, or no \"IT WRITES THE MIXER'S FLASH\""; fi
if [ -n "$SRC" ]; then
    rc=0; "$FLASH" "$SRC" >/dev/null 2>&1 || rc=$?
    if [ "$rc" = 2 ]; then pass "an IMAGE with no action is a usage error (exit 2)"; else fail "an IMAGE with no action: exit $rc, not 2"; fi
    rc=0; "$FLASH" --update "$SRC" >/dev/null 2>&1 || rc=$?
    if [ "$rc" = 2 ]; then pass "an IMAGE with --update is a usage error (exit 2)"; else fail "an IMAGE with --update: exit $rc, not 2"; fi
fi
rc=0; "$FLASH" --no-such-option >/dev/null 2>&1 || rc=$?
if [ "$rc" = 2 ]; then pass "an unknown option is a usage error (exit 2)"; else fail "an unknown option: exit $rc, not 2"; fi

if [ "$FAILS" = 0 ]; then echo "check-firmware-tools: PASS"; else echo "check-firmware-tools: FAIL ($FAILS)"; exit 1; fi
