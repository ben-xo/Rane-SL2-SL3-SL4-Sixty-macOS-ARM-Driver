#!/bin/bash
# sixtydiag [--out DIR] [--stdout] [--simulate MODEL] | --help — the Rane Sixty-series diagnostic
# (docs/COMMUNITY-TESTING.md, section 1): one plain-text file, rane-sixty-diagnostic-<date>-<time>.txt, on the
# Desktop, for a tester to read and attach to a GitHub issue. Installed as /usr/local/bin/sixtydiag, and run
# by Diagnostic-Capture.command (from the download, so it also works before installing).
#
# It needs no sudo, and sends the mixer nothing but the read-only queries sixtydump makes (through sixtydump).
# It collects, first, the firmware the mixer reports (its model, whether it runs its firmware or its updater,
# from bcdDevice, and the version and build stamp it answers to 0x01, through sixtydump, with Rane's last
# release for the model); then macOS, Apple silicon or Intel, the Mac's model identifier; this driver's version and which of
# its files and of Rane's own Sixty components are installed; for the Sixty-series USB devices only (vendor
# 0x1cc5): product ID, bcdDevice, strings, link speed and their interfaces; sixtypanel status and channels;
# sixtydump; the driver's CoreAudio and CoreMIDI devices (sixtykit --probe); the driver's log for the last 30
# minutes (subsystem com.rane.sixty only); Serato DJ Pro's version; and, for SYS-08, Rane's MIDI plug-ins and
# MIDIServer's architectures.
# It never collects user or host names, anything from the home folder (paths become ~), serial numbers
# (the mixer's is only "RH.01.00" or "other"), other devices' names, network details, or any app's files.
#
#   --out DIR         write the file in DIR (default: the Desktop)
#   --stdout          print the report instead of writing a file
#   --simulate MODEL  canned answers in place of every probe (sixty-one, sixty-two, sixty-four, sixty-eight):
#                     nothing on this Mac is read but the names it must keep out. For make kittest.
#
# Not yet run with a mixer: no Sixty-series mixer has been available.
set -uo pipefail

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

VERSION=@VERSION@
# The package stamps its version in; run from a checkout, it is VERSION's.
case $VERSION in @*@) VERSION=$(tr -d '[:space:]' < "$(dirname "$0")/../VERSION" 2>/dev/null || echo unknown) ;; esac
OUTDIR="$HOME/Desktop"
TO_STDOUT=0
SIM=
while [ $# -gt 0 ]; do
    case "$1" in
        --out) [ $# -ge 2 ] || { msg "sixtydiag: --out needs a folder" "sixtydiag: --out necesita una carpeta"; exit 2; }; OUTDIR=$2; shift ;;
        --stdout) TO_STDOUT=1 ;;
        --simulate)
            [ $# -ge 2 ] || { msg "sixtydiag: --simulate needs a model" "sixtydiag: --simulate necesita un modelo"; exit 2; }
            SIM=$2; shift
            case "$SIM" in sixty-one | sixty-two | sixty-four | sixty-eight) ;; *)
                msg "sixtydiag: --simulate takes sixty-one, sixty-two, sixty-four or sixty-eight" \
                    "sixtydiag: --simulate admite sixty-one, sixty-two, sixty-four o sixty-eight"; exit 2 ;; esac ;;
        --help | -h) sed -n '2,/^set -uo pipefail$/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) msg "usage: sixtydiag [--out DIR] [--stdout] [--simulate MODEL] | --help" \
               "uso: sixtydiag [--out CARPETA] [--stdout] [--simulate MODELO] | --help"; exit 2 ;;
    esac
    shift
done

# The Sixty-series product IDs, running and alternate (plugin/SixtyModels.h), in decimal as ioreg prints them.
SIXTY_PIDS=" 17 18 9 10 23 4 5 "
TOOLS=/usr/local/bin

# ---------------------------------------------------------------------------- the probes
# Each prints its part of the report. --simulate replaces them all (below), so a simulated report reads
# nothing from this Mac.

