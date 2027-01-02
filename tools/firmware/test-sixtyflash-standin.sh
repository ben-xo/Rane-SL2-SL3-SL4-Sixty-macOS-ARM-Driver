#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# test-<flasher>-standin.sh: every way out of the ARM-family flasher (sl4flash, sixtyflash), on a build with stand-ins
# for the USB registry, the driver and IOUSBHost (test-armflash-standin.inc.m, test-armflash-standin.h and the device's
# test-<flasher>-standin.m), so it can't reach a device, and with made-up images and flash, made here:
# - The box is looked for before the image is read, and the image is checked before anything is sent to the box.
# - Every way out ends on its verdict, whole on the last line, with the right exit status; nothing that changes the
#   box (0x17, 0x14, 0x16) is sent but by an --update or --leave-updater that goes ahead, and then in Rane's order;
#   --check and --backup-only send only their queries (QUERIES; 0x15 in the updater); with no action, or with
#   --check IMAGE, nothing is sent and no box is looked for.
# - The recovery path: a box in its updater (bcdDevice 0x9900), from the start or left there by an update that
#   stopped (the box gone after 0x17, a page refused), is read, backed up and written whole, and runs again.
# - The build itself: it links no IOUSBHost and no CoreAudio, and imports no IOKit call but IOServiceMatching, which
#   only makes a dictionary.
# Two builds: the flasher as it is, and one that takes the made-up image for Rane's known build of the model's firmware.
# Not covered: anything that needs one of Rane's images, and a box's real answers.
# It runs the flasher's writing paths, so it refuses while a Rane device is attached (rane-attached.sh).
# Prints PASS or FAIL for each case, then the summary; exit status 0 = every case passed. Everything it prints, a
# refusal included, is also kept in build/flashstandintest-<date>-<time>.txt, so the result can be read after the
# window is closed.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
. "$ROOT/tools/device.sh"           # FLASHER, UNIT

# ============================================================================================================
# The device: everything here is particular to the Sixty-series flasher. The rest of this file is the same in the
# SL 4 and Sixty-series drivers.
MODEL="Sixty-Two"                   # the stand-in model (the device's test-<flasher>-standin.m): its name in messages
MODEL_ARG=sixty-two                 # its --model name, and its table backups' prefix
MODEL_PID=0x09                      # its product ID's low byte, in a made-up image's header
ALT_PID=0x000a                      # its alternate product ID, as the flasher prints it
NSEC=7                              # sections in its images, the summary table included
IMG_VER=2.53                        # the made-up image's version: its known build's
BOX_VER=2.40                        # what the running box runs, older than the image
OLD_VER=2.30                        # an image older than the box's firmware
NEW_VER=2.60                        # a box's firmware newer than the image
ANY="Sixty-series mixer"            # the flasher's words: in "no ... found"
AN_ANY="a Sixty-series mixer"       # in "waiting up to N s for ..."
USB_DEVICES="Sixty-series"          # in "N ... USB devices are connected"
IMAGE_KIND="a Sixty-series"         # in "not ... image"
HAL_NAME="the Sixty-series driver"  # the driver, by name
DUMP_TOOL=sixtydump                 # the dump tool the flasher names
QUERIES='01|13|45|0a'               # what --check and --backup-only may send, as hex digits
LEAVE_ASIDE=""                      # the flasher's note on --leave-updater, in --check's mention of it
OTHER_MODEL="Sixty-Four"            # another model of the family, for the cases that need one: its name; "": none
OTHER_ARG=sixty-four                # ... its --model name
OTHER_PID=0x17                      # ... its product ID's low byte
OTHER_VER=1.11                      # ... its image's version
CHECK_IMAGE=yes                     # yes: the flasher offers --check IMAGE
# ============================================================================================================

