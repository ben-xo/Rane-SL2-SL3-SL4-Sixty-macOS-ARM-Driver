// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * armflash.inc.m — the ARM-family flasher: write a Rane SL 4's or Sixty-series mixer's firmware into its ARM's flash
 * over USB, with Rane's own update sequence. Shared by sl4flash and sixtyflash, each a wrapper that includes it.
 *
 * Before including it, a wrapper includes its passthrough header and armflash.h, and defines:
 *   ARM_REPORT, ARM_CMD_VERSION, ARM_CMD_USB_STATE, ARM_CMD_BOOT_DEV, ARM_CMD_PORTS   its passthrough's names
 *   ARMFLASH_VERSION        the version --version prints (not needed with ARMFLASH_NO_MAIN)
 *   kFamily                 its flash_family_t: the words its messages and help use
 *   kModels, NMODELS        its flash_model_t rows: everything particular to a model
 *   dev_find(m, &other)     the driver's device for model m, or kAudioObjectUnknown; *other gets the product ID of
 *                           the driver's device if that is for another model, else 0
 *   dev_version, dev_command, dev_is_streaming   its passthrough's version (0x01), command and streaming calls
 *   dev_rate(dev, &rate)    the box's sample rate (0x4A), or false where the family has no such query
 *   models_consistent()     its rows against its own headers (the shared check of the test bytes comes first)
 *
 * Build switches:
 *   ARMFLASH_NO_MAIN    for a dump tool: the image, USB and updater helpers and the table's read (0x15), without main
 *                       and without everything that sends 0x14, 0x16 or 0x17, so the dump tool can't send them
 *   ARMFLASH_ARGS_ONLY  the argument test's build: main reports what it parsed and stops, before any image is read or
 *                       any device is looked for
 *
 *   <tool> --update | --check | --backup-only | --leave-updater [options]
 *   <tool> --check [--model MODEL] IMAGE    (where the family offers it: kFamily.check_image_arg)
 *   <tool> --help | --version
 *   Exactly one action. With none, the flasher prints its usage and does nothing: it never changes the box unless told
 *   to by name. --help (or -h) and --version print and exit at once, whatever else is given.
 *     --update         write the image for the attached box's model, if it is newer than what the box runs (it says
 *                      what it will do and asks for a typed "yes" first)
 *     --check          check the image and the box and say what --update would do; change nothing (--dry-run is the
 *                      same). A running box is asked only 0x01, 0x13, 0x45, 0x0a and, where dev_rate reads it, 0x4A;
 *                      a box already in its updater is also read its summary table (0x15), and told whether
 *                      --leave-updater would apply
 *     --backup-only    save the summary table of a box already in its updater to <model>-table-backup-<date>.bin. It
 *                      never writes the flash and sends no command that changes the box: it opens the updater and
 *                      reads the table (0x15) only. A running box's table can be read only in its updater, which only
 *                      0x17 starts (and 0x17 changes the box), so a running box is refused. Needs no image
 *     --leave-updater  for a box left in its updater by 0x17 alone (an update that stopped before writing anything):
 *                      repair the summary table's own CRC and restart the box into the firmware it already holds,
 *                      without a reflash
 *   Options, with any action:
 *     --model MODEL    a row's arg: refuse unless the box (or, with IMAGE, the image) is that model
 *     --firmware PATH  the firmware image, or a directory holding it (*.bin, recognised by its header; the one for the
 *                      attached box's model is taken); default: kFamily.firmware
 *     --wait SECONDS   wait up to this long for a box to be connected
 *   Options for the actions that change the box (--update writes its flash; --leave-updater rewrites its table and
 *   restarts it; --check and --backup-only change nothing, so they take neither):
 *     --force          (--update) write an image that is not newer than the firmware the box runs, or that is not
 *                      Rane's known build for the model (it must still pass every check Rane makes, and be for the
 *                      attached model)
 *     --yes            (--update, --leave-updater) don't ask before changing the box
 *     IMAGE            with --check: check that image file alone, as the flasher checks an image before writing it,
 *                      and never look for a box: for the model --model names, or else the one its header names. Exit
 *                      status 0 if --update would write it, 1 if not
 *
 *   Exit status: 0 done, or nothing to do; 1 failed or refused; 2 bad arguments (no action included); 3 (--check only)
 *   the box would be written.
 *
 * The box. The ARM (an LPC2148-class ARM7, 512 KiB of flash) holds a protected boot program at 0x0000-0x3FFF, a
 * summary table at 0x4000 (one {address, length, CRC} entry per section, entry 0 for the table itself), a copy of the
 * boot program at 0x5000, the application at 0x8000, the FPGA bitstream at 0x68000 and the FX2 (USB controller)
 * firmware at 0x7A000; a model's row gives its image's number of sections. At every reset the boot program checks the
 * table's own CRC and every section's CRC; only if all match does it start the application (the box enumerates with
 * its product ID, bcdDevice 0x0100). Otherwise it stays in its firmware updater (bcdDevice 0x9900, the same product
 * ID, HID only), which accepts:
 *   0x15  read up to 54 bytes of the table sector (0x4000-0x4FFF only)
 *   0x14  write 32 bytes; eight blocks in address order make a 256-byte page, programmed when the eighth (address
 *         ...E0) arrives, which is the only one answered. The first page written to a sector erases the whole
 *         sector. Pages below 0x4000 are refused (0xFE). The first 0x14 claims the updater for its USB port; the
 *         other port then gets 0xFD
 *   0x16  finish: the box resets, and the boot program checks every CRC again
 * The running application accepts 0x17, which corrupts the table's own CRC (adds 1 to its byte 0x0A) and resets the
 * box, so that it comes up in the updater, and stays there at every power-up until the table and sections are valid
 * again. The boot program's and the application's handling of these commands was read in the SL 4's firmware; on
 * the Sixty-series mixers it is [inferred] from the same Api code, FX2 dispatch and image layout.
 *
 * The sequence is Rane's (UpdateFirmware in SL4Api 2.0.1f1, and the same code in the Sixty-series Api frameworks
 * 2.0.0b3): 0x13 says whether the box is in its updater already; if it is running, 0x17 and wait for the updater to
 * enumerate; 0x15 reads the box's table; each section is written in table order, the table first, skipping a section
 * only if the box was running before and its CRC in the box's table equals the image's; then 0x16, and wait for the
 * box to come back. The flasher adds: the checks that the image is for the attached model, the downgrade check
 * (Rane's panel only offers newer firmware), a refusal while the box streams audio or has a second computer on its
 * other USB port, a backup of the box's table, a read-back of the written table before 0x16, and the check of the
 * result (Rane checks none).
 *
 * The box is looked for first, then the image is checked, before any command that can change the box.
 *
 * What can be verified, and what can't. The protocol has no way to read the flash back outside the table sector, so
 * the flasher cannot compare what it wrote with the image, except the table. Each written page is acknowledged by the
 * box only as programmed. The final check is the box's own: at the reset after 0x16 its boot program compares every
 * section's CRC with the table, and starts the firmware only if all match; the flasher then reads the version (0x01)
 * and the updater flag (0x13). A section that was written wrongly, or an update interrupted at any point after 0x17
 * (USB unplugged, power lost), leaves the box in its updater, where it can be reflashed over USB: the boot program and
 * its own USB firmware are below 0x4000, which the updater refuses to write.
 *
 * Transport. A running box is reached through the HAL driver's passthrough (the dev_* adapters), so the driver must
 * be installed and no other client of it (the panel tool, the control panel, Serato) may run during an update. The
 * driver doesn't open a box in its updater, so the flasher opens that one directly with IOUSBHost (its HID-class
 * interface; no root needed).
 */
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/IOUSBLib.h>
#import <IOUSBHost/IOUSBHost.h>
#import <CommonCrypto/CommonDigest.h>
#include <errno.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/* ---- the rows ---- */

/* Every row's test bytes are type 02, the family's VID and the row's PID, then 01 00, and its sections fit a table
   page above the boot program; then the wrapper's own check of its rows against its headers. A mismatch is a bug in
   the wrapper. */
static bool family_consistent(void) {
    for (size_t i = 0; i < NMODELS; i++) {
        const flash_model_t *f = &kModels[i];
        uint8_t t[7] = { 0x02, kFamily.vid >> 8, kFamily.vid & 0xFF, f->pid >> 8, f->pid & 0xFF, 0x01, 0x00 };
        if (memcmp(t, f->test, 7) != 0 || f->nsec < 1 || f->nsec >= MAX_ENTRIES || f->flash_lo < TABLE_FLASH) return false;
    }
    return models_consistent();
}

