#!/bin/bash
# test-sixtyflash-standin.sh: every way out of sixtyflash, on a build with stand-ins for the USB registry, the driver
# and IOUSBHost (test-sixtyflash-standin.m, test-sixtyflash-standin.h), so it can't reach a device, and with made-up
# images and flash, made here:
# - The mixer is looked for before the image is read, and the image is checked before anything is sent to the mixer.
# - Every way out ends on its verdict, whole on the last line, with the right exit status; nothing that changes the
#   mixer (0x17, 0x14, 0x16) is sent but by an --update or --leave-updater that goes ahead, and then in Rane's order;
#   --check and --backup-only send only their queries (0x01, 0x13, 0x45, 0x0a; 0x15 in the updater); with no action,
#   or with --check IMAGE, nothing is sent and no mixer is looked for.
# - The build itself: it links no IOUSBHost and no CoreAudio, and imports no IOKit call but IOServiceMatching, which
#   only makes a dictionary.
# Two builds: sixtyflash as it is, and one that takes the made-up Sixty-Two image for Rane's known build.
# Not covered: anything that needs one of Rane's images (check-firmware-tools.sh), and a mixer's real answers.
# It runs the flasher's writing paths, so it refuses while a Rane device is attached (rane-attached.sh).
# Prints PASS or FAIL for each case, then the summary; exit status 0 = every case passed. Everything it prints, a
# refusal included, is also kept in build/flashstandintest-<date>-<time>.txt, so the result can be read after the
# window is closed.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
mkdir -p "$ROOT/build"
LOG="$ROOT/build/flashstandintest-$(date +%Y%m%d-%H%M%S).txt"
echo "test-sixtyflash-standin: its output is kept in ${LOG#"$ROOT"/}"
exec > >(tee "$LOG") 2>&1
. "$ROOT/tools/firmware/rane-attached.sh" && no_rane_attached "test-sixtyflash-standin" || exit 1
T=$(mktemp -d)
trap 'chmod -R u+w "$T"; rm -rf "$T"' EXIT
fails=0

# Made-up images in Rane's format (a summary table and six one-page sections), and the mixer's flash.
mkdir -p "$T/F/IOUSBHost.framework/Headers" "$T/run" "$T/ro"
for d in fw old four alien none two; do mkdir "$T/$d"; done
python3 -I - "$T" <<'PY' || { echo "FAIL: the made-up images"; exit 1; }
import struct, sys, zlib
t = sys.argv[1]
PAGE, N = 0x100, 7
def raw_crc(d):
    return int(f"{zlib.crc32(d) ^ 0xFFFFFFFF:032b}"[::-1], 2)
def image(pid=0x09, ver=(2, 53), seed=0):
    # sections 2-6 differ with the seed; section 1 never does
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
put("fw/image.bin", fw)                                   # a Sixty-Two's, 2.53
put("old/image.bin", image(ver=(2, 30)))                  # older than the mixer's 2.40
put("four/image.bin", image(pid=0x17, ver=(1, 11)))       # a Sixty-Four's
put("alien/image.bin", image(pid=0x42))                   # no Sixty's
put("two/a.bin", fw)
put("two/b.bin", image(ver=(2, 30)))
put("trunc.bin", fw[:-PAGE])
bad = bytearray(fw); bad[0x40 + 3 * PAGE] ^= 1
put("badcrc.bin", bad)                                    # the body's CRC doesn't match the header's
struct.pack_into(">I", bad, 0x3C, zlib.crc32(bytes(bad[0x40:])))
put("badsec.bin", bad)                                    # section 3's CRC doesn't match the table's
nocopy = bytearray(fw); nocopy[0x1E] = ord("!")
put("nocopy.bin", nocopy)
put("short.bin", fw[:0x40])
old = image(ver=(2, 40), seed=5)
put("flash-older", flash(old))                            # running 2.40: sections 2-6 differ from the image's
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

