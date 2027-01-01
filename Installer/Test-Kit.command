#!/bin/bash
# >>> ui-lang: the same in every end-user script; tools/check-package.sh (check 8) checks the
# copies are identical. UI_LANG comes from the environment: es when one of the download's Español/ commands runs
# this one, en otherwise, whatever the Mac's language (docs/LOCALISATION.md). msg EN ES prints the message in
# that language, with a newline, through wrap80.
# wrap80 prints what it reads in lines of 80 columns at most, the width of a new Terminal window: a longer line is
# broken at its spaces, and carries on under its own text, past a list's dash, a prompt's >>> or a result's DONE. A
# word is never cut: one longer than a line, as an address can be, has a line to itself. A "..." stays with the word
# before it. An accented letter counts as one column in any locale (awk in the C locale sees bytes: a letter's second
# and later ones aren't counted).
# keep TEXT, in a message: TEXT isn't broken at its own spaces, for a path or a command someone may copy.
[ "${UI_LANG:-}" = es ] || UI_LANG=en
export UI_LANG
wrap80() {
    LC_ALL=C awk '
        function cols(s) { gsub(/[\200-\277]/, "", s); return length(s) }
        function out(s) { gsub(/\037/, " ", s); print s }
        {
            match($0, /^ *((-|>>>|==|DONE|FAIL|SKIP) +)?/)
            lead = RLENGTH; line = substr($0, 1, lead); rest = substr($0, lead + 1); words = 0
            while (match(rest, /^ *[^ ]+( \.\.\.)?/)) {
                word = substr(rest, 1, RLENGTH); rest = substr(rest, RLENGTH + 1)
                if (words++ && cols(line word) > 80) {
                    out(line); sub(/^ +/, "", word)
                    line = lead + cols(word) > 80 ? "" : sprintf("%*s", lead, "")
                }
                line = line word
            }
            out(line rest)
        }'
}
# shellcheck disable=SC2329  # not every script calls each of these two
keep() { printf '%s' "$1" | tr ' ' '\037'; }
# shellcheck disable=SC2329
msg() {
    if [ "$UI_LANG" = es ]; then printf '%s\n' "$2"; else printf '%s\n' "$1"; fi | wrap80
}
# <<< ui-lang

clear 2>/dev/null || true   # no screen to clear (TERM=dumb or none: sudo from a script, ssh) is no reason to stop
echo "=========================================================="
msg "   RANE SIXTY-SERIES TEST KIT                             " \
    "   KIT DE PRUEBAS RANE SERIE SIXTY                        "
echo "=========================================================="
echo ""
msg "WARNING: Never test before a gig." \
    "AVISO: Nunca pruebes antes de una actuación."
msg "The test kit is guided: about 18 min on a Sixty-Four, without the optional steps." \
    "El kit de pruebas es guiado: unos 18 min en un Sixty-Four, sin los pasos opcionales."
msg "Run one of the two, not both: this kit's zip has the diagnostic in it." \
    "Ejecuta uno de los dos, no ambos: el zip de este kit ya incluye el diagnóstico."
msg "Keep the mixer's master, booth and headphone levels low." \
    "Mantén bajos el master, la cabina y los auriculares del mezclador."
msg "It plays quiet tones, asks you to do a few things (plug and unplug the mixer, move its controls, play a source) and asks a few questions. Its results zip includes the diagnostic: attach the zip to your model's test report on GitHub." \
    "Reproduce tonos suaves, te pide hacer algunas cosas (conectar y desconectar el mezclador, mover sus controles, reproducir una fuente) y te hace unas preguntas. Su zip de resultados incluye el diagnóstico: adjunta el zip al test report de tu modelo en GitHub."
msg "To report a problem only, run Diagnostic-Capture.command instead, for when something's wrong: no questions, one text file on your Desktop to attach to a Bug report." \
    "Para solo informar de un problema, ejecuta en su lugar Diagnostic-Capture.command, en la carpeta de arriba (en inglés), para cuando algo falla: sin preguntas, un archivo de texto en el Escritorio para adjuntar a un \"Bug report\"."
echo ""
# The kit in this download, beside this command, with the diagnostic it runs. macOS's quarantine on a downloaded
# program would stop it from running: Install.command clears it from the whole folder, and this clears it from the
# kit's folder, for a kit run before installing.
DIR=$(cd "$(dirname "$0")" && pwd)
if [ -x "$DIR/tools/kit/sixtykit" ]; then
    xattr -dr com.apple.quarantine "$DIR/tools/kit" 2>/dev/null || true
    # What a maintainer's validation leaves out of the run (tools/validate.sh writes the file); a download has none.
    set --
    [ ! -f "$DIR/tools/kit/leave-out" ] || set -- --leave-out "$DIR/tools/kit/leave-out"
    "$DIR/tools/kit/sixtykit" "$@"
else
    msg "The test kit isn't here: keep this command in the download's folder, beside its tools folder." \
        "El kit de pruebas no está aquí: deja este comando en la carpeta de la descarga, junto a su carpeta tools."
fi
echo ""
read -r -p "$(msg "Press Return to close this window..." "Pulsa Retorno para cerrar esta ventana...")" || true
