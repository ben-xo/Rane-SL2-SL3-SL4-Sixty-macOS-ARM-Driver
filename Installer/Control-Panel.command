#!/bin/bash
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
msg "WARNING: this driver has been tested on one Sixty-Four only so far." \
    "AVISO: de momento este driver solo se ha probado con un Sixty-Four."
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
    msg "Run Install.command or RaneSixty-macOS-Universal.pkg first." \
        "Ejecuta primero Instalar.command o RaneSixty-macOS-Universal.pkg."
fi
echo ""
read -p "$(msg "Press ENTER to close this window..." "Pulsa ENTER para cerrar esta ventana...")" || true