/* The model with this product ID, or this alternate product ID, or NULL. */
static const flash_model_t *model_for_pid(int pid, bool *alt) {
    for (size_t i = 0; i < NMODELS; i++) {
        if (kModels[i].pid == pid) { if (alt) *alt = false; return &kModels[i]; }
        if (kModels[i].alt_pid && kModels[i].alt_pid == pid) { if (alt) *alt = true; return &kModels[i]; }
    }
    return NULL;
}

/* ---- CRCs ---- */

/* The CRC-32 register over p (reflected, poly 0x04C11DB7, from 0xFFFFFFFF), before any final xor. */
static uint32_t crc32_reg(const uint8_t *p, size_t n) {
    uint32_t c = 0xFFFFFFFFu;
    for (size_t i = 0; i < n; i++) { c ^= p[i]; for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320u & (0u - (c & 1u))); }
    return c;
}

/* Standard CRC-32 (zlib's): the image header's CRC of the body. */
static uint32_t crc32_std(const uint8_t *p, size_t n) { return crc32_reg(p, n) ^ 0xFFFFFFFFu; }

/* The summary table's CRC: the register bit-reversed, with no final xor (Rane's CalcChecksum(..., false); the boot
   program computes the same). */
static uint32_t crc_raw(const uint8_t *p, size_t n) {
    uint32_t c = crc32_reg(p, n), r = 0;
    for (int i = 0; i < 32; i++) { r = (r << 1) | (c & 1u); c >>= 1; }
    return r;
}

static uint32_t be32(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static uint32_t le32(const uint8_t *p) { return (uint32_t)p[3] << 24 | (uint32_t)p[2] << 16 | (uint32_t)p[1] << 8 | p[0]; }
static void put_be32(uint8_t *p, uint32_t v) { p[0] = v >> 24; p[1] = v >> 16; p[2] = v >> 8; p[3] = (uint8_t)v; }

/* The SHA-256 of n bytes, as lower-case hex. */
static void sha256_hex(const void *p, size_t n, char out[2 * CC_SHA256_DIGEST_LENGTH + 1]) {
    uint8_t d[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(p, (CC_LONG)n, d);
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; i++) snprintf(out + 2 * i, 3, "%02x", d[i]);
}

/* ---- the firmware image ---- */

typedef struct { uint32_t addr, len, crc, off; } section_t;   /* off: where its data is in the image */
typedef struct {
    NSData *data;
    NSString *path;
    const flash_model_t *model; /* the model it must be for */
    section_t sec[MAX_ENTRIES];
    int nsec;
    uint8_t maj, min;
    bool known;                 /* Rane's known build for the model: its SHA-256 and its version */
} image_t;

static const uint8_t kCopyright[32] = "Copyright 20?? Rane Corporation";

/* The model whose test bytes a file's header holds, or NULL. */
static const flash_model_t *image_model(const uint8_t *img, size_t size) {
    if (size < HDR_LEN) return NULL;
    for (size_t i = 0; i < NMODELS; i++)
        if (memcmp(img + 0x20, kModels[i].test, sizeof kModels[i].test) == 0) return &kModels[i];
    return NULL;
}

/* A file that starts like an image for model m (the copyright's fixed start and m's test bytes). */
static bool looks_like_image(NSData *d, const flash_model_t *m) {
    return d.length >= HDR_LEN && memcmp(d.bytes, kCopyright, 12) == 0 && image_model(d.bytes, d.length) == m;
}

/* "<file>: not <family> image (...)": the header names no model of the family. */
static void say_not_family(const char *name) {
    printf("%s: not %s image (header bytes 0x20-0x26 are not type 02, VID %04X and %s PID)\n",
           name, kFamily.image_kind, kFamily.vid, kFamily.pid_owner);
}

/* Check the image exactly as Rane's IsValidFirmwareImage does for its model, then the layout the boot program and the
   write protocol rely on (as the extractor does). Fills im->sec. */
static bool validate_image(image_t *im) {
    const uint8_t *img = im->data.bytes;
    size_t size = im->data.length;
    const char *name = im->path.UTF8String;
    const flash_model_t *m = im->model;

    /* IsValidFirmwareImage: size, copyright (the year, bytes 12-13, not compared), test bytes (the header's IDs: type,
       VID and the model's PID), body length, body CRC-32. */
    if (size < 0x4C) { printf("%s: too short for a firmware image (0x%zx bytes)\n", name, size); return false; }
    for (int i = 0; i < 32; i++)
        if ((i & ~1) != 0x0C && img[i] != kCopyright[i]) { printf("%s: no Rane copyright header\n", name); return false; }
    if (memcmp(img + 0x20, m->test, sizeof m->test) != 0) {
        const flash_model_t *other = image_model(img, size);
        if (other) printf("%s: the %s's image (header bytes 0x20-0x26), not the %s's\n", name, other->name, m->name);
        else say_not_family(name);
        return false;
    }
    uint32_t body = be32(img + 0x38);
    if ((uint64_t)body + HDR_LEN != size) { printf("%s: header says 0x%x body bytes, the file has 0x%zx\n", name, body, size - HDR_LEN); return false; }
    uint32_t crc = crc32_std(img + HDR_LEN, body);
    if (crc != be32(img + 0x3C)) { printf("%s: body CRC-32 %08x does not match the header's %08x\n", name, crc, be32(img + 0x3C)); return false; }

    /* IsValidFirmwareImage: the summary table. Entries up to the first with address 0; each section's data follows
       the previous one and fits in the file; entry 0's CRC covers the table after itself, each other entry's its
       section. */
    uint32_t tlen = le32(img + HDR_LEN + 4);
    if (tlen < ENTRY_LEN || HDR_LEN + (uint64_t)tlen > size) { printf("%s: summary table length 0x%x doesn't fit\n", name, tlen); return false; }
    uint32_t off = HDR_LEN;
    bool terminated = false;
    im->nsec = 0;
    for (uint32_t i = 0; i < tlen / ENTRY_LEN && i < MAX_ENTRIES; i++) {
        const uint8_t *e = img + HDR_LEN + i * ENTRY_LEN;
        section_t s = { le32(e), le32(e + 4), le32(e + 8), off };
        if (s.addr == 0) { terminated = true; break; }
        if ((uint64_t)off + s.len > size) { printf("%s: section %u runs past the end of the file\n", name, i); return false; }
        uint32_t c = i == 0 ? crc_raw(img + HDR_LEN + ENTRY_LEN, tlen - ENTRY_LEN) : crc_raw(img + off, s.len);
        if (c != s.crc) { printf("%s: section %u (flash 0x%05x) CRC %08x, table says %08x\n", name, i, s.addr, c, s.crc); return false; }
        im->sec[im->nsec++] = s;
        off += s.len;
    }

    /* Not Rane's checks: a terminator (the boot program requires one); the table at 0x4000 within its page; the
       model's number of sections; whole pages; nothing outside the model's flash range; sections in order; the body
       exactly the sections. */
    if (!terminated) { printf("%s: the summary table has no terminating entry\n", name); return false; }
    if (im->sec[0].addr != TABLE_FLASH || tlen > PAGE) { printf("%s: the summary table is not one page at 0x4000\n", name); return false; }
    if (im->nsec != m->nsec) { printf("%s: the summary table lists %d sections; the %s's images have %d\n", name, im->nsec, m->name, m->nsec); return false; }
    uint32_t prev_end = 0;
    for (int i = 0; i < im->nsec; i++) {
        section_t *s = &im->sec[i];
        if (!s->len || s->len % PAGE || s->addr % PAGE || s->addr < m->flash_lo || (uint64_t)s->addr + s->len > m->flash_hi || s->addr < prev_end) {
            printf("%s: section %d (flash 0x%05x, 0x%x bytes) is not a page-aligned area of 0x%05x-0x%05x after the previous one\n",
                   name, i, s->addr, s->len, m->flash_lo, m->flash_hi - 1);
            return false;
        }
        prev_end = s->addr + s->len;
    }
    if (off != size) { printf("%s: the sections don't fill the image\n", name); return false; }

    /* The version, and whether this is Rane's known build for the model (and so its version). */
    im->maj = img[0x27];
    im->min = img[0x28];
    char hex[2 * CC_SHA256_DIGEST_LENGTH + 1];
    sha256_hex(img, size, hex);
    im->known = strcmp(hex, m->sha256) == 0 && im->maj == m->maj && im->min == m->min;
    return true;
}

/* The image for model m: PATH itself, or the one image for m in the directory PATH. */
static bool load_image(const char *path, const flash_model_t *m, image_t *im) {
    im->model = m;
    NSString *p = [NSString stringWithUTF8String:path];
    BOOL dir = NO;
    if (![[NSFileManager defaultManager] fileExistsAtPath:p isDirectory:&dir]) { printf("no firmware at %s\n", path); return false; }
    if (dir) {
        NSArray *files = [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:p error:nil] sortedArrayUsingSelector:@selector(compare:)];
        for (NSString *f in files) {
            if (![f.pathExtension isEqualToString:@"bin"]) continue;
            NSString *full = [p stringByAppendingPathComponent:f];
            NSData *x = [NSData dataWithContentsOfFile:full];
            if (!x || !looks_like_image(x, m)) continue;
            if (im->data && ![im->data isEqualToData:x]) {
                printf("both %s and %s are %s images; leave only one, or name it with --firmware\n", im->path.UTF8String, full.UTF8String, m->name);
                return false;
            }
            if (!im->data) { im->data = x; im->path = full; }
        }
        if (!im->data) { printf("no %s firmware image in %s (see tools/firmware/README.md)\n", m->name, path); return false; }
    } else {
        im->data = [NSData dataWithContentsOfFile:p];
        im->path = p;
        if (!im->data) { printf("cannot read %s\n", path); return false; }
    }
    if (!validate_image(im)) return false;
    printf("image %s: %s firmware %u.%02u, %d sections, %s\n", im->path.UTF8String, m->name, im->maj, im->min, im->nsec,
           im->known ? "Rane's known build" : "NOT Rane's known build (it passes Rane's checks)");
    return true;
}

