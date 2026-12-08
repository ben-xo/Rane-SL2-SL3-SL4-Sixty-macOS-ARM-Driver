#!/bin/bash
# The diagnostic, for when something's wrong: a few seconds, no questions, one text file on the Desktop for a Bug
# report. English only: it has no Español/ twin, and the diagnostic it runs speaks English (UI_LANG=en).
export UI_LANG=en

clear 2>/dev/null || true   # no screen to clear (TERM=dumb or none: sudo from a script, ssh) is no reason to stop
echo "=========================================================="
echo "   RANE SIXTY-SERIES DIAGNOSTIC CAPTURE                   "
echo "=========================================================="
echo ""
echo "This takes a few seconds and asks nothing: it writes one text file on your Desktop with what this Mac,"
echo "the driver and the mixer report. Use it when something's wrong, and attach the file to a Bug report on GitHub."
echo "To help test the driver instead, run Test-Kit.command (guided: 18 minutes on a Sixty-Four, the only model timed so far; its zip includes this)."
echo "It keeps no names, serial numbers or personal files. Read it before you attach it."
echo ""
# The copy in this download, which works before the driver is installed; else the installed one.
DIR=$(cd "$(dirname "$0")" && pwd)
if [ -f "$DIR/tools/sixtydiag.sh" ]; then
    /bin/bash "$DIR/tools/sixtydiag.sh"
elif [ -x /usr/local/bin/sixtydiag ]; then
    /usr/local/bin/sixtydiag
else
    echo "The diagnostic isn't here: keep this command in the download's folder, beside its tools folder, or install the driver first."
fi
echo ""
read -r -p "Press ENTER to close this window..." || true
