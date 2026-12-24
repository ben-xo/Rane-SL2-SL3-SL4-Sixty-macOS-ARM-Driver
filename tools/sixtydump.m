// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * sixtydump — read what can be read safely from a Rane Sixty-series mixer, and compare it with a
 * firmware image.
 *
 *   sixtydump [--image FILE] [--save-table FILE]
 *     --image FILE       a firmware image (from tools/firmware/extract-sixty-firmware.py) to compare
 *                        the mixer with; it must be for the mixer's model
 *     --save-table FILE  (a mixer in its updater) save the first page of its table sector to FILE
 *   sixtydump --help | --version   say what it reads, or its version, and look for no mixer
 *
 *   Exit status: 0 read (and, with --image, matching); 1 no mixer, a failed read, or a mismatch;
 *   2 bad arguments.
 *
 * The Sixty-series mixers keep their firmware in their ARM's flash, as the SL 4 does, and the
 * protocol can read none of it from a running mixer, and only the summary table sector
 * (0x4000-0x4FFF) from a mixer in its updater (docs/SIXTY-COMMANDS.md, "Firmware update"). sixtydump
 * finds the one Sixty-series mixer on USB, of any model (the model table in
 * tools/firmware/sixtyflash.m), and reads:
 *
 *   - a running mixer (bcdDevice 0x0100), through the HAL driver's 'sixh' passthrough, on the
 *     driver's device for its model (tools/SixtyPassthrough.h): the firmware version and build stamp
 *     (0x01), the updater flag (0x13), its USB port and the other port's state (0x45) and its USB
 *     state (0x0a); no sample rate, which no Sixty-series mixer reports (no 0x4A). A mixer that runs at
 *     all has passed its boot program's check of every flash section against its table at its last
 *     reset, so the version is what there is to compare;
 *   - a mixer in its firmware updater (bcdDevice 0x9900), opened directly (the driver leaves it
 *     alone): the updater flag (0x13), the updater's own version (0x01), and the summary table (0x15),
 *     whose entries are compared with the image's, and whose own CRC says whether the mixer would
 *     start its firmware (an invalid one, with byte 0x0A one too high, is what 0x17 leaves).
 *
 * It sends nothing else. In particular it never sends the commands that write the flash, end an
 * update or start one (0x14, 0x16, 0x17), nor those that change the mixer's USB identity (0x1a,
 * 0x1b): only the flasher sends those, and the flasher's code for them isn't built into sixtydump
 * (ARMFLASH_NO_MAIN). Build: make dump.
 */
#define ARMFLASH_NO_MAIN
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"
#include "firmware/sixtyflash.m"   /* the models, the image, finding the mixer, the updater's transport */
#pragma clang diagnostic pop

/* A running mixer, through the driver's device for its model: the read-only queries, printed. */
static int dump_running(const flash_model_t *m, const image_t *im) {
    int other = 0;
    AudioObjectID hal = dev_find(m, &other);
    if (hal == kAudioObjectUnknown) { printf("the Sixty-series driver has no device for the %s (is it installed and loaded?)\n", m->name); return 1; }
    uint8_t req[SIXTY_REPORT] = { SIXTY_CMD_VERSION }, reply[SIXTY_REPORT];
    if (!sixh_command(hal, req, reply)) { printf("the mixer doesn't answer its version (0x01) through the driver\n"); return 1; }
    uint8_t maj = reply[5], min = reply[6];
    printf("firmware version  %u.%02u (build stamp %08x); Rane's 2.0.0b3 driver carries %u.%02u\n", maj, min, be32(reply + 7), m->maj, m->min);
    running_t r;
    if (!query_running(hal, &r)) { printf("the mixer doesn't answer its updater flag (0x13)\n"); return 1; }
    printf("updater flag      %u (%s)\n", r.boot, r.boot ? "says it is in its updater" : "running firmware");
    if (r.have_ports) printf("USB ports         this computer on %c (index %u); the other port: %s\n", r.port ? 'B' : 'A', r.port, r.other ? "a computer" : "nothing");
    else printf("USB ports         no answer to 0x45\n");
    if (r.have_usb) printf("USB state         %u (%s)\n", r.usb, r.usb == 2 ? "high speed" : r.usb == 1 ? "full speed: no audio" : "not configured");
    else printf("USB state         no answer to 0x0a\n");
    printf("audio             %s\n", sixh_is_streaming(hal) ? "in use" : "idle");

    if (!im) return 0;
    bool same = maj == im->maj && min == im->min;
    printf("image             %u.%02u: the mixer runs %s\n", im->maj, im->min, same ? "the same version" : "a different version");
    printf("(its flash itself can't be read: the mixer's boot program checked every section against the mixer's table at\n"
           " its last reset; comparing that table with the image's needs the updater, which sixtydump doesn't enter)\n");
    return same ? 0 : 1;
}

