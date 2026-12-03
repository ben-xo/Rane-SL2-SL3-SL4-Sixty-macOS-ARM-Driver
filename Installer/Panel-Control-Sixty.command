#!/bin/bash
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
msg "   RANE SIXTY-SERIES CONTROL PANEL                        " \
    "   PANEL DE CONTROL RANE SERIE SIXTY                      "
msg "   Sixty-One, Sixty-Two, Sixty-Four and Sixty-Eight       " \
    "   Sixty-One, Sixty-Two, Sixty-Four y Sixty-Eight         "
msg "   Built on the Rane SL drivers by pepelee (PPLEE)        " \
    "   Basado en los drivers Rane SL de pepelee (PPLEE)       "
msg "   Instagram: https://www.instagram.com/pepeleedj/        " \
    "   Instagram: https://www.instagram.com/pepeleedj/        "
echo "=========================================================="
echo ""
msg "WARNING: this driver has not been tested on hardware yet." \
    "AVISO: este driver todavia no se ha probado con hardware."
echo ""
# The Sixty Control Panel app if it is installed; if not, the status in Terminal.
if [ -d "/Applications/Sixty Control Panel.app" ]; then
    open "/Applications/Sixty Control Panel.app"
    exit 0
elif [ -x "/usr/local/bin/sixtypanel" ]; then
    /usr/local/bin/sixtypanel status
else
    msg "The sixtypanel tool isn't installed yet at /usr/local/bin/sixtypanel." \
        "La herramienta sixtypanel aun no esta instalada en /usr/local/bin/sixtypanel."
    msg "Run Instalar-Rane-Sixty.command (install) or RaneSixty-macOS-Universal.pkg first." \
        "Ejecuta primero Instalar-Rane-Sixty.command o RaneSixty-macOS-Universal.pkg"
fi
echo ""
read -p "$(msg "Press ENTER to close this window..." "Pulsa ENTER para cerrar esta ventana...")"
