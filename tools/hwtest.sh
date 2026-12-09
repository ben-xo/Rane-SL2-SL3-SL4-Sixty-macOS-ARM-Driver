#!/bin/bash
# hwtest.sh [--loopback] [--no-physical] | --check-setup | --help — the Sixty-series hardware tests in one
# run, with a PASS / FAIL / SKIP summary. Run by `make hwtest` (ARGS="--loopback ..."), which builds what it
# needs first. --check-setup checks only the loopback's setup and exits (validate runs it before it installs
# anything): what the mixer reports of it (nothing: the mixers report no setting the loop depends on), then
# the loop's gain while a tone plays; anything wrong is said as an instruction and measured again until it's
# right. Exit 0 right, 1 still wrong after HWTEST_WAIT, 2 not run (it can't be measured, or no mixer).
#
# NOT YET RUN ON A MIXER: no Sixty-series mixer has been available, so these tests, and what they expect
# (the loopback route, the levels, the packet sizes), are untried. Report what they say.
#
# The mixers run at 48 kHz only and have no thru, and the driver has no output volume, so nothing here
# switches a rate, a thru or a volume. The tests run in the order that needs the fewest physical steps:
#   1. with no mixer needed: the tools are built; the driver built in this tree, and the installed one if
#      there is one, keep their transaction lists inside a memory page (check-txlists: one that crosses
#      a page can panic the Mac); the Api frameworks built here export Rane's names. Then, with no
#      Sixty-series mixer attached (or one in its firmware updater, or no driver loaded), it says so and
#      stops: nothing below runs. With a debug driver's simulated mixer on instead (sixtysim,
#      docs/SIMULATOR.md), it fails and stops: these tests are for a mixer. Up to here nothing opens a device:
#      the checks read files, CoreAudio's device list and the USB registry;
#   2. with the mixer attached, nothing else: driver status (the model, running firmware, a high-speed
#      link, this Mac's USB port), the model's Api framework as Serato calls it (sixtyapitest, both
#      slices; the Sixty-Four has none), the device at 48 kHz with another rate refused, the device's
#      channels the model's, each MIDI setting the model has set and put back, the input safety offset
#      setting, and the early capture read working;
#   3. with --loopback (the loopback through the mixer, set up as tools/latency/README.md says; the tests
#      play clicks and a loud tone into it): the loopback's gain (the route set up, with a signal through
#      it), restarts, no stale audio at stream start, a glitch test (with
#      no 0x37 heartbeat sent), IO buffer sizes, the level meters, and in a debug build (installed with
#      make install DEBUG=1) the glitch test under load, the capture packet sizes, the early capture read
#      and the fault hooks;
#   4. unless --no-physical: steps for a person at the mixer (sleep and wake the Mac, unplug and replug
#      while idle and while a stream runs), all of them last. The loopback cable and the wiring stay as they
#      are. There is no separate gate: the first step waits up to HWTEST_GATE_WAIT (default 900 s) for
#      someone to walk there, and if nobody does it, every step at the mixer is skipped. Each later step
#      waits up to HWTEST_WAIT (default 300 s) until it sees the change, so nothing needs typing. A step
#      nobody does is recorded as SKIP with the reason, not FAIL. The unplug and the replug are seen in the
#      USB registry, without the driver, so only what the driver does with them can fail. While the mixer is
#      unplugged for the idle replug, HWTEST_UNPLUGGED_HOOK, if set, is run (a device's own check that needs
#      the mixer gone); exit 0 is a PASS. The Sixty sets none. After the last step, ">>> That's all the steps
#      at the mixer.", and then, needing nobody, 1000 reads through the driver must each be answered
#      (sixtydump's read-only queries), with the driver's host the same as after the idle replug.
#
# Every instruction for a person is two lines, in the format shared by the SL and Sixty test scripts and the
# test kit (docs/TEST-DESIGN.md, goal 5): the instruction first, `>>> <text>`, then
# `    (waits up to <n> s for the change; <id>)`, where <id> is a stable step id (e.g.
# phys.replug.idle.unplug) for a watcher to grep. Both lines are printed at once.
#
# The driver's log streams to a file beside the run's log for the whole run, synced to disk every few
# seconds, so a crash can't take its last lines; the checks read the driver's lines from there.
#
# The summary at the end gives the counts, each failure with its reason, what wasn't tested and why (each
# SKIP), and the test configuration, ready to paste.
#
# The loopback's channels: SL_LOOP_OUT (default "Deck 1 Out L") and SL_LOOP_IN (default "Record In L"),
# each a channel number or its name on the device (sixtypanel channels lists them).
#
# Exit status 0 = nothing failed; 1 = something failed; 2 = the tests didn't run (no mixer, a tool
# missing, or an unsafe installed driver). The full output goes to a log file, named at the end.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
B="$ROOT/tools/latency/bin"
PANEL="$ROOT/sixtypanel"
APITEST="$ROOT/sixtyapitest"
DEV=mixer                           # the latency tools' name for the attached Sixty-series mixer
DRIVER_BUNDLE=SixtyDevice.driver    # its host process is "Core Audio Driver (SixtyDevice.driver)"
host_pid() { "$ROOT/tools/latency/driver-host.sh" "$DRIVER_BUNDLE" 2>/dev/null; }   # the driver host's pid, or nothing
SUBSYS=com.rane.sixty
LOOP_OUT=${SL_LOOP_OUT:-Deck 1 Out L}   # the loopback (the latency scripts read these too)
LOOP_IN=${SL_LOOP_IN:-Record In L}
export SL_LOOP_OUT="$LOOP_OUT" SL_LOOP_IN="$LOOP_IN"
LOOPBACK="the leftmost channel to the record bus: its selector on USB 1-2, its fader up, every other channel down (each model's positions: tools/latency/README.md)"
# The loop's gain (the "loopback gain" test, and --check-setup): sinetest's tone (-8 dB) on LOOP_OUT, read back
# through the driver's meters on LOOP_IN: the input's peak minus the output's. The loop runs through the
# mixer's channel and record bus, with no CD/PHONO switch, so the check only checks there's a signal: the
# range is the one gain measured so far with a wide margin, +1.7 dB in #8's test kit run (Sixty-Four, firmware
# 1.11, driver 0.1.1, 48 kHz: its CH-06 step played -30 dBFS on Deck 1 Out L and read -28.3 dBFS on Record In
# L) [measured].
LOOP_GAIN_CD="-10 10"               # the gain through the loopback, in dB: lowest and highest
LOOP_GAIN_NONE=-40                  # a gain at or below this: no signal
LOUD_FIX=""                         # what to do about a gain above the range ("" = nothing: accept it)
WAIT_S=${HWTEST_WAIT:-300}          # how long a step at the mixer (and any other wait) waits for its change
GATE_S=${HWTEST_GATE_WAIT:-900}     # how long the first step at the mixer waits: someone has to walk there
UNPLUGGED_HOOK=${HWTEST_UNPLUGGED_HOOK:-}   # run while the mixer is unplugged in the idle replug (exit 0 = PASS)

usage() { echo "usage: hwtest.sh [--loopback] [--no-physical] | --check-setup | --help"; }
WITH_LOOPBACK=0; PHYSICAL=1; SETUP_ONLY=0
for a in "$@"; do
    case "$a" in
        --loopback) WITH_LOOPBACK=1 ;;
        --no-physical) PHYSICAL=0 ;;
        --check-setup) SETUP_ONLY=1 ;;
        --help|-h) sed -n '2,/^set -u$/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) usage; exit 2 ;;
    esac
done

