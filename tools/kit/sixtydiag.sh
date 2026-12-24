#!/bin/bash
# sixtydiag [--out DIR] [--stdout] [--simulate MODEL] | --help — the Rane Sixty-series diagnostic
# (docs/COMMUNITY-TESTING.md, section 1): one plain-text file, rane-sixty-diagnostic-<date>-<time>.txt, on the
# Desktop, for a tester to read and attach to a GitHub issue. In the download's tools/kit, beside the test kit,
# which runs it; and run by Diagnostic-Capture.command. It works before installing too.
#
# It needs no sudo, and sends the mixer nothing but the read-only queries sixtydump makes (through sixtydump).
# It collects, first, the firmware the mixer reports (its model, whether it runs its firmware or its updater,
# from bcdDevice, and the version and build stamp it answers to 0x01, through sixtydump, with Rane's last
# release for the model); then macOS, Apple silicon or Intel, the Mac's model identifier; this driver's version and which of
# its files and of Rane's own Sixty components are installed; for the Sixty-series USB devices only (vendor
# 0x1cc5): product ID, bcdDevice, strings, link speed and their interfaces; the USB path to each (the hubs
# between it and the Mac, by vendor and product ID and speed, and the location IDs); sixtypanel status and
# channels; sixtydump; the driver's CoreAudio and CoreMIDI devices (the kit's --probe); the process that hosts
# the driver, and that process's errors and sandbox refusals; the driver's log for the last 24 hours
# (subsystem com.rane.sixty only); every copy of Serato DJ Pro, by bundle ID, with its version; and, for
# SYS-08, Rane's MIDI plug-ins and MIDIServer's architectures.
# It never collects user or host names, anything from the home folder (paths become ~), serial numbers
# (the mixer's is only "RH.01.00" or "other"), other devices' names (a hub is given by its IDs), other
# drivers' names (their hosts are only counted), network details, or any app's files.
#
#   --out DIR         write the file in DIR (default: the Desktop)
#   --stdout          print the report instead of writing a file
#   --simulate MODEL  canned answers in place of every probe (sixty-one, sixty-two, sixty-four, sixty-eight):
#                     nothing on this Mac is read but the names it must keep out. For make kittest.
#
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

HERE=$(cd "$(dirname "$0")" && pwd)
VERSION=@VERSION@
# The package stamps its version in; run from a checkout, it is VERSION's.
case $VERSION in @*@) VERSION=$(tr -d '[:space:]' < "$HERE/../../VERSION" 2>/dev/null || echo unknown) ;; esac
# The test kit, sixtykit: beside this script in the download, or at a checkout's top, where make kit builds it.
KIT=$HERE/sixtykit
[ -x "$KIT" ] || KIT=$HERE/../../sixtykit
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
# The serial becomes RH.01.00 or other. Each is asked for by its modern name and by its older one, with the class of what
# came back: on an Intel Mac the older name gives a separate entry, which the driver can't open.
probe_usb() {
    local cls
    for cls in IOUSBHostDevice IOUSBHostInterface IOUSBDevice IOUSBInterface; do
        ioreg -r -c "$cls" -l -w0 -d1 2>/dev/null | awk -v pids="$SIXTY_PIDS" -v cls="$cls" '
            function flush() {
                if (vendor == 7365 && index(pids, " " product " ")) { print "  " cls (is == cls ? "" : " (its class: " is ")") ":"; printf "%s", keep }
                vendor = 0; product = -1; keep = ""
            }
            /^\+-o / { flush(); is = $0; sub(/.*<class /, "", is); sub(/,.*/, "", is); next }
            {
                line = $0; sub(/^[ |]*/, "", line)
                if (line ~ /^"idVendor" = /) { vendor = line; sub(/.* = /, "", vendor) }
                if (line ~ /^"idProduct" = /) { product = line; sub(/.* = /, "", product) }
                if (line ~ /^"(kUSBSerialNumberString|USB Serial Number)" = /) {
                    v = line; sub(/^[^=]*= /, "", v)
                    line = substr(line, 1, index(line, "=") + 1) (v == "\"RH.01.00\"" ? "\"RH.01.00\"" : "\"other\"")
                }
                if (line ~ /^"(idVendor|idProduct|bcdDevice|bDeviceClass|bDeviceSubClass|bDeviceProtocol|kUSBProductString|USB Product Name|kUSBVendorString|USB Vendor Name|kUSBSerialNumberString|USB Serial Number|Device Speed|UsbLinkSpeed|bNumConfigurations|kUSBCurrentConfiguration|bInterfaceNumber|bAlternateSetting|bInterfaceClass|bInterfaceSubClass|bInterfaceProtocol|bNumEndpoints|kUSBString)" = /)
                    keep = keep "    " line "\n"
            }
            END { flush() }'
    done
    return 0
}