/* A mixer in its updater, opened directly: its flag, the updater's version and the summary table. */
static int dump_updater(io_service_t svc, const image_t *im, const char *save) {
    if (!updater_open(svc)) return 1;
    uint8_t req[SIXTY_REPORT] = { SIXTY_CMD_BOOT_DEV }, reply[SIXTY_REPORT];
    if (updater_command(req, reply)) printf("updater flag      %u\n", reply[5]);
    else printf("updater flag      %s\n", reply_meaning(reply[0]));
    memset(req, 0, sizeof req); req[0] = SIXTY_CMD_VERSION;
    if (updater_command(req, reply)) printf("updater version   %u.%02u (build stamp %08x; the updater's own)\n", reply[5], reply[6], be32(reply + 7));
    else printf("updater version   %s\n", reply_meaning(reply[0]));

    devtable_t dev;
    bool ok = read_device_table(&dev);
    updater_close();
    if (!ok) { printf("could not read the summary table\n"); return 1; }
    print_device_table(&dev, im);
    uint8_t fixed[PAGE];
    if (table_only_marked_by_0x17(&dev, fixed))
        printf("the table differs from a valid one only by the mark 0x17 leaves (byte 0x0A one higher): an update that\n"
               "stopped before writing anything. `sixtyflash --leave-updater` or a full sixtyflash brings it back.\n");
    else if (dev.valid_crc)
        printf("the table itself is valid, so a section fails its CRC check (an update that did not finish): run sixtyflash --update\n");

    if (save) {
        /* Write it; fwrite may leave the last of it in stdio's buffer: write that out, have the system
           put the file on the disk, and close it, each checked, before the page counts as saved. A
           failed save is removed, so a short file is never taken for one. */
        int err = 0;
        FILE *f = fopen(save, "wb");
        if (!f) err = errno;
        else {
            if (fwrite(dev.raw, 1, PAGE, f) != PAGE || fflush(f) != 0 || fsync(fileno(f)) != 0)
                err = errno ? errno : EIO;
            if (fclose(f) != 0 && !err) err = errno ? errno : EIO;
        }
        if (err) {
            if (f) unlink(save);
            printf("could not write %s (%s)\n", save, strerror(err));
            return 1;
        }
        printf("saved the table page to %s\n", save);
    }
    if (!im) return 0;
    bool same = dev.len == im->sec[0].len && memcmp(dev.raw, (const uint8_t *)im->data.bytes + im->sec[0].off, im->sec[0].len) == 0;
    printf(same ? "the mixer's table is the image's\n" : "the mixer's table differs from the image's\n");
    return same ? 0 : 1;
}

