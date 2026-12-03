#!/bin/bash
# check-sim.sh absent|present FILE... — whether Mach-O files hold the debug driver's simulated mixer
# (plugin/SixtySim.m, docs/SIMULATOR.md), slice by slice: its symbols, every one named sim_ or g_sim_ (nm), and
# its marker string, "SIXTY-SIMULATOR 'sixS'". absent: none of either in any slice of any file (a release
# build, everything make package ships); present: both in every slice (the run-through package's driver).
# Used by make sixstest and tools/check-package.sh. Prints PASS or FAIL per file; exits 1 if any failed.
set -uo pipefail
MODE=${1:-}
[ "$MODE" = absent ] || [ "$MODE" = present ] || { echo "usage: check-sim.sh absent|present FILE..." >&2; exit 2; }
shift
FAILS=0
for f in "$@"; do
    archs=$(lipo -archs "$f" 2>/dev/null) || { echo "FAIL: $f: not a Mach-O file"; FAILS=$((FAILS + 1)); continue; }
    bad=""
    for a in $archs; do
        n=$(nm -arch "$a" "$f" 2>/dev/null | grep -cE ' _(g_)?sim_' || true)
        mk=$(strings -a -arch "$a" "$f" 2>/dev/null | grep -c "SIXTY-SIMULATOR 'sixS'" || true)
        if [ "$MODE" = absent ] && { [ "$n" != 0 ] || [ "$mk" != 0 ]; }; then bad+=" $a: $n sim symbols, marker x$mk;"; fi
        if [ "$MODE" = present ] && { [ "$n" = 0 ] || [ "$mk" = 0 ]; }; then bad+=" $a: $n sim symbols, marker x$mk;"; fi
    done
    if [ -z "$bad" ]; then echo "PASS: $f: the simulator is $MODE ($archs)"; else echo "FAIL: $f: the simulator should be $MODE:$bad"; FAILS=$((FAILS + 1)); fi
done
exit $((FAILS > 0))