LOG="${TMPDIR:-/tmp}"; LOG="${LOG%/}/sixty-hwtest-$(date +%Y%m%d-%H%M%S).log"
exec > >(tee "$LOG") 2>&1
# The timings, for tools/timings.sh: `key value` lines, a time as HH:MM:SS then seconds since 1970. Beside the
# log, or where validate says (HWTEST_TIMINGS, its run folder, which holds every hwtest run it makes).
TIMINGS=${HWTEST_TIMINGS:-${LOG%.log}-timings.txt}
# Raw tool output kept to diagnose a failure (the test's FAIL detail names its file): in the same folder as the
# timings, each file named after this run's log, so validate's several hwtest runs keep theirs apart.
KEEP=$(dirname "$TIMINGS")/$(basename "${LOG%.log}")
T_START=$(date +%s)
printf 'hwtest_start %s %s %s\n' "$(date -r "$T_START" +%H:%M:%S)" "$T_START" "${HWTEST_LABEL:-hwtest $*}" >> "$TIMINGS"

# The driver's log, streamed to a file for the whole run and synced to disk every 5 s (docs/TEST-DESIGN.md,
# goal 12): a crash, even of the Mac, can't take more than the last few seconds. log stream writes each line
# as it comes [measured: a single line was in the file within 1.5 s].
DRVLOG="${LOG%.log}-driver.log"
/usr/bin/log stream --style compact --predicate "subsystem == \"$SUBSYS\"" > "$DRVLOG" 2>/dev/null &
DRVLOG_PID=$!
( while kill -0 $DRVLOG_PID 2>/dev/null; do sleep 5; sync; done ) &
DRVLOG_SYNC=$!
disown $DRVLOG_PID $DRVLOG_SYNC   # stopped by the trap at exit, without bash reporting them as killed
trap 'kill $DRVLOG_PID $DRVLOG_SYNC 2>/dev/null; sync' EXIT

# ---------------------------------------------------------------------------- helpers

RESULTS=()
record() {   # <PASS|FAIL|SKIP> <test> [detail]
    RESULTS+=("$1|$2|${3:-}")
    printf '%-4s  %s%s\n' "$1" "$2" "${3:+  ($3)}"
    # Its seconds, from the result before it (or its step's start); the open progress label ends here so far.
    local t; t=$(date +%s)
    tm "test $((t - T_MARK)) $1 $2"
    T_MARK=$t
    [ -z "$RUN_LABEL" ] || RUN_END=$t
    # Always 0: callers write `cond && record PASS ... || record FAIL ...`, which would record both on a 1.
    return 0
}

# The timings (TIMINGS, above): one line each.
tm() { echo "$*" >> "$TIMINGS"; }
clock() { date -r "$1" +%H:%M:%S; }   # <seconds since 1970>: HH:MM:SS
T_MARK=$T_START          # the last result's time, or the step's start
STEP_N=; STEP_NAME=; STEP_T0=
RUN_LABEL=; RUN_T0=; RUN_END=
UNTIMED=()               # "<seconds>|<label>": the progress labels that say "(not yet timed)", as measured
# The open progress label's seconds, from the label to its block's last result, and a label that says
# "(not yet timed)" kept for the summary.
label_end() {
    [ -n "$RUN_LABEL" ] || return 0
    local secs=$(( ${RUN_END:-$RUN_T0} - RUN_T0 ))
    tm "running $secs $RUN_LABEL"
    case $RUN_LABEL in *"(not yet timed)"*) UNTIMED+=("$secs|$RUN_LABEL") ;; esac
    RUN_LABEL=
}
# step_mark <n> <name>: after a step's divider, the step before it ends and this one starts.
step_mark() {
    label_end; step_end
    STEP_N=$1; STEP_NAME=$2; STEP_T0=$(date +%s); T_MARK=$STEP_T0
}
step_end() {
    [ -n "$STEP_N" ] || return 0
    local t; t=$(date +%s)
    tm "step $STEP_N $(clock "$STEP_T0") $(clock "$t") $((t - STEP_T0)) $STEP_NAME"
    STEP_N=
}
# at_box_mark <prompt|start|end>: the first prompt at the mixer; the first change made there (what that prompt
# waits for), where the steps at the mixer start, so the wait for someone to reach the mixer isn't counted in them;
# and the end of the last step at the mixer.
at_box_mark() { local t; t=$(date +%s); tm "at_box_$1 $(clock "$t") $t"; }

status() { "$PANEL" status 2>&1; }
connected() { [ "$(field 'USB Connected')" = YES ]; }
field() {    # the value of a sixtypanel status line, e.g. field 'Sample Rate'
    status | sed -nE "s/^  $1 *: *//p" | head -1
}

# <description> <command...>: poll every half second, up to WAIT_S seconds by the clock ($SECONDS), as each check
# takes time of its own (a status read through the driver).
wait_until() {
    local what=$1 t0=$SECONDS; shift
    while ! "$@" >/dev/null 2>&1; do
        if [ $((SECONDS - t0)) -ge "$WAIT_S" ]; then echo "      timed out after ${WAIT_S} s waiting for: $what"; return 1; fi
        sleep 0.5
    done
}
not() { ! "$@"; }
# running <label>: before a test that takes a while, so the script never looks stuck; its time is recorded.
running() {
    label_end
    RUN_LABEL=$1; RUN_T0=$(date +%s); RUN_END=
    echo "      ... $1"
}
# <id> <instruction> [seconds]: one instruction for the person at the mixer, in the shared prompt format: the
# instruction first, then its wait and step id on the next line. One printf, so both lines go out whole and
# at once.
act() {
    printf '>>> %s\n    (waits up to %s s for the change; %s)\n' "$2" "${3:-$WAIT_S}" "$1"
}

# The mixer under test on USB with its firmware running (its product ID, bcdDevice neither 0 nor the
# updater's 0x9900), from the USB registry: whether someone has unplugged or replugged it, seen without the
# driver. PID is the model's, from the status.
on_usb() {
    ioreg -p IOUSB -l -w0 2>/dev/null | awk -v want=$((PID)) '/\+-o /{ v = 0; p = 0; b = -1 } /"idVendor" = /{ v = $NF }
        /"idProduct" = /{ p = $NF } /"bcdDevice" = /{ b = $NF } v == 7365 && p == want && b > 0 && b != 39168 { f = 1 } END { exit !f }'
}

driver_log_since() {   # <start time> <grep pattern>: the driver's log lines since then, from the streamed file
    sleep 1
    if [ -s "$DRVLOG" ]; then
        awk -v t="$1" 'substr($0, 1, 19) >= t' "$DRVLOG"
    else   # the stream didn't start: the system log instead
        /usr/bin/log show --start "$1" --style compact --predicate "subsystem == \"$SUBSYS\"" 2>/dev/null
    fi | grep -E "$2" | sed -E 's/.*\] \[SIXTY\] //'
}
now() { date '+%Y-%m-%d %H:%M:%S'; }

rate_now() { field 'Sample Rate' | grep -oE '^[0-9]+'; }

# The mixer in its firmware updater (bcdDevice 0x9900): as the driver reports it, or, if the driver
# doesn't publish a device for it, as sixtypanel finds it in the USB registry by the models' product IDs.
boot_mode() { status | grep -qE 'NOT RUNNING|in its firmware updater'; }

# A loopback channel's number: SL_LOOP_OUT / SL_LOOP_IN may be a number or a name the model has.
chnum() {   # <in|out> <number or name>
    case "$2" in
        ''|*[!0-9]*) "$PANEL" channels 2>/dev/null | sed -nE "s/^  $1 +([0-9]+): $2\$/\1/p" | head -1 ;;
        *) echo "$2" ;;
    esac
}

# The MIDI settings, as sixtypanel prints them: midi_get 'MIDI Out Ch' gives "1" or "off".
midi_get() { "$PANEL" midi 2>/dev/null | sed -nE "s/^  $1 *: *//p" | head -1; }

