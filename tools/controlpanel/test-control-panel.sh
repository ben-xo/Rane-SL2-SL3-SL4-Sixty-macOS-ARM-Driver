#!/bin/bash
# test-control-panel.sh: builds the control panel's own source with test-control-panel.swift and runs it: no mixer and no
# driver, as nothing it checks reads CoreAudio (make controlpaneltest).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
# The test has the program's entry point, so the app's goes.
sed 's/^@main$//' "$HERE/SixtyControlPanel.swift" > "$TMP/SixtyControlPanel.swift"
swiftc -O -warnings-as-errors -parse-as-library -target "$(uname -m)-apple-macos12.0" -import-objc-header "$HERE/SixtyControlPanel-Bridging.h" \
    "$TMP/SixtyControlPanel.swift" "$HERE/test-control-panel.swift" -o "$TMP/test"
"$TMP/test" "$@"
