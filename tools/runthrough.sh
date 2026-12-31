#!/bin/bash
# runthrough.sh [--no-kit] [--package FILE] — the run-through on a Mac with no Sixty-series mixer, in one terminal window
# with one sudo prompt (docs/TEST-DESIGN.md, goal 1a). It:
#   1. builds the debug run-through package and the release package (make package-sim, make package; with
#      --package, FILE is the release package, such as the committed one a release ships, and isn't built), and
#      takes a read-only snapshot of what the packages touch;
#   2. installs the debug run-through package, and walks through the simulated mixer (docs/SIMULATOR.md,
#      "Run-through walkthrough"): sixtysim's scripts against the installed driver, the control panel as each
#      model, and, unless --no-kit, the test kit end to end against the simulated Sixty-Eight, which moves the
#      simulated mixer's controls itself with sixtysim: its one prompt is the first; its zip must hold the
#      diagnostic;
#   3. uninstalls it, and checks nothing of it is left;
#   4. installs the release package and checks it took (docs/RELEASING.md, section 6: the receipt, every
#      installed file against the package, the driver's and the MIDI plug-in's log lines), then uninstalls it
#      and checks nothing is left (section 4);
#   5. takes the snapshot again and compares it with the first, and prints one summary to paste.
# Everything goes to build/runthrough-<date>-<time>/ too: this run's output, the driver's log, the kit's results.
# It installs, so it restarts coreaudiod and MIDIServer (each install and uninstall), which stops every audio
# device on the Mac for a moment: run it only when nothing else needs audio. It waits for coreaudiod to be
# idle before it starts and after each install and uninstall, and stops if it isn't; a step that asks CoreAudio
# has a time limit. It never runs beside a Sixty-series mixer (the simulator never stands in beside one).
# Exit status: 0 = nothing failed, 1 = something failed, 2 = not run.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT" || exit 2
KIT=1
GIVEN=""                                     # --package's file, as a full path
while [ $# -gt 0 ]; do
    case "$1" in
        --no-kit) KIT=0 ;;
        --package)
            [ -f "${2:-}" ] || { echo "not run: --package needs a package file (${2:-none given})"; exit 2; }
            GIVEN=$(cd "$(dirname "$2")" && pwd)/$(basename "$2"); shift ;;
        *) echo "usage: tools/runthrough.sh [--no-kit] [--package FILE]"; exit 2 ;;
    esac
    shift
done
# The version the release package must have: VERSION from the environment for a test package built with its own (make package
# VERSION=x.y.z), else the file. The run-through package is built with it too.
VERSION=${VERSION:-$(tr -d '[:space:]' < VERSION)}
# The device's facts: the package's file and receipt (device.sh), and the mixers' USB IDs (facts.sh, from the model
# table).
. "$ROOT/tools/device.sh"
. "$ROOT/tools/facts.sh"
SIM_PKG="$ROOT/build/sim/$PKG_FILE"
REL_PKG=${GIVEN:-$ROOT/build/$PKG_FILE}
UNINSTALL="$ROOT/Installer/Uninstall.command"
WAIT_S=900                                   # how long a question waits for the person at the Mac

# ---------------------------------------------------------------------------------------------------- helpers

# A Sixty-series mixer on USB (1CC5 with a Sixty product ID), from the USB registry.
mixer_on_usb() {
    ioreg -p IOUSB -l -w0 2>/dev/null | awk -v ids="$USB_ID_ALL" '
        BEGIN { k = split(ids, w, " "); for (i = 1; i < k; i += 2) want[w[i] " " w[i + 1]] = 1 }
        /\+-o /{ v = 0; p = 0 } /"idVendor" = /{ v = $NF } /"idProduct" = /{ p = $NF } ((v " " p) in want) { f = 1 } END { exit !f }'
}
now() { date '+%Y-%m-%d %H:%M:%S'; }
RESULTS=()
result() {   # <PASS|FAIL|SKIP> <step> [detail]
    RESULTS+=("$1|$2|${3:-}")
    printf '%-4s  %s%s\n' "$1" "$2" "${3:+  ($3)}"
}
# A question for the person at the Mac, in the shared prompt format (TEST-DESIGN.md, goals 5 and 6): y or n.
ask() {   # <id> <question>: 0 for y, 1 for n, 2 for no answer
    printf '>>> %s [y or n, then Return]\n    (waits for your answer; %s)\n' "$2" "$1"
    local a
    read -r -t "$WAIT_S" a || return 2
    case "$a" in y*|Y*|s*|S*) return 0 ;; n*|N*) return 1 ;; *) return 2 ;; esac
}
ask_result() {   # <step> <id> <question>
    ask "$2" "$3"
    case $? in 0) result PASS "$1" ;; 1) result FAIL "$1" "answered no" ;; *) result SKIP "$1" "no answer within ${WAIT_S} s" ;; esac
}