# What the mixer reports of the loopback's setup, if it can: "<what is wrong>|<what to do>", or nothing when
# it's right. The mixers report no setting the loop depends on, so nothing.
setup_reported() { :; }
# The loop's gain, in dB, while sinetest plays its tone on LOOP_OUT and listens on LOOP_IN: the input's peak
# minus the output's, from the driver's meters, whose line gives the inputs and then, after ", out", the
# outputs (as many each way as the device has), by channel number (chnum). "noout" if the output's meter didn't
# see the tone (no stream, or a driver without the meters).
loop_gain() {
    local m p
    "$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" 3 >/dev/null 2>&1 &
    p=$!
    sleep 1
    m=$("$B/meters" "$DEV" 1 2>/dev/null)
    wait "$p" 2>/dev/null
    echo "$m" | awk -v co="$(chnum out "$LOOP_OUT")" -v ci="$(chnum in "$LOOP_IN")" '{ sub(/ dB$/, "")
        if (split($0, h, ", out ") != 2) { print "noout"; exit }
        sub(/^in /, "", h[1]); split(h[1], in_, " "); split(h[2], out_, " ")
        i = in_[ci]; o = out_[co]
        if (o == "" || o == "-inf" || o + 0 < -40) { print "noout"; exit }
        if (i == "" || i == "-inf") i = -200
        printf "%.1f\n", i - o }'
}
# The loop's gain against the device's ranges, one line: "OK|<detail>", "ACCEPT|<detail>" (above the range with
# no switch to change, LOUD_FIX ""), "<what is wrong>|<what to do>", or "SKIP|<why>" if it can't be measured.
gain_now() {
    local g lo hi
    g=$(loop_gain)
    read -r lo hi <<< "$LOOP_GAIN_CD"
    if [ "$g" = noout ]; then echo "SKIP|the tone didn't show on the $DEV's output meter (no stream, or a driver without meters)"
    elif awk -v g="$g" -v n="$LOOP_GAIN_NONE" 'BEGIN { exit !(g <= n) }'; then
        echo "no signal through the loopback (gain $g dB)|Connect $LOOPBACK."
    elif awk -v g="$g" -v l="$lo" 'BEGIN { exit !(g < l) }'; then
        echo "a weak signal through the loopback (gain $g dB, not $lo to $hi dB)|Check $LOOPBACK."
    elif [ -n "$LOUD_FIX" ] && awk -v g="$g" -v h="$hi" 'BEGIN { exit !(g > h) }'; then
        echo "the loopback is louder than it should be (gain $g dB, not $lo to $hi dB)|$LOUD_FIX"
    elif awk -v g="$g" -v h="$hi" 'BEGIN { exit !(g > h) }'; then
        echo "ACCEPT|gain $g dB through the loopback, above the expected $lo to $hi dB, with no switch to change"
    else echo "OK|gain $g dB through the loopback (expected $lo to $hi dB)"
    fi
}
# The setup as it is now: what the mixer reports first, then the loop's gain.
setup_now() {
    local r
    r=$(setup_reported 2>/dev/null)
    if [ -n "$r" ]; then echo "$r"; else gain_now; fi
}
# --check-setup: each problem said once as an instruction, in the shared prompt format, and measured again
# every few seconds until it's right, for up to WAIT_S.
check_setup() {
    local now what fix said="" t0=$SECONDS
    while :; do
        now=$(setup_now); what=${now%%|*}; fix=${now#*|}
        case $what in
            OK) echo "the setup is right: $fix"; return 0 ;;
            ACCEPT) echo "the setup is accepted: $fix"; return 0 ;;
            SKIP) echo "not run: $fix"; return 2 ;;
        esac
        if [ "$what" != "$said" ]; then
            act setup.fix "$fix"; echo "    (found: $what)"; said=$what
        fi
        [ $((SECONDS - t0)) -ge $WAIT_S ] && { echo "still $what after $WAIT_S s"; return 1; }
        sleep 2
    done
}

# ---------------------------------------------------------------------------- 1. without a mixer

echo "Sixty-series hardware tests, $(date)"
echo "(not yet run on a mixer: report what they say)"
echo
echo "  == Step 1. without a mixer ($(date +%H:%M:%S))"
step_mark 1 "without a mixer"
for tool in "$PANEL" "$APITEST" "$B/rtlat" "$B/sinetest" "$B/setrate" "$B/sixtydbg" "$B/chrec" "$B/meters" "$B/startcheck" "$B/devprobe" "$B/memload" "$ROOT/SixtyDevice" "$ROOT/sixtydump"; do
    [ -x "$tool" ] || { echo "missing $tool: run make hwtest (it builds the tools)"; exit 2; }
done
# The driver's transaction lists must not cross a memory page: one that does can panic the Mac (the SL 4
# engine doc's bug catalogue, entry 11). The one built here, and the installed one, which is what runs.
if "$ROOT/tools/check-txlists.sh" "$ROOT/SixtyDevice" >/dev/null 2>&1; then
    record PASS "transaction lists, the driver built here" "both slices"
else
    record FAIL "transaction lists, the driver built here" "run tools/check-txlists.sh SixtyDevice"
fi
DRIVER_BIN=/Library/Audio/Plug-Ins/HAL/SixtyDevice.driver/Contents/MacOS/SixtyDevice
if [ ! -f "$DRIVER_BIN" ]; then
    record SKIP "transaction lists, the installed driver" "no driver installed"
elif "$ROOT/tools/check-txlists.sh" "$DRIVER_BIN" >/dev/null 2>&1; then
    record PASS "transaction lists, the installed driver" "both slices"
else
    record FAIL "transaction lists, the installed driver"
    echo "The installed driver's transaction lists can cross a memory page, which can panic the Mac:"
    echo "install a driver built from this tree (make install). Not running the tests."
    exit 2
fi
# The Api frameworks built here export what Serato resolves (with Rane's other names).
ok=1
for fw in SixtyOneApi SixtyTwoApi SIXTY-EIGHTApi; do
    [ -f "$ROOT/$fw" ] && "$ROOT/tools/check-api-exports.sh" "$ROOT/$fw" "$ROOT/tools/api-exports/$fw.txt" >/dev/null 2>&1 || ok=0
done
[ $ok = 1 ] && record PASS "Api frameworks' exports" "SixtyOneApi, SixtyTwoApi, SIXTY-EIGHTApi" \
            || record FAIL "Api frameworks' exports" "run make api"

# Stop here without a running mixer: everything below needs one.
stop_early() {   # <why>
    echo
    echo "$1"
    echo "The tests that need a mixer did not run. $(printf '%s\n' "${RESULTS[@]}" | grep -c '^FAIL') of the checks above failed. Log: $LOG"
    exit 2
}
if boot_mode; then
    "$PANEL" status
    stop_early "The mixer is in its firmware updater (USB bcdDevice 0x9900): it has no audio until its firmware is written again (tools/firmware)."
fi
if ! connected; then
    "$PANEL" status
    stop_early "No Sixty-series mixer connected (or the driver isn't loaded): connect one and run again."
fi
# A debug driver's simulated mixer (sixtysim) is no mixer: nothing below would measure anything.
if status | grep -q 'SIMULATED MIXER'; then
    "$PANEL" status
    record FAIL "a real mixer" "the driver's simulator stands in for one: sixtysim off, connect the mixer, run again"
    echo
    echo "The driver's simulated mixer is on (sixtysim): these tests are for a mixer. Log: $LOG"
    exit 1