probe_mac() {
    printf 'macos: %s\n' "$(sw_vers -productVersion 2>/dev/null)"
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then printf 'arch: Apple silicon\n'; else printf 'arch: Intel\n'; fi
    printf 'mac_model: %s\n' "$(sysctl -n hw.model 2>/dev/null)"
}

# This driver's files, and Rane's own Sixty components (what the package's preinstall removes).
probe_installed() {
    local drv=/Library/Audio/Plug-Ins/HAL/SixtyDevice.driver/Contents/Info.plist p
    if [ -f "$drv" ]; then
        printf 'driver_installed: yes\ndriver_version: %s\n' "$(plutil -extract CFBundleVersion raw -o - "$drv" 2>/dev/null)"
    else
        printf 'driver_installed: no\n'
    fi
    for p in "/Library/Audio/Plug-Ins/HAL/SixtyDevice.driver" "/Library/Audio/MIDI Drivers/SixtyMidiDriver.plugin" \
             "/Library/Frameworks/SixtyOneApi.framework" "/Library/Frameworks/SixtyTwoApi.framework" \
             "/Library/Frameworks/SIXTY-EIGHTApi.framework" "/Library/Extensions/SixtyOne.10.9.kext" \
             "/Library/Extensions/SixtyTwo.10.9.kext" "/Library/Extensions/SixtyFour.10.9.kext" \
             "/Library/Extensions/SIXTY-EIGHT.10.9.kext" "/Applications/Sixty Control Panel.app" \
             "$TOOLS/sixtypanel" "$TOOLS/sixtydump" "$TOOLS/sixtyflash" "$TOOLS/sixtydiag" "$TOOLS/sixtykit"; do
        [ -e "$p" ] && printf '  present: %s\n' "$p"
    done
    printf "Rane's own Sixty components:\n"
    for p in "/Library/Frameworks/SixtyFourApi.framework" \
             "/Library/Audio/MIDI Drivers/SixtyOneMidiDriver.plugin" "/Library/Audio/MIDI Drivers/SixtyTwoMidiDriver.plugin" \
             "/Library/Audio/MIDI Drivers/SixtyFourMidiDriver.plugin" "/Library/Audio/MIDI Drivers/SixtyEightMidiDriver.plugin" \
             "/Library/PreferencePanes/Sixty-One Audio Control Panel.prefPane" "/Library/PreferencePanes/Sixty-Two Audio Control Panel.prefPane" \
             "/Library/PreferencePanes/Sixty-Four Audio Control Panel.prefPane" "/Library/PreferencePanes/SIXTY-EIGHT Audio Control Panel.prefPane" \
             "/Library/LaunchDaemons/com.rane.sixtyone.daemon.plist" "/Library/LaunchDaemons/com.rane.sixtytwo.daemon.plist" \
             "/Library/LaunchDaemons/com.rane.sixtyfour.daemon.plist" "/Library/LaunchDaemons/com.rane.sixtyeight.daemon.plist"; do
        [ -e "$p" ] && printf '  present: %s\n' "$p"
    done
    return 0
}

