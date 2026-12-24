# tools/device.sh: the device's facts, one name for each, for every script that needs one, which sources this
# file; it is never run. No shared script sets these names itself (check-package's check 16). Every Rane driver has this file, the same but for
# its device block (tools/shared.txt checks it).
#
# Only assignments and comments, so that sourcing it runs nothing: no command, no function, no array, no
# export. A value may use only names set above it. Bash 3.2 and sh both read it.
#
# The names the device block sets:
#   DEV            the CoreAudio device's name, as the latency tools find it; and the name in texts
#   PRODUCT        what the end-user commands call the driver's device after "Rane": "Rane <PRODUCT> driver"
#   PRODUCT_ES     the same in Spanish, for "Driver Rane <PRODUCT_ES>"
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
#   REPORTS_POWER  yes where the box reports its power supply (the model row's reports_power), so validate has a power
#                  step; "": it doesn't (check-package's check 23 holds the two to each other)
#   SERIAL_ALL     the USB serial-number string every unit reports
#   REPO           the repository on GitHub, <owner>/<name>
#   PKG_ID         the installer package's receipt
#   PKG_FILE       the installer package (make package builds it into build/)
#   ZIP_TOP        the download zip's one folder
#   ZIP_FILE       the download zip (make package builds it into build/)
#   APP_NAME       the Control Panel app, installed as /Applications/<APP_NAME>.app
#   API_FRAMEWORKS Rane's frameworks this driver replaces for Serato DJ Pro 2.5.5, each installed as
#                  /Library/Frameworks/<name>.framework
#   STUB_KEXTS     the empty kexts the package installs where Serato looks for Rane's, each as
#                  /Library/Extensions/<name>.10.9.kext; "": none
#   RANE_KEXTS     the bundle IDs of Rane's own kexts for the device, which the package replaces; "": none
#   MIDI_DRIVER    the MIDI driver, installed as /Library/Audio/MIDI Drivers/<MIDI_DRIVER>.plugin; "": none
#   BIN_TOOLS      the Terminal tools the package installs in /usr/local/bin

# Sourced by bash and sh scripts alike, so checked as sh; every name here is for the scripts that source it.
# shellcheck shell=sh disable=SC2034

# ============================================================================================================
# The device: everything here is particular to the Sixty-series mixers, in plugin/SixtyModels.h's order of models
# (Sixty-One, Sixty-Two and Z, Sixty-Four, Sixty-Eight). check-package's dev_checks compares the IDs with that table.
DEV=mixer                # the latency tools' name for whichever model is attached
PRODUCT=Sixty-series
PRODUCT_ES="serie Sixty"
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
REPORTS_POWER=""         # no model reports its power supply (SixtyModels.h: .reports_power = false)
SERIAL_ALL=RH.01.00
REPO=ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver
PKG_ID=io.github.ben-xo.ranesixty.driver
PKG_FILE=RaneSixty-macOS-Universal.pkg
ZIP_TOP=Rane-Sixty-Installer
ZIP_FILE=$ZIP_TOP-macOS-Universal.zip
# The debug run-through package's zip (make package-sim): never published. Only this driver has one.
ZIP_FILE_SIM=Rane-Sixty-DEBUG-SIMULATOR-not-for-testers.zip
APP_NAME="Sixty Control Panel"
API_FRAMEWORKS="SixtyOneApi SixtyTwoApi SIXTY-EIGHTApi"   # no SixtyFourApi, which Serato DJ Pro 2.5.5 doesn't load
STUB_KEXTS="SixtyOne SixtyTwo SixtyFour SIXTY-EIGHT"
# Rane's kexts in its driver 2.0.0b3.
RANE_KEXTS="com.rane.driver.sixtyone com.rane.driver.sixtytwo com.rane.driver.sixtyfour com.rane.driver.sixtyeight"
MIDI_DRIVER=SixtyMidiDriver
BIN_TOOLS="sixtypanel sixtydump"   # the diagnostic and the test kit run from the download (tools/kit/)
# ============================================================================================================

# The names that follow from the block, the same for every driver.
DRIVER_BUNDLE=$DRIVER.driver                              # its host process is "Core Audio Driver (<DRIVER_BUNDLE>)"
DRIVER_PATH=/Library/Audio/Plug-Ins/HAL/$DRIVER_BUNDLE    # where the package installs it
DRIVER_PLIST=$DRIVER_PATH/Contents/Info.plist
HOST_BUNDLE="$DRIVER\\.driver"                            # the bundle as a pattern, for its host process's name
PANEL_INSTALLED=/usr/local/bin/$PANEL_NAME
APP_PATH="/Applications/$APP_NAME.app"                    # where the package installs the Control Panel
