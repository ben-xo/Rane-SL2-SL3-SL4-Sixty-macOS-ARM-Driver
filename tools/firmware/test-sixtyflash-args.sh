#!/bin/bash
# test-sixtyflash-args.sh: sixtyflash's argument rules, tested on a build that stops once the arguments are
# parsed (-DARMFLASH_ARGS_ONLY), so no image is read and no device is looked for: safe with a mixer or any
# other box attached (docs/TEST-DESIGN.md, goal 4). Run by `make flashargstest`.
# - No action, two actions, --force with anything but --update, --yes with --check or --backup-only, an
#   IMAGE without --check, and unknown arguments: a usage error (exit 2) that names the actions, before
#   anything else.
# - Each valid action, with its options: parsed as given (exit 0).
# - --help (-h) and --version: printed on stdout, exit 0, whatever else is given.
# Prints PASS or FAIL for each case, then the summary; exit status 0 = every case passed.
set -u
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
clang -fobjc-arc -O0 -Wall -Wextra -Wno-unused-parameter -Werror -DARMFLASH_ARGS_ONLY -DSIXTY_VERSION=\"args-test\" -I"$ROOT/tools" -I"$ROOT/plugin" \
    -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost \
    "$ROOT/tools/firmware/sixtyflash.m" "$ROOT/tools/SixtyPassthrough.m" -o "$T/sixtyflash" || { echo "FAIL: build"; exit 1; }

fails=0
# <want exit> <text the output must hold> <args...>
case_() {
    local want=$1 text=$2; shift 2
    local out rc
    out=$("$T/sixtyflash" "$@" 2>&1); rc=$?
    if [ "$rc" = "$want" ] && printf '%s' "$out" | grep -qF -- "$text"; then
        echo "PASS  sixtyflash $*  -> exit $rc"
    else
        echo "FAIL  sixtyflash $*  -> exit $rc (want $want, with \"$text\"): $(printf '%s' "$out" | head -1)"
        fails=$((fails + 1))
    fi
}

# Usage errors: each names the actions and exits 2.
case_ 2 "no action given"                 # no arguments at all
case_ 2 "no action given"        --force
case_ 2 "no action given"        --yes
case_ 2 "no action given"        --firmware /nonexistent --wait 5 --model sixty-eight
case_ 2 "more than one action"   --check --update
case_ 2 "more than one action"   --update --backup-only
case_ 2 "more than one action"   --check --backup-only
case_ 2 "more than one action"   --leave-updater --check
case_ 2 "more than one action"   --leave-updater --update
case_ 2 "more than one action"   --dry-run --check
case_ 2 "--force goes with --update only"                 --check --force
case_ 2 "--force goes with --update only"                 --backup-only --force
case_ 2 "--force goes with --update only"                 --leave-updater --force
case_ 2 "--yes goes with --update or --leave-updater"     --dry-run --yes
case_ 2 "--yes goes with --update or --leave-updater"     --backup-only --yes
case_ 2 "only for --check"       --update some.bin
case_ 2 "only for --check"       --check --firmware /x some.bin
case_ 2 "unknown argument"       --upgrade
case_ 2 "unknown model"          --update --model sixty-nine
case_ 2 "--update | --check | --backup-only | --leave-updater"    # the usage names the actions
# --help and --version: answered at once, before the other arguments are judged.
case_ 0 "IT WRITES THE MIXER'S FLASH"                       --help
case_ 0 "Exit status:"                                     -h
case_ 0 "--update | --check | --backup-only | --leave-updater"    --help --update --check
case_ 0 "sixtyflash args-test"                             --version
case_ 0 "sixtyflash args-test"                             --version --upgrade
# Valid: parsed as given.
case_ 0 "action update; force 0; yes 0"                    --update
case_ 0 "action update; force 1; yes 1"                    --update --force --yes
case_ 0 "action check; force 0; yes 0"                     --check
case_ 0 "action check"                                     --dry-run
case_ 0 "action check; force 0; yes 0; model sixty-two; firmware -; wait 0; image img.bin"   --check --model sixty-two img.bin
case_ 0 "action backup-only; force 0; yes 0"               --backup-only
case_ 0 "action leave-updater; force 0; yes 1"             --leave-updater --yes
case_ 0 "model sixty-eight; firmware /x; wait 5"           --update --model sixty-eight --firmware /x --wait 5

if [ $fails = 0 ]; then echo "test-sixtyflash-args: PASS"; else echo "test-sixtyflash-args: FAIL ($fails)"; exit 1; fi
