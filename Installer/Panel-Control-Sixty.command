#!/bin/bash
clear
echo "=========================================================="
echo "   PANEL DE CONTROL RANE SERIE SIXTY                      "
echo "   Sixty-One, Sixty-Two, Sixty-Four, Sixty-Eight          "
echo "   Basado en los drivers Rane SL de pepelee (PPLEE)       "
echo "   Instagram: https://www.instagram.com/pepeleedj/        "
echo "=========================================================="
echo ""
echo "AVISO: este driver todavia no se ha probado con hardware."
echo ""
# La app Sixty Control Panel si esta instalada; si no, el estado en Terminal.
if [ -d "/Applications/Sixty Control Panel.app" ]; then
    open "/Applications/Sixty Control Panel.app"
    exit 0
elif [ -x "/usr/local/bin/sixtypanel" ]; then
    /usr/local/bin/sixtypanel status
else
    echo "La herramienta sixtypanel aun no esta instalada en /usr/local/bin/sixtypanel."
    echo "Ejecuta primero Instalar-Rane-Sixty.command o RaneSixty-macOS-Universal.pkg"
fi
echo ""
read -p "Pulsa ENTER para cerrar esta ventana..."