fi
# A debug build accepts the driver's debug commands; errpkts 0 changes nothing.
if "$B/sixtydbg" errpkts 0 >/dev/null 2>&1; then BUILD=debug; else BUILD=release; fi
tm "build $BUILD"
MODEL=$(field 'Model' | sed -E 's/ \(.*//')
PID=$(field 'Model' | grep -oE '0x[0-9a-f]{4}')
RATE=$(rate_now)
echo
echo "the $MODEL: firmware $(field 'Firmware Ver'); driver: $BUILD build; ${RATE:-?} Hz"
CONFIG="the $MODEL, firmware $(field 'Firmware Ver'), ${RATE:-?} Hz, $(field 'USB Link') link, USB port $(field 'USB Port'), USB hubs $(field 'USB Hubs'), $BUILD driver $(field 'Driver Build'), macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)), $(uname -m)"
# The driver's host process, which the survival checks watch (a crash in the driver restarts it): its own
# "Core Audio Driver" process, or coreaudiod on a macOS that runs none (tools/latency/driver-host.sh).
hp=$(host_pid)
if [ -z "$hp" ]; then
    echo "driver host: no \"Core Audio Driver ($DRIVER_BUNDLE)\" process found: the survival checks will fail"
elif "$ROOT/tools/latency/driver-host.sh" "$DRIVER_BUNDLE" 2>&1 >/dev/null | grep -q 'hosted in coreaudiod'; then
    echo "driver host: coreaudiod, pid $hp (this macOS runs no \"Core Audio Driver\" processes)"
else
    echo "driver host: \"Core Audio Driver ($DRIVER_BUNDLE)\", pid $hp"
fi
# --check-setup: only that, then out.
if [ $SETUP_ONLY = 1 ]; then
    check_setup
    exit $?
fi
[ $BUILD = release ] && echo "(the debug-only tests will be skipped: make install DEBUG=1 installs a debug build)"
echo "driver log: $DRVLOG"
# When the person is needed: not yet timed on this model (no hwtest has run on a mixer), so the line is the
# same with and without --loopback.
[ $PHYSICAL = 1 ] && echo "The steps at the mixer come last, in step 4, after the automatic tests: not yet timed on this model."
echo

# ---------------------------------------------------------------------------- 2. the mixer only

echo "  == Step 2. mixer attached, nothing else ($(date +%H:%M:%S))"
step_mark 2 "mixer attached, nothing else"

# The status: the model, running firmware with a version (the firmware updater is caught above), a
# serial string (every mixer reports the same one, RH.01.00), a high-speed link (full speed carries no
# audio), and this Mac's USB port on the mixer (A or B, from 0x45).
fw=$(field 'Firmware Ver'); serial=$(field 'Serial Number'); link=$(field 'USB Link'); port=$(field 'USB Port')
if [ -n "$MODEL" ] && [ -n "$fw" ] && [ "$fw" != "not known" ] && [ -n "$serial" ] && [ "$serial" != "N/A" ] &&
   [ "$link" = "high speed" ] && echo "$port" | grep -qE '^[AB]([^A-Za-z]|$)'; then
    record PASS "status" "$MODEL, firmware $fw, serial $serial, $link, port $port"
else
    record FAIL "status" "model '$MODEL', firmware '$fw', serial '$serial', link '$link', port '$port'"
fi

# The model's Api framework the way Serato DJ Pro 2.5.5 calls it: natively, and the x86_64 slice Serato
# loads. The Sixty-Four has none: Serato connects to it by a MIDI handshake.
case "$PID" in
    0x0011) API=61 ;; 0x0009) API=62 ;; 0x0004) API=68 ;; *) API= ;;
esac
if [ -z "$API" ]; then
    record SKIP "Api framework, arm64" "the $MODEL has none"
    record SKIP "Api framework, x86_64 (Rosetta)" "the $MODEL has none"
else
    if "$APITEST" $API > /dev/null 2>&1; then record PASS "Api framework, arm64"; else record FAIL "Api framework, arm64" "run ./sixtyapitest $API"; fi
    if arch -x86_64 /usr/bin/true 2>/dev/null; then
        if arch -x86_64 "$APITEST" $API > /dev/null 2>&1; then record PASS "Api framework, x86_64 (Rosetta)"
        else record FAIL "Api framework, x86_64 (Rosetta)" "run arch -x86_64 ./sixtyapitest $API"; fi
    else
        record SKIP "Api framework, x86_64 (Rosetta)" "Rosetta not installed"
    fi
fi

# The sample rate: the device is at 48 kHz, the mixers' only rate, and the driver refuses a host change
# to another, leaving the rate as it was.
try=$("$B/setrate" "$DEV" try 44100 2>&1); refused=$?
after=$(rate_now)
if [ "$RATE" = 48000 ] && [ $refused = 0 ] && [ "$after" = 48000 ]; then
    record PASS "sample rate 48 kHz" "a switch to 44100 Hz refused"
else
    record FAIL "sample rate 48 kHz" "device ${RATE:-?} Hz, then ${after:-?} Hz; $try"
fi

# The device's channels are the model's (plugin/SixtyModels.h, as sixtypanel reports them).
want=$(field 'Channels')
probe=$("$B/devprobe" "$DEV" 2>/dev/null)
din=$(echo "$probe" | sed -nE 's/^  StreamConfiguration \(in\) *: [0-9]+ buffers: ([0-9]+)ch.*/\1/p')
dout=$(echo "$probe" | sed -nE 's/^  StreamConfiguration \(out\) *: [0-9]+ buffers: ([0-9]+)ch.*/\1/p')
if [ -n "$din" ] && [ "$want" = "$din in, $dout out" ]; then
    record PASS "channels" "$want"
else
    record FAIL "channels" "the model has $want; the device ${din:-?} in, ${dout:-?} out"
fi

# The MIDI settings the model has: each set to another value, read back, and put back as it was.
midi_try() {   # <test> <status line> <its value now> <the other value> <sixtypanel midi setting name>
    local name=$1 line=$2 was=$3 want=$4 arg=$5 got back
    "$PANEL" midi $arg $want >/dev/null 2>&1
    got=$(midi_get "$line")
    "$PANEL" midi $arg $was >/dev/null 2>&1
    back=$(midi_get "$line")
    if [ "$got" = "$want" ] && [ "$back" = "$was" ]; then record PASS "$name" "set $want, then back to $was"
    else record FAIL "$name" "set '$want', read '$got'; put back '$was', read '$back'"; fi
}
other_ch() { [ "$1" = 2 ] && echo 3 || echo 2; }
other_onoff() { [ "$1" = on ] && echo off || echo on; }
if [ -n "$(midi_get 'MIDI Out Ch')" ]; then
    v=$(midi_get 'MIDI Out Ch'); midi_try "MIDI channel from the mixer" 'MIDI Out Ch' "$v" "$(other_ch "$v")" out
    v=$(midi_get 'MIDI In Ch'); midi_try "MIDI channel to the mixer" 'MIDI In Ch' "$v" "$(other_ch "$v")" in
else
    record SKIP "MIDI channels" "the $MODEL has no MIDI channel setting"
fi
if [ -n "$(midi_get 'Clock Send')" ]; then
    v=$(midi_get 'Clock Send'); midi_try "beat clock to the computer" 'Clock Send' "$v" "$(other_onoff "$v")" clock-send
    v=$(midi_get 'Clock Receive'); midi_try "beat clock from the computer" 'Clock Receive' "$v" "$(other_onoff "$v")" clock-receive
else
    record SKIP "beat clock" "the $MODEL has no beat-clock setting"
fi

# The input safety offset setting: set 2 ms with nothing streaming, and the driver must set the device
# up again with it (the status reports what CoreAudio is using); then put the setting back.
# sixtypanel prints the setting exactly (to the microsecond), so it is put back exactly.
orig_ms=$("$PANEL" safety | grep -oE '[0-9]+(\.[0-9]+)? ms' | head -1 | cut -d' ' -f1)
if [ -z "$orig_ms" ]; then
    record FAIL "input safety offset setting" "sixtypanel safety: no setting"