# What the packages touch, read-only: the payload's paths that exist, the receipt, the installed tools, the
# HAL and MIDI driver folders, and the MIDI setup. Compared before and after.
snapshot() {   # writes $RUN/snapshot-<name>.txt
    local out="$RUN/snapshot-$1.txt" p
    {
        echo "== payload paths present"
        while IFS= read -r p; do
            p=${p#.}; [ -n "$p" ] && [ -e "$p" ] && echo "$p"
        done < Installer/package/payload.txt
        echo "== receipts"; pkgutil --pkgs | grep -i -E 'sixty|rane' | sort
        echo "== HAL drivers"; ls /Library/Audio/Plug-Ins/HAL 2>/dev/null
        echo "== MIDI drivers"; ls "/Library/Audio/MIDI Drivers" 2>/dev/null
        echo "== /usr/local/bin sixty*"
        # shellcheck disable=SC2010  # names only, for the before and after comparison: case ignored, which a glob can't
        ls /usr/local/bin 2>/dev/null | grep -i sixty
        echo "== the firmware folder"; ls -d /Library/Audio/Plug-Ins/HAL/SixtyDevice.firmware 2>/dev/null
        echo "== MIDI configurations (hash)"; find "$HOME/Library/Audio/MIDI Configurations" -type f -print0 2>/dev/null | xargs -0 shasum 2>/dev/null | shasum | cut -c1-16
    } > "$out"
}
# Paths on stdin, one a line, as the names of the outermost ones, comma-separated: an app's or a bundle's contents
# aren't listed under it, and a name seen twice is given once. At most 6, then how many more.
names() {
    awk '{ for (i = 1; i <= n; i++) if (index($0, top[i] "/") == 1) next; top[++n] = $0
           k = $0; sub(/.*\//, "", k); if (!seen[k]++) out[++m] = k }
         END { for (i = 1; i <= m && i <= 6; i++) printf "%s%s", (i > 1 ? ", " : ""), out[i]
               if (m > 6) printf " and %d more", m - 6 }'
}
# Nothing of the package left: no receipt, no payload path but the folders every Mac has, no sixtysim. Says what is
# left, by name.
nothing_left() {
    local left
    left=$( { pkgutil --pkg-info "$PKG_ID" >/dev/null 2>&1 && echo "$PKG_ID (the receipt)"
              grep -i sixty Installer/package/payload.txt | sed 's#^\./#/#' | while IFS= read -r f; do [ -e "$f" ] || [ -L "$f" ] && echo "$f"; done
              [ -e /usr/local/bin/sixtysim ] && echo /usr/local/bin/sixtysim; } | names)
    [ -z "$left" ] || { echo "left installed: $left"; return 1; }
    echo "no receipt, none of the payload's Sixty paths, no sixtysim"
}
install_pkg() {   # <pkg>: installed, and the driver loaded again (its "Initialized" line logged since), up to 60 s
    local since t=0
    since=$(now)
    # shellcheck disable=SC2024  # the run's own file, written by this shell as the user, not as root
    sudo installer -pkg "$1" -target / >> "$RUN/installer.txt" 2>&1 || return 1
    until log_since "$since" 'AudioServerPlugIn Initialized' >/dev/null; do
        sleep 1; t=$((t + 1)); [ $t -ge 60 ] && return 1
    done
    sleep 2
}
# The end-user uninstaller, answered with Return, with the terminal's TERM, so its output is what a tester sees (it
# gets past its screen clear with none too: check-package.sh, check 13). Its exit status is kept.
uninstall() {
    local rc
    # shellcheck disable=SC2024  # the run's own file, written by this shell as the user, not as root
    echo | TERM=${TERM:-xterm-256color} sudo /bin/bash "$UNINSTALL" >> "$RUN/uninstall.txt" 2>&1
    rc=$?
    sleep 3
    return $rc
}
# The summary, and what to do now, last; then the exit status. A run CoreAudio stopped ends here too.
finish() {
    local pass=0 fail=0 skip=0 r s name detail z
    echo
    echo "== run-through summary"
    for r in "${RESULTS[@]}"; do
        IFS='|' read -r s name detail <<< "$r"
        printf '%-4s  %s\n' "$s" "$name"
        case $s in PASS) pass=$((pass + 1)) ;; FAIL) fail=$((fail + 1)) ;; *) skip=$((skip + 1)) ;; esac
    done
    echo
    echo "$pass passed, $fail failed, $skip not run."
    [ $fail -gt 0 ] && { echo "Failed:"; for r in "${RESULTS[@]}"; do IFS='|' read -r s name detail <<< "$r"; [ "$s" = FAIL ] && echo "  $name: $detail"; done; }
    [ $skip -gt 0 ] && { echo "Not tested:"; for r in "${RESULTS[@]}"; do IFS='|' read -r s name detail <<< "$r"; [ "$s" = SKIP ] && echo "  $name: $detail"; done; }
    echo "Not tested in any run-through: a mixer (none is attached by design), Serato DJ Pro, the firmware tools."
    echo "Configuration: no mixer; version $VERSION; macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion)), $(uname -m)"
    echo "Driver log: $RUN/driver.log"
    echo "Run folder: $RUN"
    echo
    echo "What to do now:"
    [ "${STUCK:-0}" = 1 ] && echo "  - First, unstick CoreAudio: sudo tools/restart-audio.sh, then wait until the Mac responds normally."
    nothing_left >/dev/null || echo "  - Remove what is still installed: echo | sudo /bin/bash Installer/Uninstall.command"
    # shellcheck disable=SC2012  # the newest by time; the kit's zip names have no newline
    z=$(ls -t "$RUN"/*SIMULATED*.zip 2>/dev/null | head -1)
    [ -n "$z" ] && echo "  - The kit's results, SIMULATED (for checking the kit; never for an issue): $z"
    echo "  - Paste everything from \"== run-through summary\" down to whoever asked for this run."
    if [ $fail = 0 ]; then echo "PASS"; exit 0; fi
    echo "FAIL"; exit 1
}
# The driver's log, streamed to disk with a periodic sync for the whole run (goal 12).
capture_start() {
    /usr/bin/log stream --style compact --predicate 'subsystem == "com.rane.sixty"' > "$RUN/driver.log" 2>&1 </dev/null &
    CAPTURE_PID=$!; disown
    ( while kill -0 $$ 2>/dev/null; do sync; sleep 2; done ) &
    SYNC_PID=$!; disown
}
log_since() {   # <time> <pattern>: the driver's log lines since then
    awk -v s="$1" 'substr($0, 1, 19) >= s' "$RUN/driver.log" | grep -E "$2"
}

# CoreAudio stuck. After a coreaudiod restart (each install and uninstall), AirPlayXPCHelper can loop re-registering
# with the new coreaudiod, keeping it busy, and every app that uses audio slows with it, the keyboard and mouse
# included (tools/restart-audio.sh, which clears it). So the run waits for coreaudiod to be idle after each install
# and uninstall, and stops if it isn't, rather than restart it again; and a step that asks CoreAudio has a time
# limit, rather than blocking.
AUDIO_BUSY=20                                # coreaudiod above this % CPU is busy
AUDIO_WAIT=60                                # how long it has to become idle
audio_cpu() {   # coreaudiod's CPU, whole %, over 2 s (top's second sample: the first has no interval)
    local p
    p=$(pgrep -x coreaudiod | head -n 1)
    [ -n "$p" ] || return 1
    top -l 2 -s 2 -pid "$p" -stats cpu 2>/dev/null | tail -n 1 | awk '{ printf "%d", $1 }'
}
audio_idle() {   # 0 once coreaudiod is idle, 1 if it isn't within AUDIO_WAIT s; AUDIO_CPU is its last reading
    local end=$((SECONDS + AUDIO_WAIT))
    while :; do
        AUDIO_CPU=$(audio_cpu) && [ -n "$AUDIO_CPU" ] && [ "$AUDIO_CPU" -lt $AUDIO_BUSY ] && return 0
        [ $SECONDS -ge $end ] && return 1
        sleep 1
    done
}
settled() {   # <after what>: goes on once coreaudiod is idle, or stops the run (a FAIL, then the summary)
    audio_idle && return 0
    result FAIL "CoreAudio idle after $1" "coreaudiod still at ${AUDIO_CPU:-?}% CPU after ${AUDIO_WAIT} s"
    STUCK=1
    result SKIP "the rest of the run-through" "stopped: CoreAudio was still busy after $1"
    finish
}
limit() {   # <seconds> <command...>: the command's status, or 124 if it was stopped at the time limit
    local s=$1 m="$RUN/.limit.$$.$RANDOM" pid w rc; shift
    "$@" & pid=$!
    ( sleep "$s"; touch "$m"; kill -TERM "$pid"; sleep 3; kill -KILL "$pid" ) >/dev/null 2>&1 &
    w=$!
    wait "$pid"; rc=$?
    kill "$w" 2>/dev/null; wait "$w" 2>/dev/null
    [ -e "$m" ] && { rm -f "$m"; return 124; }
    return $rc
}
asks_audio() {   # <seconds> <step> <command...>: a step with no result of its own that asks CoreAudio (sixtysim on and
                 # off, quitting the panel); one that isn't answered in time fails, and the run waits for coreaudiod
    local s=$1 step=$2; shift 2
    limit "$s" "$@" >/dev/null 2>&1
    [ $? = 124 ] || return 0
    result FAIL "$step" "no answer within $s s"
    settled "$step had no answer"
}

# ------------------------------------------------------------------------------------------- before anything

if mixer_on_usb; then
    echo "not run: a Sixty-series mixer is on USB. The run-through is for a Mac with none: the simulator never stands in"
    echo "beside a mixer, and the install test is for a Mac without one. Unplug it and run again."
    exit 2
fi
[ -x "$UNINSTALL" ] || [ -f "$UNINSTALL" ] || { echo "not run: no $UNINSTALL"; exit 2; }
if ! audio_idle; then
    echo "not run: coreaudiod is busy (${AUDIO_CPU:-?}% CPU for ${AUDIO_WAIT} s), and an install would restart it. Run"
    echo "sudo tools/restart-audio.sh, wait until the Mac responds normally, and run again."
    exit 2
fi

RUN="$ROOT/build/runthrough-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$RUN"
exec > >(tee "$RUN/runthrough.txt") 2>&1
echo "Sixty-series run-through: $(git rev-parse --short HEAD 2>/dev/null)$(git diff --quiet 2>/dev/null || echo ' (with local changes)'), version $VERSION, $(date '+%Y-%m-%d %H:%M')"
# The time is the last full run-through's [measured: Ben's, 2026-12-04, 08dfa78: 4 min 7 s from start to end,
# 34 s of it building the two packages, already built once; the simulated kit 2 min 36 s of it].
echo "What to expect: about 4 minutes in all (the last run: 4 min 7 s, both packages already built once): it builds"
echo "  $([ -n "$GIVEN" ] && echo "the debug run-through package" || echo "both packages"), asks for administrator approval once, then runs. The Mac's audio stops for a moment at"
echo "  each of its two installs and two uninstalls."
echo "What to do: answer two questions about the control panel, and press Return once when the test kit starts."
echo "Run folder: $RUN"

# The packages, before the sudo prompt.
echo; echo "== 1. the packages"
if make package-sim > "$RUN/make-package-sim.txt" 2>&1 && grep -qx 'check-package: PASS' "$RUN/make-package-sim.txt"; then
    result PASS "run-through package built" "make package-sim: check-package PASS"
else
    result FAIL "run-through package built" "make package-sim: see $RUN/make-package-sim.txt"
fi
if [ -n "$GIVEN" ]; then
    result PASS "release package given" "$GIVEN, SHA-256 $(shasum -a 256 "$GIVEN" | cut -d' ' -f1)"
elif make package > "$RUN/make-package.txt" 2>&1 && grep -qx 'check-package: PASS' "$RUN/make-package.txt"; then
    result PASS "release package built" "make package: check-package PASS"
else
    result FAIL "release package built" "make package: see $RUN/make-package.txt"
fi
[ -f "$SIM_PKG" ] && [ -f "$REL_PKG" ] || { echo "stopping: a package is missing"; exit 1; }
# The run-through package's download, unzipped as a tester's: the test kit and the diagnostic run from it (tools/kit/).
mkdir -p "$RUN/download"
unzip -q "$ROOT/build/sim/$ZIP_FILE_SIM" -d "$RUN/download" || { echo "stopping: the run-through package's zip didn't unzip"; exit 1; }
KITBIN="$RUN/download/$ZIP_TOP/tools/kit/sixtykit"

# One sudo prompt, kept alive for the run, and dropped at the end.
sudo -v || { echo "not run: sudo is needed to install"; exit 2; }
( while kill -0 $$ 2>/dev/null; do sudo -n true 2>/dev/null; sleep 30; done ) >/dev/null 2>&1 &
SUDO_PID=$!; disown
# shellcheck disable=SC2329  # the EXIT trap's
cleanup() {
    [ -n "${CAPTURE_PID:-}" ] && kill "$CAPTURE_PID" 2>/dev/null
    [ -n "${SYNC_PID:-}" ] && kill "$SYNC_PID" 2>/dev/null
    sync
    kill "$SUDO_PID" 2>/dev/null; sudo -k
}
trap cleanup EXIT
capture_start
snapshot before
echo "snapshot taken: $RUN/snapshot-before.txt"

# ------------------------------------------------------------------------------- 2. the debug run-through
echo; echo "== 2. the simulated mixer (the debug run-through package)"
SIM=""
if ! install_pkg "$SIM_PKG"; then
    result FAIL "run-through package installed" "the install failed, or the driver didn't load within 60 s: $RUN/installer.txt"
else
    result PASS "run-through package installed"
    settled "the run-through package's install"
    SIM=/usr/local/bin/sixtysim
    asks_audio 20 "sixtysim off, before the scripts" "$SIM" off
    # sixtysim's scripts against the installed driver: each model on and off, the controls reaching the
    # driver's clients, the other USB port, the cable moved (tools/sim/scripts). Each takes under 10 s.
    for f in tools/sim/scripts/*.sim; do
        out="$RUN/script-$(basename "$f" .sim).txt"
        limit 60 "$SIM" script "$f" > "$out" 2>&1
        case $? in
            0) result PASS "sixtysim script $(basename "$f")" "$(tail -n 1 "$out")" ;;
            124) result FAIL "sixtysim script $(basename "$f")" "no answer within 60 s: $out"
                 settled "sixtysim script $(basename "$f") had no answer" ;;
            *) result FAIL "sixtysim script $(basename "$f")" "$(grep -m1 'FAIL' "$out")" ;;
        esac
    done
    # CoreAudio's clients must see the simulated mixer (sixtypanel finds the driver's device through the HAL):
    # if they don't, nothing a person looks at below can show it, so it isn't asked.
    asks_audio 20 "sixtysim on 68" "$SIM" on 68; sleep 3
    limit 20 /usr/local/bin/sixtypanel status > "$RUN/sixtypanel-status.txt" 2>&1; rc=$?
    if [ $rc = 0 ] && grep -q 'SIMULATED MIXER' "$RUN/sixtypanel-status.txt"; then
        result PASS "CoreAudio lists the simulated mixer" "sixtypanel status shows the SIMULATED MIXER banner"
        SEEN=1
    elif [ $rc = 124 ]; then
        result FAIL "CoreAudio lists the simulated mixer" "sixtypanel status: no answer within 20 s"
        SEEN=0
        settled "sixtypanel status had no answer"
    else
        result FAIL "CoreAudio lists the simulated mixer" "sixtypanel status: $(head -n 1 "$RUN/sixtypanel-status.txt")"
        SEEN=0
    fi
fi
if [ "${SEEN:-0}" = 1 ]; then
    # The control panel, as a person sees it: the banner, then each model in turn.
    open "/Applications/Sixty Control Panel.app" 2>/dev/null
    ask_result "the control panel: the SIMULATED MIXER banner and the Sixty-Eight" panel.sim68 \
        "The Sixty Control Panel has opened: does it show the red SIMULATED MIXER banner and Rane Sixty-Eight, with 10 channels out?"
    # Each model in turn: what to watch is said first, and each change as it happens, so the question after it
    # asks about something the person knew to look for.
    echo
    echo "Watch the panel's title, at the top left: in 5 s the simulated mixer becomes each model in turn, 4 s each,"
    echo "and the title follows: Rane Sixty-One, Rane Sixty-Two, Rane Sixty-Four, then Rane Sixty-Eight again."
    sleep 5
    for m in "61 Sixty-One (one USB port, and its MIDI channels)" "62 Sixty-Two" "64 Sixty-Four" "68 Sixty-Eight"; do
        asks_audio 20 "sixtysim on ${m%% *}" "$SIM" on "${m%% *}"
        echo "      now: Rane ${m#* }"
        sleep 4
    done
    ask_result "the control panel follows each model" panel.models \
        "Did the panel's title follow each line above, from Rane Sixty-One to Rane Sixty-Eight?"
    asks_audio 20 "the control panel quits" osascript -e 'quit app "Sixty Control Panel"'
    # The test kit end to end, against the simulated Sixty-Eight: its results must say SIMULATED. Its typed answers
    # wait up to WAIT_S, as the questions here do, then go on as if x was typed (SIXTYKIT_ASK_WAIT, which the kit
    # honours only against the driver's simulator).
    if [ $KIT = 1 ]; then
        asks_audio 20 "sixtysim on 68, for the kit" "$SIM" on 68; sleep 3
        echo
        echo "Next: the test kit, against the simulated Sixty-Eight. Press Return at its first prompt; the rest runs on its own."
        SIXTYKIT_ASK_WAIT=$WAIT_S "$KITBIN" --out "$RUN" --fresh
        # shellcheck disable=SC2012  # the newest by time; the kit's zip names have no newline
        z=$(ls -t "$RUN"/*SIMULATED*.zip 2>/dev/null | head -1)
        if [ -n "$z" ] && unzip -p "$z" '*/results.json' 2>/dev/null | grep -qE '"simulated" *: *true'; then
            result PASS "the test kit, end to end, against the simulated mixer" "$(basename "$z"): stamped SIMULATED"
        else
            result FAIL "the test kit, end to end, against the simulated mixer" "no SIMULATED results zip in $RUN"
        fi
        # The diagnostic the kit puts in its zip: the download's, beside the kit, run through macOS's own bash.
        if [ -n "$z" ] && unzip -p "$z" '*diagnostic.txt' 2>/dev/null | grep -q '^== Firmware'; then
            result PASS "the test kit's zip holds the diagnostic" "$(basename "$z"): its diagnostic, the firmware section first"
        else
            result FAIL "the test kit's zip holds the diagnostic" "no diagnostic with its firmware section in ${z:-$RUN}"
        fi
    else
        result SKIP "the test kit, end to end, against the simulated mixer" "--no-kit"
    fi
    asks_audio 20 "sixtysim off, at the end" "$SIM" off
elif [ -n "${SIM:-}" ]; then
    result SKIP "the control panel and the test kit" "CoreAudio didn't list the simulated mixer"
    asks_audio 20 "sixtysim off, at the end" "$SIM" off
fi
# ---------------------------------------------------------------------------------- 3. uninstall it
echo; echo "== 3. the run-through package uninstalled"
uninstall; rc=$?
if out=$(nothing_left) && [ $rc = 0 ]; then result PASS "run-through package uninstalled" "$out"
else result FAIL "run-through package uninstalled" "$out$([ $rc = 0 ] || echo "; the uninstaller stopped with exit status $rc: $RUN/uninstall.txt")"; fi
settled "the run-through package's uninstall"

# ------------------------------------------------------------------------ 4. the release package's install
echo; echo "== 4. the release package (docs/RELEASING.md, sections 4 and 6)"
since=$(now)
if install_pkg "$REL_PKG"; then
    result PASS "release package installed"
    settled "the release package's install"
    # The receipt's version, and every installed file the package's.
    v=$(pkgutil --pkg-info "$PKG_ID" 2>/dev/null | sed -n 's/^version: //p')
    x="$RUN/payload"; n=0; bad=0
    pkgutil --expand-full "$REL_PKG" "$x" >/dev/null 2>&1
    while IFS= read -r f; do
        n=$((n + 1)); cmp -s "$f" "/${f#*/Payload/}" || bad=$((bad + 1))
    done < <(find "$x" -path '*/Payload/*' -type f)
    if [ "$v" = "$VERSION" ] && [ $n -gt 0 ] && [ $bad = 0 ]; then
        result PASS "release package: receipt and files" "version $v; all $n installed files are the package's"
    else
        result FAIL "release package: receipt and files" "receipt version ${v:-none} (want $VERSION); $bad of $n files differ or are missing"
    fi
    # The driver's and the MIDI plug-in's log lines (a CoreMIDI client starts MIDIServer, which loads the plug-in).
    asks_audio 30 "the test kit's probe starts MIDIServer" "$KITBIN" --probe; sleep 3
    if log_since "$since" "SixtyDevice $VERSION \(release\) AudioServerPlugIn Initialized" >/dev/null &&
       log_since "$since" "SixtyMidiDriver $VERSION started" >/dev/null; then
        result PASS "release package: the driver and the MIDI plug-in load" "\"SixtyDevice $VERSION (release) AudioServerPlugIn Initialized\" and \"SixtyMidiDriver $VERSION started\" logged"
    else
        result FAIL "release package: the driver and the MIDI plug-in load" "driver line: $(log_since "$since" 'AudioServerPlugIn Initialized' | tail -1 | cut -c1-80); MIDI line: $(log_since "$since" 'SixtyMidiDriver .* started' | tail -1 | cut -c1-60)"
    fi
else
    result FAIL "release package installed" "the install failed, or the driver didn't load within 60 s: $RUN/installer.txt"
fi
uninstall; rc=$?
if out=$(nothing_left) && [ $rc = 0 ]; then result PASS "release package uninstalled" "$out"
else result FAIL "release package uninstalled" "$out$([ $rc = 0 ] || echo "; the uninstaller stopped with exit status $rc: $RUN/uninstall.txt")"; fi
settled "the release package's uninstall"

# ------------------------------------------------------------------------------------ 5. the Mac as it was
snapshot after
if diff "$RUN/snapshot-before.txt" "$RUN/snapshot-after.txt" > "$RUN/snapshot-diff.txt"; then
    result PASS "the Mac as it was" "the snapshot before and after are the same"
else
    added=$(sed -n 's/^> //p' "$RUN/snapshot-diff.txt" | names); gone=$(sed -n 's/^< //p' "$RUN/snapshot-diff.txt" | names)
    result FAIL "the Mac as it was" "${added:+added: $added}${added:+${gone:+; }}${gone:+gone: $gone}; $RUN/snapshot-diff.txt"
fi

finish