static void usage_to(FILE *out) {
    fprintf(out, "usage: sixtydump [--image FILE] [--save-table FILE]\n"
                 "       sixtydump --help | --version\n");
}
/* A usage error: why, then the usage, on stderr; exit status 2. */
static int usage(const char *why) {
    fprintf(stderr, "sixtydump: %s\n\n", why);
    usage_to(stderr);
    return 2;
}
/* --help: what it reads, the usage, each option, and the exit statuses, on stdout. */
static void help(void) {
    printf("sixtydump: read what can be read safely from a Rane Sixty-One, Sixty-Two, Sixty-Four or Sixty-Eight.\n"
           "\n");
    usage_to(stdout);
    printf("\n"
           "A running mixer, through this project's driver: its firmware version and build stamp (0x01), the\n"
           "updater flag (0x13), its USB ports (0x45) and its USB state (0x0a). A mixer in its firmware updater,\n"
           "opened directly: the updater flag (0x13), the updater's own version (0x01) and its summary table\n"
           "(0x15, a read). It sends nothing else: never a command that writes the flash, restarts the mixer or\n"
           "changes its USB identity (0x14, 0x16, 0x17, 0x1a, 0x1b).\n"
           "\n"
           "  --image FILE       compare the mixer with this image (for the mixer's model): a running mixer's\n"
           "                     version, or the table of a mixer in its updater\n"
           "  --save-table FILE  (a mixer in its updater) save the first page of its table sector to FILE\n"
           "  --help             this\n"
           "  --version          the version of the driver sixtydump came with\n"
           "\n"
           "Exit status: 0 read (and, with --image, matching); 1 no mixer, a failed read, or a mismatch;\n"
           "2 bad arguments.\n");
}

int main(int argc, char **argv) {
  @autoreleasepool {
    if (!family_consistent()) { printf("sixtydump: its model table doesn't match plugin/SixtyModels.h or its own header bytes (a build error); not running\n"); return 1; }
    /* The arguments: --help and --version first, whatever else is given; nothing below runs until they are valid. */
    const char *image = NULL, *save = NULL;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--help") || !strcmp(argv[i], "-h")) { help(); return 0; }
        else if (!strcmp(argv[i], "--version")) { printf("sixtydump %s\n", SIXTY_VERSION); return 0; }
        else if (!strcmp(argv[i], "--image") && i + 1 < argc) image = argv[++i];
        else if (!strcmp(argv[i], "--save-table") && i + 1 < argc) save = argv[++i];
        else if (!strcmp(argv[i], "--image") || !strcmp(argv[i], "--save-table")) return usage("--image and --save-table each take a file name");
        else return usage("unknown argument");
    }
#ifdef SIXTYDUMP_ARGS_ONLY
    /* The argument test's build (tools/test-sixtydump-args.sh): report what was parsed and stop, before any image
       is read or any device is looked for. */
    printf("image %s; save-table %s\n", image ? image : "-", save ? save : "-");
    return 0;
#endif

    /* The mixer: exactly one Sixty-series USB device. */
    box_t b[4];
    int n = find_boxes(b, 4);
    if (n == 0) { printf("no Sixty-series mixer found\n"); return 1; }
    if (n > 1) { printf("%d Sixty-series USB devices are connected (both of a mixer's USB ports, or two mixers); connect only one\n", n); release_boxes(b, n); return 1; }
    const flash_model_t *m = b[0].model;
    printf("%-17s %04x:%04x, bcdDevice 0x%04x (%s)\n", m->name, SIXTY_VID, b[0].pid, b[0].bcd,
           b[0].alt ? "alternate identity, set by 0x1a" :
           b[0].bcd == BCD_RUNNING ? "running firmware" : b[0].bcd == BCD_UPDATER ? "firmware updater: no firmware running" : "unknown");

    /* The image, for its model. */
    image_t im = {0};
    if (image && !load_image(image, m, &im)) { release_boxes(b, n); return 1; }

    int rc;
    if (b[0].alt) { printf("(power-cycle it to return it to its normal identity)\n"); rc = 1; }
    else if (b[0].bcd == BCD_UPDATER) rc = dump_updater(b[0].svc, image ? &im : NULL, save);
    else if (b[0].bcd == BCD_RUNNING) {
        if (save) printf("(--save-table needs a mixer in its updater; ignored)\n");
        rc = dump_running(m, image ? &im : NULL);
    }
    else rc = 1;
    release_boxes(b, n);
    return rc;
  }
}
