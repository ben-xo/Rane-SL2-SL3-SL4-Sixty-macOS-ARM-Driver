#!/bin/bash
# Install Sixty-series firmware images into the default directory sixtyflash reads them from, so the
# flasher can be run later without pointing it at an image. Give one image per model, or all four:
# sixtyflash takes the one for the model of the mixer connected.
#
# The images go to /Library/Audio/Plug-Ins/HAL/SixtyDevice.firmware, next to the HAL driver: a plain
# folder that coreaudiod ignores and that survives reinstalling the driver (Uninstall.command
# removes it). The driver itself never reads it — it only reports a mixer in its firmware updater;
# writing firmware is done by sixtyflash (`sixtyflash --update --firmware PATH` reads from elsewhere), only as
# a step in a run plan a maintainer approves.
#
# The images are taken from your own copy of Rane's official drivers (see
# tools/firmware/extract-sixty-firmware.py); they are not distributed with this project.
#
#   sudo tools/firmware/sixty-firmware-install.sh IMAGE.bin...
set -e
FW=/Library/Audio/Plug-Ins/HAL/SixtyDevice.firmware
[ $# -ge 1 ] || { echo "usage: sudo $0 IMAGE.bin..."; exit 2; }
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
mkdir -p "$FW"
for f in "$@"; do cp "$f" "$FW/"; done
chown -R root:wheel "$FW"
chmod 755 "$FW"; chmod 644 "$FW"/*
xattr -cr "$FW"
# shellcheck disable=SC2012  # a listing for a person to read
echo "installed in $FW: $(ls "$FW" | tr '\n' ' ')"
