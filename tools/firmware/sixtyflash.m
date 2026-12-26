// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * sixtyflash — write a Rane Sixty-series mixer's firmware into its ARM's flash over USB, with Rane's own
 * update sequence. Everything below comes from Rane's driver code and firmware.
 *
 *   sixtyflash --update | --check | --backup-only | --leave-updater [options]
 *   sixtyflash --check [--model MODEL] IMAGE
 *   sixtyflash --help | --version
 *
 * The flow, its actions and options, and its checks are the ARM family's, shared with the SL 4 driver's
 * sl4flash: tools/firmware/armflash.inc.m, with its types in tools/firmware/armflash.h. This file holds
 * what is the Sixty-series mixers': the words its messages use, one row per model, and its passthrough.
 *
 * The mixers. The Sixty-One, Sixty-Two, Sixty-Four and Sixty-Eight are built on the SL 4's platform
 * (docs/SIXTY-MIXERS.md, "The platform is the SL 4's"): an ARM7 with 512 KiB of flash, a USB controller (FX2) per USB port, and an
 * FPGA. Their firmware is one image per model, in the format and with the update commands of the
 * SL 4's [read: the images in Rane's 2.0.0b3 Api frameworks; the Api's UpdateFirmware and the FX2's
 * HID dispatch, identical in all four]. Each model's image has seven sections [read]: the summary
 * table, a copy of the boot program at 0x5000, the application at 0x8000, further sections, the FPGA
 * bitstream at 0x68000 and the FX2 firmware at 0x7A000. The boot program's and the application's
 * handling of the update commands was read in the SL 4's firmware; on the Sixties it is [inferred]
 * from the same Api code, FX2 dispatch and image layout (docs/SIXTY-COMMANDS.md, "Firmware update").
 * The recovery from an interrupted update depends on the updater staying intact, which is read from
 * Rane's code and the SL 4's firmware [inferred].
 *
 * Transport. A running mixer is reached through the HAL driver's 'sixh' passthrough
 * (tools/SixtyPassthrough.h), on the driver's device for its model; a mixer in its updater is opened
 * directly with IOUSBHost. tools/sixtydump.m includes this file, with ARMFLASH_NO_MAIN, for its image
 * and USB helpers and the summary table's read (0x15); that leaves out main and everything that sends
 * 0x14, 0x16 or 0x17, so sixtydump can't send them.
 *
 * The images come from the user's own copy of Rane's drivers (tools/firmware/extract-sixty-firmware.py);
 * they are not distributed with this project.
 */
#import "SixtyPassthrough.h"
#import "armflash.h"

#define ARM_REPORT        SIXTY_REPORT
#define ARM_CMD_VERSION   SIXTY_CMD_VERSION
#define ARM_CMD_USB_STATE SIXTY_CMD_USB_STATE
#define ARM_CMD_BOOT_DEV  SIXTY_CMD_BOOT_DEV
#define ARM_CMD_PORTS     SIXTY_CMD_PORTS
#define ARMFLASH_VERSION  SIXTY_VERSION

/* ---- the Sixty-series mixers: everything here that is particular to them ---- */

static const flash_family_t kFamily = {
    .tool = "sixtyflash",
    .dump = "sixtydump",
    .what = "a Rane Sixty-One, Sixty-Two, Sixty-Four or Sixty-Eight's firmware",
    .help_about = "IT WRITES THE MIXER'S FLASH. Run it only as a step in a run plan a maintainer approves. What it does\n"
                  "comes from Rane's driver code and firmware. If an update stops part way, the mixer should stay in its\n"
                  "firmware updater, which sixtyflash can write again: that recovery depends on the updater staying\n"
                  "intact, which is read from Rane's code.",
    .any = "Sixty-series mixer",
    .an_any = "a Sixty-series mixer",
    .usb_devices = "Sixty-series",
    .image_kind = "a Sixty-series",
    .pid_owner = "a Sixty's",
    .noun = "mixer",
    .nouns = "mixers",
    .driver = "the Sixty-series driver",
    .firmware = "/Library/Audio/Plug-Ins/HAL/SixtyDevice.firmware",
    .extractor = "extract-sixty-firmware.py",
    .rane_copy = "your own copy of Rane's drivers",
    .analysis_note = "",
    .leave_mark = "",
    .leave_aside = "",
    .check_asks = "0x01, 0x13, 0x45 and 0x0a",
    .check_image_arg = true,
    .vid = SIXTY_VID,
};