/* ---- finding the box ---- */

typedef struct { io_service_t svc; int pid; int bcd; uint64_t id; const flash_model_t *model; bool alt; } box_t;

static int svc_int(io_service_t s, CFStringRef key) {
    CFTypeRef v = IORegistryEntryCreateCFProperty(s, key, kCFAllocatorDefault, 0);
    int r = -1;
    if (v && CFGetTypeID(v) == CFNumberGetTypeID()) CFNumberGetValue(v, kCFNumberIntType, &r);
    if (v) CFRelease(v);
    return r;
}

static int find_pid(int pid, box_t *out, int n, int max) {
    CFMutableDictionaryRef m = IOServiceMatching(kIOUSBHostDeviceClassName);   /* the entry the driver opens */
    int vid = kFamily.vid;
    CFNumberRef vn = CFNumberCreate(NULL, kCFNumberIntType, &vid), pn = CFNumberCreate(NULL, kCFNumberIntType, &pid);
    CFDictionarySetValue(m, CFSTR(kUSBVendorID), vn);
    CFDictionarySetValue(m, CFSTR(kUSBProductID), pn);
    CFRelease(vn); CFRelease(pn);
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, m, &it) != KERN_SUCCESS) return n;
    io_service_t s;
    while ((s = IOIteratorNext(it))) {
        if (n == max) { IOObjectRelease(s); continue; }
        out[n] = (box_t){ s, pid, svc_int(s, CFSTR(kUSBDeviceReleaseNumber)), 0, NULL, false };
        out[n].model = model_for_pid(pid, &out[n].alt);
        IORegistryEntryGetRegistryEntryID(s, &out[n].id);
        n++;
    }
    IOObjectRelease(it);
    return n;
}

/* Every attached box of the family, of any model, under its product ID or its alternate one. */
static int find_boxes(box_t *out, int max) {
    int n = 0;
    for (size_t i = 0; i < NMODELS; i++) {
        n = find_pid(kModels[i].pid, out, n, max);
        if (kModels[i].alt_pid) n = find_pid(kModels[i].alt_pid, out, n, max);
    }
    return n;
}
static void release_boxes(box_t *b, int n) { for (int i = 0; i < n; i++) IOObjectRelease(b[i].svc); }

/* ---- the box in its updater, opened directly ---- */

/* The flasher's own view of a USB buffer's memory (iobuf_map, iobuf_unmap), shared with the drivers. */
#define LOG(format, ...) printf(format "\n", ##__VA_ARGS__)
#include "engine/io-buffer.inc.m"

static IOUSBHostDevice    *g_dev;
static IOUSBHostInterface *g_intf;
static IOUSBHostPipe      *g_in, *g_out;
static NSMutableData      *g_in_buf, *g_out_buf;   /* the pipes' buffers, from the interface's ioDataWithCapacity: */
static uint8_t            *g_in_bytes, *g_out_bytes;   /* their bytes (iobuf_map), which stay if the box goes */
static dispatch_queue_t    g_q;
static NSMutableArray     *g_reports;     /* IN reports not yet claimed, oldest first */
static dispatch_semaphore_t g_report_sem;
static _Atomic bool        g_closing;
static uint32_t            g_tag = 0x53340000;

/* Keep one read queued on the interrupt IN pipe, as Rane's kext does, and collect every report: a reply nobody waits
   for then never holds up the box's next one. */
static void read_next(void) {
    /* One read at a time: each report is copied out before the next is queued. */
    NSError *e = nil;
    [g_in enqueueIORequestWithData:g_in_buf completionTimeout:0 error:&e completionHandler:^(IOReturn st, NSUInteger n) {
        if (atomic_load(&g_closing)) return;   /* updater_close may have let go of g_in_bytes */
        if (st == kIOReturnSuccess && n > 0) {
            @synchronized (g_reports) { [g_reports addObject:[NSData dataWithBytes:g_in_bytes length:n]]; }
            dispatch_semaphore_signal(g_report_sem);
        }
        if (atomic_load(&g_closing) || st == kIOReturnAborted || st == kIOReturnNoDevice || st == kIOReturnNotResponding) return;
        if (st != kIOReturnSuccess) { [g_in clearStallWithError:nil]; usleep(10000); }
        read_next();
    }];
}

/* The box's HID-class interface (interface 3 at high speed, 0 at full speed), opened, or nil. *holder gets the name
   of a driver holding it, if one does. */
static IOUSBHostInterface *open_hid_interface(NSString **holder, NSError **err) {
    IOUSBHostInterface *found = nil;
    *holder = nil;
    io_iterator_t it = 0;
    IORegistryEntryGetChildIterator(g_dev.ioService, kIOServicePlane, &it);
    io_service_t ch;
    while ((ch = IOIteratorNext(it))) {
        if (!found && svc_int(ch, CFSTR("bInterfaceClass")) == kUSBHIDInterfaceClass) {
            found = [[IOUSBHostInterface alloc] initWithIOService:ch options:IOUSBHostObjectInitOptionsNone queue:g_q error:err interestHandler:nil];
            if (!found) {
                CFTypeRef o = IORegistryEntryCreateCFProperty(ch, CFSTR("UsbExclusiveOwner"), kCFAllocatorDefault, 0);
                if (o && CFGetTypeID(o) == CFStringGetTypeID()) *holder = (__bridge_transfer NSString *)o;
                else if (o) CFRelease(o);
            }
        }
        IOObjectRelease(ch);
    }
    IOObjectRelease(it);
    return found;
}

/* The interface's first interrupt endpoint in direction dir, else the usual address (EP1, every model). */
static IOUSBHostPipe *interrupt_pipe(uint8_t dir, uint8_t fallback) {
    const IOUSBConfigurationDescriptor *cfg = g_intf.configurationDescriptor;
    const IOUSBInterfaceDescriptor *ifd = g_intf.interfaceDescriptor;
    NSError *e = nil;
    if (cfg && ifd) {
        const IOUSBEndpointDescriptor *ep = NULL;
        while ((ep = IOUSBGetNextEndpointDescriptor(cfg, ifd, (const IOUSBDescriptorHeader *)ep)) != NULL)
            if (IOUSBGetEndpointDirection(ep) == dir && IOUSBGetEndpointType(ep) == kIOUSBEndpointTypeInterrupt)
                return [g_intf copyPipeWithAddress:ep->bEndpointAddress error:&e];
    }
    return [g_intf copyPipeWithAddress:fallback error:&e];
}

static void updater_close(void) {
    atomic_store(&g_closing, true);
    if (g_in) [g_in abortWithError:nil];
    /* Let the aborted read's completion run, then release the buffers before their interface goes: on g_q, so no
       completion is reading one. */
    if (g_q) dispatch_sync(g_q, ^{ iobuf_unmap(&g_in_bytes, ARM_REPORT); iobuf_unmap(&g_out_bytes, ARM_REPORT); });
    g_in_buf = g_out_buf = nil;
    if (g_intf) [g_intf destroy];
    if (g_dev) [g_dev destroy];
    g_in = g_out = nil; g_intf = nil; g_dev = nil;
}