# The Sixty-series USB devices and their interfaces, from the registry (read only), the listed keys only.
# The serial becomes RH.01.00 or other.
probe_usb() {
    local cls
    for cls in IOUSBHostDevice IOUSBHostInterface; do
        ioreg -r -c "$cls" -l -w0 -d1 2>/dev/null | awk -v pids="$SIXTY_PIDS" -v cls="$cls" '
            function flush() {
                if (vendor == 7365 && index(pids, " " product " ")) { print "  " cls ":"; printf "%s", keep }
                vendor = 0; product = -1; keep = ""
            }
            /^\+-o / { flush(); next }
            {
                line = $0; sub(/^[ |]*/, "", line)
                if (line ~ /^"idVendor" = /) { vendor = line; sub(/.* = /, "", vendor) }
                if (line ~ /^"idProduct" = /) { product = line; sub(/.* = /, "", product) }
                if (line ~ /^"(kUSBSerialNumberString|USB Serial Number)" = /) {
                    v = line; sub(/^[^=]*= /, "", v)
                    line = substr(line, 1, index(line, "=") + 1) (v == "\"RH.01.00\"" ? "\"RH.01.00\"" : "\"other\"")
                }
                if (line ~ /^"(idVendor|idProduct|bcdDevice|kUSBProductString|USB Product Name|kUSBVendorString|USB Vendor Name|kUSBSerialNumberString|USB Serial Number|Device Speed|UsbLinkSpeed|bNumConfigurations|kUSBCurrentConfiguration|bInterfaceNumber|bAlternateSetting|bInterfaceClass|bInterfaceSubClass|bInterfaceProtocol|bNumEndpoints|kUSBString)" = /)
                    keep = keep "    " line "\n"
            }
            END { flush() }'
    done
    return 0
}

probe_panel() {
    if [ -x "$TOOLS/sixtypanel" ]; then
        "$TOOLS/sixtypanel" status 2>&1 | sed -E -e 's/^(  Serial Number : )(RH\.01\.00|N\/A)$/\1\2/' -e t -e 's/^(  Serial Number : ).*/\1other/'
        "$TOOLS/sixtypanel" channels 2>&1
    else
        printf 'sixtypanel: not installed\n'
    fi
}

probe_dump() {
    if [ -x "$TOOLS/sixtydump" ]; then "$TOOLS/sixtydump" 2>&1; else printf 'sixtydump: not installed\n'; fi
}

# The firmware, first in the report, from sixtydump's output ($DUMP): the mixer's line (model, product ID,
# bcdDevice: running firmware or its updater) and every version it answered (0x01: the firmware's, or in the
# updater the updater's own), with Rane's last for the model. 0x01 is the one version query the mixers have:
# the USB (FX2), DSP and FPGA code are sections of the same image [read: docs/SIXTY-COMMANDS.md]. sixtydump
# reads it through the driver, so before the driver is installed only the registry's bcdDevice is known.
probe_firmware() {
    local lines bcd
    lines=$(printf '%s\n' "$DUMP" | grep -E '^[A-Za-z-]+ +1cc5:|^firmware version|^updater version' || true)
    if [ -n "$lines" ]; then
        printf '%s\n' "$lines"
    else
        printf 'firmware version: not read (%s)\n' "$(printf '%s\n' "$DUMP" | head -n 1)"
        bcd=$(probe_usb | sed -nE 's/^ *"bcdDevice" = ([0-9]+)$/\1/p' | while read -r b; do
            case $b in (256) printf '0x0100 (running firmware) ' ;; (39168) printf '0x9900 (firmware updater) ' ;; (*) printf '%s ' "$b" ;; esac; done)
        printf 'bcdDevice (registry): %s\n' "${bcd:-no Sixty-series mixer on USB}"
    fi
}

# The driver's audio and MIDI devices: names, rate, channels, latency and safety offsets; endpoints and
# whether online; the Mac's other devices only counted. sixtykit sends the mixer nothing for this.
probe_devices() {
    if [ -x "$TOOLS/sixtykit" ]; then "$TOOLS/sixtykit" --probe 2>&1 | grep -v 'unique_id'; else printf 'sixtykit: not installed\n'; fi
}

probe_log() {
    /usr/bin/log show --last 30m --style compact --predicate 'subsystem == "com.rane.sixty"' 2>/dev/null | tail -n 2000
}

probe_serato() {
    local p="/Applications/Serato DJ Pro.app/Contents/Info.plist"
    if [ -f "$p" ]; then printf 'serato_dj_pro: %s\n' "$(plutil -extract CFBundleShortVersionString raw -o - "$p" 2>/dev/null)"
    else printf 'serato_dj_pro: not installed\n'; fi
}

