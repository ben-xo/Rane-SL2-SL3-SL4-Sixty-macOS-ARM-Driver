#!/bin/bash
# test-sixtydump-args.sh: sixtydump's argument rules, tested on a build that stops once the arguments are parsed
# (-DSIXTYDUMP_ARGS_ONLY), so no image is read and no device is looked for: safe with a mixer or any other box
# attached. Run by `make dumpargstest`.
# - An unknown option, a file name with no option, and --image or --save-table with no file: a usage error
#   (exit 2) that gives the usage.
# - No arguments, --image FILE and --save-table FILE: parsed as given (exit 0).
# - --help (-h) and --version: printed on stdout, exit 0, whatever else is given.
# Prints PASS or FAIL for each case, then the summary; exit status 0 = every case passed.
set -u
ROOT=$(cd "$(dirname "$0")/.." && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
clang -fobjc-arc -O0 -Wall -Wextra -Wno-unused-parameter -Werror -DSIXTYDUMP_ARGS_ONLY -DSIXTY_VERSION=\"args-test\" -I"$ROOT/tools" -I"$ROOT/plugin" \
    -framework Foundation -framework CoreAudio -framework IOKit -framework IOUSBHost \
    "$ROOT/tools/sixtydump.m" "$ROOT/tools/SixtyPassthrough.m" -o "$T/sixtydump" || { echo "FAIL: build"; exit 1; }

fails=0
# <want exit> <text the output must hold> <args...>
case_() {
    local want=$1 text=$2; shift 2
    local out rc
    out=$("$T/sixtydump" "$@" 2>&1); rc=$?
    if [ "$rc" = "$want" ] && printf '%s' "$out" | grep -qF -- "$text"; then
        echo "PASS  sixtydump $*  -> exit $rc"
    else
        echo "FAIL  sixtydump $*  -> exit $rc (want $want, with \"$text\"): $(printf '%s' "$out" | head -1)"
        fails=$((fails + 1))
    fi
}

# Usage errors.
case_ 2 "unknown argument"                          --imgae a.bin
case_ 2 "unknown argument"                          a.bin
case_ 2 "each take a file name"                     --image
case_ 2 "each take a file name"                     --save-table
case_ 2 "sixtydump [--image FILE] [--save-table FILE]"    --bogus     # the usage is given
# --help and --version: answered at once.
case_ 0 "It sends nothing else"                     --help
case_ 0 "Exit status:"                              -h
case_ 0 "sixtydump --help | --version"              --help --image a.bin
case_ 0 "sixtydump args-test"                       --version
case_ 0 "sixtydump args-test"                       --version --bogus
# Valid: parsed as given.
case_ 0 "image -; save-table -"                     # no arguments: read the mixer
case_ 0 "image a.bin; save-table -"                 --image a.bin
case_ 0 "image a.bin; save-table t.bin"             --save-table t.bin --image a.bin

if [ $fails = 0 ]; then echo "test-sixtydump-args: PASS"; else echo "test-sixtydump-args: FAIL ($fails)"; exit 1; fi