/* Open the box in its updater: the device, configured with its interfaces not offered to other drivers; its HID
   interface; the two interrupt pipes. Retries for up to 5 s for the device and 5 s for the interface (20 tries,
   250 ms apart), since the interfaces appear only after the device has been configured. */
static bool updater_open(io_service_t svc) {
    const char *noun = kFamily.noun;
    if (!g_q) g_q = dispatch_queue_create("armflash.usb", DISPATCH_QUEUE_SERIAL);
    if (!g_report_sem) g_report_sem = dispatch_semaphore_create(0);
    g_reports = [NSMutableArray array];
    atomic_store(&g_closing, false);
    NSError *e = nil;
    for (int attempt = 0; attempt < 20 && !g_dev; attempt++) {
        g_dev = [[IOUSBHostDevice alloc] initWithIOService:svc options:IOUSBHostObjectInitOptionsNone queue:g_q error:&e interestHandler:nil];
        if (!g_dev) usleep(250000);
    }
    if (!g_dev) { printf("cannot open the %s: %s\n", noun, e.localizedDescription.UTF8String); return false; }
    if (!g_dev.configurationDescriptor) [g_dev configureWithValue:1 matchInterfaces:NO error:&e];

    /* The HID interface. If macOS's HID driver took it (the box was configured with its interfaces offered for
       matching), set the configuration again once: that ends the interface and its driver, and the new one is
       offered to nobody. */
    bool reconfigured = false;
    NSString *holder = nil;
    for (int attempt = 0; attempt < 20 && !g_intf; attempt++) {
        g_intf = open_hid_interface(&holder, &e);
        if (!g_intf && holder && !reconfigured) {
            printf("the %s's HID interface is held by %s: setting the %s's configuration again\n", noun, holder.UTF8String, noun);
            [g_dev configureWithValue:0 matchInterfaces:NO error:&e];
            [g_dev configureWithValue:1 matchInterfaces:NO error:&e];
            reconfigured = true;
        }
        if (!g_intf) usleep(250000);
    }
    if (!g_intf) {
        printf("cannot open the %s's HID interface: %s\n", noun, e ? e.localizedDescription.UTF8String : "it has none");
        updater_close();
        return false;
    }

    /* The pipes, reset (a previous client may have left the endpoints' data toggles out of step). */
    g_out = interrupt_pipe(kIOUSBEndpointDirectionOut, 0x01);
    g_in  = interrupt_pipe(kIOUSBEndpointDirectionIn, 0x81);
    if (!g_out || !g_in) { printf("the %s's HID interface has no interrupt pipes\n", noun); updater_close(); return false; }
    [g_out clearStallWithError:nil];
    [g_in clearStallWithError:nil];
    /* Their buffers (kernel memory the controller uses without bouncing; AGENTS.md, "Platform lessons"), then the
       first read. */
    g_in_buf  = [g_intf ioDataWithCapacity:ARM_REPORT error:&e];
    g_out_buf = [g_intf ioDataWithCapacity:ARM_REPORT error:&e];
    if (!g_in_buf || !g_out_buf) { printf("cannot allocate the pipes' buffers: %s\n", e.localizedDescription.UTF8String); updater_close(); return false; }
    g_in_bytes  = iobuf_map(g_in_buf, ARM_REPORT);
    g_out_bytes = iobuf_map(g_out_buf, ARM_REPORT);
    if (!g_in_bytes || !g_out_bytes) { updater_close(); return false; }   /* iobuf_map says why */
    read_next();
    return true;
}

/* Send one report: [0] opcode, [1..4] a fresh tag, [5..] req's arguments. Returns the tag, or 0 if the box did not
   take the report. */
static uint32_t updater_send(uint8_t req[ARM_REPORT]) {
    uint32_t tag = ++g_tag;
    memcpy(req + 1, &tag, 4);
    memcpy(g_out_bytes, req, ARM_REPORT);
    NSUInteger sent = 0;
    NSError *e = nil;
    if (![g_out sendIORequestWithData:g_out_buf bytesTransferred:&sent completionTimeout:REPLY_TIMEOUT error:&e] || sent != ARM_REPORT) {
        printf("\nsending command 0x%02x failed: %s\n", req[0], e ? e.localizedDescription.UTF8String : "short transfer");
        return 0;
    }
    return tag;
}

/* Send a command and wait for the report carrying its tag. True if the reply echoes the opcode; reply holds whatever
   came back (all zero on a timeout). */
static bool updater_command(uint8_t req[ARM_REPORT], uint8_t reply[ARM_REPORT]) {
    memset(reply, 0, ARM_REPORT);
    uint32_t tag = updater_send(req);
    if (!tag) return false;
    dispatch_time_t deadline = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(REPLY_TIMEOUT * NSEC_PER_SEC));
    for (;;) {
        /* Take the reply if it has come; drop anything else (replies to earlier commands). */
        NSData *match = nil;
        @synchronized (g_reports) {
            while (g_reports.count && !match) {
                NSData *r = g_reports[0];
                [g_reports removeObjectAtIndex:0];
                if (r.length >= 5 && memcmp((const uint8_t *)r.bytes + 1, &tag, 4) == 0) match = r;
            }
        }
        if (match) {
            memcpy(reply, match.bytes, match.length < ARM_REPORT ? match.length : ARM_REPORT);
            return reply[0] == req[0];
        }
        if (dispatch_semaphore_wait(g_report_sem, deadline) != 0) return false;
    }
}

static const char *reply_meaning(uint8_t op) {
    static char other_port[80];
    switch (op) {
        case REPLY_UNKNOWN:    return "unknown command (0xFF)";
        case REPLY_REFUSED:    return "refused (0xFE)";
        case REPLY_OTHER_PORT:
            snprintf(other_port, sizeof other_port, "the update belongs to the %s's other USB port (0xFD)", kFamily.noun);
            return other_port;
        case 0:                return "no reply within 5 s";
        default:               return "unexpected reply";
    }
}

/* 0x15: count (<= 54) bytes of the table sector at addr. */
static bool flash_read(uint32_t addr, uint8_t count, uint8_t *out) {
    uint8_t req[ARM_REPORT] = { ARM_CMD_FLASH_READ }, reply[ARM_REPORT];
    put_be32(req + 5, addr);
    req[9] = count;
    if (!updater_command(req, reply)) { printf("reading flash 0x%05x: %s\n", addr, reply_meaning(reply[0])); return false; }
    if (be32(reply + 5) != addr || reply[9] != count) { printf("reading flash 0x%05x: the reply is for another address or length\n", addr); return false; }
    memcpy(out, reply + 10, count);
    return true;
}

static bool flash_read_range(uint32_t addr, uint32_t len, uint8_t *out) {
    for (uint32_t done = 0; done < len; ) {
        uint8_t n = (uint8_t)(len - done < FLASH_READ_MAX ? len - done : FLASH_READ_MAX);
        if (!flash_read(addr + done, n, out + done)) return false;
        done += n;
    }
    return true;
}

#ifndef ARMFLASH_NO_MAIN   /* the write command, the flasher's alone */
/* 0x14 x 8: one 256-byte page. Blocks 0-6 are posted (the box doesn't answer them), block 7 makes the box program the
   page and answer. The first page of a sector erases the sector first. */
static bool flash_write_page(uint32_t addr, const uint8_t *data) {
    for (int j = 0; j < PAGE / BLOCK; j++) {
        uint8_t req[ARM_REPORT] = { ARM_CMD_FLASH_WRITE }, reply[ARM_REPORT];
        put_be32(req + 5, addr + j * BLOCK);
        memcpy(req + 9, data + j * BLOCK, BLOCK);
        if (j < PAGE / BLOCK - 1) {
            if (!updater_send(req)) return false;
            continue;
        }
        if (!updater_command(req, reply)) {
            printf("\nwriting the page at flash 0x%05x: %s\n", addr, reply_meaning(reply[0]));
            return false;
        }
        /* Rane checks only the opcode; the address echo is expected too, but its layout is inferred. */
        static bool warned;
        if (be32(reply + 5) != addr + j * BLOCK && !warned) {
            printf("\n(note: the %s's acknowledgement doesn't echo the block's address as expected: %02x %02x %02x %02x)\n",
                   kFamily.noun, reply[5], reply[6], reply[7], reply[8]);
            warned = true;
        }
    }
    return true;
}
#endif

/* ---- the box's summary table ---- */

typedef struct { uint8_t raw[PAGE]; uint32_t len; bool valid_crc; } devtable_t;

