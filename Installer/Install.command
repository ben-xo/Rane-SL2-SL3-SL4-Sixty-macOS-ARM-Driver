#!/bin/bash
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
PKG="$DIR/RaneSixty-macOS-Universal.pkg"

# >>> ui-lang: the same in every end-user script that speaks Spanish; tools/check-package.sh (check 8) checks the
# copies are identical. UI_LANG comes from the environment: es when one of the download's Español/ commands runs
# this one, en otherwise, whatever the Mac's language (docs/LOCALISATION.md). msg EN ES prints the message in
# that language, with a newline.
[ "${UI_LANG:-}" = es ] || UI_LANG=en
export UI_LANG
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
msg "WARNING: this driver has been tested on one Sixty-Four only so far." \
    "AVISO: de momento este driver solo se ha probado con un Sixty-Four."
msg "On the Sixty-One, Sixty-Two and Sixty-Eight it may not work yet. If it doesn't work," \
    "Con el Sixty-One, el Sixty-Two y el Sixty-Eight puede que aún no funcione. Si no funciona,"
msg "Uninstall.command removes it." \
    "Desinstalar.command lo elimina."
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
    "Instalando el driver CoreAudio y MIDI de Rane serie Sixty y sus librerías para Serato DJ..."
msg "(Approve it when macOS asks: with your Mac's password or Touch ID.)" \
    "(Apruébalo cuando macOS lo pida: con la contraseña de tu Mac o con Touch ID.)"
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
    " - Librerías Serato DJ (2.5.5): SixtyOneApi, SixtyTwoApi y"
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
read -p "$(msg "Press ENTER to close this window..." "Pulsa ENTER para cerrar esta ventana...")" || true
