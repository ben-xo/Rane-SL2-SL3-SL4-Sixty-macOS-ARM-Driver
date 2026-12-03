#!/bin/bash
set -e

# >>> ui-lang: copied verbatim into every end-user script; tools/check-package.sh compares each copy with
# tools/ui-lang.sh. UI_LANG is es when the first of the user's preferred languages (System Settings >
# General > Language & Region) is Spanish (es, es-ES, es-419...), and en for any other language or none.
# msg EN ES prints the message in that language, with a newline.
ui_lang() {
    local first
    # defaults prints the list as "(", then one entry a line ('    "es-419",'): take the second line, bare.
    first=$(defaults read -g AppleLanguages 2>/dev/null | sed -n '2{s/[[:space:]",]//g;p;}') || first=
    case "$first" in
        es | es-* | es_*) echo es ;;
        *) echo en ;;
    esac
}
UI_LANG=$(ui_lang)
msg() {
    if [ "$UI_LANG" = es ]; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi
}
# <<< ui-lang

clear
echo "=========================================================="
msg "   RANE SIXTY-SERIES DRIVER UNINSTALLER                   " \
    "   DESINSTALADOR DRIVER RANE SERIE SIXTY                  "
echo "=========================================================="
echo ""
msg "This removes the SixtyDevice.driver driver, the SixtyMidiDriver.plugin MIDI driver," \
    "Se eliminaran el driver SixtyDevice.driver, el driver MIDI SixtyMidiDriver.plugin,"
msg "SixtyOneApi, SixtyTwoApi and SIXTY-EIGHTApi.framework, the empty extensions" \
    "SixtyOneApi, SixtyTwoApi y SIXTY-EIGHTApi.framework, las extensiones vacias"
msg "Serato DJ Pro 2.5.5 looks for in /Library/Extensions, the Sixty Control Panel app," \
    "que Serato DJ Pro 2.5.5 busca en /Library/Extensions, la app Sixty Control Panel,"
msg "the sixtypanel, sixtydump and sixtyflash tools, and the firmware images" \
    "las utilidades sixtypanel, sixtydump y sixtyflash, y las imagenes de firmware"
msg "installed for sixtyflash." \
    "instaladas para sixtyflash."
msg "(It will ask for your Mac's login password)" \
    "(Te pedira la contrasena de inicio de sesion de tu Mac)"
echo ""

sudo rm -rf "/Library/Audio/Plug-Ins/HAL/SixtyDevice.driver"
sudo rm -rf "/Library/Audio/MIDI Drivers/SixtyMidiDriver.plugin"
sudo rm -rf "/Library/Frameworks/SixtyOneApi.framework"
sudo rm -rf "/Library/Frameworks/SixtyTwoApi.framework"
sudo rm -rf "/Library/Frameworks/SIXTY-EIGHTApi.framework"
sudo rm -rf "/Library/Extensions/SixtyOne.10.9.kext"
sudo rm -rf "/Library/Extensions/SixtyTwo.10.9.kext"
sudo rm -rf "/Library/Extensions/SixtyFour.10.9.kext"
sudo rm -rf "/Library/Extensions/SIXTY-EIGHT.10.9.kext"
sudo rm -rf "/Applications/Sixty Control Panel.app"
sudo rm -f "/usr/local/bin/sixtypanel" "/usr/local/bin/sixtydump" "/usr/local/bin/sixtyflash"
sudo rm -rf "/Library/Audio/Plug-Ins/HAL/SixtyDevice.firmware"
sudo pkgutil --forget io.github.ben-xo.ranesixty.driver >/dev/null 2>&1 || true
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod >/dev/null 2>&1 || sudo killall coreaudiod >/dev/null 2>&1 || true
# MIDIServer runs once for each logged-in user; as root, this stops every user's, so none keeps the MIDI
# driver loaded. launchd starts it again when an app next uses MIDI.
sudo killall MIDIServer >/dev/null 2>&1 || true

echo ""
msg "The Rane Sixty-series driver has been uninstalled." \
    "Driver Rane serie Sixty desinstalado correctamente."
echo ""
read -p "$(msg "Press ENTER to close this window..." "Pulsa ENTER para cerrar esta ventana...")"
