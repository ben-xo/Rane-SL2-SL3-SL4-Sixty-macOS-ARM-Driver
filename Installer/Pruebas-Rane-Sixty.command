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

clear
echo "=========================================================="
msg "   RANE SIXTY-SERIES TEST KIT                             " \
    "   KIT DE PRUEBAS RANE SERIE SIXTY                        "
echo "=========================================================="
echo ""
msg "WARNING: this driver has not been tested on hardware yet. Never test before a gig." \
    "AVISO: este driver todavia no se ha probado con hardware. Nunca lo pruebes antes de una actuacion."
msg "The kit checks the driver step by step and asks you to do a few things: plug and unplug the mixer," \
    "El kit comprueba el driver paso a paso y te pide hacer algunas cosas: conectar y desconectar el mezclador,"
msg "move its controls, play a source. It takes 30 to 60 minutes; every step can be skipped." \
    "mover sus controles, reproducir una fuente. Tarda de 30 a 60 minutos; cada paso se puede saltar."
msg "Keep the master, booth and headphone levels down: the kit plays quiet test tones." \
    "Manten bajos el master, la cabina y los auriculares: el kit toca tonos de prueba suaves."
echo ""
if [ -x /usr/local/bin/sixtykit ]; then
    /usr/local/bin/sixtykit
else
    msg "The test kit isn't installed yet: run Instalar-Rane-Sixty.command (install) first." \
        "El kit de pruebas aun no esta instalado: ejecuta primero Instalar-Rane-Sixty.command."
fi
echo ""
read -p "$(msg "Press ENTER to close this window..." "Pulsa ENTER para cerrar esta ventana...")"