# SYS-08: can MIDIServer load Rane's x86_64-only MIDI plug-ins? Their architectures and MIDIServer's, whether
# CoreMIDI lists a Rane Sixty device (only with sixtykit installed), and MIDIServer's log lines that name one.
probe_sys08() {
    local p n found=0 ms
    for n in SixtyOneMidiDriver SixtyTwoMidiDriver SixtyFourMidiDriver SixtyEightMidiDriver; do
        p="/Library/Audio/MIDI Drivers/$n.plugin/Contents/MacOS/$n"
        if [ -f "$p" ]; then printf '%s.plugin: %s\n' "$n" "$(lipo -archs "$p" 2>/dev/null)"; found=1; fi
    done
    [ $found = 1 ] || printf "Rane's MIDI plug-ins: none installed\n"
    ms=$(find /System/Library/Frameworks/CoreMIDI.framework -name MIDIServer -type f 2>/dev/null | head -1)
    printf 'midiserver: %s\n' "${ms:+$(lipo -archs "$ms" 2>/dev/null)}"
    if [ -x "$TOOLS/sixtykit" ]; then
        if "$TOOLS/sixtykit" --probe 2>/dev/null | grep -q '^  manufacturer: Rane$'; then
            printf 'coremidi_lists_rane_device: yes\n'
        else
            printf 'coremidi_lists_rane_device: no\n'
        fi
    else
        printf 'coremidi_lists_rane_device: not known (sixtykit not installed)\n'
    fi
    /usr/bin/log show --last 30m --style compact --predicate 'process == "MIDIServer"' 2>/dev/null \
        | grep -E 'Sixty(One|Two|Four|Eight)MidiDriver' | tail -n 50
    return 0
}

# What must never reach the report: the home folder, user and host names, the Mac's serial and UUID.
private_strings() {
    printf '%s\n' "$(id -un)" "$(id -F 2>/dev/null)" "$(hostname)" "$(hostname -s)"
    id -F 2>/dev/null | tr ' ' '\n'
    scutil --get ComputerName 2>/dev/null
    scutil --get LocalHostName 2>/dev/null
    ioreg -rd1 -c IOPlatformExpertDevice 2>/dev/null | sed -nE 's/.*"IOPlatform(SerialNumber|UUID)" = "([^"]+)".*/\2/p'
}

if [ -n "$SIM" ]; then
    # Canned answers, as a mixer of that model would give them [inferred]; nothing here reads this Mac, except
    # the names to keep out (private_strings), which a planted log line checks.
    case "$SIM" in
        sixty-one) S_PID=17; S_PROD="Rane SIXTY-ONE"; S_NAME=Sixty-One; S_FW="1.20" ;;
        sixty-two) S_PID=9; S_PROD="Rane SIXTY-TWO"; S_NAME=Sixty-Two; S_FW="2.53" ;;
        sixty-four) S_PID=23; S_PROD="Rane Sixty-Four"; S_NAME=Sixty-Four; S_FW="1.11" ;;
        sixty-eight) S_PID=4; S_PROD="Rane SIXTY-EIGHT"; S_NAME=Sixty-Eight; S_FW="1.40" ;;
    esac
    probe_mac() { printf 'macos: 27.0.1\narch: Apple silicon\nmac_model: Mac14,2\n'; }
    probe_installed() { printf 'driver_installed: yes\ndriver_version: %s\n  present: /usr/local/bin/sixtykit\n' "$VERSION"; printf "Rane's own Sixty components:\n"; }
    probe_usb() {
        printf '  IOUSBHostDevice:\n    "idProduct" = %s\n    "idVendor" = 7365\n    "bcdDevice" = 256\n    "kUSBProductString" = "%s"\n    "kUSBSerialNumberString" = "RH.01.00"\n    "Device Speed" = 2\n' "$S_PID" "$S_PROD"
        printf '  IOUSBHostInterface:\n    "bInterfaceNumber" = 3\n    "bInterfaceClass" = 3\n    "bNumEndpoints" = 2\n'
    }
    probe_panel() { printf '  Model         : %s\n  Firmware Ver  : %s\n  Serial Number : RH.01.00\n  USB Port      : A\n' "$S_PROD" "$S_FW"; }
    probe_dump() { printf '%-17s 1cc5:%04x, bcdDevice 0x0100 (running firmware)\nfirmware version  %s (build stamp 5f1e2210); Rane'"'"'s 2.0.0b3 driver carries %s\n' \
                          "$S_NAME" "$S_PID" "$S_FW" "$S_FW"; }
    probe_devices() { printf 'driver_device: yes (product ID 0x%04x)\naudio_device:\n  rate: 48000\nmidi_device:\n  manufacturer: Rane\n  other_devices: 2\n' "$S_PID"; }
    probe_log() { printf '2026-12-03 10:00:00.000 Df coreaudiod[123:456] [com.rane.sixty:HAL] %s USB connected\n' "$S_PROD"
                  printf '2026-12-03 10:00:01.000 Df MIDIServer[124:457] [com.rane.sixty:MIDI] read from %s/Library on %s for %s\n' "$HOME" "$(hostname -s)" "$(id -un)"; }
    probe_serato() { printf 'serato_dj_pro: 2.5.5\n'; }
    probe_sys08() { printf "Rane's MIDI plug-ins: none installed\nmidiserver: arm64e\ncoremidi_lists_rane_device: yes\n"; }