else
    ok=1
    "$PANEL" safety 2 >/dev/null || ok=0
    WAIT_S=5 wait_until "the driver to use 2 ms" sh -c "'$PANEL' status | grep -qE '^  Input Safety +: 2 ms'" || ok=0
    "$PANEL" safety "$orig_ms" >/dev/null || ok=0
    WAIT_S=5 wait_until "the driver to use $orig_ms ms again" sh -c "'$PANEL' status | grep -qE '^  Input Safety +: $orig_ms ms'" || ok=0
    [ $ok = 1 ] && record PASS "input safety offset setting" "2 ms, then back to $orig_ms ms" \
                || record FAIL "input safety offset setting" "status: $(field 'Input Safety')"
fi

# The early capture read: after a few seconds of capture (any input, no loopback needed), the driver
# must judge it working, and no input must have dropped out during it (the dropout count runs from
# when the mixer connected, so compare before and after).
drops0=$(field 'Input Dropouts')
"$B/chrec" "$DEV" 3 "${TMPDIR:-/tmp}/sixty-hwtest-chrec.wav" >/dev/null 2>&1
er=$(field 'Early Read'); drops1=$(field 'Input Dropouts')
drops=$(( ${drops1:-0} - ${drops0:-0} ))
if [ "$er" = "working" ] && [ -n "$drops1" ] && [ "$drops" = 0 ]; then
    record PASS "early capture read working" "USB hubs: $(field 'USB Hubs')"
else
    record FAIL "early capture read working" "early read '$er', input dropouts '$drops'"
fi
echo

# ---------------------------------------------------------------------------- 3. loopback

echo "  == Step 3. loopback through the mixer ($(date +%H:%M:%S))"
step_mark 3 "loopback through the mixer"
LOUT=$(chnum out "$LOOP_OUT"); LIN=$(chnum in "$LOOP_IN")
NOUT=$(field 'Channels' | sed -nE 's/.*, ([0-9]+) out/\1/p'); NIN=$(field 'Channels' | sed -nE 's/^([0-9]+) in.*/\1/p')
if [ $WITH_LOOPBACK = 0 ]; then
    for t in "loopback gain" "restarts" "no stale audio at stream start" "glitch test, 30 s, no heartbeat" "glitch test idle + loaded (dptest)" "IO buffer sizes" "level meters" "capture packet sizes" "early capture read" "early read reported not working" "fault hook: USB stall" "fault hook: errored capture packets"; do
        record SKIP "$t" "no --loopback"
    done
elif [ -z "$LOUT" ] || [ -z "$LIN" ]; then
    for t in "loopback gain" "restarts" "no stale audio at stream start" "glitch test, 30 s, no heartbeat" "glitch test idle + loaded (dptest)" "IO buffer sizes" "level meters" "capture packet sizes" "early capture read" "early read reported not working" "fault hook: USB stall" "fault hook: errored capture packets"; do
        record SKIP "$t" "the $MODEL has no output '$LOOP_OUT' or no input '$LOOP_IN' (sixtypanel channels)"
    done
