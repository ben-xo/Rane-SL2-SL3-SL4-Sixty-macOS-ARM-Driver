#!/bin/bash
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
PKG="$DIR/RaneSixty-macOS-Universal.pkg"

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
msg "   RANE SIXTY-SERIES DRIVER INSTALLER                     " \
    "   INSTALADOR DRIVER RANE SERIE SIXTY                     "
msg "   Sixty-One, Sixty-Two, Sixty-Four and Sixty-Eight       " \
    "   Sixty-One, Sixty-Two, Sixty-Four y Sixty-Eight         "
msg "   (Apple Silicon M1/M2/M3/M4 and Intel)                  " \
    "   (Apple Silicon M1/M2/M3/M4 e Intel)                    "
msg "   Built on the Rane SL drivers by pepelee (PPLEE)        " \
    "   Basado en los drivers Rane SL de pepelee (PPLEE)       "
msg "   Instagram: https://www.instagram.com/pepeleedj/        " \
    "   Instagram: https://www.instagram.com/pepeleedj/        "
echo "=========================================================="
echo ""
msg "WARNING: this driver has not been tested on hardware yet." \
    "AVISO: este driver todavia no se ha probado con hardware."
msg "No Sixty-series mixer has been available to test it on," \
    "No ha habido ningun mezclador de la serie Sixty con el que"
msg "so it may not work yet. If it doesn't work," \
    "probarlo, asi que puede que aun no funcione. Si no funciona,"
msg "Desinstalar-Rane-Sixty.command (uninstall) removes it." \
    "Desinstalar-Rane-Sixty.command lo elimina."
echo ""

if [ ! -f "$PKG" ]; then
    msg "Error: $PKG isn't in this folder." \
        "Error: No se encuentra $PKG en esta carpeta."
    read -p "$(msg "Press ENTER to quit..." "Pulsa ENTER para salir...")"
    exit 1
fi

msg "Removing macOS's quarantine block (Gatekeeper)..." \
    "Eliminando bloqueo de cuarentena de macOS (Gatekeeper)..."
xattr -cr "$DIR" 2>/dev/null || true

msg "Installing the Rane Sixty-series CoreAudio and MIDI driver and its libraries for Serato DJ..." \
    "Instalando el driver CoreAudio y MIDI de Rane serie Sixty y sus librerias para Serato DJ..."
msg "(It will ask for your Mac's login password)" \
    "(Te pedira la contrasena de inicio de sesion de tu Mac)"
echo ""
sudo installer -pkg "$PKG" -target /

echo ""
echo "=========================================================="
msg "   INSTALLATION COMPLETE                                  " \
    "   INSTALACION COMPLETADA                                 "
echo "=========================================================="
msg " - CoreAudio driver: /Library/Audio/Plug-Ins/HAL/SixtyDevice.driver" \
    " - Driver CoreAudio: /Library/Audio/Plug-Ins/HAL/SixtyDevice.driver"
msg " - MIDI driver: /Library/Audio/MIDI Drivers/SixtyMidiDriver.plugin" \
    " - Driver MIDI: /Library/Audio/MIDI Drivers/SixtyMidiDriver.plugin"
msg " - Serato DJ (2.5.5) libraries: SixtyOneApi, SixtyTwoApi and" \
    " - Librerias Serato DJ (2.5.5): SixtyOneApi, SixtyTwoApi y"
msg "   SIXTY-EIGHTApi.framework, in /Library/Frameworks" \
    "   SIXTY-EIGHTApi.framework, en /Library/Frameworks"
msg " - The audio engine (coreaudiod) and MIDI server (MIDIServer) were restarted." \
    " - Motor de audio (coreaudiod) y servidor MIDI (MIDIServer) recargados."
msg " - If Rane's original driver was installed, it has been removed." \
    " - Si estaba instalado el driver original de Rane, se ha eliminado."
msg " - No need to restart the Mac, except an Intel Mac that had" \
    " - No es necesario reiniciar el Mac, salvo en un Mac Intel que"
msg "   Rane's original driver loaded." \
    "   tuviera cargado el driver original de Rane."
echo ""
read -p "$(msg "Press ENTER to close this window..." "Pulsa ENTER para cerrar esta ventana...")"