fi

# ---------------------------------------------------------------------------- the report

# Each word to keep out, as a sed pattern matching it as a whole word; the home folder and /Users/<name>
# become ~ first.
scrub() {
    local s pat args=()
    args+=(-e "s#$(printf '%s' "$HOME" | sed 's/[][\.*^$/#+?(){}|]/\\&/g')#~#g" -e 's#/Users/[^/ "]*#~#g')
    while IFS= read -r s; do
        [ ${#s} -ge 3 ] || continue
        pat=$(printf '%s' "$s" | sed 's/[][\.*^$/#+?(){}|]/\\&/g')
        args+=(-e "s#[[:<:]]${pat}[[:>:]]#<private>#g")
    done < <(private_strings | sort -u)
    sed -E "${args[@]}"
}

print_dump() { printf '%s\n' "$DUMP"; }

section() {   # <title> <probe>
    printf '\n== %s\n' "$1"
    "$2"
}

report() {
    printf 'Rane Sixty-series diagnostic%s\n' "${SIM:+ (SIMULATED: $SIM, no mixer)}"
    printf 'sixtydiag_version: %s\ndate: %s\n' "$VERSION" "$(date '+%Y-%m-%d %H:%M')"
    # sixtydump runs once: its output gives the firmware section and its own.
    DUMP=$(probe_dump)
    section "Firmware (read-only: bcdDevice, and 0x01 through the driver)" probe_firmware
    section "The Mac" probe_mac
    section "Installed" probe_installed
    section "Sixty-series USB devices (registry)" probe_usb
    section "sixtypanel" probe_panel
    section "sixtydump" print_dump
    section "The driver's audio and MIDI devices" probe_devices
    section "Serato DJ Pro" probe_serato
    section "Rane's MIDI plug-ins (SYS-08)" probe_sys08
    section "The driver's log, last 30 minutes" probe_log
    printf '\n== end\n'
}

if [ $TO_STDOUT = 1 ]; then
    report | scrub
    exit 0
fi
mkdir -p "$OUTDIR" || exit 1
REPORT="$OUTDIR/rane-sixty-diagnostic-$(date '+%Y-%m-%d-%H%M%S').txt"
msg "Collecting the diagnostic (this takes a few seconds)..." "Recogiendo el diagnóstico (tarda unos segundos)..."
report | scrub > "$REPORT"
msg "Written: $REPORT" "Escrito: $REPORT"
msg "Read it, then drag it into your GitHub issue." "Léelo, y después arrástralo a tu issue de GitHub."
[ -z "$SIM" ] && open -t "$REPORT" 2>/dev/null
exit 0
