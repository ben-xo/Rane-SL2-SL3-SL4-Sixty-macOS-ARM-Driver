#!/bin/bash
set -e

clear
echo "=========================================================="
echo "   DESINSTALADOR DRIVER RANE SERIE SIXTY                  "
echo "=========================================================="
echo ""
echo "Se eliminaran el driver SixtyDevice.driver, el driver MIDI SixtyMidiDriver.plugin,"
echo "SixtyOneApi, SixtyTwoApi y SIXTY-EIGHTApi.framework, las extensiones vacias"
echo "que Serato DJ Pro 2.5.5 busca en /Library/Extensions, la app Sixty Control Panel,"
echo "las utilidades sixtypanel, sixtydump y sixtyflash, y las imagenes de firmware"
echo "instaladas para sixtyflash."
echo "(Te pedira la contrasena de inicio de sesion de tu Mac)"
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
echo "Driver Rane serie Sixty desinstalado correctamente."
echo ""
read -p "Pulsa ENTER para cerrar esta ventana..."
