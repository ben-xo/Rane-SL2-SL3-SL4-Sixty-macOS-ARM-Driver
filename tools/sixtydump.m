// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * sixtydump — read what can be read safely from a Rane Sixty-series mixer, and compare it with a
 * firmware image.
 *
 *   sixtydump [--image FILE]
 *     --image FILE  a firmware image (from tools/firmware/extract-sixty-firmware.py) to compare the
 *                   mixer's firmware version with; it must be for the mixer's model
 *     --help        say what sixtydump reads
 *
 *   Exit status: 0 read (and, with --image, the same version); 1 no mixer, a failed read, or a
 *   different version; 2 bad arguments.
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
 *     alone): the updater flag (0x13) and the updater's own version (0x01).
 *
 * It sends nothing else. In particular it never sends the commands that read or write the flash, end
 * an update or start one (0x14, 0x15, 0x16, 0x17), nor those that change the mixer's USB identity
 * (0x1a, 0x1b): only the flasher sends those, and the flasher's code for them isn't built into
 * sixtydump (SIXTYFLASH_NO_MAIN). The summary table of a mixer in its updater is read by
 * `sixtyflash --check`. Build: make dump.
 */
#define SIXTYFLASH_NO_MAIN
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunused-function"
#include "firmware/sixtyflash.m"   /* the models, the image, finding the mixer, the updater's transport */
#pragma clang diagnostic pop

/* A running mixer, through the driver's device for its model: the read-only queries, printed. */
static int dump_running(const flash_model_t *m, const image_t *im) {
    AudioObjectID hal = find_driver_device(m);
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

/* A mixer in its updater, opened directly: its flag and the updater's version. */
static int dump_updater(io_service_t svc, const image_t *im) {
    if (!updater_open(svc)) return 1;
    uint8_t req[SIXTY_REPORT] = { SIXTY_CMD_BOOT_DEV }, reply[SIXTY_REPORT];
    if (updater_command(req, reply)) printf("updater flag      %u\n", reply[5]);
    else printf("updater flag      %s\n", reply_meaning(reply[0]));
    memset(req, 0, sizeof req); req[0] = SIXTY_CMD_VERSION;
    if (updater_command(req, reply)) printf("updater version   %u.%02u (build stamp %08x; the updater's own)\n", reply[5], reply[6], be32(reply + 7));
    else printf("updater version   %s\n", reply_meaning(reply[0]));
    updater_close();
    printf("no firmware is running, so its version can't be read%s. `sixtyflash --check` reads the mixer's\n"
           "summary table and says what writing the firmware would do.\n", im ? " or compared with the image" : "");
    return im ? 1 : 0;
}

int main(int argc, char **argv) {
  @autoreleasepool {
    if (!models_consistent()) { printf("sixtydump: its model table doesn't match plugin/SixtyModels.h (a build error); not running\n"); return 1; }
    const char *image = NULL;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--image") && i + 1 < argc) image = argv[++i];
        else if (!strcmp(argv[i], "--help") || !strcmp(argv[i], "-h")) {
            printf("sixtydump: read what can be read safely from a Rane Sixty-One, Sixty-Two, Sixty-Four or Sixty-Eight.\n"
                   "\n"
                   "usage: %s [--image FILE]\n"
                   "\n"
                   "A running mixer, through this project's driver: its firmware version and build stamp (0x01), the\n"
                   "updater flag (0x13), its USB ports (0x45) and its USB state (0x0a). A mixer in its firmware updater,\n"
                   "opened directly: the updater flag (0x13) and the updater's own version (0x01). It sends nothing\n"
                   "else: never a command that reads or writes the flash or changes the mixer (0x14, 0x15, 0x16, 0x17,\n"
                   "0x1a, 0x1b). It has never been run on a mixer: no Sixty-series mixer has been available.\n"
                   "\n"
                   "  --image FILE  compare the mixer's firmware version with this image's (for the mixer's model)\n"
                   "\n"
                   "Exit status: 0 read (and, with --image, the same version); 1 no mixer, a failed read, or a\n"
                   "different version; 2 bad arguments.\n", argv[0]);
            return 0;
        }
        else { fprintf(stderr, "usage: %s [--image FILE] [--help]\n", argv[0]); return 2; }
    }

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
    else if (b[0].bcd == BCD_UPDATER) rc = dump_updater(b[0].svc, image ? &im : NULL);
    else if (b[0].bcd == BCD_RUNNING) rc = dump_running(m, image ? &im : NULL);
    else rc = 1;
    release_boxes(b, n);
    return rc;
  }
}
