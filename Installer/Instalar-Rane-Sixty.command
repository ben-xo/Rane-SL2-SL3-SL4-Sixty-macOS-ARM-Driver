#!/bin/bash
set -e
DIR="$(cd "$(dirname "$0")" && pwd)"
PKG="$DIR/RaneSixty-macOS-Universal.pkg"

clear
echo "=========================================================="
echo "   INSTALADOR DRIVER RANE SERIE SIXTY                     "
echo "   Sixty-One, Sixty-Two, Sixty-Four, Sixty-Eight          "
echo "   (Apple Silicon M1/M2/M3/M4 e Intel)                    "
echo "   Basado en los drivers Rane SL de pepelee (PPLEE)       "
echo "   Instagram: https://www.instagram.com/pepeleedj/        "
echo "=========================================================="
echo ""
echo "AVISO: este driver todavia no se ha probado con hardware."
echo "No ha habido ningun mezclador de la serie Sixty con el que"
echo "probarlo, asi que puede que aun no funcione. Si no funciona,"
echo "Desinstalar-Rane-Sixty.command lo elimina."
echo ""

if [ ! -f "$PKG" ]; then
    echo "Error: No se encuentra $PKG en esta carpeta."
    read -p "Pulsa ENTER para salir..."
    exit 1
fi

echo "Eliminando bloqueo de cuarentena de macOS (Gatekeeper)..."
xattr -cr "$DIR" 2>/dev/null || true

echo "Instalando el driver CoreAudio y MIDI de Rane serie Sixty y sus librerias para Serato DJ..."
echo "(Te pedira la contrasena de inicio de sesion de tu Mac)"
echo ""
sudo installer -pkg "$PKG" -target /

echo ""
echo "=========================================================="
echo "   INSTALACION COMPLETADA                                 "
echo "=========================================================="
echo " - Driver CoreAudio: /Library/Audio/Plug-Ins/HAL/SixtyDevice.driver"
echo " - Driver MIDI: /Library/Audio/MIDI Drivers/SixtyMidiDriver.plugin"
echo " - Librerias Serato DJ (2.5.5): SixtyOneApi, SixtyTwoApi y"
echo "   SIXTY-EIGHTApi.framework, en /Library/Frameworks"
echo " - Motor de audio (coreaudiod) y servidor MIDI (MIDIServer) recargados."
echo " - Si estaba instalado el driver original de Rane, se ha eliminado."
echo " - No es necesario reiniciar el Mac, salvo en un Mac Intel que"
echo "   tuviera cargado el driver original de Rane."
echo ""
read -p "Pulsa ENTER para cerrar esta ventana..."