else
    # The route is through the mixer, not a cable: the mixer's own settings carry the signal, and the
    # driver can't see them, so the loop's gain stands for them (tools/latency/README.md).
    echo "   (the loopback: out on $LOOP_OUT (USB channel $LOUT), through the leftmost channel, its selector on the position"
    echo "    that plays USB 1-2 (the USB symbol with 1, or A or B by this Mac's port on the Sixty-Two, 3A or 3B on the Sixty-Four),"
    echo "    fader up, EQ flat, no effects, to the record bus, and back on $LOOP_IN (USB channel $LIN); nothing else up on the"
    echo "    mixer: tools/latency/README.md)"

    # The loop's gain first: the route set up, with a signal through it.
    lg=$(gain_now)
    case ${lg%%|*} in
        OK | ACCEPT) record PASS "loopback gain" "${lg#*|}" ;;
        SKIP) record SKIP "loopback gain" "${lg#*|}" ;;
        *) record FAIL "loopback gain" "${lg%%|*}: ${lg#*|}" ;;
    esac

    # Three streams in a row, each starting cleanly and finding all its clicks.
    running "restarts (about 15 s)"
    if "$ROOT/tools/latency/restartcheck.sh" > /dev/null 2>&1; then record PASS "restarts"
    else record FAIL "restarts" "run tools/latency/restartcheck.sh; no clicks found: is the loopback set up through the mixer?"; fi

    # A stream that plays a tone, then a silent one: the silent one's input must be silent. When capture
    # restarts, the mixer may send the end of the previous stream's audio again first; the driver
    # discards it.
    running "stale audio at stream start (about 10 s)"
    out=$("$B/startcheck" "$DEV" "$LOOP_OUT" "$LOOP_IN" 10 | grep RESULT)
    echo "$out" | grep -q 'RESULT: 0 of' && record PASS "no stale audio at stream start" \
        || record FAIL "no stale audio at stream start" "${out#RESULT: }"

    # A 30 s glitch test with the Mac idle. The driver sends the mixer no 0x37 heartbeat: the channel
    # must play USB audio throughout, at full level, without one.
    running "glitch test (30 s)"
    out=$("$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" 30 128 | grep RESULT)
    echo "$out" | grep -q 'RESULT: 0 glitches, 0 level drops' && record PASS "glitch test, 30 s, no heartbeat" \
        || record FAIL "glitch test, 30 s, no heartbeat" "$out"

    # Idle and under memload (the memory system loaded, not only the cores), with the driver's counters:
    # a debug build only.
    if [ $BUILD = debug ]; then
        running "glitch test idle and under memory load (about 75 s)"
        if "$ROOT/tools/latency/dptest.sh" 30 > /dev/null 2>&1; then record PASS "glitch test idle + loaded (dptest)"
        else record FAIL "glitch test idle + loaded (dptest)" "run tools/latency/dptest.sh 30"; fi
    else
        record SKIP "glitch test idle + loaded (dptest)" "release build (make install DEBUG=1)"
    fi

    # IO buffer sizes: every click found at each, and the round trip measured (48 frames is 1 ms).
    # Records what each size gives; the round trip includes the mixer's own path from channel to record
    # bus.
    running "IO buffer sizes, 7 sizes (about 1 min)"
    ok=1; detail=""; raw="$KEEP-io-buffer-sizes.txt"; : > "$raw"
    for buf in 32 48 64 96 128 256 512; do
        # rtlat's whole output kept for each size, then its result line read from it.
        out=$("$B/rtlat" "$DEV" "$LOOP_OUT" "$LOOP_IN" 4 $buf 2>&1)
        printf '== %s Hz, IO buffer %s frames\n%s\n\n' 48000 "$buf" "$out" >> "$raw"
        lat=$(echo "$out" | grep -E 'mean|not found' | head -1)
        rt=$(echo "$lat" | grep -oE 'DVS round trip est\. [0-9.]+' | grep -oE '[0-9.]+$')
        echo "$lat" | grep -q '(4/4 clicks)' || { ok=0; rt="FAIL"; }
        detail="$detail $buf:${rt:-?}"
    done
    [ $ok = 1 ] && record PASS "IO buffer sizes" "48 kHz, round trip ms:$detail" \
                || record FAIL "IO buffer sizes" "48 kHz, round trip ms:$detail; rtlat's output: $raw"

    # The level meters ('sixm', which the control panel shows: the inputs, then the outputs): while
    # sinetest plays its 0.4 tone (-8 dB) on the loopback's output, that output must read -8 dB +-1, the
    # loopback's input must clearly get it (through the mixer, at whatever level its channel and record
    # bus give: above -30 dB), and the other outputs, which nothing plays to, must be silent.
    "$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" 4 128 >/dev/null 2>&1 &
    sine=$!
    sleep 1.5
    m=$("$B/meters" "$DEV" 1.5)
    wait $sine
    if awk -v m="$m" -v lo=$LOUT -v li=$LIN -v nin="${NIN:-0}" -v nout="${NOUT:-0}" 'BEGIN {
            gsub(/in |, out | dB/, " ", m); n = split(m, v, " ")
            if (n != nin + nout || n == 0) exit 1
            for (i = nin + 1; i <= nin + nout; i++) if (i != nin + lo && v[i] != "-inf" && v[i] + 0 > -60) exit 1
            exit !(v[nin + lo] + 0 > -9 && v[nin + lo] + 0 < -7 && v[li] != "-inf" && v[li] + 0 > -30) }'; then
        record PASS "level meters" "$m"
    else
        record FAIL "level meters" "${m:-no reading}"
    fi

    # The mixer's capture packet sizes (debug build): how many frames each microframe's packet carries.
    # The playback packet sizes are steered to match them (implicit feedback). At 48 kHz that is 6, with
    # the odd 5 or 7 where the mixer's packet boundaries jitter against its clock (the SL 4's measured
    # pattern, which the mixers' firmware shares [inferred]): allowed on up to 1% of packets. No packet
    # may be outside those sizes ("not live", cap_bytes_live; the stream's discarded first transfer
    # isn't counted): the driver fills each with silence, an input dropout.
    if [ $BUILD = debug ]; then
        running "capture packet sizes (about 5 s)"
        start=$(now)
        "$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" 3 128 >/dev/null 2>&1
        line=$(driver_log_since "$start" 'DBG capture packet sizes' | head -1)
        h=$(echo "$line" | sed -E 's/.*\(frames:packets\): *//; s/ *\|.*//')
        odd=$(echo "$line" | sed -nE 's/.*\| not live: ([0-9]+).*/\1/p')
        nom=$(( RATE / 8000 ))
        if [ "$odd" = 0 ] && awk -v h="$h" -v nom=$nom 'BEGIN { n = split(h, kv, " "); mid = 0; other = 0
                for (i = 1; i <= n; i++) { split(kv[i], p, ":")
                    if (p[1] == nom) mid += p[2]; else if (p[1] == nom - 1 || p[1] == nom + 1) other += p[2]; else exit 1 }
                exit !(mid > 0 && other <= (mid + other) / 100) }'; then
            record PASS "capture packet sizes" "48 kHz: $h, not live 0"
        else
            record FAIL "capture packet sizes" "48 kHz: ${h:-none}, not live ${odd:-?} (expected $nom frames, not live 0)"
        fi
    fi

    # The early capture read (debug build): a 20 ms stall in USB completion delivery, 3 s into a 10 s
    # glitch test at a 64-frame buffer, must make no gap (ReadInput takes the packets from the queued
    # buffers, not from the late completions), and the driver's early-read counters must show no frame
    # placed differently from the completion and none missing when ReadInput asked for it.
    if [ $BUILD = debug ]; then
        running "early capture read under a 20 ms stall (about 12 s)"
        start=$(now)
        ( sleep 3; "$B/sixtydbg" stall 20 >/dev/null ) &
        sine=$("$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" 10 64 | grep RESULT); wait
        er=$(driver_log_since "$start" 'DBG early read result' | head -1)
        gap=$(driver_log_since "$start" 'Capture: [0-9]+ ms not captured' | head -1)
        diff=$(echo "$er" | grep -oE 'completion found [0-9]+ different' | grep -oE '[0-9]+')
        short=$(echo "$er" | grep -oE 'SILENCE \(not captured yet\) [0-9]+' | grep -oE '[0-9]+$')
        margin=$(echo "$er" | grep -oE 'least margin -?[0-9.]+ ms')
        if echo "$sine" | grep -q ' 0 glitches' && [ -z "$gap" ] && [ "${diff:-x}" = 0 ] && [ "${short:-x}" = 0 ]; then
            record PASS "early capture read" "20 ms stall, no gap; $margin"
        else
            record FAIL "early capture read" "result '$sine', different ${diff:-?}, missing ${short:-?}, ${gap:-no gap logged}"
        fi
    fi

    # The early read reported not working (debug build): with the early reader switched off (as on a
    # Mac where it can't work), a stream must judge it not working, and leave the input safety offset
    # alone; setting the setting again has the next stream judge it afresh.
    if [ $BUILD = debug ]; then
        set_ms=$("$PANEL" safety | grep -oE '[0-9]+(\.[0-9]+)? ms' | head -1 | cut -d' ' -f1)
        "$B/sixtydbg" noearly 1 >/dev/null
        "$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" 3 64 >/dev/null 2>&1
        "$B/sixtydbg" noearly 0 >/dev/null
        er=$(field 'Early Read'); safety=$(field 'Input Safety')
        "$PANEL" safety "$set_ms" >/dev/null
        WAIT_S=5 wait_until "the judgement cleared" sh -c "'$PANEL' status | grep -qE '^  Early Read +: not judged yet'"; cleared=$?
        if [ "${er#NOT WORKING}" != "$er" ] && [ "$safety" = "$(field 'Input Safety')" ] && [ $cleared = 0 ]; then
            record PASS "early read reported not working" "offset left at $safety; judged afresh after setting it"
        else
            record FAIL "early read reported not working" "early read '$er', offset '$safety', cleared $([ $cleared = 0 ] && echo yes || echo no)"
        fi
    fi

    # The fault hooks (debug build), each injected 3 s into a 10 s glitch test: a 100 ms stall in USB
    # completion delivery (the driver must fill the gap with silence and log it) and 20 errored
    # capture packets (the driver must take them, and playback must stay matched to capture: sent -
    # captured within +-2 frames at the end). Either way the stream runs to the end, never restarted.
    if [ $BUILD = debug ]; then
        running "fault hooks: a USB stall, errored capture packets (about 25 s)"
        for hook in "stall 100" "errpkts 20"; do
            start=$(now)
            ( sleep 3; "$B/sixtydbg" $hook >/dev/null ) &
            sine=$("$B/sinetest" "$DEV" "$LOOP_OUT" "$LOOP_IN" 10 128 | grep RESULT); wait
            starts=$(driver_log_since "$start" 'Streaming started' | wc -l | tr -d ' ')
            if [ "$hook" = "stall 100" ]; then
                name="fault hook: USB stall"
                seen=$(driver_log_since "$start" 'Capture: [0-9]+ ms not captured' | head -1)
                balanced=1
            else
                name="fault hook: errored capture packets"
                seen=$(driver_log_since "$start" 'capture packets treated as errored' | head -1)
                sc=$(driver_log_since "$start" 'dp result' | grep -oE 'sent-captured now -?[0-9.]+' | head -1 | grep -oE '[-0-9.]+$')
                balanced=$(awk -v v="${sc:-99}" 'BEGIN { print (v >= -2 && v <= 2) ? 1 : 0 }')
                seen="$seen; sent-captured ${sc:-?}"
            fi
            if [ -n "$sine" ] && [ -n "${seen%%;*}" ] && [ "$balanced" = 1 ] && [ "$starts" -le 1 ]; then
                record PASS "$name" "$seen"
            else
                record FAIL "$name" "result '$sine', log '$seen', $starts stream starts"
            fi
        done
    else
        record SKIP "capture packet sizes" "release build (make install DEBUG=1)"
        record SKIP "early capture read" "release build (make install DEBUG=1)"
        record SKIP "early read reported not working" "release build (make install DEBUG=1)"
        record SKIP "fault hook: USB stall" "release build (make install DEBUG=1)"
        record SKIP "fault hook: errored capture packets" "release build (make install DEBUG=1)"
    fi
    # The mixer's channel goes back to its usual input: at the gate, if there are steps at the mixer.
    [ $PHYSICAL = 0 ] && echo "   (the loopback is done: its mixer channel can go back to its usual input)"
