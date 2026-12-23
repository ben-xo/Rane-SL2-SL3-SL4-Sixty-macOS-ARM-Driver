#!/bin/bash
# build-pkg.sh [--sim] [version] — build the installer package and the download zip from this checkout, under the
# names tools/device.sh gives them (PKG_FILE, ZIP_FILE, ZIP_TOP):
#   build/RaneSixty-macOS-Universal.pkg             what Install.command installs
#   build/Rane-Sixty-Installer-macOS-Universal.zip  one folder, Rane-Sixty-Installer: the commands, the
#                                                   instructions, the package, Español/, the
#                                                   diagnostic and tools/device.sh, as published (no
#                                                   firmware tool)
# Nothing committed is touched: copy the results over Installer/RaneSixty-macOS-Universal.pkg and
# Rane-Sixty-Installer-macOS-Universal.zip to publish them. Run by `make package` (VERSION=x.y.z).
#
# --sim builds the debug run-through package instead (`make package-sim`; docs/SIMULATOR.md), for the
# project's developers, never published or given to testers: the same payload with a debug driver, which has
# the simulated mixer, and /usr/local/bin/sixtysim to drive it; its installer title and Welcome pages, in both
# languages, say "DEBUG / SIMULATOR BUILD: not for testers". Into build/sim/: RaneSixty-macOS-Universal.pkg
# (the name the zip's install command expects) and Rane-Sixty-DEBUG-SIMULATOR-not-for-testers.zip.
#
# The package installs one driver for all four mixers:
#   /Library/Audio/Plug-Ins/HAL/SixtyDevice.driver      the CoreAudio driver (plugin/)
#   /Library/Audio/MIDI Drivers/SixtyMidiDriver.plugin  the CoreMIDI driver (midi/)
#   /Library/Frameworks/SixtyOneApi.framework, SixtyTwoApi.framework, SIXTY-EIGHTApi.framework
#                                                       the Api frameworks Serato DJ Pro 2.5.5 loads
#                                                       (tools/SixtyApi.m), each with Rane's Info.plist
#   /Library/Extensions/SixtyOne.10.9.kext, SixtyTwo.10.9.kext, SixtyFour.10.9.kext, SIXTY-EIGHT.10.9.kext
#                                                       Rane's Info.plist only: no code, nothing loads
#                                                       (Serato DJ Pro 2.5.5 checks the version of Rane's
#                                                       kext at these paths)
#   /Applications/Sixty Control Panel.app               the control panel (tools/controlpanel/, macOS 12+)
#   /usr/local/bin/sixtypanel                           the mixer's status and settings (tools/sixtypanel.m)
#   /usr/local/bin/sixtydump                            the read-only status and flash-table dump
#                                                       (tools/sixtydump.m), which the test kit runs
#                                                       read-only. sixtyflash and the firmware tools stay
#                                                       in the repository, out of the package and the zip
#                                                       (Ben, 2026-12-04): built with make flash
#   /usr/local/bin/sixtydiag, sixtykit                  the diagnostic (tools/sixtydiag.sh) and the test kit
#                                                       (tools/kit/), docs/COMMUNITY-TESTING.md
# The driver, the MIDI plug-in, the frameworks, the app and the tools are ad-hoc signed. The package runs
# Installer/package/scripts as its pre- and post-install scripts, with tools/device.sh beside them, which they
# read (the preinstall removes Rane's own drivers for all four mixers).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# The device's facts: the driver's binary, the package's file and receipt, the zip's files and folder.
. "$ROOT/tools/device.sh"
SIM=0
if [ "${1:-}" = --sim ]; then SIM=1; shift; fi
# The version: the argument, else VERSION (the one place it is kept).
DEFAULT_VER=$(tr -d '[:space:]' 2>/dev/null < "$ROOT/VERSION" || true)
VERSION=${1:-$DEFAULT_VER}
[ -n "$VERSION" ] || { echo "build-pkg.sh: no version: $ROOT/VERSION is missing or empty" >&2; exit 1; }
PKGSRC="$ROOT/Installer/package"
OUT="$ROOT/build"
ZIPNAME=$ZIP_FILE
# The run-through package's marking, in its title and Welcome pages (tools/check-package.sh --sim checks it).
SIM_MARK="DEBUG / SIMULATOR BUILD: not for testers"
if [ $SIM = 1 ]; then OUT="$ROOT/build/sim"; ZIPNAME=$ZIP_FILE_SIM; fi
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
STAGE="$WORK/root"