/* Read the first page of the box's table sector: the table and its length (entry 0). */
static bool read_device_table(devtable_t *t) {
    if (!flash_read_range(TABLE_FLASH, PAGE, t->raw)) return false;
    t->len = le32(t->raw + 4);
    t->valid_crc = le32(t->raw) == TABLE_FLASH && t->len >= ENTRY_LEN && t->len <= PAGE &&
                   crc_raw(t->raw + ENTRY_LEN, t->len - ENTRY_LEN) == le32(t->raw + 8);
    return true;
}

/* The box's table with entry 0's CRC put back as it was before 0x17 (its byte 0x0A less 1), if that makes its CRC
   valid; that is the state 0x17 leaves an otherwise intact box in. */
static bool table_only_marked_by_0x17(const devtable_t *t, uint8_t fixed[PAGE]) {
    if (t->valid_crc || le32(t->raw) != TABLE_FLASH || t->len < ENTRY_LEN || t->len > PAGE) return false;
    memcpy(fixed, t->raw, PAGE);
    fixed[SELF_CRC_BYTE]--;
    return crc_raw(fixed + ENTRY_LEN, t->len - ENTRY_LEN) == le32(fixed + 8);
}

static void print_device_table(const devtable_t *t, const image_t *im) {
    printf("the %s's summary table (flash 0x4000): entry 0 CRC %s\n", kFamily.noun,
           t->valid_crc ? "valid" : "INVALID (it stays in its updater; 0x17 leaves it like this)");
    for (int i = 0; i < MAX_ENTRIES; i++) {
        const uint8_t *e = t->raw + i * ENTRY_LEN;
        if (le32(e) == 0 || (uint32_t)(i + 1) * ENTRY_LEN > (t->len <= PAGE ? t->len : PAGE)) break;
        printf("  %d: flash 0x%05x, 0x%05x bytes, CRC %08x", i, le32(e), le32(e + 4), le32(e + 8));
        if (im && im->data && i < im->nsec)
            printf("  %s", le32(e) == im->sec[i].addr && le32(e + 4) == im->sec[i].len && le32(e + 8) == im->sec[i].crc
                           ? "= image" : "differs from the image");
        printf("\n");
    }
}

/* Save the box's table sector page to <model>-table-backup-<date>.bin here. It is the only part of the flash the
   protocol can read. True if it was saved; for --update it is informational only. */
static bool save_table_backup(const devtable_t *t, const flash_model_t *m, bool informational) {
    char name[96], stamp[32];
    time_t now = time(NULL);
    strftime(stamp, sizeof stamp, "%Y%m%d-%H%M%S", localtime(&now));
    snprintf(name, sizeof name, "%s-table-backup-%s.bin", m->arg, stamp);
    /* Write it; fwrite may leave the last of it in stdio's buffer: write that out, have the system put the file on
       the disk, and close it, each checked, before the backup counts as saved. */
    int err = 0;
    FILE *f = fopen(name, "wb");
    if (!f) err = errno;
    else {
        if (fwrite(t->raw, 1, PAGE, f) != PAGE || fflush(f) != 0 || fsync(fileno(f)) != 0)
            err = errno ? errno : EIO;
        if (fclose(f) != 0 && !err) err = errno ? errno : EIO;
    }
    /* A failed backup is removed, so a short file is never taken for one; and the reason is said. */
    if (err) {
        if (f) unlink(name);
        if (informational)
            printf("(could not save the %s's summary table to %s (%s); continuing: it is informational only)\n", kFamily.noun, name, strerror(err));
        else
            printf("could not save the %s's summary table to %s (%s)\n", kFamily.noun, name, strerror(err));
        return false;
    }
    printf("saved the %s's summary table as it was to %s\n", kFamily.noun, name);
    return true;
}

/* ---- the running box, through the driver ---- */

typedef struct { uint8_t maj, min, boot, port, other, usb; uint32_t rate; bool have_ports, have_usb, have_rate; } running_t;

/* Read-only queries: version, updater flag, USB port status, USB state, and the sample rate where dev_rate reads it. */
static bool query_running(AudioObjectID hal, running_t *r) {
    uint8_t req[ARM_REPORT], reply[ARM_REPORT];
    memset(r, 0, sizeof *r);
    if (!dev_version(hal, &r->maj, &r->min)) return false;
    memset(req, 0, sizeof req); req[0] = ARM_CMD_BOOT_DEV;
    if (!dev_command(hal, req, reply)) return false;
    r->boot = reply[5];
    memset(req, 0, sizeof req); req[0] = ARM_CMD_PORTS;
    if ((r->have_ports = dev_command(hal, req, reply))) { r->port = reply[5]; r->other = reply[6]; }
    memset(req, 0, sizeof req); req[0] = ARM_CMD_USB_STATE;
    if ((r->have_usb = dev_command(hal, req, reply))) r->usb = reply[5];
    r->have_rate = dev_rate(hal, &r->rate);
    return true;
}

/* Poll until the driver lists a box of model m that answers 0x01. */
static AudioObjectID wait_for_driver(const flash_model_t *m, double seconds, uint8_t *maj, uint8_t *min) {
    for (int i = 0; i < (int)(seconds * 4); i++) {
        int other = 0;
        AudioObjectID hal = dev_find(m, &other);
        if (hal != kAudioObjectUnknown && dev_version(hal, maj, min)) return hal;
        usleep(250000);
    }
    return kAudioObjectUnknown;
}

/* Wait for the box (registry entry old_id) to leave the bus, then for a box of model m to enumerate with bcdDevice
   want_bcd (or any, with -1) under its product ID. Returns its bcdDevice, or -1 if none came; *svc (retained) and
   *id, if given, get the box. */
static int wait_for_reenumeration(const flash_model_t *m, uint64_t old_id, int want_bcd, double seconds, io_service_t *svc, uint64_t *id) {
    box_t b[4];
    for (int i = 0; i < (int)(seconds * 10); i++) {
        usleep(100000);
        int n = find_boxes(b, 4);
        int got = -1;
        for (int k = 0; k < n && got < 0; k++) {
            if (b[k].id == old_id || b[k].model != m || b[k].alt) continue;
            if (want_bcd < 0 || b[k].bcd == want_bcd) {
                got = b[k].bcd;
                if (id) *id = b[k].id;
                if (svc) { *svc = b[k].svc; IOObjectRetain(*svc); }
            }
        }
        release_boxes(b, n);
        if (got >= 0) return got;
    }
    return -1;
}

/* ---- the steps ---- */

#ifndef ARMFLASH_NO_MAIN   /* the update itself, and main: the flasher's alone */

static bool confirm(bool yes) {
    if (yes) return true;
    if (!isatty(STDIN_FILENO)) { printf("not asking without a terminal: run again with --yes to go ahead\n"); return false; }
    printf("type yes to go ahead: ");
    fflush(stdout);
    char line[16] = {0};
    if (!fgets(line, sizeof line, stdin)) return false;
    return strncmp(line, "yes", 3) == 0;
}

/* Write every section that needs it, table first, as Rane does: all of them if the box was already in its updater
   (or its table can't be read); otherwise skip section i >= 1 if the box's table gives it the image's CRC, unless an
   earlier entry of the box's table ended its table. */
static bool write_sections(const image_t *im, const devtable_t *dev, bool was_updater) {
    const uint8_t *img = im->data.bytes;
    uint32_t total = 0, done = 0;
    bool skip[MAX_ENTRIES] = { false };
    bool dev_ended = false;
    for (int i = 0; i < im->nsec; i++) {
        if (dev && le32(dev->raw + i * ENTRY_LEN) == 0) dev_ended = true;
        skip[i] = i > 0 && !was_updater && dev && !dev_ended && le32(dev->raw + i * ENTRY_LEN + 8) == im->sec[i].crc;
        if (!skip[i]) total += im->sec[i].len;
    }
    printf("writing 0x%x bytes in %u pages\n", total, total / PAGE);
    for (int i = 0; i < im->nsec; i++) {
        const section_t *s = &im->sec[i];
        if (skip[i]) { printf("  section %d (flash 0x%05x): the %s already has it (same CRC); skipped\n", i, s->addr, kFamily.noun); continue; }
        printf("  section %d (flash 0x%05x, 0x%05x bytes) ", i, s->addr, s->len);
        fflush(stdout);
        for (uint32_t p = 0; p < s->len; p += PAGE) {
            if (!flash_write_page(s->addr + p, img + s->off + p)) return false;
            done += PAGE;
            if ((p & 0xFFF) == 0) { printf("."); fflush(stdout); }
        }
        printf(" %u%%\n", total ? done * 100 / total : 100);
    }
    return true;
}