# The USB path to each Sixty-series device, from the registry's USB plane (read only): the device's speed and
# location ID, then each hub between it and the Mac, the mixer's side first, by vendor and product ID (never
# its name), speed and location ID, then the Mac's USB controller, by its driver's class. A display or dock
# with USB ports counts as a hub, as the registry shows it. On macOS 12 to 15 the plane has the legacy classes: the
# mixer and its hubs are AppleUSBDevice, and the Mac's ports a root hub (AppleUSBRootHubDevice) named after its
# controller ("AppleUSBEHCI Root Hub Simulation"), so the controller is that name.
probe_usb_path() {
    ioreg -p IOUSB -l -w0 2>/dev/null | awk -v pids="$SIXTY_PIDS" '
        function speed(v) {
            if (v == "") return "speed not known"
            return v == 0 ? "low speed" : v == 1 ? "full speed (12 Mb/s)" : v == 2 ? "high speed (480 Mb/s)" : v == 3 ? "SuperSpeed (5 Gb/s)" : "SuperSpeed+ (10 Gb/s or more)"
        }
        function where(i) { return loc[i] == "" ? "" : sprintf(", location ID 0x%08x", loc[i]) }
        function isdev(c) { return c == "IOUSBHostDevice" || c == "AppleUSBDevice" }
        /\+-o / {
            n++; depth[n] = index($0, "+-o")
            c = $0; sub(/.*<class /, "", c); sub(/,.*/, "", c); cls[n] = c
            nm = $0; sub(/.*\+-o /, "", nm); sub(/(@|  <class).*/, "", nm); name[n] = nm
            vid[n] = ""; pid[n] = ""; loc[n] = ""; spd[n] = ""; dcl[n] = ""
            par[n] = 0
            for (i = n - 1; i > 0; i--) if (depth[i] < depth[n]) { par[n] = i; break }
            next
        }
        n {
            line = $0; sub(/^[ |]*/, "", line); v = line; sub(/^[^=]*= /, "", v)
            if (line ~ /^"idVendor" = /) vid[n] = v
            else if (line ~ /^"idProduct" = /) pid[n] = v
            else if (line ~ /^"locationID" = /) loc[n] = v
            else if (line ~ /^"Device Speed" = /) spd[n] = v
            else if (line ~ /^"bDeviceClass" = /) dcl[n] = v
        }
        END {
            for (m = 1; m <= n; m++) {
                if (!isdev(cls[m]) || vid[m] != 7365 || !index(pids, " " pid[m] " ")) continue
                found++
                printf "mixer: 1cc5:%04x, %s%s\n", pid[m], speed(spd[m]), where(m)
                hubs = 0; out = ""; ctl = "not known"
                for (i = par[m]; i > 0; i = par[i]) {
                    if (isdev(cls[i])) {
                        hubs++
                        out = out sprintf("  hub %d: %04x:%04x%s, %s%s\n", hubs, vid[i], pid[i], (dcl[i] == 9 ? "" : " (not a hub by its class)"), speed(spd[i]), where(i))
                    } else if (cls[i] == "AppleUSBRootHubDevice") { ctl = name[i]; sub(/ Root Hub Simulation$/, "", ctl); break }
                    else if (cls[i] != "IORegistryEntry") { ctl = cls[i]; break }
                }
                if (hubs == 0) print "path: direct, in one of the Mac'"'"'s own USB ports"
                else printf "path: through %d hub%s, the mixer'"'"'s side first\n%s", hubs, (hubs == 1 ? "" : "s"), out
                printf "controller: %s\n", ctl
            }
            if (!found) print "no Sixty-series mixer on USB"
        }'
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
# whether online; the Mac's other devices only counted. The kit sends the mixer nothing for this.
probe_devices() {
    if [ -x "$KIT" ]; then "$KIT" --probe 2>&1 | grep -v 'unique_id'; else printf 'sixtykit: not beside the diagnostic\n'; fi
}

# The system log's lines for a predicate, over a time ("1d", "30m"). If it can't be read, a line that says so and why,
# so a section doesn't look as if nothing was logged.
syslog() {   # <time> <predicate>
    local err
    { err=$(/usr/bin/log show --last "$1" --style compact --predicate "$2" 2>&1 >&3); } 3>&1 ||
        printf "(the system log couldn't be read: %s)\n" "$(printf '%s' "$err" | tr '\n' ' ')"
}
probe_log() { syslog 1d 'subsystem == "com.rane.sixty"' | tail -n 2000; }

# The process that hosts the driver: on macOS 27 its own, "Core Audio Driver (SixtyDevice.driver)", earlier
# coreaudiod [SYS-09]. Other drivers' hosts are only counted.
probe_host() {
    ps -axo pid=,etime=,comm= 2>/dev/null | awk '
        /Core Audio Driver \(SixtyDevice\.driver\)$/ { printf "driver_host: Core Audio Driver (SixtyDevice.driver), pid %s, running for %s\n", $1, $2; own = 1; next }
        /Core Audio Driver \(/ { others++; next }
        $3 ~ /(^|\/)coreaudiod$/ { printf "coreaudiod: pid %s, running for %s\n", $1, $2; cad = 1 }
        END {
            if (!own) print "driver_host: no process of its own (the driver isn'"'"'t loaded, or this macOS hosts drivers in coreaudiod)"
            if (!cad) print "coreaudiod: not running"
            printf "other_driver_hosts: %d\n", others
        }'
}

# What the driver's host logged of its own in the last 24 hours, beyond the driver's log: its errors and faults,
# its lines about USB and IOKit, and the sandbox's refusals of anything it asked. The host's processes are the
# ones the driver's log names (its pid changes at each restart). A pid is used again by other programs, so a line also
# has to come from a host, or be a refusal that names one. When coreaudiod hosts the driver, only lines that
# name the driver are kept, as coreaudiod serves every device. Refusals are looked for only where they come from, the
# kernel and sandboxd: asking every process's messages for them takes minutes. The two log reads are functions of their own, so
# --simulate can give them canned lines in the system log's own format and the parsing below still runs.
host_hal_lines() { syslog 1d 'subsystem == "com.rane.sixty" AND category == "HAL"'; }
host_events() { syslog 1d "$1"; }
probe_host_log() {
    local lines pids own cad pred refused p
    lines=$(host_hal_lines)
    case $lines in "(the system log couldn't be read"*) printf '%s\n' "$lines"; return 0 ;; esac
    # The host's process, as the log names it: "com.apple.audio.Core-Audio-Driver-Service.helper[pid:tid]" on
    # macOS 27.2.1 [measured: #8], so the name is matched anywhere in its token.
    own=$(printf '%s\n' "$lines" | sed -nE 's/^.*Core-Audio-Driver-Service[^[ ]*\[([0-9]+):[0-9a-fx]+\] \[com\.rane\.sixty.*/\1/p' | sort -un | tail -n 20)
    cad=$(printf '%s\n' "$lines" | sed -nE 's/^.* coreaudiod\[([0-9]+):[0-9a-fx]+\] \[com\.rane\.sixty.*/\1/p' | sort -un | tail -n 20)
    pids=$(printf '%s\n%s\n' "$own" "$cad" | grep -E '^[0-9]+$' || true)
    if [ -z "$pids" ]; then
        printf 'no host process found in the driver'"'"'s log for the last 24 hours\n'
        return 0
    fi
    printf 'host pids: %s\n' "$(printf '%s ' $pids)"
    pred= refused=
    for p in $pids; do
        pred="$pred${pred:+ OR }(processID == $p AND subsystem != \"com.rane.sixty\" AND (messageType >= 16 OR eventMessage CONTAINS[c] \"usb\" OR eventMessage CONTAINS[c] \"iokit\" OR eventMessage CONTAINS[c] \"ioservice\"))"
        refused="$refused${refused:+ OR }eventMessage CONTAINS \"($p)\""
    done
    host_events "$pred OR ((processID == 0 OR process == \"sandboxd\") AND eventMessage CONTAINS \"Sandbox\" AND ($refused))" | awk -v cad=" $(printf '%s ' $cad)" '
        /^\(the system log/ { print; next }
        /Sandbox: (com\.apple\.audio|Core ?Audio|coreaudiod)/ { print; next }
        !/Core-Audio-Driver-Service[^[ ]*\[/ && !/ coreaudiod\[/ { next }
        { if (match($0, /\[[0-9]+:/)) { p = substr($0, RSTART + 1, RLENGTH - 2); if (index(cad, " " p " ") && $0 !~ /[Ss][Ii][Xx][Tt][Yy]/) next } print }' | tail -n 300
}

# Serato DJ Pro's copies on this Mac, found by its bundle ID, not by name: a copy can be renamed, and several
# versions can sit side by side. Spotlight finds what it has indexed, and a scan of SERATO_DIRS (an app there, or
# in a folder there) what it hasn't. serato_copies prints "<version><TAB><path>" for each copy. The same as in
# tools/validate.sh; the test kit finds them the same way (tools/kit/backend_real.m, seratoCopies).
SERATO_ID=com.serato.seratodj
SERATO_DIRS=("/Applications" "$HOME/Applications")
serato_info() { plutil -extract "$2" raw -o - "$1/Contents/Info.plist" 2>/dev/null; }
serato_copies() {
    local a
    { mdfind "kMDItemCFBundleIdentifier == '$SERATO_ID'" 2>/dev/null
      find "${SERATO_DIRS[@]}" -maxdepth 2 -name '*.app' -type d -prune 2>/dev/null; } | sort -u |
    while IFS= read -r a; do
        [ "$(serato_info "$a" CFBundleIdentifier)" = "$SERATO_ID" ] || continue
        printf '%s\t%s\n' "$(serato_info "$a" CFBundleShortVersionString)" "$a"
    done
    return 0
}
# Every copy of Serato DJ Pro: "serato_dj_pro: <version> at <path>", the home folder as ~.
probe_serato() {
    local v a n=0
    while IFS=$'\t' read -r v a; do
        case $a in "$HOME"/*) a="~${a#"$HOME"}" ;; esac
        printf 'serato_dj_pro: %s at %s\n' "${v:-version not known}" "$a"; n=$((n + 1))
    done < <(serato_copies)
    [ $n -gt 0 ] || printf 'serato_dj_pro: not installed\n'
}

# SYS-08: can MIDIServer load Rane's x86_64-only MIDI plug-ins? Their architectures and MIDIServer's, whether
# CoreMIDI lists a Rane Sixty device (only with the kit beside it), and MIDIServer's log lines that name one.
probe_sys08() {
    local p n found=0 ms
    for n in SixtyOneMidiDriver SixtyTwoMidiDriver SixtyFourMidiDriver SixtyEightMidiDriver; do
        p="/Library/Audio/MIDI Drivers/$n.plugin/Contents/MacOS/$n"
        if [ -f "$p" ]; then printf '%s.plugin: %s\n' "$n" "$(lipo -archs "$p" 2>/dev/null)"; found=1; fi
    done
    [ $found = 1 ] || printf "Rane's MIDI plug-ins: none installed\n"
    ms=$(find /System/Library/Frameworks/CoreMIDI.framework -name MIDIServer -type f 2>/dev/null | head -1)
    printf 'midiserver: %s\n' "${ms:+$(lipo -archs "$ms" 2>/dev/null)}"
    if [ -x "$KIT" ]; then
        if "$KIT" --probe 2>/dev/null | grep -q '^  manufacturer: Rane$'; then
            printf 'coremidi_lists_rane_device: yes\n'
        else
            printf 'coremidi_lists_rane_device: no\n'
        fi
    else
        printf 'coremidi_lists_rane_device: not known (sixtykit not beside the diagnostic)\n'
    fi
    syslog 30m 'process == "MIDIServer"' | grep -E '^\(the system log|Sixty(One|Two|Four|Eight)MidiDriver' | tail -n 50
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
    probe_usb_path() { printf 'mixer: 1cc5:%04x, high speed (480 Mb/s), location ID 0x01120000\npath: through 1 hub, the mixer'"'"'s side first\n  hub 1: 05e3:0610, high speed (480 Mb/s), location ID 0x01100000\ncontroller: AppleT8122USBXHCI\n' "$S_PID"; }
    probe_panel() { printf '  Model         : %s\n  Firmware Ver  : %s\n  Serial Number : RH.01.00\n  USB Port      : A\n' "$S_PROD" "$S_FW"; }
    probe_dump() { printf '%-17s 1cc5:%04x, bcdDevice 0x0100 (running firmware)\nfirmware version  %s (build stamp 5f1e2210); Rane'"'"'s 2.0.0b3 driver carries %s\n' \
                          "$S_NAME" "$S_PID" "$S_FW" "$S_FW"; }
    probe_devices() { printf 'driver_device: yes (product ID 0x%04x)\naudio_device:\n  rate: 48000\nmidi_device:\n  manufacturer: Rane\n  other_devices: 2\n' "$S_PID"; }
    probe_log() { printf '2026-12-03 10:00:00.000 Df coreaudiod[123:456] [com.rane.sixty:HAL] %s USB connected\n' "$S_PROD"
                  printf '2026-12-03 10:00:01.000 Df MIDIServer[124:457] [com.rane.sixty:MIDI] read from %s/Library on %s for %s\n' "$HOME" "$(hostname -s)" "$(id -un)"; }
    probe_host() { printf 'driver_host: Core Audio Driver (SixtyDevice.driver), pid 1890, running for 01:02:03\ncoreaudiod: pid 123, running for 03:04:05\nother_driver_hosts: 2\n'; }
    host_hal_lines() { printf '2026-12-03 10:00:00.000 Df com.apple.audio.Core-Audio-Driver-Service.helper[1890:1fac7] [com.rane.sixty:HAL] [SIXTY] %s USB connected\n' "$S_PROD"; }
    # The host's own line and a refusal that names it; the same two from a program that was given its pid later, which must
    # not be kept; and a line that shows a search of every process's messages for refusals, which would take minutes.
    host_events() {
        printf '%s\n' 'Timestamp               Ty Process[PID:TID]' \
            '2026-12-03 10:00:00.500 E  com.apple.audio.Core-Audio-Driver-Service.helper[1890:1fac8] (IOKit) IOServiceOpen returned 0x0 (SIMULATED)' \
            '2026-12-03 09:00:00.500 E  otherapp[1890:2b] usb OTHER-LINE' \
            '2026-12-03 10:00:00.600 E  kernel[0:3c] (Sandbox) Sandbox: com.apple.audio.(1890) deny(1) REFUSED' \
            '2026-12-03 09:00:00.600 E  kernel[0:3c] (Sandbox) Sandbox: otherapp(1890) deny(1) OTHER-REFUSED'
        case $1 in *'((processID == 0 OR process == "sandboxd") AND eventMessage CONTAINS "Sandbox" AND (eventMessage CONTAINS "(1890)"))'*) ;;
            *) echo 'com.apple.audio.Core-Audio-Driver-Service.helper[1890:1] EVERY-PROCESS-SEARCHED' ;; esac
    }
    probe_serato() { printf 'serato_dj_pro: 2.5.5 at /Applications/Serato DJ Pro.app\n'; }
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

# now: seconds since 1970, to the hundredth (perl's clock; whole seconds from date where there's no perl).
now() { perl -MTime::HiRes=time -e 'printf "%.2f\n", time' 2>/dev/null || date +%s; }

report() {
    local t0; t0=$(now)
    printf 'Rane Sixty-series diagnostic%s\n' "${SIM:+ (SIMULATED: $SIM, no mixer)}"
    printf 'sixtydiag_version: %s\ndate: %s\n' "$VERSION" "$(date '+%Y-%m-%d %H:%M')"
    # sixtydump runs once: its output gives the firmware section and its own.
    DUMP=$(probe_dump)
    section "Firmware (read-only: bcdDevice, and 0x01 through the driver)" probe_firmware
    section "The Mac" probe_mac
    section "Installed" probe_installed
    section "Sixty-series USB devices (registry)" probe_usb
    section "The USB path to the mixer (registry)" probe_usb_path
    section "sixtypanel" probe_panel
    section "sixtydump" print_dump
    section "The driver's audio and MIDI devices" probe_devices
    section "The driver's host process" probe_host
    section "Serato DJ Pro" probe_serato
    section "Rane's MIDI plug-ins (SYS-08)" probe_sys08
    section "The driver's log, last 24 hours" probe_log
    section "The driver's host: its errors, its USB lines and sandbox refusals, last 24 hours" probe_host_log
    # How long this report took to collect, for the times the texts give (docs/PHRASES.md, section 2).
    printf '\n== Run time\n%s s\n' "$(awk -v a="$t0" -v b="$(now)" 'BEGIN { printf "%.2f", b - a }')"
    printf '\n== end\n'
}

if [ $TO_STDOUT = 1 ]; then
    report | scrub
    exit 0
fi
mkdir -p "$OUTDIR" || exit 1
REPORT="$OUTDIR/rane-sixty-diagnostic-$(date '+%Y-%m-%d-%H%M%S').txt"
msg "Collecting the diagnostic..." "Recogiendo el diagnóstico..."
report | scrub > "$REPORT"
msg "Written: $REPORT" "Escrito: $REPORT"
# Then a Finder window on the Desktop with the file selected, as the test kit does with its zip, said before it opens.
msg "Drag it into your GitHub issue. A Finder window opens with the file selected." "Arrástralo a tu issue de GitHub. Se abre una ventana del Finder con el archivo seleccionado."
[ -z "$SIM" ] && open -R "$REPORT" 2>/dev/null
exit 0
