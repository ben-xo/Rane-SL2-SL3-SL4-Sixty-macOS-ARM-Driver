#!/bin/bash
# test-control-panel.sh [--picture yes|no <png> [12] | --picture update|nobox|simulated <png> | --facts]: builds the control
# panel's own source with the shared checks (test-panel-core.swift, which stands in for CoreAudio) and the mixer's
# (test-control-panel.swift), and runs them: no mixer, no driver (make controlpaneltest).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
# The test has the program's entry point, so the app's goes.
sed 's/^@main$//' "$HERE/RanePanel.swift" > "$TMP/RanePanel.swift"
swiftc -O -warnings-as-errors -parse-as-library -target "$(uname -m)-apple-macos12.0" -import-objc-header "$HERE/SixtyPanel-Bridging.h" \
    "$TMP/RanePanel.swift" "$HERE/SixtyPanel.swift" "$HERE/test-panel-core.swift" "$HERE/test-control-panel.swift" -o "$TMP/test"
"$TMP/test" "$@"