# Build everything from source (release driver, no debug code; for --sim, the debug driver and sixtysim), with
# this version.
cd "$ROOT"
if [ $SIM = 1 ]; then
    make VERSION="$VERSION" DEBUG=1 plugin
    make VERSION="$VERSION" DEBUG= api midi panel dump flash kit sixtysim
else
    make VERSION="$VERSION" DEBUG= plugin api midi panel dump flash kit
fi
VERSION="$VERSION" tools/controlpanel/build-app.sh "$WORK"

# The driver bundle.
DRV="$STAGE$DRIVER_PATH"
mkdir -p "$DRV/Contents/MacOS"
cp -X plugin/Device-Info.plist "$DRV/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$DRV/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$VERSION" "$DRV/Contents/Info.plist"
cp -X "$DRIVER" "$DRV/Contents/MacOS/$DRIVER"
codesign --force --sign - "$DRV"

# The MIDI driver plug-in, as make midi built and signed it (its version stamped from VERSION).
mkdir -p "$STAGE/Library/Audio/MIDI Drivers"
ditto --noextattr --noqtn SixtyMidiDriver.plugin "$STAGE/Library/Audio/MIDI Drivers/SixtyMidiDriver.plugin"

# The Api frameworks, laid out as Rane's (Serato loads .../SixtyOneApi.framework/SixtyOneApi and the others).
for NAME in SixtyOneApi SixtyTwoApi SIXTY-EIGHTApi; do
    FW="$STAGE/Library/Frameworks/$NAME.framework"
    mkdir -p "$FW/Versions/A/Resources"
    cp -X "$NAME" "$FW/Versions/A/$NAME"
    cp -X "$PKGSRC/metadata/$NAME-Info.plist" "$FW/Versions/A/Resources/Info.plist"
    ln -s A "$FW/Versions/Current"
    ln -s "Versions/Current/$NAME" "$FW/$NAME"
    ln -s Versions/Current/Resources "$FW/Resources"
    codesign --force --sign - "$FW"
done

# The kexts' Info.plists (Serato DJ Pro 2.5.5 looks for an installed Rane kext of at least 2.0.0b3 for
# each mixer; there is no code in them).
for KEXT in SixtyOne SixtyTwo SixtyFour SIXTY-EIGHT; do
    mkdir -p "$STAGE/Library/Extensions/$KEXT.10.9.kext/Contents"
    cp -X "$PKGSRC/metadata/$KEXT-kext-Info.plist" "$STAGE/Library/Extensions/$KEXT.10.9.kext/Contents/Info.plist"
done

# The control panel app and the Terminal tools.
mkdir -p "$STAGE/Applications" "$STAGE/usr/local/bin"
ditto --noextattr --noqtn "$WORK/Sixty Control Panel.app" "$STAGE/Applications/Sixty Control Panel.app"
TOOLS="sixtypanel sixtydump sixtykit"
[ $SIM = 1 ] && TOOLS="$TOOLS sixtysim"
for TOOL in $TOOLS; do
    cp -X "$TOOL" "$STAGE/usr/local/bin/$TOOL"
    codesign --force --sign - "$STAGE/usr/local/bin/$TOOL"
done
# The diagnostic is a script, with this version stamped in.
sed "s/@VERSION@/$VERSION/" tools/sixtydiag.sh > "$STAGE/usr/local/bin/sixtydiag"
chmod 755 "$STAGE/usr/local/bin/sixtydiag"

# The component package. Bundles install where listed: not relocated to a copy found elsewhere.
pkgbuild --analyze --root "$STAGE" "$WORK/components.plist" >/dev/null
i=0
while plutil -replace "$i.BundleIsRelocatable" -bool NO "$WORK/components.plist" 2>/dev/null; do
    i=$((i + 1))
