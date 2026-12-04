#!/bin/bash
set -e

# >>> ui-lang: copied verbatim into every end-user script; tools/check-package.sh compares each copy with
# tools/ui-lang.sh. UI_LANG is the first of the user's preferred languages (System Settings > General >
# Language & Region) that the installer has pages in: es for Spanish (es, es-ES, es-419...), en for English,
# and en if neither is in the list. Installer.app chooses the package's pages the same way, so the scripts
# and the installer always agree (docs/LOCALISATION.md, section 1).
# msg EN ES prints the message in that language, with a newline.
ui_lang() {
    local lang
    # defaults prints the list as "(", then one entry a line ('    "es-419",'), then ")": the entries in order.
    while read -r lang; do
        lang=${lang//[\",]/}
        case "$lang" in
            es | es-* | es_*) echo es; return ;;
            en | en-* | en_*) echo en; return ;;
        esac
    done < <(defaults read -g AppleLanguages 2>/dev/null | sed '1d;$d')
    echo en
}
UI_LANG=$(ui_lang)
msg() {
    if [ "$UI_LANG" = es ]; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi
}
# <<< ui-lang

clear 2>/dev/null || true   # no screen to clear (TERM=dumb or none: sudo from a script, ssh) is no reason to stop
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
msg "the sixtypanel, sixtydump, sixtyflash, sixtydiag and sixtykit tools (and sixtysim, from a debug" \
    "las utilidades sixtypanel, sixtydump, sixtyflash, sixtydiag y sixtykit (y sixtysim, de un paquete de"
msg "run-through package), and the firmware images installed for sixtyflash." \
    "depuracion), y las imagenes de firmware instaladas para sixtyflash."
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
sudo rm -f "/usr/local/bin/sixtydiag" "/usr/local/bin/sixtykit" "/usr/local/bin/sixtysim"
sudo rm -rf "/Library/Audio/Plug-Ins/HAL/SixtyDevice.firmware"
sudo pkgutil --forget io.github.ben-xo.ranesixty.driver >/dev/null 2>&1 || true
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod >/dev/null 2>&1 || sudo killall coreaudiod >/dev/null 2>&1 || true
# AirPlayXPCHelper with it: one that was running before can loop re-registering with the new coreaudiod, keeping
# coreaudiod busy and every app that uses audio slow. launchd starts it again; it ignores SIGTERM.
sudo killall -9 AirPlayXPCHelper >/dev/null 2>&1 || true
# MIDIServer runs once for each logged-in user; as root, this stops every user's, so none keeps the MIDI
# driver loaded. launchd starts it again when an app next uses MIDI.
sudo killall MIDIServer >/dev/null 2>&1 || true

echo ""
msg "The Rane Sixty-series driver has been uninstalled." \
    "Driver Rane serie Sixty desinstalado correctamente."
echo ""
read -p "$(msg "Press ENTER to close this window..." "Pulsa ENTER para cerrar esta ventana...")"