fi
echo

# ---------------------------------------------------------------------------- 4. physical steps

echo "  == Step 4. steps at the mixer ($(date +%H:%M:%S))"
step_mark 4 "steps at the mixer"
PHYSICAL_TESTS=("the mixer after the Mac sleeps" "unplug and replug, idle" "MIDI settings survive a replug" "unplug and replug, mid-stream" "status reads after a replug")
[ -n "$UNPLUGGED_HOOK" ] && PHYSICAL_TESTS+=("check with the mixer unplugged")
# There is no separate gate: the first step waits GATE_S for someone to walk there, every later one WAIT_S.
# If nobody does the first step, every step at the mixer is skipped with that reason.
at_box=0; nobody=0
step_wait() { [ $at_box = 1 ] && echo "$WAIT_S" || echo "$GATE_S"; }
skip_rest() {   # <reason>: every step at the mixer not yet recorded is SKIP
    local t r
    for t in "${PHYSICAL_TESTS[@]}"; do
        for r in "${RESULTS[@]}"; do case "$r" in *"|$t|"*) continue 2 ;; esac; done
        record SKIP "$t" "$1"
    done
}
if [ $PHYSICAL = 0 ]; then
    for t in "${PHYSICAL_TESTS[@]}"; do record SKIP "$t" "--no-physical"; done
else
    # The Mac sleeping and waking, with nothing playing: the mixer is suspended with the Mac and resumed
    # after it. A few seconds after the wake the mixer must be connected again, at 48 kHz, on the same
    # USB port. The sleep and the full wake are read from the power management log (pmset -g log): a
    # short sleep can't be told from the wall clock, as the Mac runs processes again in a DarkWake a few
    # seconds in, before the user wakes it. As the first step it is the gate.
    if pmset -g assertions 2>/dev/null | grep -qE '^ *PreventSystemSleep +1'; then
        record SKIP "the mixer after the Mac sleeps" "something holds a PreventSystemSleep assertion (pmset -g assertions; Internet Sharing does)"
    else
        pm_events() { pmset -g log | grep -E '^[0-9-]+ [0-9:]+ [+-][0-9]{4} (Sleep|Wake) {2,}' | cut -c27-31; }
        sleeps0=$(pm_events | grep -c Sleep)
        port0=$(field 'USB Port')
        w=$(step_wait)
        [ $at_box = 0 ] && at_box_mark prompt
        act phys.sleep "Put the Mac to sleep (Apple menu > Sleep). Wait about 15 s, then wake it." "$w"
        # Every 2 s, up to the wait by the clock: each read of the power management log takes seconds itself.
        slept=0; ts0=$SECONDS
        while [ $((SECONDS - ts0)) -lt "$w" ]; do
            sleep 2; ev=$(pm_events)
            # A sleep since the prompt, and the last event since then a full wake.
            if [ "$(echo "$ev" | grep -c Sleep)" -gt "$sleeps0" ] && [ "$(echo "$ev" | tail -1)" = "Wake " ]; then slept=1; break; fi
        done
        if [ $slept = 0 ]; then
            [ $at_box = 0 ] && nobody=1
            record SKIP "the mixer after the Mac sleeps" "no sleep and wake seen within ${w} s"
        else
            [ $at_box = 0 ] && at_box_mark start
            at_box=1
            sleep 8   # the driver's settle check runs 4 s after the wake
            if connected && [ "$(rate_now)" = 48000 ] && [ "$(field 'USB Port')" = "$port0" ]; then
                record PASS "the mixer after the Mac sleeps" "connected, 48 kHz, port $port0"
            else
                record FAIL "the mixer after the Mac sleeps" "connected $(field 'USB Connected'), $(rate_now) Hz, port $(field 'USB Port') (was $port0)"
            fi
        fi
    fi
fi
[ $nobody = 1 ] && { tm "at_box_skipped nobody at the mixer"; skip_rest "nobody at the mixer: no sleep and wake seen within ${GATE_S} s"; }

if [ $PHYSICAL = 1 ] && [ $nobody = 0 ]; then
    # Unplug and replug with nothing playing: the device goes and comes back. The driver keeps the MIDI
    # settings for each model, so one set to another value first must come back the same; the user's
    # own setting is put back afterwards. The unplug and the replug are seen on USB, without the driver:
    # one nobody does is a SKIP, and only what the driver does with them can FAIL.
    mline=; mset=; mback=; mwant=
    if [ -n "$(midi_get 'MIDI Out Ch')" ]; then
        v=$(midi_get 'MIDI Out Ch'); mwant=$(other_ch "$v"); mline='MIDI Out Ch'; mset="out $mwant"; mback="out $v"
    elif [ -n "$(midi_get 'Clock Send')" ]; then
        v=$(midi_get 'Clock Send'); mwant=$(other_onoff "$v"); mline='Clock Send'; mset="clock-send $mwant"; mback="clock-send $v"
    fi
    [ -n "$mset" ] && "$PANEL" midi $mset >/dev/null 2>&1
    # The status reads run after the last step at the mixer; a step here that doesn't happen says why they can't.
    reads_skip=""; h0=""
    w=$(step_wait)
    [ $at_box = 0 ] && at_box_mark prompt
    act phys.replug.idle.unplug "Unplug the $MODEL's USB cable." "$w"
    if ! WAIT_S=$w wait_until "the mixer to leave USB" not on_usb; then
        if [ $at_box = 0 ]; then
            nobody=1
        else
            record SKIP "unplug and replug, idle" "not unplugged within ${w} s"
            record SKIP "MIDI settings survive a replug" "not unplugged within ${w} s"
            reads_skip="not unplugged within ${w} s"
            [ -n "$UNPLUGGED_HOOK" ] && record SKIP "check with the mixer unplugged" "not unplugged within ${w} s"
        fi
    else
        # Seen leaving USB: someone is at the mixer.
        [ $at_box = 0 ] && at_box_mark start
        at_box=1
        # The device's own check that needs the mixer gone, while it surely is (before the replug prompt).
        if [ -n "$UNPLUGGED_HOOK" ]; then
            hook_out=$(bash -c "$UNPLUGGED_HOOK" 2>&1); hook_rc=$?
            [ $hook_rc = 0 ] && record PASS "check with the mixer unplugged" "$UNPLUGGED_HOOK" \
                || record FAIL "check with the mixer unplugged" "$UNPLUGGED_HOOK: exit $hook_rc: $(printf '%s' "$hook_out" | tail -1)"
        fi
        # Then the driver must let it go within 10 s.
        if ! WAIT_S=10 wait_until "the driver to see the mixer go" not connected; then
            record FAIL "unplug and replug, idle" "the mixer left USB, but the driver still had it 10 s later"
            record SKIP "MIDI settings survive a replug" "the driver didn't see the unplug"
            reads_skip="the driver didn't see the unplug"
        else
            act phys.replug.idle.plug "Plug it back in (into the same port on the mixer)."
            if ! wait_until "the mixer back on USB" on_usb; then
                record SKIP "unplug and replug, idle" "not plugged back in within ${WAIT_S} s"
                record SKIP "MIDI settings survive a replug" "not plugged back in within ${WAIT_S} s"
                reads_skip="not plugged back in within ${WAIT_S} s"
            elif WAIT_S=30 wait_until "the mixer to return" connected; then
                record PASS "unplug and replug, idle"
                if [ -n "$mset" ]; then
                    got=$(midi_get "$mline")
                    [ "$got" = "$mwant" ] && record PASS "MIDI settings survive a replug" "$mline $got" \
                        || record FAIL "MIDI settings survive a replug" "$mline set to '$mwant', '$got' after the replug"
                else
                    record SKIP "MIDI settings survive a replug" "the $MODEL has no MIDI settings"
                fi
                # The driver host after the idle replug, for the status reads after the last step.
                h0=$(host_pid)
            else
                record FAIL "unplug and replug, idle" "back on USB, but the driver hadn't reconnected it within 30 s"
                record SKIP "MIDI settings survive a replug" "the mixer did not come back"
                reads_skip="the mixer did not come back"
            fi
        fi
    fi
    [ -n "$mback" ] && "$PANEL" midi $mback >/dev/null 2>&1
    [ $nobody = 1 ] && { tm "at_box_skipped nobody at the mixer"; skip_rest "nobody at the mixer: no step at the mixer seen within ${GATE_S} s"; }
