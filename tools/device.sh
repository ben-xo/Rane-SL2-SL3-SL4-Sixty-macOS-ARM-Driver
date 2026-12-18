# tools/device.sh: the device's facts, one name for each, for every script that needs one, which sources this
# file; it is never run. No shared script sets these names itself (check-package's check 16). Every Rane driver has this file, the same but for
# its device block (tools/shared.txt checks it).
#
# Only assignments and comments, so that sourcing it runs nothing: no command, no function, no array, no
# export. A value may use only names set above it. Bash 3.2 and sh both read it.
#
# The names the device block sets:
#   DEV            the CoreAudio device's name, as the latency tools find it; and the name in texts
#   UNIT           what texts call it: box or mixer
#   SLUG           the driver's slug: its file names (tools/kit/<SLUG>kit.sh) and tools/shared.txt's lists
#   SUBSYS         the driver's log subsystem
#   LOG_TAG        the tag in each of the driver's log lines, [<LOG_TAG>]
#   DRIVER         the driver's binary, in <DRIVER>.driver; it logs "<DRIVER> <version> (release) ..."
#   PANEL_NAME     the status tool (make panel), installed in /usr/local/bin
#   FLASHER        the firmware flasher, at the repository's top (make flash); "": none
#   USB_ID         the vendor and product IDs the driver opens, decimal, "<vendor> <product>"
#   USB_ID_ALL     every identity the device can show on USB, as USB_ID, for the kit's and the diagnostic's reports
#   USB_FIRMWARE   how its firmware shows: bcdDevice > 0, or "name" (a USB Product Name)
#   USB_BOOT_BCD   a bcdDevice meaning no firmware (an updater's), decimal, if not 0; "": none
#   SERIAL_ALL     the USB serial-number string every unit reports
#   REPO           the repository on GitHub, <owner>/<name>
#   PKG_ID         the installer package's receipt
#   PKG_FILE       the installer package (make package builds it into build/)
#   ZIP_TOP        the download zip's one folder
#   ZIP_FILE       the download zip (make package builds it into build/)

# ============================================================================================================
# The device: everything here is particular to the Sixty-series mixers, in plugin/SixtyModels.h's order of models
# (Sixty-One, Sixty-Two and Z, Sixty-Four, Sixty-Eight). check-package's dev_checks compares the IDs with that table.
DEV=mixer                # the latency tools' name for whichever model is attached
UNIT=mixer
SLUG=sixty
SUBSYS=com.rane.sixty
LOG_TAG=SIXTY
DRIVER=SixtyDevice
PANEL_NAME=sixtypanel
FLASHER=sixtyflash
USB_ID="7365 17 7365 9 7365 23 7365 4"
# Each model's, then the product ID it takes after 0x1a (the Sixty-Four has none).
USB_ID_ALL="7365 17 7365 18 7365 9 7365 10 7365 23 7365 4 7365 5"
USB_FIRMWARE=bcdDevice
USB_BOOT_BCD=39168       # the updater's, 0x9900
SERIAL_ALL=RH.01.00
REPO=ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver
PKG_ID=io.github.ben-xo.ranesixty.driver
PKG_FILE=RaneSixty-macOS-Universal.pkg
ZIP_TOP=Rane-Sixty-Installer
ZIP_FILE=$ZIP_TOP-macOS-Universal.zip
# The debug run-through package's zip (make package-sim): never published. Only this driver has one.
ZIP_FILE_SIM=Rane-Sixty-DEBUG-SIMULATOR-not-for-testers.zip
# ============================================================================================================

# The names that follow from the block, the same for every driver.
DRIVER_BUNDLE=$DRIVER.driver                              # its host process is "Core Audio Driver (<DRIVER_BUNDLE>)"
DRIVER_PATH=/Library/Audio/Plug-Ins/HAL/$DRIVER_BUNDLE    # where the package installs it
DRIVER_PLIST=$DRIVER_PATH/Contents/Info.plist
HOST_BUNDLE="$DRIVER\\.driver"                            # the bundle as a pattern, for its host process's name
PANEL_INSTALLED=/usr/local/bin/$PANEL_NAME