/* Read the written table back and compare it with the image's (the only part of the flash that can be read). */
static bool verify_table(const image_t *im) {
    uint8_t buf[PAGE];
    uint32_t len = im->sec[0].len;
    if (!flash_read_range(TABLE_FLASH, len, buf)) return false;
    if (memcmp(buf, (const uint8_t *)im->data.bytes + im->sec[0].off, len) != 0) {
        printf("the summary table read back from the %s differs from the image's\n", kFamily.noun);
        return false;
    }
    printf("the summary table read back from the %s matches the image\n", kFamily.noun);
    return true;
}

/* 0x16, then wait for the result: the firmware running (and, through the driver, its version), or the box still in
   its updater. */
static bool finish_and_check(const flash_model_t *m, uint64_t updater_id, const image_t *im) {
    const char *noun = kFamily.noun, *tool = kFamily.tool;
    uint8_t req[ARM_REPORT] = { ARM_CMD_FINISH }, reply[ARM_REPORT];
    bool ok = updater_command(req, reply);
    updater_close();
    if (ok) printf("finished (0x16): the %s restarts, and its boot program checks every section's CRC\n", noun);
    else printf("finish (0x16): %s; waiting to see whether the %s restarts anyway\n", reply_meaning(reply[0]), noun);

    /* Rane waits 8 s and then up to 30 s for the box. */
    int bcd = wait_for_reenumeration(m, updater_id, -1, 45, NULL, NULL);
    if (bcd < 0) { printf("the %s did not come back within 45 s; unplug it, plug it in again and run %s --check\n", noun, tool); return false; }
    if (bcd == BCD_UPDATER) {
        printf("the %s came back in its updater: its boot program found a section whose CRC doesn't match the table.\n"
               "Nothing is lost: it stays in its updater, which can be written again; run %s --update again.\n", noun, tool);
        return false;
    }
    printf("the %s is back running its firmware (bcdDevice 0x%04x)\n", noun, bcd);

    /* The version, through the driver. */
    uint8_t maj = 0, min = 0;
    AudioObjectID hal = wait_for_driver(m, 20, &maj, &min);
    if (hal == kAudioObjectUnknown) {
        /* Running at all means the boot program accepted every section; only the version is unread. */
        printf("the driver doesn't answer for it, so its version can't be read here; check with %s\n", kFamily.dump);
        return true;
    }
    uint8_t q[ARM_REPORT] = { ARM_CMD_BOOT_DEV }, r[ARM_REPORT];
    bool updater = dev_command(hal, q, r) && r[5] != 0;
    printf("the %s runs firmware %u.%02u%s\n", noun, maj, min, updater ? ", but says it is in its updater (0x13)" : "");
    if (updater) return false;
    if (im && (maj != im->maj || min != im->min)) { printf("expected %u.%02u from the image\n", im->maj, im->min); return false; }
    return true;
}

/* --leave-updater: write back the box's own table with 0x17's mark undone, then 0x16. */
static int leave_updater(const flash_model_t *m, uint64_t updater_id, const devtable_t *dev, bool yes) {
    const char *noun = kFamily.noun, *tool = kFamily.tool;
    uint8_t fixed[PAGE];
    if (dev->valid_crc) {
        printf("the %s's summary table is valid, so it is in its updater because a section fails its CRC check\n"
               "(an update that did not finish): only writing the firmware brings it back. Run %s --update.\n", noun, tool);
        return 1;
    }
    if (!table_only_marked_by_0x17(dev, fixed)) {
        printf("the %s's summary table is damaged in a way 0x17 alone doesn't explain: only writing the firmware brings it back\n", noun);
        return 1;
    }
    /* The rest of the table sector must be blank, since writing the table erases the whole sector. */
    uint8_t rest[TABLE_SECTOR_END - TABLE_FLASH - PAGE];
    if (!flash_read_range(TABLE_FLASH + PAGE, sizeof rest, rest)) return 1;
    for (size_t i = 0; i < sizeof rest; i++)
        if (rest[i] != 0xFF) { printf("the table sector holds data after the table (at 0x%05zx), which rewriting the table would erase; not doing it\n", TABLE_FLASH + PAGE + i); return 1; }

    printf("the %s's table differs from a valid one only by the mark 0x17 leaves (byte 0x0A one higher).\n"
           "%s%s can rewrite the table page with that byte put back (erasing and writing flash\n"
           "sector 4, 0x4000-0x4FFF) and restart the %s (0x16). If its other sections are intact it then runs\n"
           "the firmware it already has; if not, it stays in its updater, as now.\n", noun, kFamily.leave_mark, tool, noun);
    if (!confirm(yes)) { printf("nothing changed\n"); return 1; }
    if (!flash_write_page(TABLE_FLASH, fixed)) { printf("the table write failed; the %s stays in its updater\n", noun); return 1; }
    uint8_t back[PAGE];
    if (!flash_read_range(TABLE_FLASH, PAGE, back) || memcmp(back, fixed, PAGE) != 0) {
        printf("the table read back differs from what was written; not restarting the %s (it stays in its updater)\n", noun);
        return 1;
    }
    printf("table rewritten and read back\n");
    return finish_and_check(m, updater_id, NULL) ? 0 : 1;
}

/* ---- main ---- */

/* The rows' --model names: "a, b or c". */
static const char *model_args(void) {
    static char s[160];
    size_t k = 0;
    s[0] = 0;
    for (size_t i = 0; i < NMODELS && k < sizeof s; i++) {
        int w = snprintf(s + k, sizeof s - k, "%s%s", i == 0 ? "" : i + 1 == NMODELS ? " or " : ", ", kModels[i].arg);
        if (w < 0) break;
        k += (size_t)w;
    }
    return s;
}

/* The usage: the actions first, since one must be named. */
static void usage_to(FILE *out, const char *argv0) {
    const char *noun = kFamily.noun;
    fprintf(out, "usage: %s --update | --check | --backup-only | --leave-updater [options]\n", argv0);
    if (kFamily.check_image_arg) fprintf(out, "       %s --check [--model MODEL] IMAGE\n", argv0);
    fprintf(out, "       %s --help | --version\n", argv0);
    fprintf(out, "actions (exactly one; with none, nothing is done):\n"
                 "  --update         write the image for the %s's model, if it is newer than what it runs\n"
                 "                   (saves the %s's summary table first, and asks before writing)\n"
                 "  --check          check the image and the %s, and say what --update would do; changes nothing\n"
                 "                   (a running %s is asked only %s; --dry-run is the same;\n"
                 "                   a %s in its updater is also told whether --leave-updater would apply)\n"
                 "  --backup-only    save the table of a %s already in its updater (a read, 0x15); never writes the\n"
                 "                   flash; a running %s is refused (its table is read only in the updater)\n"
                 "  --leave-updater  %srestart a %s that 0x17 alone left in its updater, without a reflash\n"
                 "                   (asks first)\n"
                 "options, with any action: --model MODEL, --firmware PATH, --wait SECONDS\n"
                 "options for the actions that change the %s: --force and --yes with --update; --yes with\n"
                 "--leave-updater (--check and --backup-only change nothing, and take neither)\n",
            noun, noun, noun, noun, kFamily.check_asks, noun, noun, noun, kFamily.leave_mark, noun, noun);
}
/* A usage error: why, then the usage, on stderr; exit status 2. */
static int usage_error(const char *argv0, const char *why) {
    fprintf(stderr, "%s: %s\n\n", argv0, why);
    usage_to(stderr, argv0);
    return 2;
}
/* --help: what it does, the usage, each option, and the exit statuses, on stdout. */
static void help(const char *argv0) {
    const char *noun = kFamily.noun, *tool = kFamily.tool;
    printf("%s: write %s over USB,\nwith Rane's own update sequence (0x17, 0x15, 0x14, 0x16).\n"
           "\n%s\n\n", tool, kFamily.what, kFamily.help_about);
    usage_to(stdout, argv0);
    printf("\n"
           "  (no action)      nothing: %s changes the %s only when told to by name\n"
           "  --model MODEL    %s: refuse unless it is that model\n", tool, noun, model_args());
    printf("  --firmware PATH  the image, or a folder holding images (*.bin, recognised by their header); the default\n"
           "                   is %s\n"
           "  --wait SECONDS   wait up to this long for a %s to be connected\n", kFamily.firmware, noun);
    if (kFamily.check_image_arg)
        printf("  --check IMAGE    check that image file alone, as %s checks an image before writing it; no %s is\n"
               "                   looked for\n", tool, noun);
    printf("  --force          (--update only) also write an image that is older than or the same as what the %s\n"
           "                   runs, or that isn't Rane's known build for the model (it must pass every other check)\n"
           "  --yes            (--update or --leave-updater) don't ask before changing the %s\n"
           "  --help           this\n"
           "  --version        the version of the driver %s came with\n"
           "\n"
           "Images come from %s: tools/firmware/%s. Exit status:\n"
           "0 done or nothing to do%s;\n"
           "1 failed or refused; 2 bad arguments (no action included); 3 (--check) the %s would be written.\n"
           "See tools/firmware/README.md.\n",
           noun, noun, tool, kFamily.rane_copy, kFamily.extractor,
           kFamily.check_image_arg ? " (or, with IMAGE, --update would write the image)" : "", noun);
}

