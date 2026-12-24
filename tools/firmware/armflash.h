// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * armflash.h — the types and protocol values of the ARM-family flasher (tools/firmware/armflash.inc.m), shared by the
 * Rane SL 4's sl4flash and the Sixty-series mixers' sixtyflash. A flasher includes this, fills in its family and its
 * models (flash_family_t, flash_model_t), defines the adapters armflash.inc.m names, and then includes armflash.inc.m.
 *
 * The SL 4 and the Sixty-series mixers share one platform: an ARM7 with 512 KiB of flash, an FX2 USB controller per
 * USB port, and an FPGA. Their images have one format, and their boot programs one firmware updater (bcdDevice
 * 0x9900) with the same commands [read: SL4Api 2.0.1f1 and the Sixty-series Api frameworks 2.0.0b3, UpdateFirmware
 * and IsValidFirmwareImage; the FX2's HID dispatch]. docs/SL4-COMMANDS.md ("Firmware storage and update") and the
 * Sixty-series driver's docs/SIXTY-COMMANDS.md ("Firmware update") hold the evidence.
 */
#ifndef ARMFLASH_H
#define ARMFLASH_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

/* Update commands (wire layout: [0] opcode, [1..4] tag, [5..] arguments). 0x15 only reads the summary table, in the
   updater, and the dump tools use it too; the others write or restart the box and are the flasher's alone. */
#define ARM_CMD_FLASH_READ    0x15     /* updater: [5..8] BE address, [9] count <= 54, within 0x4000-0x4FFF.
                                          Reply [5..8] address, [9] count, [10..] data; 0xFE out of range */
#ifndef ARMFLASH_NO_MAIN
#define ARM_CMD_FLASH_WRITE   0x14     /* updater: [5..8] BE flash address (32-aligned), [9..40] 32 bytes.
                                          Answered only for the page's last block (address ...E0): [0] 0x14,
                                          [5..8] the address; 0xFE refused, 0xFD the other port owns the update */
#define ARM_CMD_FINISH        0x16     /* updater: reply 0x16, then the box resets; 0xFD the other port owns it */
#define ARM_CMD_ENTER_UPDATER 0x17     /* running firmware: corrupts the table's CRC and resets into the updater.
                                          Reply 0x17; 0xFE the flash operation failed */
#endif
#define REPLY_UNKNOWN    0xFF
#define REPLY_REFUSED    0xFE
#define REPLY_OTHER_PORT 0xFD

#define BCD_RUNNING      0x0100   /* running firmware */
#define BCD_UPDATER      0x9900   /* the boot program's firmware updater */

#define REPLY_TIMEOUT    5.0      /* seconds, as Rane's API */
#define FLASH_READ_MAX   54       /* 0x15's largest count */
#define BLOCK            32       /* bytes per 0x14 */
#define PAGE             256      /* bytes the updater programs at once: eight blocks */
#define TABLE_FLASH      0x4000   /* the summary table's sector, the only one 0x15 reads */
#define TABLE_SECTOR_END 0x5000
#define ENTRY_LEN        12       /* a table entry: {address, length, CRC}, little-endian */
#define MAX_ENTRIES      (PAGE / ENTRY_LEN)
#define HDR_LEN          0x40     /* Rane's image header */
#define SELF_CRC_BYTE    0x0A     /* the table byte 0x17 adds 1 to (entry 0's CRC, byte 2) */

#define EXIT_WOULD_WRITE 3        /* --check: the box would be written */

/* What a flasher's messages and help say about its family of boxes. */
typedef struct {
    const char *tool;           /* the flasher's name: "sl4flash" */
    const char *dump;           /* its read-only dump tool: "sl4dump" */
    const char *what;           /* what it writes, completing "<tool>: write ... over USB": "the Rane SL 4's firmware
                                   into its ARM's flash" */
    const char *help_about;     /* --help's paragraph after its first line */
    const char *any;            /* any box of the family, in "no %s found": "SL 4" */
    const char *an_any;         /* the same with its article, in "waiting up to %d s for %s": "an SL 4" */
    const char *usb_devices;    /* in "%d %s USB devices are connected": "SL 4" */
    const char *image_kind;     /* in "not %s image": "an SL 4" */
    const char *pid_owner;      /* in "VID 1CC5 and %s PID": "the SL 4's" */
    const char *noun;           /* one box: "box" */
    const char *nouns;          /* more than one: "boxes" */
    const char *driver;         /* the HAL driver, by name: "the SL 4 driver" */
    const char *firmware;       /* the default image, or folder of images */
    const char *extractor;      /* the script that extracts Rane's images: "extract-sl4-firmware.py" */
    const char *rane_copy;      /* where images come from: "your own copy of Rane's driver" */
    const char *analysis_note;  /* the flasher's own note, ending "This is from the analysis of Rane's code%s.", or "" */
    const char *leave_mark;     /* --leave-updater's own note, before its description in the usage: "", or "NOTE: " */
    const char *leave_aside;    /* the same, in --check's mention of it: "", or ", NOTE," */
    const char *check_asks;     /* the queries --check sends a running box, in "a running %s is asked only %s":
                                   "0x01, 0x13, 0x45, 0x0a and 0x4A" */
    bool check_image_arg;       /* --check IMAGE, which checks an image file alone, is offered */
    uint16_t vid;               /* the USB vendor ID */
} flash_family_t;

/* One model of the family. */
typedef struct {
    uint16_t pid;               /* USB product ID, of the running firmware and the updater alike */
    uint16_t alt_pid;           /* the product ID 0x1a switches the box to until a power cycle or 0x1b; 0 = none */
    const char *name;           /* in messages: "SL 4" */
    const char *arg;            /* its --model name, and its table backups' prefix */
    uint8_t test[7];            /* the image header's bytes 0x20-0x26, which Rane's IsValidFirmwareImage requires:
                                   type 02, VID, PID (both big-endian), 01 00 */
    int nsec;                   /* flash sections in its image, the summary table included */
    uint32_t flash_lo, flash_hi;   /* where the image may write: from the table at 0x4000 (below it is the
                                   protected boot program) to the end of the ARM's flash at 0x7D000 */
    uint8_t maj, min;           /* Rane's known build of its firmware */
    const char *sha256;         /* ... the SHA-256 of that image as the extractor writes it. Writing any other image
                                   needs --force */
} flash_model_t;

#endif
