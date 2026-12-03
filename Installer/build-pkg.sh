#!/bin/bash
# build-pkg.sh [version] — build the installer package and the download zip from this checkout:
#   build/RaneSixty-macOS-Universal.pkg             what Instalar-Rane-Sixty.command installs
#   build/Rane-Sixty-Installer-Mac-M1-M2-M3-M4.zip  the Installer folder, tools/firmware and the diagnostic, as
#                                                   published
# Nothing committed is touched: copy the results over Installer/RaneSixty-macOS-Universal.pkg and
# Rane-Sixty-Installer-Mac-M1-M2-M3-M4.zip to publish them. Run by `make package` (VERSION=x.y.z).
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
#   /usr/local/bin/sixtydump, sixtyflash                the firmware tools (tools/sixtydump.m,
#                                                       tools/firmware/sixtyflash.m); sixtyflash has never
#                                                       been used on a mixer
#   /usr/local/bin/sixtydiag, sixtykit                  the diagnostic (tools/sixtydiag.sh) and the test kit
#                                                       (tools/kit/), docs/COMMUNITY-TESTING.md
# The driver, the MIDI plug-in, the frameworks, the app and the tools are ad-hoc signed. The package runs
# Installer/package/scripts as its pre- and post-install scripts (the preinstall removes Rane's own
# drivers for all four mixers).
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/.." && pwd)
# The version: the argument, else VERSION (the one place it is kept).
DEFAULT_VER=$(tr -d '[:space:]' 2>/dev/null < "$ROOT/VERSION" || true)
VERSION=${1:-$DEFAULT_VER}
[ -n "$VERSION" ] || { echo "build-pkg.sh: no version: $ROOT/VERSION is missing or empty" >&2; exit 1; }
PKGSRC="$ROOT/Installer/package"
OUT="$ROOT/build"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
STAGE="$WORK/root"

# Build everything from source (release driver, no debug code), with this version.
cd "$ROOT"
make VERSION="$VERSION" DEBUG= plugin api midi panel dump flash kit
tools/controlpanel/build-app.sh "$WORK"

# The driver bundle.
DRV="$STAGE/Library/Audio/Plug-Ins/HAL/SixtyDevice.driver"
mkdir -p "$DRV/Contents/MacOS"
cp -X plugin/Device-Info.plist "$DRV/Contents/Info.plist"
plutil -replace CFBundleShortVersionString -string "$VERSION" "$DRV/Contents/Info.plist"
plutil -replace CFBundleVersion -string "$VERSION" "$DRV/Contents/Info.plist"
cp -X SixtyDevice "$DRV/Contents/MacOS/SixtyDevice"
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

# The control panel app and the command-line tools.
mkdir -p "$STAGE/Applications" "$STAGE/usr/local/bin"
ditto --noextattr --noqtn "$WORK/Sixty Control Panel.app" "$STAGE/Applications/Sixty Control Panel.app"
for TOOL in sixtypanel sixtydump sixtyflash sixtykit; do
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
mkdir -p "$WORK/pkgs"
pkgbuild --root "$STAGE" --component-plist "$WORK/components.plist" --scripts "$PKGSRC/scripts" \
    --identifier io.github.ben-xo.ranesixty.driver --version "$VERSION" --install-location / \
    "$WORK/pkgs/RaneSixty-Core.pkg"

# The product package, with the installer's pages, and its background drawn from the control panel's icon.
sed "s/@VERSION@/$VERSION/" "$PKGSRC/Distribution.xml" > "$WORK/Distribution.xml"
cp -R "$PKGSRC/resources" "$WORK/resources"
for f in "$WORK"/resources/*.lproj/*.html; do sed -i '' "s/@VERSION@/$VERSION/g" "$f"; done
swiftc -O tools/controlpanel/make-icon.swift -o "$WORK/make-icon"
"$WORK/make-icon" --installer-background "$WORK/resources/background.png"
mkdir -p "$OUT"
productbuild --distribution "$WORK/Distribution.xml" --resources "$WORK/resources" \
    --package-path "$WORK/pkgs" "$OUT/RaneSixty-macOS-Universal.pkg"

# The download zip: the Installer folder's user-facing files (the install, uninstall, control-panel,
# diagnostic and test-kit commands, and the instructions in Spanish and English, LEEME and README) with the
# new package; tools/firmware as committed (the extractor, its README and the install script; never an
# image, which git ignores); and the diagnostic, which Diagnostico-Rane-Sixty.command runs from the download,
# so it works before the driver is installed.
Z="$WORK/zip"
mkdir -p "$Z/Installer" "$Z/tools"
cp Installer/*.command Installer/LEEME-INSTRUCCIONES.txt Installer/README-INSTRUCTIONS.txt \
    "$OUT/RaneSixty-macOS-Universal.pkg" "$Z/Installer/"
git ls-files -z tools/firmware | (cd "$ROOT" && xargs -0 tar cf -) | (cd "$Z" && tar xf -)
sed "s/@VERSION@/$VERSION/" tools/sixtydiag.sh > "$Z/tools/sixtydiag.sh"
chmod 755 "$Z/tools/sixtydiag.sh"
rm -f "$OUT/Rane-Sixty-Installer-Mac-M1-M2-M3-M4.zip"
(cd "$Z" && zip -qry "$OUT/Rane-Sixty-Installer-Mac-M1-M2-M3-M4.zip" Installer tools)

echo "built $OUT/RaneSixty-macOS-Universal.pkg ($VERSION) and $OUT/Rane-Sixty-Installer-Mac-M1-M2-M3-M4.zip"