# The flasher as it is, and one that takes the made-up image for Rane's known build of the Sixty-Two's firmware.
sha=$(shasum -a 256 "$T/fw/image.bin" | cut -d' ' -f1)
known=$(sed -n '/"Sixty-Two"/{n;s/.*"\([0-9a-f]\{64\}\)".*/\1/p;}' "$ROOT/tools/firmware/sixtyflash.m")
[ ${#known} = 64 ] || { echo "FAIL: no known build for the Sixty-Two in sixtyflash.m"; exit 1; }
sed "s/$known/$sha/" "$ROOT/tools/firmware/sixtyflash.m" > "$T/known.m"
cp "$ROOT/tools/firmware/test-sixtyflash-standin.h" "$T/F/IOUSBHost.framework/Headers/IOUSBHost.h"
build() {   # <source> <output>
    clang -fobjc-arc -O0 -Wall -Werror -DSIXTY_VERSION=\"stand-in\" -I"$ROOT/tools" -I"$ROOT/plugin" -F"$T/F" \
        -DIOServiceGetMatchingServices=fake_match -DIOIteratorNext=fake_next -DIOObjectRelease=fake_release \
        -DIOObjectRetain=fake_retain -DIORegistryEntryGetRegistryEntryID=fake_id -DIORegistryEntryCreateCFProperty=fake_prop \
        -DIORegistryEntryGetChildIterator=fake_children -Dusleep=fake_usleep -framework Foundation -framework IOKit \
        "$1" "$ROOT/tools/firmware/test-sixtyflash-standin.m" -o "$2" || { echo "FAIL: build with stand-ins"; exit 1; }
    # Nothing in it can reach a device: no IOUSBHost, no CoreAudio, and no IOKit call but IOServiceMatching.
    local libs reach
    libs=$(otool -L "$2" | grep -E 'IOUSBHost|CoreAudio')
    reach=$(nm -u "$2" | grep -E '^_IO|^_kIO|^_Audio|IOUSBHost|^_usleep$' | grep -vxE '_IOServiceMatching|_kIOMainPortDefault')
    if [ -n "$libs$reach" ]; then echo "FAIL  ${2##*/} could reach a device: $(echo $libs $reach)"; exit 1; fi
    echo "PASS  ${2##*/}: links no IOUSBHost or CoreAudio, and calls no IOKit function that finds or opens a device"
}
build "$ROOT/tools/firmware/sixtyflash.m" "$T/standin"
build "$T/known.m" "$T/known"

# run_ <want exit> <the last line, a pattern> <writes: the commands that change the mixer, in order, or "">
#      <VAR=value...> -- <args...>
# Besides the stand-in's variables: BIN=known, the build that takes the made-up image for Rane's known build;
# IN=<dir>, the folder it runs in; SAYS=<pattern>, a line the output must also hold; LOOKS=no, nothing is looked for
# and nothing sent. --check and --backup-only must send only their queries.
run_() {
    local want=$1 last=$2 writes=$3 rc got w sent="" ok vars=() bin=standin in="$T/run" says="" looks=""; shift 3
    while [ "$1" != -- ]; do
        case $1 in
            BIN=*) bin=${1#BIN=} ;; IN=*) in=${1#IN=} ;; SAYS=*) says=${1#SAYS=} ;; LOOKS=*) looks=${1#LOOKS=} ;;
            *) vars+=("$1") ;;
        esac; shift
    done; shift
    : > "$T/wrote"; : > "$T/sent"; : > "$T/look"
    rm -f "$T/run"/*-table-backup-*.bin
    (cd "$in" && env BOX=running DRIVER= VERSION=2.40 AFTER=2.53 BOOT= OTHER= STREAMING= FAIL= FLASH="$T/flash-older" \
        WROTE="$T/wrote" SENT="$T/sent" LOOK="$T/look" ${vars[@]+"${vars[@]}"} "$T/$bin" "$@") > "$T/out" 2>&1 </dev/null; rc=$?
    got=$(tail -n 1 "$T/out"); w=$(tr '\n' ' ' < "$T/wrote"); w=${w% }
    ok=1
    [ "$rc" = "$want" ] && printf '%s\n' "$got" | grep -qE "^$last\$" && [ "$w" = "$writes" ] || ok=0
    [ -z "$says" ] || grep -qE "$says" "$T/out" || ok=0
    [ "$looks" != no ] || { [ ! -s "$T/look" ] && [ ! -s "$T/sent" ]; } || ok=0
    case " $* " in *" --check "*|*" --backup-only "*)
        sent=$(grep -vxE '0x(01|13|45|0a|15)' "$T/sent" | sort -u | tr '\n' ' ')
        [ -z "$sent" ] || ok=0 ;;
    esac
    local name=sixtyflash
    [ $bin = standin ] || name="sixtyflash(known build)"
    local what="${vars[*]+${vars[*]//$T\//} }$name ${*//$T\//}"
    got=${got//$T\//}
    if [ $ok = 1 ]; then
        echo "PASS  $what  -> exit $rc: $got"
    else
        echo "FAIL  $what  -> exit $rc (want $want), sent '$w' (want '$writes')${sent:+, other commands: $sent}, last line: $got"
        [ -z "$says" ] || grep -qE "$says" "$T/out" || echo "      no line matching: $says"
        [ "$looks" != no ] || { [ ! -s "$T/look" ] && [ ! -s "$T/sent" ]; } || echo "      looked for a mixer or sent: $(cat "$T/look" "$T/sent" | tr '\n' ' ' | head -c 200)"
        fails=$((fails + 1))
    fi
}
F="--firmware $T/fw"
ALL="0x14:04000 0x14:05000 0x14:06000 0x14:07000 0x14:08000 0x14:09000 0x14:0a000"
DIFF="0x14:04000 0x14:06000 0x14:07000 0x14:08000 0x14:09000 0x14:0a000"    # section 1 is the mixer's already
USAGE="--leave-updater \(--check and --backup-only change nothing, and take neither\)"

# No action: the usage, and nothing looked for or sent, whatever else is given.
run_ 2 "$USAGE" "" LOOKS=no --
run_ 2 "$USAGE" "" LOOKS=no -- $F --wait 1
run_ 2 "$USAGE" "" LOOKS=no BOX=updater FLASH="$T/flash-marked" -- --firmware "$T/fw/image.bin" --model sixty-two
# --check IMAGE: that file alone; no mixer looked for.
run_ 0 "check: the image passes every check sixtyflash makes before writing a Sixty-Two" "" LOOKS=no BIN=known BOX=none -- --check "$T/fw/image.bin"
run_ 1 "check: --update would not write it: it isn't Rane's known build for the Sixty-Two .*" "" LOOKS=no -- --check "$T/fw/image.bin"
run_ 1 ".*alien/image.bin: not a Sixty-series image .*" "" LOOKS=no -- --check "$T/alien/image.bin"
run_ 1 ".*fw/image.bin: the Sixty-Two's image \(header bytes 0x20-0x26\), not the Sixty-Four's" "" LOOKS=no -- --check --model sixty-four "$T/fw/image.bin"
# No mixer, with an image and without: the mixer is looked for first, for every action.
for a in --check --update --backup-only --leave-updater; do
    run_ 1 "no Sixty-series mixer found" "" BOX=none -- $a $F
    run_ 1 "no Sixty-series mixer found" "" BOX=none -- $a --firmware "$T/missing"
done
run_ 1 "no Sixty-series mixer found" "" BOX=none SAYS="^waiting up to 1 s for a Sixty-series mixer" -- --check $F --wait 1
# A mixer that can't be used.
run_ 1 "2 Sixty-series USB devices are connected .*; connect only one" "" BOX=two -- --update $F --yes
run_ 1 "the Sixty-Two is using its alternate USB identity \(product ID 0x000a, set by command 0x1a\): power-cycle it first" "" BOX=alt -- --update $F --yes
run_ 1 "the Sixty-Two reports bcdDevice 0x0200, .*; not touching it" "" BOX=odd -- --update $F --yes
run_ 1 "the Sixty-Two is connected, but the Sixty-series driver, .* has no device for it \(is it installed\?\)" "" DRIVER=no -- --check $F
run_ 1 "the Sixty-Two is connected, but the driver's device is for another model \(product ID 0x0017\)" "" DRIVER=other -- --check $F
run_ 1 "or another program is using it\)" "" VERSION= -- --check $F
run_ 1 "the mixer connected is a Sixty-Two, not the Sixty-Four --model names; nothing changed" "" -- --update $F --model sixty-four --yes
run_ 1 "the Sixty-Two doesn't answer its version and updater flag \(0x01, 0x13\)" "" BIN=known FAIL=query -- --update $F --yes
run_ 1 "but it answers 0x13 as if it were in its updater \(0x01\): not touching it" "" BIN=known BOOT=1 -- --update $F --yes
run_ 1 "the Sixty-Two is in use for audio; .*" "" BIN=known STREAMING=yes -- --update $F --yes
run_ 1 "a computer is connected to the mixer's other USB port; disconnect it first .*" "" BIN=known OTHER=yes -- --update $F --yes
# The image, once there is a mixer: missing, damaged, another model's, not Rane's known build; nothing is sent.
run_ 1 "no firmware at .*/missing" "" -- --update --firmware "$T/missing" --force --yes
run_ 1 "no Sixty-Two firmware image in .*/none \(see tools/firmware/README.md\)" "" -- --update --firmware "$T/none" --force --yes
run_ 1 "no Sixty-Two firmware image in .*/four \(see tools/firmware/README.md\)" "" -- --update --firmware "$T/four" --force --yes
run_ 1 ".*four/image.bin: the Sixty-Four's image \(header bytes 0x20-0x26\), not the Sixty-Two's" "" -- --update --firmware "$T/four/image.bin" --force --yes
run_ 1 ".*alien/image.bin: not a Sixty-series image .*" "" -- --update --firmware "$T/alien/image.bin" --force --yes
run_ 1 "both .* and .* are Sixty-Two images; leave only one, or name it with --firmware" "" -- --update --firmware "$T/two" --force --yes
run_ 1 ".*trunc.bin: header says 0x700 body bytes, the file has 0x600" "" -- --update --firmware "$T/trunc.bin" --force --yes
run_ 1 ".*badcrc.bin: body CRC-32 [0-9a-f]{8} does not match the header's [0-9a-f]{8}" "" -- --update --firmware "$T/badcrc.bin" --force --yes
run_ 1 ".*badsec.bin: section 3 \(flash 0x07000\) CRC [0-9a-f]{8}, table says [0-9a-f]{8}" "" -- --update --firmware "$T/badsec.bin" --force --yes
run_ 1 ".*nocopy.bin: no Rane copyright header" "" -- --update --firmware "$T/nocopy.bin" --force --yes
run_ 1 ".*short.bin: too short for a firmware image \(0x40 bytes\)" "" -- --update --firmware "$T/short.bin" --force --yes
run_ 1 "not writing an image that isn't Rane's known build for the Sixty-Two without --force" "" -- --update $F --yes
run_ 1 "not writing an image that isn't Rane's known build for the Sixty-Two without --force" "" BOX=updater FLASH="$T/flash-older-marked" -- --update $F --yes
run_ 1 "not writing an image that isn't Rane's known build for the Sixty-Two without --force" "" BIN=known -- --update --firmware "$T/old" --yes
run_ 0 "the mixer runs 2.60, newer than the image's 2.53: not writing it \(--force writes it anyway\)" "" BIN=known VERSION=2.60 -- --update $F --yes
run_ 0 "last reset. Comparing that table with the image's needs the updater; --force updates anyway.\)" "" BIN=known VERSION=2.53 -- --update $F --yes
# --check's answers.
run_ 3 "check: would update 2.40 -> 2.53" "" BIN=known -- --check $F
run_ 1 "check: --update would not write it: it isn't Rane's known build for the Sixty-Two \(--update --force writes it anyway\)" "" -- --check $F
run_ 1 "check: --update would not write it: it isn't Rane's known build for the Sixty-Two \(--update --force writes it anyway\)" "" BOX=updater FLASH="$T/flash-older-marked" -- --check $F
run_ 0 "last reset. Comparing that table with the image's needs the updater; --force updates anyway.\)" "" BIN=known VERSION=2.53 -- --check $F
run_ 0 "the mixer runs 2.60, newer than the image's 2.53: not writing it \(--force writes it anyway\)" "" BIN=known VERSION=2.60 -- --check $F
run_ 3 "check: would write the firmware 2.53 \(every section\) and restart the mixer" "" BIN=known BOX=updater FLASH="$T/flash-broken" -- --check $F
run_ 3 "\(its table carries only 0x17's mark: --leave-updater could restart it without writing the firmware\)" "" BIN=known BOX=updater FLASH="$T/flash-marked" -- --check $F
run_ 3 "check: would write the firmware 2.53 \(every section\) and restart the mixer" "" BIN=known BOX=updater FAIL=read SAYS="^could not read the mixer's summary table; every section will be written" -- --check $F
# --backup-only: a running mixer refused; the updater's table read and saved; nothing written.
run_ 1 "table first, before it writes anything." "" -- --backup-only
run_ 0 "nothing changed on the mixer" "" BOX=updater FLASH="$T/flash-marked" SAYS="^saved the mixer's summary table as it was to sixty-two-table-backup-" -- --backup-only --firmware "$T/missing"
backup=$(ls "$T/run"/sixty-two-table-backup-*.bin 2>/dev/null | head -1)
if [ -n "$backup" ] && cmp -s "$backup" <(dd if="$T/flash-marked" bs=256 skip=64 count=1 2>/dev/null); then
    echo "PASS  --backup-only's file holds the mixer's table page (flash 0x4000-0x40FF)"
else
    echo "FAIL  --backup-only's file doesn't hold the mixer's table page: ${backup:-no file}"; fails=$((fails + 1))
fi
run_ 1 "nothing saved; nothing changed" "" BOX=updater FLASH="$T/flash-marked" FAIL=read -- --backup-only
chmod 555 "$T/ro"
run_ 1 "nothing changed on the mixer" "" IN="$T/ro" BOX=updater FLASH="$T/flash-marked" SAYS="^could not save the mixer's summary table to sixty-two-table-backup-.* \(Permission denied\)" -- --backup-only
run_ 1 "the mixer stays in its updater; run sixtyflash --backup-only again" "" BOX=updater FLASH="$T/flash-marked" FAIL=open SAYS="^cannot open the mixer's HID interface: " -- --backup-only
# --leave-updater: a running mixer, a table it can't help, and the rewrite of a table 0x17 alone marked.
run_ 0 "the Sixty-Two is running its firmware, not its updater: nothing to leave" "" -- --leave-updater
run_ 1 "\(an update that did not finish\): only writing the firmware brings it back. Run sixtyflash --update." "" BOX=updater FLASH="$T/flash-broken" -- --leave-updater --yes
run_ 1 "the mixer's summary table is damaged in a way 0x17 alone doesn't explain: only writing the firmware brings it back" "" BOX=updater FLASH="$T/flash-damaged" -- --leave-updater --yes
run_ 1 "the table sector holds data after the table \(at 0x04100\), which rewriting the table would erase; not doing it" "" BOX=updater FLASH="$T/flash-marked-rest" -- --leave-updater --yes
run_ 1 "could not read the mixer's summary table" "" BOX=updater FLASH="$T/flash-marked" FAIL=read -- --leave-updater --yes
run_ 1 "nothing changed" "" BOX=updater FLASH="$T/flash-marked" SAYS="^not asking without a terminal" -- --leave-updater
run_ 0 "the mixer runs firmware 2.40" "0x14:04000 0x16" BOX=updater FLASH="$T/flash-marked" AFTER=2.40 -- --leave-updater --yes
run_ 1 "the table write failed; the mixer stays in its updater" "0x14:04000" BOX=updater FLASH="$T/flash-marked" FAIL=port -- --leave-updater --yes
run_ 1 "the table read back differs from what was written; not restarting the mixer \(it stays in its updater\)" "0x14:04000" BOX=updater FLASH="$T/flash-marked" FAIL=verify -- --leave-updater --yes
run_ 1 "Nothing is lost: it stays in its updater, which can be written again; run sixtyflash --update again." "0x14:04000 0x16" BOX=updater FLASH="$T/flash-marked" FAIL=boot -- --leave-updater --yes
# --update from a running mixer: without a yes; done, as known build and forced; and each way it can fail.
run_ 1 "nothing changed" "" BIN=known -- --update $F
run_ 0 "matched, and the mixer's boot program accepted every section's CRC. The sections themselves can't be read back." "0x17 $DIFF 0x16" BIN=known SAYS="^  section 1 \(flash 0x05000\): the mixer already has it \(same CRC\); skipped" -- --update $F --yes
run_ 0 "matched, and the mixer's boot program accepted every section's CRC. The sections themselves can't be read back." "0x17 $DIFF 0x16" -- --update $F --force --yes
run_ 0 "matched, and the mixer's boot program accepted every section's CRC. The sections themselves can't be read back." "0x17 $ALL 0x16" BIN=known FAIL=read SAYS="^could not read the mixer's summary table; every section will be written" -- --update $F --yes
run_ 1 "the mixer did not enter its updater and is still running 2.40; nothing was written" "0x17" BIN=known FAIL=enter SAYS="^the mixer refused 0x17" -- --update $F --yes
run_ 1 "sixtyflash --update again \(if 0x17 took effect it comes up in its updater, and sixtyflash continues from there\)" "0x17" BIN=known FAIL=gone -- --update $F --yes
run_ 1 "the mixer stays in its updater; run sixtyflash --update again \(it continues from there\)" "0x17" BIN=known FAIL=open -- --update $F --yes
run_ 1 "FAILED. The mixer stays in its updater \(it has no audio until updated\); run sixtyflash --update again." "0x17 0x14:04000 0x14:06000" BIN=known FAIL=write SAYS="writing the page at flash 0x06000: refused \(0xFE\)" -- --update $F --yes
run_ 1 "FAILED. The mixer stays in its updater \(it has no audio until updated\); run sixtyflash --update again." "0x17 0x14:04000" BIN=known FAIL=port SAYS="writing the page at flash 0x04000: the update belongs to the mixer's other USB port \(0xFD\)" -- --update $F --yes
run_ 1 "FAILED. The mixer stays in its updater \(it has no audio until updated\); run sixtyflash --update again." "0x17 $DIFF" BIN=known FAIL=verify SAYS="^the summary table read back from the mixer differs from the image's" -- --update $F --yes
run_ 0 "matched, and the mixer's boot program accepted every section's CRC. The sections themselves can't be read back." "0x17 $DIFF 0x16" BIN=known FAIL=echo SAYS="^\(note: the mixer's acknowledgement doesn't echo the block's address as expected" -- --update $F --yes
run_ 0 "matched, and the mixer's boot program accepted every section's CRC. The sections themselves can't be read back." "0x17 $DIFF 0x16" BIN=known FAIL=finish SAYS="^finish \(0x16\): refused \(0xFE\); waiting to see whether the mixer restarts anyway" -- --update $F --yes
run_ 1 "Nothing is lost: it stays in its updater, which can be written again; run sixtyflash --update again." "0x17 $DIFF 0x16" BIN=known FAIL=boot -- --update $F --yes
run_ 1 "the mixer did not come back within 45 s; unplug it, plug it in again and run sixtyflash --check" "0x17 $DIFF 0x16" BIN=known FAIL=restart -- --update $F --yes
run_ 0 "matched, and the mixer's boot program accepted every section's CRC. The sections themselves can't be read back." "0x17 $DIFF 0x16" BIN=known FAIL=driver SAYS="^the driver doesn't answer for it, so its version can't be read here; check with sixtydump" -- --update $F --yes
run_ 1 "the mixer runs firmware 2.53, but says it is in its updater \(0x13\)" "0x17 $DIFF 0x16" BIN=known FAIL=flag -- --update $F --yes
run_ 1 "expected 2.53 from the image" "0x17 $DIFF 0x16" BIN=known AFTER=2.40 -- --update $F --yes
# --update of a mixer already in its updater: every section, no 0x17.
run_ 1 "nothing changed" "" BIN=known BOX=updater FLASH="$T/flash-older-marked" -- --update $F
run_ 0 "matched, and the mixer's boot program accepted every section's CRC. The sections themselves can't be read back." "$ALL 0x16" BIN=known BOX=updater FLASH="$T/flash-older-marked" -- --update $F --yes
run_ 0 "matched, and the mixer's boot program accepted every section's CRC. The sections themselves can't be read back." "$ALL 0x16" BIN=known BOX=updater FLASH="$T/flash-broken" -- --update $F --yes

[ $fails = 0 ] && echo "test-sixtyflash-standin: PASS" || { echo "test-sixtyflash-standin: FAIL ($fails)"; exit 1; }