done
# The install scripts, with tools/device.sh beside them: they read the names from it.
mkdir -p "$WORK/pkgs" "$WORK/scripts"
cp -X "$PKGSRC"/scripts/* tools/device.sh "$WORK/scripts/"
CORE_PKG=${PKG_FILE%-macOS-Universal.pkg}-Core.pkg
pkgbuild --root "$STAGE" --component-plist "$WORK/components.plist" --scripts "$WORK/scripts" \
    --identifier "$PKG_ID" --version "$VERSION" --install-location / \
    "$WORK/pkgs/$CORE_PKG"

# The product package, with the installer's pages, and its background drawn from the control panel's icon.
# Distribution.xml takes the version, the receipt, the component package and the organization.
sed -e "s/@VERSION@/$VERSION/g" -e "s/@PKG_ID@/$PKG_ID/g" -e "s/@CORE_PKG@/$CORE_PKG/g" -e "s/@ORG@/io.github.${REPO%%/*}/g" \
    "$PKGSRC/Distribution.xml" > "$WORK/Distribution.xml"
cp -R "$PKGSRC/resources" "$WORK/resources"
for f in "$WORK"/resources/*.lproj/*.html; do sed -i '' "s/@VERSION@/$VERSION/g" "$f"; done
# The run-through package says what it is, before anything else, in its title and its Welcome pages, in
# both languages (the marking in English in both, so it reads the same wherever it is seen).
if [ $SIM = 1 ]; then
    for lp in en es; do
        if [ $lp = es ]; then
            GLOSS=" (compilaci&oacute;n de depuraci&oacute;n con simulador: no es para testers)"
            TITLE_GLOSS=" (compilación de depuración con simulador: no es para testers)"
            TEXT="Este paquete instala un driver de depuraci&oacute;n con un mezclador simulado (<code>sixtysim</code>) para los desarrolladores del proyecto. No es una versi&oacute;n publicada, y lo que muestra nunca es un resultado de pruebas. Si pruebas el driver con tu mezclador, usa el paquete publicado."
        else
            GLOSS=""
            TITLE_GLOSS=""
            TEXT="This package installs a debug driver with a simulated mixer (<code>sixtysim</code>) for the project's developers. It isn't a release, and nothing it shows is a test result. If you are testing the driver with your mixer, use the released package."
        fi
        TITLE="$SIM_MARK$TITLE_GLOSS — " perl -pi -e 's/^("DISTRIBUTION_TITLE" = ")/$1$ENV{TITLE}/' "$WORK/resources/$lp.lproj/Localizable.strings"
        BANNER="<div class=\"warn\" style=\"border-left-color: #ff3b30; background: rgba(255, 59, 48, 0.18)\"><strong>$SIM_MARK.</strong>$GLOSS $TEXT</div>" \
            perl -pi -e 's/<body>/<body>\n  $ENV{BANNER}/' "$WORK/resources/$lp.lproj/Welcome.html"
    done
fi
swiftc -O tools/controlpanel/make-icon.swift -o "$WORK/make-icon"
"$WORK/make-icon" --installer-background "$WORK/resources/background.png"
mkdir -p "$OUT"
productbuild --distribution "$WORK/Distribution.xml" --resources "$WORK/resources" \
    --package-path "$WORK/pkgs" "$OUT/$PKG_FILE"

# The download zip (for --sim, named so: never published), one folder, Rane-Sixty-Installer
# (tools/check-package.sh, check 14, checks its layout): at its top the English commands (install, uninstall,
# control panel, test kit, diagnostic capture), README.txt and the new package; Español/, the Spanish
# instructions (LEEME.txt) and the Spanish commands, each of which runs its English twin in Spanish; the
# diagnostic, which Diagnostic-Capture.command runs from the download, so it works before the driver is
# installed; and tools/device.sh, the driver's names, which the install, uninstall and control panel commands
# read, as it is in the repository. No firmware tool (check-package, check 6). For --sim, the simulator's scripts
# too (tools/sim/scripts).
T="$WORK/zip/$ZIP_TOP"
mkdir -p "$T/Español" "$T/tools"
cp Installer/*.command Installer/README.txt "$OUT/$PKG_FILE" "$T/"
cp Installer/Español/*.command Installer/Español/LEEME.txt "$T/Español/"
cp tools/device.sh "$T/tools/"
# The run-through zip only: the simulator's scripts, as committed, for sixtysim script (docs/SIMULATOR.md, "Scripts").
[ $SIM = 1 ] && git ls-files -z tools/sim/scripts | (cd "$ROOT" && xargs -0 tar cf -) | (cd "$T" && tar xf -)
sed "s/@VERSION@/$VERSION/" tools/sixtydiag.sh > "$T/tools/sixtydiag.sh"
chmod 755 "$T/tools/sixtydiag.sh"
rm -f "$OUT/$ZIPNAME"
(cd "$WORK/zip" && zip -qry "$OUT/$ZIPNAME" "$ZIP_TOP")

echo "built $OUT/$PKG_FILE ($VERSION$([ $SIM = 1 ] && echo ", $SIM_MARK")) and $OUT/$ZIPNAME"