/* One row per model [read: each model's image in Rane's 2.0.0b3 driver, its header and summary table; the FX2
   firmware's HID dispatch and descriptors]. The product IDs, names and --model names are plugin/SixtyModels.h's, which
   models_consistent() checks at start, with the versions of Rane's builds. */
static const flash_model_t kModels[] = {
    { 0x0011, 0x0012, "Sixty-One",   "sixty-one",   { 0x02, 0x1C, 0xC5, 0x00, 0x11, 0x01, 0x00 }, 7, 0x4000, 0x7D000,
      1, 20, "1120d01897cbb28facd4e2429f35a2c86f247ffa1de39c107988b147eedd0511" },
    { 0x0009, 0x000A, "Sixty-Two",   "sixty-two",   { 0x02, 0x1C, 0xC5, 0x00, 0x09, 0x01, 0x00 }, 7, 0x4000, 0x7D000,
      2, 53, "79ed3bf655985be7a69a13ba61c573fc2a277f6180cc31f82921415bc96ba6fb" },
    { 0x0017, 0,      "Sixty-Four",  "sixty-four",  { 0x02, 0x1C, 0xC5, 0x00, 0x17, 0x01, 0x00 }, 7, 0x4000, 0x7D000,
      1, 11, "48193a1bcdab747c48b38ef0c21609027a782b54b71192df97e74349b330c6c8" },
    { 0x0004, 0x0005, "Sixty-Eight", "sixty-eight", { 0x02, 0x1C, 0xC5, 0x00, 0x04, 0x01, 0x00 }, 7, 0x4000, 0x7D000,
      1, 40, "f2df36649d58d330d22c319d0b65c5f3e198eb66edcb499ce3448bd9fc8d1b59" },
};
#define NMODELS (sizeof kModels / sizeof kModels[0])

/* The rows against plugin/SixtyModels.h: the same models, product IDs and alternate product IDs, names (its titles),
   --model names (its uids) and Rane's build versions. A mismatch is a bug here. */
static bool models_consistent(void) {
    if (NMODELS != RANE_NMODELS) return false;
    for (size_t i = 0; i < NMODELS; i++) {
        const flash_model_t *f = &kModels[i];
        const RaneModel *m = sixty_model_for_pid(f->pid);
        if (!m || m->alt_pid != f->alt_pid || strcmp(m->title, f->name) != 0 || strcmp(m->uid, f->arg) != 0 ||
            m->fw_maj != f->maj || m->fw_min != f->min) return false;
    }
    return true;
}

/* The passthrough: the driver's device, if it is for model m; else *other gets its model's product ID. */
static AudioObjectID dev_find(const flash_model_t *m, int *other) {
    const RaneModel *hm = NULL;
    AudioObjectID hal = sixh_find_device(&hm);
    *other = 0;
    if (hal == kAudioObjectUnknown || !hm) return kAudioObjectUnknown;
    if (hm->pid != m->pid) { *other = hm->pid; return kAudioObjectUnknown; }
    return hal;
}
static bool dev_version(AudioObjectID dev, uint8_t *maj, uint8_t *min) { return sixh_version(dev, maj, min); }
static bool dev_command(AudioObjectID dev, uint8_t req[ARM_REPORT], uint8_t reply[ARM_REPORT]) { return sixh_command(dev, req, reply); }
static bool dev_is_streaming(AudioObjectID dev) { return sixh_is_streaming(dev); }
static bool dev_rate(AudioObjectID dev, uint32_t *rate) { return false; }   /* no Sixty-series mixer reports one (no 0x4A) */

/* ---- end of the models' values ---- */

#include "armflash.inc.m"