fi

if [ $PHYSICAL = 1 ] && [ $nobody = 0 ]; then
    # Unplug while a stream runs (a silent, input-only one) and replug: the driver's host process and
    # coreaudiod survive (the host is the one a crash in the driver restarts: tools/latency/driver-host.sh),
    # the driver ends the stream cleanly, and a new stream starts after the replug. As above, the unplug
    # and the replug are seen on USB.
    if ! on_usb; then
        record SKIP "unplug and replug, mid-stream" "the mixer isn't attached (not plugged back in after the last step)"
        reads_skip=${reads_skip:-"the mixer isn't attached"}
    else
        caud=$(pgrep -x coreaudiod)
        host=$(host_pid)
        start=$(now)
        w=$(step_wait)
        # The stream lasts as long as the prompt waits, so an unplug at any time within the wait is seen.
        "$B/chrec" "$DEV" $((w + 10)) "${TMPDIR:-/tmp}/sixty-hwtest-chrec.wav" >/dev/null 2>&1 &
        rec=$!
        sleep 2
        act phys.replug.stream.unplug "A stream is running: unplug the $MODEL's USB cable." "$w"
        if ! WAIT_S=$w wait_until "the mixer to leave USB" not on_usb; then
            kill $rec 2>/dev/null; wait $rec 2>/dev/null
            record SKIP "unplug and replug, mid-stream" "not unplugged within ${w} s"
            reads_skip=${reads_skip:-"the mid-stream unplug wasn't done within ${w} s"}
        else
            at_box=1
            kill $rec 2>/dev/null; wait $rec 2>/dev/null
            act phys.replug.stream.plug "Plug it back in (into the same port on the mixer)."
            if ! wait_until "the mixer back on USB" on_usb; then
                record SKIP "unplug and replug, mid-stream" "not plugged back in within ${WAIT_S} s"
                reads_skip=${reads_skip:-"not plugged back in after the mid-stream unplug within ${WAIT_S} s"}
            else
                WAIT_S=30 wait_until "the mixer to return" connected
                back=$?
                # A new stream after the replug.
                "$B/chrec" "$DEV" 2 "${TMPDIR:-/tmp}/sixty-hwtest-chrec.wav" >/dev/null 2>&1
                ended=$(driver_log_since "$start" 'Streaming stopped \(box disconnected\)' | head -1)
                started=$(driver_log_since "$start" 'Streaming started' | wc -l | tr -d ' ')
                host2=$(host_pid)
                if [ $back = 0 ] && [ -n "$host" ] && [ "$host2" = "$host" ] && [ "$(pgrep -x coreaudiod)" = "$caud" ] &&
                   [ -n "$ended" ] && [ "$started" -ge 2 ]; then
                    record PASS "unplug and replug, mid-stream" "stream ended cleanly, a new one started after the replug; driver host pid $host kept"
                else
                    record FAIL "unplug and replug, mid-stream" "returned $([ $back = 0 ] && echo yes || echo no), driver host pid ${host:-not found} -> ${host2:-not found}, coreaudiod pid $caud -> $(pgrep -x coreaudiod), stream end logged: ${ended:-no}, streams started $started"
                fi
            fi
        fi
    fi
fi

if [ $PHYSICAL = 1 ] && [ $nobody = 0 ]; then
    # The steps at the mixer are over (nothing waits on this line). Then the HID side after both replugs, which
    # needs nobody: 1000 reads, each live HID commands through the driver's passthrough (sixtydump's read-only
    # queries 0x01, 0x13, 0x45 and 0x0a; it prints its "firmware version" line only when the mixer answers
    # 0x01; sixtypanel's status reads the driver's cached status, so it can't show this), with the driver host
    # the same as after the idle replug (h0).
    echo ">>> That's all the steps at the mixer."
    at_box_mark end
    if [ -n "$reads_skip" ]; then
        record SKIP "status reads after a replug" "$reads_skip"
    elif ! WAIT_S=30 wait_until "the mixer to return" connected; then
        record SKIP "status reads after a replug" "the mixer isn't back after the mid-stream replug"
    else
        running "1000 reads through the driver (not yet timed)"
        bad=0
        for i in $(seq 1000); do "$ROOT/sixtydump" 2>/dev/null | grep -q '^firmware version ' || bad=$((bad + 1)); done
        h1=$(host_pid)
        if [ $bad = 0 ] && [ -n "$h0" ] && [ "$h0" = "$h1" ]; then
            record PASS "status reads after a replug" "1000 of 1000 answered; driver host pid kept across both replugs"
        else
            record FAIL "status reads after a replug" "$bad of 1000 unanswered; driver host pid ${h0:-not found} -> ${h1:-not found}"
        fi
    fi
fi
echo

# ---------------------------------------------------------------------------- summary
# Every result, then the counts, each failure with its reason, what wasn't tested and why, and the
# configuration: short enough to paste.

pass=0; fail=0; skip=0
label_end; step_end
tm "hwtest_end $(clock "$(date +%s)") $(date +%s) $(( $(date +%s) - T_START ))"
echo "  == summary (the $MODEL, $BUILD build, 48 kHz)"
for r in "${RESULTS[@]}"; do
    IFS='|' read -r s name detail <<< "$r"
    printf '%-4s  %s\n' "$s" "$name"
    case $s in PASS) pass=$((pass + 1)) ;; FAIL) fail=$((fail + 1)) ;; SKIP) skip=$((skip + 1)) ;; esac
done
echo
echo "$pass passed, $fail failed, $skip skipped."
if [ $fail -gt 0 ]; then
    echo "Failed:"
    for r in "${RESULTS[@]}"; do
        IFS='|' read -r s name detail <<< "$r"
        [ "$s" = FAIL ] && printf '  %s: %s\n' "$name" "${detail:-no detail recorded}"
    done
fi
if [ $skip -gt 0 ]; then
    echo "Not tested:"
    for r in "${RESULTS[@]}"; do
        IFS='|' read -r s name detail <<< "$r"
        [ "$s" = SKIP ] && printf '  %s: %s\n' "$name" "${detail:-no reason recorded}"
    done
fi
# Tests whose progress label says "(not yet timed)": what this run measured, for the label (docs/PHRASES.md,
# section 2).
if [ ${#UNTIMED[@]} -gt 0 ]; then
    echo "Timed in this run (their labels say \"(not yet timed)\"):"
    for u in "${UNTIMED[@]}"; do printf '  %s: %s s\n' "${u#*|}" "${u%%|*}"; done
fi
echo "Configuration: $CONFIG"
echo "Log: $LOG"
echo "Driver log: $DRVLOG"
echo "Timings: $TIMINGS"
[ $fail = 0 ] && echo "PASS" || echo "FAIL"
exit $([ $fail = 0 ] && echo 0 || echo 1)