mkdir -p "$ROOT/build"
LOG="$ROOT/build/flashstandintest-$(date +%Y%m%d-%H%M%S).txt"
echo "test-$FLASHER-standin: its output is kept in ${LOG#"$ROOT"/}"
exec > >(tee "$LOG") 2>&1
# With a Rane device attached (or the USB tree unread) it doesn't run, and says so where make package's last line shows it.
. "$ROOT/tools/firmware/rane-attached.sh" || exit 1
if ! why=$(no_rane_attached "test-$FLASHER-standin" 2>&1); then why=${why#"test-$FLASHER-standin: "}; not_run_here flashstandintest "${why%%: not running*}"; exit 0; fi
T=$(mktemp -d)
trap 'chmod -R u+w "$T"; rm -rf "$T"' EXIT
fails=0

# Made-up images in Rane's format (a summary table and NSEC-1 one-page sections), and the box's flash.
mkdir -p "$T/F/IOUSBHost.framework/Headers" "$T/run" "$T/ro"
for d in fw old other alien none two; do mkdir "$T/$d"; done
python3 -I - "$T" "$NSEC" "$MODEL_PID" "$IMG_VER" "$BOX_VER" "$OLD_VER" "${OTHER_PID:-0}" "${OTHER_VER:-0.0}" <<'PY' || { echo "FAIL: the made-up images"; exit 1; }
import struct, sys, zlib
t, N, pid = sys.argv[1], int(sys.argv[2]), int(sys.argv[3], 16)
ver = lambda v: tuple(int(x) for x in v.split("."))
img_ver, box_ver, old_ver, other_pid, other_ver = ver(sys.argv[4]), ver(sys.argv[5]), ver(sys.argv[6]), int(sys.argv[7], 16), ver(sys.argv[8])
PAGE = 0x100
def raw_crc(d):
    return int(f"{zlib.crc32(d) ^ 0xFFFFFFFF:032b}"[::-1], 2)
def image(pid=pid, ver=img_ver, seed=0):
    # sections 2 on differ with the seed; section 1 never does
    secs = [bytes((i * 7 + s + (seed if s >= 2 else 0)) & 255 for i in range(PAGE)) for s in range(1, N)]
    table = bytearray(PAGE)
    struct.pack_into("<III", table, 0, 0x4000, PAGE, 0)
    for i, s in enumerate(secs, 1):
        struct.pack_into("<III", table, i * 12, 0x4000 + i * 0x1000, PAGE, raw_crc(s))
    struct.pack_into("<I", table, 8, raw_crc(table[12:]))
    body = bytes(table) + b"".join(secs)
    hdr = bytearray(0x40)
    hdr[:32] = b"Copyright 2011 Rane Corporation\0"
    hdr[0x20:0x27] = bytes([2, 0x1C, 0xC5, 0, pid, 1, 0])
    hdr[0x27], hdr[0x28] = ver
    struct.pack_into(">II", hdr, 0x38, len(body), zlib.crc32(body))
    return bytearray(hdr + body)
def flash(img, mark=False):
    f = bytearray(b"\xff" * 0x80000)
    for i in range(N):
        f[0x4000 + i * 0x1000:0x4000 + i * 0x1000 + PAGE] = img[0x40 + i * PAGE:0x40 + (i + 1) * PAGE]
    if mark:
        f[0x400A] = (f[0x400A] + 1) & 255      # what 0x17 leaves
    return f
def put(name, data):
    open(f"{t}/{name}", "wb").write(bytes(data))
fw = image()
put("fw/image.bin", fw)                                   # the model's, IMG_VER
put("old/image.bin", image(ver=old_ver))                  # older than the box's BOX_VER
if other_pid:
    put("other/image.bin", image(pid=other_pid, ver=other_ver))   # another model's
put("alien/image.bin", image(pid=0x42))                   # no model of the family's
put("two/a.bin", fw)
put("two/b.bin", image(ver=old_ver))
put("trunc.bin", fw[:-PAGE])
bad = bytearray(fw); bad[0x40 + 3 * PAGE] ^= 1
put("badcrc.bin", bad)                                    # the body's CRC doesn't match the header's
struct.pack_into(">I", bad, 0x3C, zlib.crc32(bytes(bad[0x40:])))
put("badsec.bin", bad)                                    # section 3's CRC doesn't match the table's
nocopy = bytearray(fw); nocopy[0x1E] = ord("!")
put("nocopy.bin", nocopy)
put("short.bin", fw[:0x40])
old = image(ver=box_ver, seed=5)
put("flash-older", flash(old))                            # running BOX_VER: sections 2 on differ from the image's
put("flash-older-marked", flash(old, mark=True))
put("flash-same", flash(fw))
put("flash-marked", flash(fw, mark=True))                 # left in the updater by 0x17 alone
f = flash(fw); f[0x4014] ^= 1
put("flash-damaged", f)                                   # a table 0x17 alone doesn't explain
f = flash(fw, mark=True); f[0x4100] = 0
put("flash-marked-rest", f)                               # data after the table in its sector
f = flash(fw); f[0x7000] ^= 1
put("flash-broken", f)                                    # a valid table, section 3 failing its CRC
PY

# The flasher as it is, and one that takes the made-up image for Rane's known build of the model's firmware.
SRC="$ROOT/tools/firmware/$FLASHER.m"
sha=$(shasum -a 256 "$T/fw/image.bin" | cut -d' ' -f1)
known=$(sed -n "/\"$MODEL\", *\"$MODEL_ARG\"/{n;s/.*\"\([0-9a-f]\{64\}\)\".*/\1/p;}" "$SRC")
[ ${#known} = 64 ] || { echo "FAIL: no known build for the $MODEL in $FLASHER.m"; exit 1; }
sed "s/$known/$sha/" "$SRC" > "$T/known.m"
cp "$ROOT/tools/firmware/test-armflash-standin.h" "$T/F/IOUSBHost.framework/Headers/IOUSBHost.h"
build() {   # <source> <output>
    clang -fobjc-arc -O0 -Wall -Wextra -Wno-unused-parameter -Werror -DSL4_VERSION=\"stand-in\" -DSIXTY_VERSION=\"stand-in\" -I"$ROOT/tools" \
        -I"$ROOT/tools/firmware" -I"$ROOT/plugin" -F"$T/F" \
        -DIOServiceGetMatchingServices=fake_match -DIOIteratorNext=fake_next -DIOObjectRelease=fake_release \
        -DIOObjectRetain=fake_retain -DIORegistryEntryGetRegistryEntryID=fake_id -DIORegistryEntryCreateCFProperty=fake_prop \
        -DIORegistryEntryGetChildIterator=fake_children -Dusleep=fake_usleep -Disatty=fake_isatty \
        -framework Foundation -framework IOKit \
        "$1" "$ROOT/tools/firmware/test-$FLASHER-standin.m" -o "$2" || { echo "FAIL: build with stand-ins"; exit 1; }
    # Nothing in it can reach a device: no IOUSBHost, no CoreAudio, and no IOKit call but IOServiceMatching.
    local libs reach
    libs=$(otool -L "$2" | grep -E 'IOUSBHost|CoreAudio')
    reach=$(nm -u "$2" | grep -E '^_IO|^_kIO|^_Audio|IOUSBHost|^_usleep$|^_isatty$' | grep -vxE '_IOServiceMatching|_kIOMainPortDefault')
    # shellcheck disable=SC2086,SC2116  # echo joins the two lists on one line, as meant
    if [ -n "$libs$reach" ]; then echo "FAIL  ${2##*/} could reach a device: $(echo $libs $reach)"; exit 1; fi
    echo "PASS  ${2##*/}: links no IOUSBHost or CoreAudio, and calls no IOKit function that finds or opens a device"
}
build "$SRC" "$T/standin"
build "$T/known.m" "$T/known"

# run_ <want exit> <the last line, a pattern> <writes: the commands that change the box, in order, or "">
#      <VAR=value...> -- <args...>
# Besides the stand-in's variables: BIN=known, the build that takes the made-up image for Rane's known build;
# IN=<dir>, the folder it runs in; SAYS=<pattern>, a line the output must also hold; LOOKS=no, nothing is looked for
# and nothing sent; ANSWER=<text>, typed at the flasher's question (stdin a terminal). --check and --backup-only must
# send only their queries.
run_() {
    local want=$1 last=$2 writes=$3 rc got w sent="" ok vars=() bin=standin in="$T/run" says="" looks="" answer=""; shift 3
    while [ "$1" != -- ]; do
        case $1 in
            BIN=*) bin=${1#BIN=} ;; IN=*) in=${1#IN=} ;; SAYS=*) says=${1#SAYS=} ;; LOOKS=*) looks=${1#LOOKS=} ;;
            ANSWER=*) answer=${1#ANSWER=} ;;
            *) vars+=("$1") ;;
        esac; shift
    done; shift
    : > "$T/wrote"; : > "$T/sent"; : > "$T/look"
    rm -f "$T/run"/*-table-backup-*.bin
    if [ -n "$answer" ]; then printf '%s\n' "$answer" > "$T/answer"; vars+=(TTY=yes); else : > "$T/answer"; fi
    (cd "$in" && env BOX=running HAL= VERSION="$BOX_VER" AFTER="$IMG_VER" BOOT= OTHER= STREAMING= FAIL= FLASH="$T/flash-older" \
        WROTE="$T/wrote" SENT="$T/sent" LOOK="$T/look" ${vars[@]+"${vars[@]}"} "$T/$bin" "$@") > "$T/out" 2>&1 < "$T/answer"; rc=$?
    got=$(tail -n 1 "$T/out"); w=$(tr '\n' ' ' < "$T/wrote"); w=${w% }
    ok=1
    [ "$rc" = "$want" ] && printf '%s\n' "$got" | grep -qE "^$last\$" && [ "$w" = "$writes" ] || ok=0
    [ -z "$says" ] || grep -qE "$says" "$T/out" || ok=0
    [ "$looks" != no ] || { [ ! -s "$T/look" ] && [ ! -s "$T/sent" ]; } || ok=0
    case " $* " in *" --check "*|*" --backup-only "*)
        sent=$(grep -vxE "0x($QUERIES|15)" "$T/sent" | sort -u | tr '\n' ' ')
        [ -z "$sent" ] || ok=0 ;;
    esac
    local name=$FLASHER
    [ "$bin" = standin ] || name="$FLASHER(known build)"
    local what="${vars[*]+${vars[*]//$T\//} }$name ${*//$T\//}"
    got=${got//$T\//}
    if [ $ok = 1 ]; then
        echo "PASS  $what  -> exit $rc: $got"
    else
        echo "FAIL  $what  -> exit $rc (want $want), sent '$w' (want '$writes')${sent:+, other commands: $sent}, last line: $got"
        [ -z "$says" ] || grep -qE "$says" "$T/out" || echo "      no line matching: $says"
        [ "$looks" != no ] || { [ ! -s "$T/look" ] && [ ! -s "$T/sent" ]; } || echo "      looked for a $UNIT or sent: $(cat "$T/look" "$T/sent" | tr '\n' ' ' | head -c 200)"
        fails=$((fails + 1))
    fi
}
# state_ <what> <file> <want>: the box's state, as the stand-in left it (FLASH_OUT).
state_() {
    local got
    got=$(cat "$2.state" 2>/dev/null)
    if [ "$got" = "$3" ]; then echo "PASS  $1: the $UNIT's state afterwards: $got"
    else echo "FAIL  $1: the $UNIT's state afterwards: ${got:-none (no state file)}, not $3"; fails=$((fails + 1)); fi
}
F=(--firmware "$T/fw")
ALL="" DIFF=""
for ((i = 0; i < NSEC; i++)); do
    a=$(printf '0x14:%05x' $((0x4000 + i * 0x1000)))
    ALL="$ALL${ALL:+ }$a"
    [ $i = 1 ] || DIFF="$DIFF${DIFF:+ }$a"           # section 1 is the box's already
done
BODY=$(printf '0x%x' $((NSEC * 256)))
SHORT=$(printf '0x%x' $(((NSEC - 1) * 256)))
USAGE="--leave-updater \(--check and --backup-only change nothing, and take neither\)"
DONE="matched, and the $UNIT's boot program accepted every section's CRC. The sections themselves can't be read back."
NOT_KNOWN="check: --update would not write it: it isn't Rane's known build for the $MODEL \(--update --force writes it anyway\)"
NOT_FORCED="not writing an image that isn't Rane's known build for the $MODEL without --force"
SAME="the $UNIT already runs $IMG_VER, the image's version: nothing to do"
NEWER="the $UNIT runs $NEW_VER, newer than the image's $IMG_VER: not writing it \(--force writes it anyway\)"
AGAIN="Nothing is lost: it stays in its updater, which can be written again; run $FLASHER --update again."
FAILED="FAILED. The $UNIT stays in its updater \(it has no audio until updated\); run $FLASHER --update again."

# No action: the usage, and nothing looked for or sent, whatever else is given.
run_ 2 "$USAGE" "" LOOKS=no --
run_ 2 "$USAGE" "" LOOKS=no -- "${F[@]}" --wait 1
run_ 2 "$USAGE" "" LOOKS=no BOX=updater FLASH="$T/flash-marked" -- --firmware "$T/fw/image.bin" --model "$MODEL_ARG"
# --check IMAGE: that file alone; no box looked for.
if [ "$CHECK_IMAGE" = yes ]; then
    run_ 0 "check: the image passes every check $FLASHER makes before writing a $MODEL" "" LOOKS=no BIN=known BOX=none -- --check "$T/fw/image.bin"
    run_ 1 "$NOT_KNOWN" "" LOOKS=no -- --check "$T/fw/image.bin"
    run_ 1 ".*alien/image.bin: not $IMAGE_KIND image .*" "" LOOKS=no -- --check "$T/alien/image.bin"
    [ -z "$OTHER_ARG" ] || run_ 1 ".*fw/image.bin: the $MODEL's image \(header bytes 0x20-0x26\), not the $OTHER_MODEL's" "" LOOKS=no -- --check --model "$OTHER_ARG" "$T/fw/image.bin"
else
    run_ 2 "$USAGE" "" LOOKS=no SAYS="unknown argument" -- --check "$T/fw/image.bin"
fi
# No box, with an image and without: the box is looked for first, for every action.
for a in --check --update --backup-only --leave-updater; do
    run_ 1 "no $ANY found" "" BOX=none -- "$a" "${F[@]}"
    run_ 1 "no $ANY found" "" BOX=none -- "$a" --firmware "$T/missing"
done
run_ 1 "no $ANY found" "" BOX=none SAYS="^waiting up to 1 s for $AN_ANY" -- --check "${F[@]}" --wait 1
# A box that can't be used.
run_ 1 "2 $USB_DEVICES USB devices are connected .*; connect only one" "" BOX=two -- --update "${F[@]}" --yes
run_ 1 "the $MODEL is using its alternate USB identity \(product ID $ALT_PID, set by command 0x1a\): power-cycle it first" "" BOX=alt -- --update "${F[@]}" --yes
run_ 1 "the $MODEL reports bcdDevice 0x0200, .*; not touching it" "" BOX=odd -- --update "${F[@]}" --yes
run_ 1 "the $MODEL is connected, but $HAL_NAME, .* has no device for it \(is it installed\?\)" "" HAL=no -- --check "${F[@]}"
[ -z "$OTHER_MODEL" ] || run_ 1 "the $MODEL is connected, but the driver's device is for another model \(product ID $(printf '0x%04x' "$OTHER_PID")\)" "" HAL=other -- --check "${F[@]}"
run_ 1 "or another program is using it\)" "" VERSION= -- --check "${F[@]}"
[ -z "$OTHER_ARG" ] || run_ 1 "the $UNIT connected is a $MODEL, not the $OTHER_MODEL --model names; nothing changed" "" -- --update "${F[@]}" --model "$OTHER_ARG" --yes
run_ 1 "the $MODEL doesn't answer its version and updater flag \(0x01, 0x13\)" "" BIN=known FAIL=query -- --update "${F[@]}" --yes
run_ 1 "but it answers 0x13 as if it were in its updater \(0x01\): not touching it" "" BIN=known BOOT=1 -- --update "${F[@]}" --yes
run_ 1 "the $MODEL is in use for audio; .*" "" BIN=known STREAMING=yes -- --update "${F[@]}" --yes
run_ 1 "a computer is connected to the $UNIT's other USB port; disconnect it first .*" "" BIN=known OTHER=yes -- --update "${F[@]}" --yes
# The image, once there is a box: missing, damaged, another model's, not Rane's known build; nothing is sent.
run_ 1 "no firmware at .*/missing" "" -- --update --firmware "$T/missing" --force --yes
run_ 1 "no $MODEL firmware image in .*/none \(see tools/firmware/README.md\)" "" -- --update --firmware "$T/none" --force --yes
if [ -n "$OTHER_MODEL" ]; then
    run_ 1 "no $MODEL firmware image in .*/other \(see tools/firmware/README.md\)" "" -- --update --firmware "$T/other" --force --yes
    run_ 1 ".*other/image.bin: the $OTHER_MODEL's image \(header bytes 0x20-0x26\), not the $MODEL's" "" -- --update --firmware "$T/other/image.bin" --force --yes
fi
run_ 1 ".*alien/image.bin: not $IMAGE_KIND image .*" "" -- --update --firmware "$T/alien/image.bin" --force --yes
run_ 1 "both .* and .* are $MODEL images; leave only one, or name it with --firmware" "" -- --update --firmware "$T/two" --force --yes
run_ 1 ".*trunc.bin: header says $BODY body bytes, the file has $SHORT" "" -- --update --firmware "$T/trunc.bin" --force --yes
run_ 1 ".*badcrc.bin: body CRC-32 [0-9a-f]{8} does not match the header's [0-9a-f]{8}" "" -- --update --firmware "$T/badcrc.bin" --force --yes
run_ 1 ".*badsec.bin: section 3 \(flash 0x07000\) CRC [0-9a-f]{8}, table says [0-9a-f]{8}" "" -- --update --firmware "$T/badsec.bin" --force --yes
run_ 1 ".*nocopy.bin: no Rane copyright header" "" -- --update --firmware "$T/nocopy.bin" --force --yes
run_ 1 ".*short.bin: too short for a firmware image \(0x40 bytes\)" "" -- --update --firmware "$T/short.bin" --force --yes
run_ 1 "$NOT_FORCED" "" -- --update "${F[@]}" --yes
run_ 1 "$NOT_FORCED" "" BOX=updater FLASH="$T/flash-older-marked" -- --update "${F[@]}" --yes
run_ 1 "$NOT_FORCED" "" BIN=known -- --update --firmware "$T/old" --yes
run_ 0 "$NEWER" "" BIN=known VERSION="$NEW_VER" -- --update "${F[@]}" --yes
run_ 0 "$SAME" "" BIN=known VERSION="$IMG_VER" -- --update "${F[@]}" --yes
# --check's answers.
run_ 3 "check: would update $BOX_VER -> $IMG_VER" "" BIN=known -- --check "${F[@]}"
run_ 1 "$NOT_KNOWN" "" -- --check "${F[@]}"
run_ 1 "$NOT_KNOWN" "" BOX=updater FLASH="$T/flash-older-marked" -- --check "${F[@]}"
run_ 0 "$SAME" "" BIN=known VERSION="$IMG_VER" -- --check "${F[@]}"
run_ 0 "$NEWER" "" BIN=known VERSION="$NEW_VER" -- --check "${F[@]}"
run_ 3 "check: would write the firmware $IMG_VER \(every section\) and restart the $UNIT" "" BIN=known BOX=updater FLASH="$T/flash-broken" -- --check "${F[@]}"
run_ 3 "\(its table carries only 0x17's mark: --leave-updater$LEAVE_ASIDE could restart it without writing the firmware\)" "" BIN=known BOX=updater FLASH="$T/flash-marked" -- --check "${F[@]}"
run_ 3 "check: would write the firmware $IMG_VER \(every section\) and restart the $UNIT" "" BIN=known BOX=updater FAIL=read SAYS="^could not read the $UNIT's summary table; every section will be written" -- --check "${F[@]}"
# --backup-only: a running box refused; the updater's table read and saved; nothing written.
run_ 1 "table first, before it writes anything." "" -- --backup-only
run_ 0 "nothing changed on the $UNIT" "" BOX=updater FLASH="$T/flash-marked" SAYS="^saved the $UNIT's summary table as it was to $MODEL_ARG-table-backup-" -- --backup-only --firmware "$T/missing"
# shellcheck disable=SC2012  # ls gives the first; the names are the flasher's own, with no odd characters
backup=$(ls "$T/run/$MODEL_ARG"-table-backup-*.bin 2>/dev/null | head -1)
if [ -n "$backup" ] && cmp -s "$backup" <(dd if="$T/flash-marked" bs=256 skip=64 count=1 2>/dev/null); then
    echo "PASS  --backup-only's file holds the $UNIT's table page (flash 0x4000-0x40FF)"
else
    echo "FAIL  --backup-only's file doesn't hold the $UNIT's table page: ${backup:-no file}"; fails=$((fails + 1))
fi
run_ 1 "nothing saved; nothing changed" "" BOX=updater FLASH="$T/flash-marked" FAIL=read -- --backup-only
chmod 555 "$T/ro"
run_ 1 "nothing changed on the $UNIT" "" IN="$T/ro" BOX=updater FLASH="$T/flash-marked" SAYS="^could not save the $UNIT's summary table to $MODEL_ARG-table-backup-.* \(Permission denied\)" -- --backup-only
run_ 1 "the $UNIT stays in its updater; run $FLASHER --backup-only again" "" BOX=updater FLASH="$T/flash-marked" FAIL=open SAYS="^cannot open the $UNIT's HID interface: " -- --backup-only
# --leave-updater: a running box, a table it can't help, and the rewrite of a table 0x17 alone marked.
run_ 0 "the $MODEL is running its firmware, not its updater: nothing to leave" "" -- --leave-updater
run_ 1 "\(an update that did not finish\): only writing the firmware brings it back. Run $FLASHER --update." "" BOX=updater FLASH="$T/flash-broken" -- --leave-updater --yes
run_ 1 "the $UNIT's summary table is damaged in a way 0x17 alone doesn't explain: only writing the firmware brings it back" "" BOX=updater FLASH="$T/flash-damaged" -- --leave-updater --yes
run_ 1 "the table sector holds data after the table \(at 0x04100\), which rewriting the table would erase; not doing it" "" BOX=updater FLASH="$T/flash-marked-rest" -- --leave-updater --yes
run_ 1 "could not read the $UNIT's summary table" "" BOX=updater FLASH="$T/flash-marked" FAIL=read -- --leave-updater --yes
run_ 1 "nothing changed" "" BOX=updater FLASH="$T/flash-marked" SAYS="^not asking without a terminal" -- --leave-updater
run_ 0 "the $UNIT runs firmware $BOX_VER" "0x14:04000 0x16" BOX=updater FLASH="$T/flash-marked" AFTER="$BOX_VER" -- --leave-updater --yes
run_ 1 "the table write failed; the $UNIT stays in its updater" "0x14:04000" BOX=updater FLASH="$T/flash-marked" FAIL=port -- --leave-updater --yes
run_ 1 "the table read back differs from what was written; not restarting the $UNIT \(it stays in its updater\)" "0x14:04000" BOX=updater FLASH="$T/flash-marked" FAIL=verify -- --leave-updater --yes
run_ 1 "$AGAIN" "0x14:04000 0x16" BOX=updater FLASH="$T/flash-marked" FAIL=boot -- --leave-updater --yes
# --update from a running box: without a yes; with a typed answer; done, as known build and forced; and each way it
# can fail.
run_ 1 "nothing changed" "" BIN=known -- --update "${F[@]}"
run_ 1 "type yes to go ahead: nothing changed" "" BIN=known ANSWER=no -- --update "${F[@]}"
run_ 0 "$DONE" "0x17 $DIFF 0x16" BIN=known ANSWER=yes -- --update "${F[@]}"
run_ 0 "$DONE" "0x17 $DIFF 0x16" BIN=known SAYS="^  section 1 \(flash 0x05000\): the $UNIT already has it \(same CRC\); skipped" -- --update "${F[@]}" --yes
run_ 0 "$DONE" "0x17 $DIFF 0x16" -- --update "${F[@]}" --force --yes
run_ 0 "$DONE" "0x17 $ALL 0x16" BIN=known FAIL=read SAYS="^could not read the $UNIT's summary table; every section will be written" -- --update "${F[@]}" --yes
run_ 1 "the $UNIT did not enter its updater and is still running $BOX_VER; nothing was written" "0x17" BIN=known FAIL=enter SAYS="^the $UNIT refused 0x17" -- --update "${F[@]}" --yes
run_ 1 "$FLASHER --update again \(if 0x17 took effect it comes up in its updater, and $FLASHER continues from there\)" "0x17" BIN=known FAIL=gone -- --update "${F[@]}" --yes
run_ 1 "$FLASHER --update again \(if 0x17 took effect it comes up in its updater, and $FLASHER continues from there\)" "0x17" BIN=known FAIL=alt SAYS="^the $UNIT did not come back in its updater within 45 s" -- --update "${F[@]}" --yes
run_ 1 "$FLASHER --update again \(if 0x17 took effect it comes up in its updater, and $FLASHER continues from there\)" "0x17" BIN=known FAIL=stale SAYS="^the $UNIT did not come back in its updater within 45 s" -- --update "${F[@]}" --yes
[ -z "$OTHER_MODEL" ] || run_ 1 "$FLASHER --update again \(if 0x17 took effect it comes up in its updater, and $FLASHER continues from there\)" "0x17" BIN=known FAIL=other SAYS="^the $UNIT did not come back in its updater within 45 s" -- --update "${F[@]}" --yes
run_ 1 "the $UNIT stays in its updater; run $FLASHER --update again \(it continues from there\)" "0x17" BIN=known FAIL=open -- --update "${F[@]}" --yes
run_ 1 "$FAILED" "0x17 0x14:04000 0x14:06000" BIN=known FAIL=write SAYS="writing the page at flash 0x06000: refused \(0xFE\)" -- --update "${F[@]}" --yes
run_ 1 "$FAILED" "0x17 0x14:04000" BIN=known FAIL=port SAYS="writing the page at flash 0x04000: the update belongs to the $UNIT's other USB port \(0xFD\)" -- --update "${F[@]}" --yes
run_ 1 "$FAILED" "0x17 $DIFF" BIN=known FAIL=verify SAYS="^the summary table read back from the $UNIT differs from the image's" -- --update "${F[@]}" --yes
run_ 0 "$DONE" "0x17 $DIFF 0x16" BIN=known FAIL=echo SAYS="^\(note: the $UNIT's acknowledgement doesn't echo the block's address as expected" -- --update "${F[@]}" --yes
run_ 0 "$DONE" "0x17 $DIFF 0x16" BIN=known FAIL=finish SAYS="^finish \(0x16\): refused \(0xFE\); waiting to see whether the $UNIT restarts anyway" -- --update "${F[@]}" --yes
run_ 1 "$AGAIN" "0x17 $DIFF 0x16" BIN=known FAIL=boot -- --update "${F[@]}" --yes
run_ 1 "the $UNIT did not come back within 45 s; unplug it, plug it in again and run $FLASHER --check" "0x17 $DIFF 0x16" BIN=known FAIL=restart -- --update "${F[@]}" --yes
run_ 0 "$DONE" "0x17 $DIFF 0x16" BIN=known FAIL=driver SAYS="^the driver doesn't answer for it, so its version can't be read here; check with $DUMP_TOOL" -- --update "${F[@]}" --yes
run_ 1 "the $UNIT runs firmware $IMG_VER, but says it is in its updater \(0x13\)" "0x17 $DIFF 0x16" BIN=known FAIL=flag -- --update "${F[@]}" --yes
run_ 1 "expected $IMG_VER from the image" "0x17 $DIFF 0x16" BIN=known AFTER="$BOX_VER" -- --update "${F[@]}" --yes
# The same version written again (--force): only the table page differs from the box's, after 0x17's mark.
run_ 0 "$DONE" "0x17 0x14:04000 0x16" BIN=known VERSION="$IMG_VER" FLASH="$T/flash-same" -- --update "${F[@]}" --force --yes
# --update of a box already in its updater: every section, no 0x17.
run_ 1 "nothing changed" "" BIN=known BOX=updater FLASH="$T/flash-older-marked" -- --update "${F[@]}"
run_ 0 "$DONE" "$ALL 0x16" BIN=known BOX=updater FLASH="$T/flash-older-marked" -- --update "${F[@]}" --yes
run_ 0 "$DONE" "$ALL 0x16" BIN=known BOX=updater FLASH="$T/flash-broken" -- --update "${F[@]}" --yes
run_ 0 "$DONE" "$ALL 0x16" BIN=known BOX=updater FLASH="$T/flash-marked" ANSWER=yes -- --update "${F[@]}"
# The cable pulled with the box open in its updater (macOS 12 to 14 takes the buffers' memory away then): at the question,
# at the first command, with that command's reply unread, between two blocks. Each ends on the flasher's own advice.
run_ 1 "$FAILED" "" BIN=known BOX=updater FLASH="$T/flash-older-marked" FAIL=dropped ANSWER=yes SAYS="^sending command 0x14 failed: " -- --update "${F[@]}"
for f in dropped-query dropped-reply; do
    run_ 1 "$FAILED" "" BIN=known BOX=updater FLASH="$T/flash-older-marked" FAIL=$f SAYS="^could not read the $UNIT's summary table; every section will be written" -- --update "${F[@]}" --yes
done
run_ 1 "$FAILED" "" BIN=known BOX=updater FLASH="$T/flash-older-marked" FAIL=dropped-write SAYS="^sending command 0x14 failed: " -- --update "${F[@]}" --yes
run_ 1 "nothing saved; nothing changed" "" BOX=updater FLASH="$T/flash-marked" FAIL=dropped-query -- --backup-only
# The recovery path, run by run: an update that stops after 0x17 (the box gone) or part way through its pages (a page
# refused) leaves the box in its updater; there --check, --backup-only and --update read it, save its table and write
# every section, and it runs again.
run_ 1 "$FLASHER --update again \(if 0x17 took effect it comes up in its updater, and $FLASHER continues from there\)" "0x17" BIN=known VERSION="$IMG_VER" FLASH="$T/flash-same" FAIL=gone FLASH_OUT="$T/left-gone" -- --update "${F[@]}" --force --yes
state_ "the update stopped after 0x17" "$T/left-gone" gone
run_ 3 "\(its table carries only 0x17's mark: --leave-updater$LEAVE_ASIDE could restart it without writing the firmware\)" "" BIN=known BOX=updater FLASH="$T/left-gone" -- --check "${F[@]}"
run_ 0 "nothing changed on the $UNIT" "" BOX=updater FLASH="$T/left-gone" SAYS="^saved the $UNIT's summary table as it was to $MODEL_ARG-table-backup-" -- --backup-only
run_ 0 "$DONE" "$ALL 0x16" BIN=known BOX=updater FLASH="$T/left-gone" FLASH_OUT="$T/back-gone" -- --update "${F[@]}" --yes
state_ "recovered from the stop after 0x17" "$T/back-gone" running
run_ 1 "$FAILED" "0x17 0x14:04000 0x14:06000" BIN=known FAIL=write FLASH_OUT="$T/left-write" -- --update "${F[@]}" --yes
state_ "the update stopped part way" "$T/left-write" updater
run_ 3 "check: would write the firmware $IMG_VER \(every section\) and restart the $UNIT" "" BIN=known BOX=updater FLASH="$T/left-write" -- --check "${F[@]}"
run_ 0 "$DONE" "$ALL 0x16" BIN=known BOX=updater FLASH="$T/left-write" FLASH_OUT="$T/back-write" -- --update "${F[@]}" --yes
state_ "recovered from the stop part way" "$T/back-write" running

if [ $fails = 0 ]; then echo "test-$FLASHER-standin: PASS"; else echo "test-$FLASHER-standin: FAIL ($fails)"; exit 1; fi