/* The model --model names, or NULL. */
static const flash_model_t *model_for_arg(const char *arg) {
    for (size_t i = 0; i < NMODELS; i++)
        if (!strcmp(kModels[i].arg, arg)) return &kModels[i];
    return NULL;
}

/* --check's answer for an image --update refuses without --force: it isn't Rane's known build for model m. */
static void say_not_known(const flash_model_t *m) {
    printf("check: --update would not write it: it isn't Rane's known build for the %s (--update --force writes it anyway)\n", m->name);
}

/* --check IMAGE: the checks the flasher makes of an image before it writes one, on that file alone, for model m (or,
   if m is NULL, the model its header names). No box is looked for: nothing here touches USB or the driver. 0 if
   --update would write it (without --force), 1 if not. */
static int check_image_only(const char *path, const flash_model_t *m) {
    printf("checking the image %s alone: no %s is looked for\n", path, kFamily.noun);
    if (!m) {
        NSData *d = [NSData dataWithContentsOfFile:[NSString stringWithUTF8String:path]];
        if (!d) { printf("cannot read %s\n", path); return 1; }
        if (!(m = image_model(d.bytes, d.length))) { say_not_family(path); return 1; }
    }
    image_t im = {0};
    if (!load_image(path, m, &im)) return 1;
    if (!im.known) { say_not_known(m); return 1; }
    printf("check: the image passes every check %s makes before writing a %s\n", kFamily.tool, m->name);
    return 0;
}

