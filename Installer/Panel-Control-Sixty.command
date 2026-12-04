#!/bin/bash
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
    "AVISO: este driver todavía no se ha probado con hardware."
echo ""
# The Sixty Control Panel app if it is installed; if not, the status in Terminal.
if [ -d "/Applications/Sixty Control Panel.app" ]; then
    open "/Applications/Sixty Control Panel.app"
    exit 0
elif [ -x "/usr/local/bin/sixtypanel" ]; then
    /usr/local/bin/sixtypanel status
else
    msg "The sixtypanel tool isn't installed yet at /usr/local/bin/sixtypanel." \
        "La herramienta sixtypanel aún no está instalada en /usr/local/bin/sixtypanel."
    msg "Run Instalar-Rane-Sixty.command (install) or RaneSixty-macOS-Universal.pkg first." \
        "Ejecuta primero Instalar-Rane-Sixty.command o RaneSixty-macOS-Universal.pkg"
fi
echo ""
read -p "$(msg "Press ENTER to close this window..." "Pulsa ENTER para cerrar esta ventana...")"