int main(int argc, char **argv) {
  @autoreleasepool {
    const char *noun = kFamily.noun, *tool = kFamily.tool;
    if (!family_consistent()) { printf("%s: its model table doesn't match its own headers (a build error); not running\n", tool); return 1; }
    const char *fw = kFamily.firmware, *image_only = NULL;
    const flash_model_t *want = NULL;
    bool update = false, check = false, backup_only = false, leave = false;
    bool force = false, yes = false, fw_given = false, wait_given = false;
    int actions = 0, waitsecs = 0;
    /* The arguments: exactly one action, and the options that go with it. Nothing below runs until they are valid,
       so a mistyped or missing action never reaches the box. */
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--help") || !strcmp(argv[i], "-h")) { help(argv[0]); return 0; }
        else if (!strcmp(argv[i], "--version")) { printf("%s %s\n", tool, ARMFLASH_VERSION); return 0; }
        else if (!strcmp(argv[i], "--update")) { update = true; actions++; }
        else if (!strcmp(argv[i], "--check") || !strcmp(argv[i], "--dry-run")) { check = true; actions++; }
        else if (!strcmp(argv[i], "--backup-only")) { backup_only = true; actions++; }
        else if (!strcmp(argv[i], "--leave-updater")) { leave = true; actions++; }
        else if (!strcmp(argv[i], "--force")) force = true;
        else if (!strcmp(argv[i], "--yes")) yes = true;
        else if (!strcmp(argv[i], "--firmware") && i + 1 < argc) { fw = argv[++i]; fw_given = true; }
        else if (!strcmp(argv[i], "--wait") && i + 1 < argc) { waitsecs = atoi(argv[++i]); wait_given = true; }
        else if (!strcmp(argv[i], "--model") && i + 1 < argc) {
            if (!(want = model_for_arg(argv[++i]))) {
                fprintf(stderr, "unknown model %s: %s\n", argv[i], model_args());
                return 2;
            }
        }
        else if (kFamily.check_image_arg && argv[i][0] != '-' && !image_only) image_only = argv[i];
        else return usage_error(argv[0], "unknown argument");
    }
    char why[160];
    snprintf(why, sizeof why, "no action given: name one (%s never changes the %s unless asked to)", tool, noun);
    if (actions == 0) return usage_error(argv[0], why);
    if (actions > 1) return usage_error(argv[0], "more than one action given: name exactly one");
    /* --force and --yes change how the box is changed, so they go only with an action that changes it: --force with
       --update; --yes with --update or --leave-updater. */
    if (force && !update) return usage_error(argv[0], "--force goes with --update only");
    if (yes && !update && !leave) return usage_error(argv[0], "--yes goes with --update or --leave-updater only");
    if (image_only && (!check || fw_given || wait_given))
        return usage_error(argv[0], "an IMAGE argument is only for --check (with --model), and checks that file alone; "
                                    "to write an image, give it with --firmware");
#ifdef ARMFLASH_ARGS_ONLY
    /* The argument test's build: report what was parsed and stop, before any image is read or any device is looked
       for. */
    printf("action %s; force %d; yes %d; model %s; firmware %s; wait %d; image %s\n",
           update ? "update" : check ? "check" : backup_only ? "backup-only" : "leave-updater", force, yes,
           want ? want->arg : "-", fw_given ? fw : "-", waitsecs, image_only ? image_only : "-");
    return 0;
#endif

    /* --check IMAGE: that file alone, before anything looks for a box. */
    if (image_only) return check_image_only(image_only, want);

    /* Find the box: exactly one USB device of the family, running its firmware (reached through the driver's device
       for its model) or in its updater (opened directly). */
    box_t b[4];
    int n = 0;
    AudioObjectID hal = kAudioObjectUnknown;
    for (int i = 0; ; i++) {
        n = find_boxes(b, 4);
        if (n > 1) { printf("%d %s USB devices are connected (both of a %s's USB ports, or two %s); connect only one\n", n, kFamily.usb_devices, noun, kFamily.nouns); release_boxes(b, n); return 1; }
        if (n == 1 && b[0].alt) { printf("the %s is using its alternate USB identity (product ID 0x%04x, set by command 0x1a): power-cycle it first\n", b[0].model->name, b[0].pid); release_boxes(b, n); return 1; }
        if (n == 1 && b[0].bcd == BCD_UPDATER) break;
        if (n == 1 && b[0].bcd != BCD_RUNNING) { printf("the %s reports bcdDevice 0x%04x, neither running firmware (0x0100) nor its updater (0x9900); not touching it\n", b[0].model->name, b[0].bcd); release_boxes(b, n); return 1; }
        uint8_t maj, min;
        int other = 0;
        hal = n == 1 ? dev_find(b[0].model, &other) : kAudioObjectUnknown;
        if (hal != kAudioObjectUnknown && dev_version(hal, &maj, &min)) break;
        /* Out of time: say which of no box, no driver, the driver's device for another model, or no answer it was. */
        const flash_model_t *seen = n ? b[0].model : NULL;
        release_boxes(b, n);
        if (i >= waitsecs * 4) {
            if (!seen) printf("no %s found\n", kFamily.any);
            else if (other) printf("the %s is connected, but the driver's device is for another model (product ID 0x%04x)\n", seen->name, other);
            else if (hal == kAudioObjectUnknown) printf("the %s is connected, but %s, which %s talks to a running %s through, has no device for it (is it installed?)\n", seen->name, kFamily.driver, tool, noun);
            else printf("the %s doesn't answer through the driver (if it was just connected, it may still be starting: run again with --wait 10;\n"
                        "or another program is using it)\n", seen->name);
            return 1;
        }
        if (i == 0) printf("waiting up to %d s for %s...\n", waitsecs, kFamily.an_any);
        usleep(250000);
    }
    const flash_model_t *model = b[0].model;
    if (want && want != model) {
        printf("the %s connected is a %s, not the %s --model names; nothing changed\n", noun, model->name, want->name);
        release_boxes(b, n);
        return 1;
    }

    /* The image for its model, once there is a box to check it against, and before any command that can change the
       box (--leave-updater writes none, but compares with one if there is one; --backup-only needs none). --check
       refuses what --update would. */
    image_t im = {0};
    bool have_image = !backup_only && load_image(fw, model, &im);
    if ((!have_image && !leave && !backup_only) || (have_image && !im.known && !force && (update || check))) {
        if (have_image && check) say_not_known(model);
        else if (have_image) printf("not writing an image that isn't Rane's known build for the %s without --force\n", model->name);
        release_boxes(b, n);
        return 1;
    }

    bool was_updater = b[0].bcd == BCD_UPDATER;
    uint64_t box_id = b[0].id;
    io_service_t updater_svc = IO_OBJECT_NULL;
    if (was_updater) { updater_svc = b[0].svc; IOObjectRetain(updater_svc); }
    release_boxes(b, n);

    if (!was_updater) {
        /* A running box: what it runs, and whether anything stands in the way. */
        if (leave) { printf("the %s is running its firmware, not its updater: nothing to leave\n", model->name); return 0; }
        if (backup_only) {
            printf("the %s is running its firmware: its summary table can be read only in its updater, which only 0x17\n"
                   "starts (and 0x17 changes the %s), so --backup-only reads nothing; nothing changed. --update saves the\n"
                   "table first, before it writes anything.\n", model->name, noun);
            return 1;
        }
        running_t r;
        if (!query_running(hal, &r)) { printf("the %s doesn't answer its version and updater flag (0x01, 0x13)\n", model->name); return 1; }
        printf("%s running firmware %u.%02u", model->name, r.maj, r.min);
        if (r.have_ports) printf(", on its USB port %c, %s on the other", r.port ? 'B' : 'A', r.other ? "a computer" : "nothing");
        if (r.have_usb) printf(", %s", r.usb == 2 ? "high speed" : r.usb == 1 ? "full speed" : "USB not configured");
        if (r.have_rate) printf(", %u Hz", r.rate);
        printf("\n");
        if (r.boot) { printf("but it answers 0x13 as if it were in its updater (0x%02x): not touching it\n", r.boot); return 1; }

        /* Not over newer or equal firmware, unless forced. */
        int cmp = (im.maj << 8 | im.min) - (r.maj << 8 | r.min);
        if (cmp < 0 && !force) {
            printf("the %s runs %u.%02u, newer than the image's %u.%02u: not writing it (--force writes it anyway)\n", noun, r.maj, r.min, im.maj, im.min);
            return 0;
        }
        if (cmp == 0 && !force) {
            /* The verdict last, as one line: a caller reads the last line (hwtest's firmware check). */
            printf("(Its boot program checked every section against its table at its last reset. Comparing that\n"
                   "table with the image's needs the updater; --force updates anyway.)\n");
            printf("the %s already runs %u.%02u, the image's version: nothing to do\n", noun, r.maj, r.min);
            return 0;
        }

        /* Nothing may be using it. */
        if (dev_is_streaming(hal)) { printf("the %s is in use for audio; stop playback (or quit the app using it) and try again\n", model->name); return 1; }
        if (r.have_ports && r.other) { printf("a computer is connected to the %s's other USB port; disconnect it first (the updater takes writes from one port only)\n", noun); return 1; }

        printf("\nTo update, %s will:\n"
               "  1. send 0x17: the %s marks its firmware invalid (rewriting flash sector 4) and restarts in its\n"
               "     updater. From here until step 4 succeeds, the %s has no audio, at every power-up;\n"
               "  2. open the updater, read the %s's summary table and save it to a file here;\n"
               "  3. write the summary table and each section whose CRC differs from the image's;\n"
               "  4. read the table back, send 0x16 (the %s restarts; its boot program checks every section's CRC)\n"
               "     and check the %s comes back running %u.%02u.\n"
               "If anything fails after step 1 (or the cable is pulled), the %s stays in its updater and %s\n"
               "can be run again: the updater itself can't be overwritten. This is from the analysis of Rane's\n"
               "code%s.\n", tool, noun, noun, noun, noun, noun, im.maj, im.min, noun, tool, kFamily.analysis_note);
        if (check) { printf("check: would update %u.%02u -> %u.%02u\n", r.maj, r.min, im.maj, im.min); return EXIT_WOULD_WRITE; }
        if (!confirm(yes)) { printf("nothing changed\n"); return 1; }

        /* 1: into the updater. */
        uint8_t req[ARM_REPORT] = { ARM_CMD_ENTER_UPDATER }, reply[ARM_REPORT];
        bool ok = dev_command(hal, req, reply);
        if (!ok && reply[0] == REPLY_REFUSED) printf("the %s refused 0x17 (its flash operation failed); waiting to see whether it restarts\n", noun);
        else if (!ok) printf("0x17: %s; waiting to see whether the %s restarts\n", reply_meaning(reply[0]), noun);
        else printf("0x17 acknowledged: the %s is restarting in its updater\n", noun);
        if (wait_for_reenumeration(model, box_id, BCD_UPDATER, 45, &updater_svc, &box_id) < 0) {
            int other = 0;
            AudioObjectID h = dev_find(model, &other);
            uint8_t maj, min;
            if (h != kAudioObjectUnknown && dev_version(h, &maj, &min))
                printf("the %s did not enter its updater and is still running %u.%02u; nothing was written\n", noun, maj, min);
            else
                printf("the %s did not come back in its updater within 45 s. Unplug it, plug it in again, and run\n"
                       "%s --update again (if 0x17 took effect it comes up in its updater, and %s continues from there)\n", noun, tool, tool);
            return 1;
        }
        printf("the %s is in its updater (bcdDevice 0x9900)\n", noun);
    } else {
        printf("%s in its firmware updater (bcdDevice 0x9900): no firmware is running", model->name);
        if (leave || backup_only) printf("\n");
        else printf("; %s writes every section (the version it would replace can't be read)\n", tool);
    }

    /* 2: open the updater; its flag and version (informational: the updater answers its own). */
    bool opened = updater_open(updater_svc);
    IOObjectRelease(updater_svc);
    if (!opened) {
        printf("the %s stays in its updater; run %s %s again%s\n", noun, tool,
               leave ? "--leave-updater" : backup_only ? "--backup-only" : check ? "--check" : "--update",
               was_updater ? "" : " (it continues from there)");
        return 1;
    }
    uint8_t req[ARM_REPORT] = { ARM_CMD_BOOT_DEV }, reply[ARM_REPORT];
    if (updater_command(req, reply)) printf("updater flag (0x13): %u\n", reply[5]);
    else printf("updater flag (0x13): %s\n", reply_meaning(reply[0]));
    memset(req, 0, sizeof req); req[0] = ARM_CMD_VERSION;
    if (updater_command(req, reply)) printf("the updater reports version %u.%02u (its own)\n", reply[5], reply[6]);

    /* The box's table: the backup, and what decides which sections are written. */
    devtable_t dev;
    bool have_dev = read_device_table(&dev);
    if (have_dev) print_device_table(&dev, have_image ? &im : NULL);
    else printf("could not read the %s's summary table%s\n", noun, leave || backup_only ? "" : "; every section will be written");

    /* --backup-only: the table's sector page, saved; nothing written to the box. */
    if (backup_only) {
        updater_close();
        if (!have_dev) { printf("nothing saved; nothing changed\n"); return 1; }
        bool saved = save_table_backup(&dev, model, false);
        printf("nothing changed on the %s\n", noun);
        return saved ? 0 : 1;
    }
    if (leave) {
        int rc = have_dev ? leave_updater(model, box_id, &dev, yes) : 1;
        updater_close();
        return rc;
    }
    if (check) {
        updater_close();
        uint8_t fixed[PAGE];
        printf("check: would write the firmware %u.%02u (every section) and restart the %s\n", im.maj, im.min, noun);
        if (have_dev && table_only_marked_by_0x17(&dev, fixed))
            printf("(its table carries only 0x17's mark: --leave-updater%s could restart it without writing the firmware)\n", kFamily.leave_aside);
        return EXIT_WOULD_WRITE;
    }
    if (have_dev) save_table_backup(&dev, model, true);
    if (was_updater) {
        printf("\n%s will write every section of %u.%02u, table first, read the table back, send 0x16 and check the\n"
               "%s comes back running it. If anything fails it stays in its updater and %s --update can be run again.\n"
               "This is from the analysis of Rane's code%s.\n", tool, im.maj, im.min, noun, tool, kFamily.analysis_note);
        if (!confirm(yes)) { updater_close(); printf("nothing changed\n"); return 1; }
    }

    /* 3: the sections; 4: the table read back, 0x16, the result. */
    if (!write_sections(&im, have_dev && !was_updater ? &dev : NULL, was_updater) || !verify_table(&im)) {
        updater_close();
        printf("FAILED. The %s stays in its updater (it has no audio until updated); run %s --update again.\n", noun, tool);
        return 1;
    }
    if (!finish_and_check(model, box_id, &im)) return 1;
    printf("done: the %s runs %u.%02u. What was checked: every written page was acknowledged, the table read back\n"
           "matched, and the %s's boot program accepted every section's CRC. The sections themselves can't be read back.\n",
           noun, im.maj, im.min, noun);
    return 0;
  }
}
#endif
