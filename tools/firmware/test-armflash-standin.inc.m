// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * The stand-in box for the ARM-family flasher's stand-in test (tools/firmware/test-<flasher>-standin.sh), shared by
 * sl4flash and sixtyflash. A device's test-<flasher>-standin.m defines STANDIN_REPORT (its report length), PID_MAIN and
 * PID_ALT (its stand-in model's product ID and alternate product ID) and PID_OTHER (another model's product ID, or 0),
 * includes this, and then defines its passthrough's functions over standin_find_device, standin_version,
 * standin_streaming, standin_command and standin_rate. This file stands in for everything the flasher reaches a box
 * through:
 * - the USB registry: the calls armflash.inc.m makes are renamed to fake_* when it is built for the test;
 * - the driver's passthrough, for a running box (through the device's .m, in place of its passthrough's .m);
 * - IOUSBHost, for a box in its firmware updater, which the flasher opens directly (test-armflash-standin.h, in place of
 *   <IOUSBHost/IOUSBHost.h>): the updater's HID interface and its two interrupt pipes;
 * - usleep, renamed to fake_usleep, which returns at once: the flasher counts its waits for a box in polls, so a wait
 *   for one that never comes ends at once;
 * - isatty, renamed to fake_isatty: stdin is a terminal only with TTY=yes, so a test can answer the flasher's question.
 * Nothing here opens a device, so the test can't reach one. The box is what the environment says:
 *   BOX        none, running, updater, two (two of the model), alt (under its alternate product ID, as 0x1a leaves it)
 *              or odd (bcdDevice 0x0200)
 *   HAL        no: the driver has no device for it; other: the driver's device is for model PID_OTHER
 *   VERSION    the version the running box gives, "2.40"; "": it doesn't answer. AFTER: the one it gives once 0x16 has
 *              restarted it
 *   BOOT       the running box's answer to 0x13 ("" or 0: running firmware)
 *   OTHER      yes: a computer is on the box's other USB port
 *   STREAMING  yes: an app is using the box
 *   FLASH      a 512 KiB file, the box's flash: what 0x15 reads and 0x14 writes, what 0x17 marks, and what the boot
 *              program checks at the reset after 0x16, as armflash.inc.m's header gives them
 *   FLASH_OUT  if set, where the flash is written when the flasher exits, with the box's state (running, updater or
 *              gone) in FLASH_OUT.state: a second run can start from where the first left the box
 *   FAIL       at most one thing that goes wrong (each named where it is done below): enter, gone, alt, other, stale,
 *              query, open, read, write, port, echo, verify, finish, boot, restart, driver, flag; or the cable pulled
 *              with the box open in its updater: dropped (at the flasher's question), dropped-query (at the first
 *              command), dropped-reply (that command's reply in, not yet read), dropped-write (between two blocks)
 *   TTY        yes: stdin is a terminal
 * Each command that changes the box (0x17, each 0x14 page by its address, 0x16, and any command the stand-in doesn't
 * know) is logged to the file WROTE, every command sent to SENT, and each look for the box (the USB registry's, the
 * driver's) to LOOK, so a test can tell what was sent, in order, and that nothing was.
 */
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/IOUSBLib.h>
#import <IOUSBHost/IOUSBHost.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#include <mach/mach.h>
#include <sys/mman.h>

#define CMD_VERSION    0x01       /* the commands the stand-in answers: docs/SL4-COMMANDS.md and docs/SIXTY-COMMANDS.md */
#define CMD_USB_STATE  0x0a
#define CMD_BOOT_DEV   0x13
#define CMD_WRITE      0x14
#define CMD_READ       0x15
#define CMD_FINISH     0x16
#define CMD_ENTER      0x17
#define CMD_PORTS      0x45
#define ITER_MATCH     1          /* the registry's iterators: the boxes found, and the device's interfaces */
#define ITER_CHILDREN  2
#define SVC_BOX        11         /* the box's registry entry; the second box's is 12 */
#define SVC_DEVICE     21         /* the opened device's */
#define SVC_HID        31         /* its HID interface's */
#define FLASH_SIZE     0x80000
#define TABLE          0x4000
#define SECTOR         0x1000

static const char *env(const char *k) { const char *v = getenv(k); return v ? v : ""; }
static bool is(const char *k, const char *v) { return strcmp(env(k), v) == 0; }
static void note(const char *file, const char *what) {
    FILE *f = fopen(env(file), "a");
    if (f) { fprintf(f, "%s\n", what); fclose(f); }
}
static uint32_t be32(const uint8_t *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }
static uint32_t le32(const uint8_t *p) { return (uint32_t)p[3] << 24 | (uint32_t)p[2] << 16 | (uint32_t)p[1] << 8 | p[0]; }
static void put_be32(uint8_t *p, uint32_t v) { p[0] = v >> 24; p[1] = v >> 16; p[2] = v >> 8; p[3] = (uint8_t)v; }
/* The summary table's CRC, as the boot program computes it (armflash.inc.m's crc_raw). */
static uint32_t crc_raw(const uint8_t *p, size_t n) {
    uint32_t c = 0xFFFFFFFFu, r = 0;
    for (size_t i = 0; i < n; i++) { c ^= p[i]; for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320u & (0u - (c & 1u))); }
    for (int i = 0; i < 32; i++) { r = (r << 1) | (c & 1u); c >>= 1; }
    return r;
}

/* ---- the box ---- */

enum { GONE, RUNNING, UPDATER };
static int g_state = -1;
static int g_gen;                 /* counts its enumerations: each gives it a new registry entry ID */
static bool g_restarted;          /* 0x16 has restarted it */
static bool g_written;            /* a 0x14 has reached it */
static bool g_as_alt;             /* it answers to PID_ALT (BOX=alt, or FAIL=alt after 0x17) */
static bool g_as_other;           /* it answers to PID_OTHER (FAIL=other after 0x17) */
static bool g_erased[FLASH_SIZE / SECTOR];   /* sectors erased since the last reset */
static uint8_t g_flash[FLASH_SIZE];

/* FLASH_OUT: the flash and the box's state, as the flasher leaves them. */
static void box_save(void) {
    char state[1024];
    FILE *f = fopen(env("FLASH_OUT"), "wb");
    if (f) { fwrite(g_flash, 1, sizeof g_flash, f); fclose(f); }
    snprintf(state, sizeof state, "%s.state", env("FLASH_OUT"));
    if ((f = fopen(state, "w"))) { fprintf(f, "%s\n", g_state == RUNNING ? "running" : g_state == UPDATER ? "updater" : "gone"); fclose(f); }
}

static void box_init(void) {
    if (g_state >= 0) return;
    g_state = is("BOX", "none") ? GONE : is("BOX", "updater") ? UPDATER : RUNNING;
    g_as_alt = is("BOX", "alt");
    FILE *f = fopen(env("FLASH"), "rb");
    if (!f || fread(g_flash, 1, sizeof g_flash, f) != sizeof g_flash) { printf("stand-in: no FLASH file\n"); exit(99); }
    fclose(f);
    if (*env("FLASH_OUT")) atexit(box_save);
}

/* The boot program at a reset: the table's own CRC, then every section's against the table. */
static bool flash_valid(void) {
    const uint8_t *t = g_flash + TABLE;
    uint32_t len = le32(t + 4);
    if (le32(t) != TABLE || len < 12 || len > 256 || crc_raw(t + 12, len - 12) != le32(t + 8)) return false;
    for (uint32_t i = 1; i < len / 12; i++) {
        const uint8_t *e = t + i * 12;
        uint32_t addr = le32(e), n = le32(e + 4);
        if (addr == 0) break;
        if ((uint64_t)addr + n > FLASH_SIZE || crc_raw(g_flash + addr, n) != le32(e + 8)) return false;
    }
    return true;
}

/* 0x16's reset: running if the boot program accepts the flash, else in the updater (FAIL=boot: in the updater whatever
   the flash holds; FAIL=restart: the box doesn't come back). */
static void box_restart(void) {
    g_restarted = true;
    memset(g_erased, 0, sizeof g_erased);
    if (is("FAIL", "restart")) { g_state = GONE; return; }
    g_gen++;
    g_state = !is("FAIL", "boot") && flash_valid() ? RUNNING : UPDATER;
}

/* A command to the box in its updater; true if it answers. */
static bool updater_answer(const uint8_t *req, uint8_t reply[STANDIN_REPORT]) {
    static uint8_t page[256];
    static bool first_page = true;
    char s[16];
    snprintf(s, sizeof s, "0x%02x", req[0]);
    note("SENT", s);
    memset(reply, 0, STANDIN_REPORT);
    memcpy(reply, req, 5);
    switch (req[0]) {
    case CMD_BOOT_DEV:
        reply[5] = 1;
        return true;
    case CMD_VERSION:             /* the updater's own version */
        reply[5] = 0; reply[6] = 1;
        return true;
    case CMD_READ: {              /* FAIL=read: refused until the first 0x14 */
        uint32_t addr = be32(req + 5), n = req[9];
        if ((is("FAIL", "read") && !g_written) || n > 54 || addr < TABLE || addr + n > TABLE + SECTOR) { reply[0] = 0xFE; return true; }
        put_be32(reply + 5, addr);
        reply[9] = (uint8_t)n;
        memcpy(reply + 10, g_flash + addr, n);
        return true;
    }
    case CMD_WRITE: {             /* blocks 0-6 are posted; the eighth programs the page and is answered */
        uint32_t addr = be32(req + 5), at = addr & ~0xFFu;
        g_written = true;
        memcpy(page + (addr & 0xE0), req + 9, 32);
        if ((addr & 0xE0) != 0xE0) return false;
        snprintf(s, sizeof s, "0x14:%05x", at);
        note("WROTE", s);
        bool first = first_page;
        first_page = false;
        /* FAIL=write: the page at 0x06000 is refused; FAIL=port: the first page belongs to the other port */
        if (at < TABLE || at + 256 > FLASH_SIZE || (is("FAIL", "write") && at == 0x6000)) { reply[0] = 0xFE; return true; }
        if (is("FAIL", "port") && first) { reply[0] = 0xFD; return true; }
        /* The first page written to a sector erases the sector. */
        if (!g_erased[at / SECTOR]) { memset(g_flash + at / SECTOR * SECTOR, 0xFF, SECTOR); g_erased[at / SECTOR] = true; }
        memcpy(g_flash + at, page, 256);
        /* FAIL=verify: the table page programs wrongly; FAIL=echo: the answer doesn't echo the address */
        if (is("FAIL", "verify") && at == TABLE) g_flash[at + 0x20] ^= 1;
        if (!is("FAIL", "echo")) put_be32(reply + 5, addr);
        return true;
    }
    case CMD_FINISH:              /* FAIL=finish: refused, but the box restarts all the same */
        note("WROTE", s);
        if (is("FAIL", "finish")) reply[0] = 0xFE;
        box_restart();
        return true;
    default:
        note("WROTE", s);
        reply[0] = 0xFF;
        return true;
    }
}

/* ---- the USB registry: one product ID is asked for at a time ---- */

static int g_left, g_children;
kern_return_t fake_match(mach_port_t port, CFDictionaryRef m, io_iterator_t *it) {
    box_init();
    note("LOOK", "usb");
    int pid = [((__bridge NSDictionary *)m)[@kUSBProductID] intValue];
    CFRelease(m);
    g_left = g_state != GONE && pid == (g_as_other ? PID_OTHER : g_as_alt ? PID_ALT : PID_MAIN) ? (is("BOX", "two") ? 2 : 1) : 0;
    *it = ITER_MATCH;
    return KERN_SUCCESS;
}
kern_return_t fake_children(io_registry_entry_t e, const io_name_t plane, io_iterator_t *it) {
    g_children = e == SVC_DEVICE;
    *it = ITER_CHILDREN;
    return KERN_SUCCESS;
}
io_object_t fake_next(io_iterator_t it) {
    if (it == ITER_CHILDREN) return g_children-- > 0 ? SVC_HID : IO_OBJECT_NULL;
    return g_left > 0 ? (io_object_t)(SVC_BOX + --g_left) : IO_OBJECT_NULL;
}
kern_return_t fake_release(io_object_t o) { return KERN_SUCCESS; }
kern_return_t fake_retain(io_object_t o) { return KERN_SUCCESS; }
kern_return_t fake_id(io_registry_entry_t e, uint64_t *id) { *id = e + 100 * (uint64_t)g_gen; return KERN_SUCCESS; }
CFTypeRef fake_prop(io_registry_entry_t e, CFStringRef key, CFAllocatorRef a, IOOptionBits o) {
    int v;
    if (CFEqual(key, CFSTR(kUSBDeviceReleaseNumber))) v = is("BOX", "odd") ? 0x0200 : g_state == UPDATER ? 0x9900 : 0x0100;
    else if (CFEqual(key, CFSTR("bInterfaceClass")) && e == SVC_HID) v = kUSBHIDInterfaceClass;
    else return NULL;
    return CFNumberCreate(NULL, kCFNumberIntType, &v);
}
int fake_usleep(useconds_t us) { return 0; }
static void box_dropped(void);    /* below */
/* The flasher looks at stdin just before its question: FAIL=dropped pulls the cable there. */
int fake_isatty(int fd) { if (is("FAIL", "dropped")) box_dropped(); return is("TTY", "yes"); }

/* ---- the driver's passthrough: the running box ---- */

/* The driver's device for the running box, or kAudioObjectUnknown; *pid gets the product ID of its model. */
static AudioObjectID standin_find_device(int *pid) {
    box_init();
    note("LOOK", "driver");
    /* FAIL=driver: no device for the box once 0x16 has restarted it */
    if (g_state != RUNNING || is("HAL", "no") || (g_restarted && is("FAIL", "driver"))) return kAudioObjectUnknown;
    *pid = is("HAL", "other") && PID_OTHER ? PID_OTHER : PID_MAIN;
    return 42;
}
static bool standin_version(uint8_t *maj, uint8_t *min) {
    unsigned a, b;
    note("SENT", "0x01");
    if (g_state != RUNNING || sscanf(env(g_restarted ? "AFTER" : "VERSION"), "%u.%u", &a, &b) != 2) return false;
    *maj = (uint8_t)a; *min = (uint8_t)b;
    return true;
}
static bool standin_streaming(void) { return is("STREAMING", "yes"); }
/* 0x4A, where the device has it: the box's rate. */
__attribute__((unused)) static bool standin_rate(uint32_t *rate) {
    note("SENT", "0x4a");
    if (g_state != RUNNING) return false;
    *rate = 48000;
    return true;
}
static bool standin_command(uint8_t req[STANDIN_REPORT], uint8_t reply[STANDIN_REPORT]) {
    char s[16];
    snprintf(s, sizeof s, "0x%02x", req[0]);
    note("SENT", s);
    memset(reply, 0, STANDIN_REPORT);
    if (g_state != RUNNING) return false;
    reply[0] = req[0];
    switch (req[0]) {
    case CMD_BOOT_DEV:            /* FAIL=query: not answered; FAIL=flag: "updater" once restarted */
        if (is("FAIL", "query") && !g_restarted) { reply[0] = 0; return false; }
        reply[5] = g_restarted ? is("FAIL", "flag") : (uint8_t)atoi(env("BOOT"));
        return true;
    case CMD_PORTS:
        reply[5] = 1;             /* this computer on port B */
        reply[6] = is("OTHER", "yes");
        return true;
    case CMD_USB_STATE:
        reply[5] = 2;
        return true;
    case CMD_ENTER:               /* FAIL=enter: refused, and the box keeps running; FAIL=gone: it doesn't come back;
                                     FAIL=alt: it comes back in its updater under its alternate product ID; FAIL=other:
                                     as model PID_OTHER (where there is one); FAIL=stale: under the registry entry it
                                     had (the old one, which the flasher must pass over) */
        note("WROTE", s);
        if (is("FAIL", "enter")) { reply[0] = 0xFE; return false; }
        g_flash[TABLE + 0x0A]++;
        g_state = is("FAIL", "gone") ? GONE : UPDATER;
        if (is("FAIL", "alt")) g_as_alt = true;
        if (is("FAIL", "other") && PID_OTHER) g_as_other = true;
        if (!is("FAIL", "stale")) g_gen++;
        return true;
    default:
        note("WROTE", s);
        reply[0] = 0xFF;
        return false;
    }
}

/* ---- IOUSBHost: the box in its updater ---- */

static StandInUSBHostPipe *g_in_pipe;

/* ioDataWithCapacity:'s memory: whole pages of its own. When the box goes, macOS 12 to 14 takes them away from under
   whoever still has the buffer, which box_dropped does here: touching one then ends the flasher by a signal. */
#define IO_BUFFERS 8
static struct { void *p; size_t n; } g_io[IO_BUFFERS];
static int g_io_n;
@interface StandInIOData : NSMutableData
@end
@implementation StandInIOData {
    void *_p;
    NSUInteger _n, _cap;
}
- (instancetype)initWithCapacity:(NSUInteger)n {
    if (!(self = [super init])) return nil;
    _n = n;
    _cap = (n + vm_page_size - 1) / vm_page_size * vm_page_size;
    _p = mmap(NULL, _cap, PROT_READ | PROT_WRITE, MAP_ANON | MAP_SHARED, -1, 0);
    if (_p == MAP_FAILED || g_io_n == IO_BUFFERS) { printf("stand-in: no memory for a buffer\n"); exit(99); }
    g_io[g_io_n].p = _p;
    g_io[g_io_n++].n = _cap;
    return self;
}
- (NSUInteger)length { return _n; }
- (void)setLength:(NSUInteger)n { _n = n; }
- (const void *)bytes { return _p; }
- (void *)mutableBytes { return _p; }
- (void)dealloc {
    for (int i = 0; i < g_io_n; i++) if (g_io[i].p == _p) g_io[i] = g_io[--g_io_n];
    munmap(_p, _cap);
}
@end
/* The cable pulled, if the box is open in its updater: its buffers' memory goes, and every send after it fails. */
static bool g_dropped;
static void box_dropped(void) {
    if (g_state != UPDATER || !g_io_n || g_dropped) return;
    g_dropped = true;
    g_state = GONE;
    for (int i = 0; i < g_io_n; i++) mprotect(g_io[i].p, g_io[i].n, PROT_NONE);
}

@implementation StandInUSBHostPipe {
    dispatch_queue_t _q;
    NSMutableArray<NSData *> *_replies;
    NSMutableData *_buf;
    IOUSBHostCompletionHandler _handler;
}
- (instancetype)initWithQueue:(dispatch_queue_t)q {
    if ((self = [super init])) { _q = q; _replies = [NSMutableArray array]; }
    return self;
}
/* With a read queued and a reply waiting: the reply into the read's buffer, and its completion on the queue. */
- (void)deliver {
    if (!_handler || !_replies.count) return;
    NSData *r = _replies[0];
    [_replies removeObjectAtIndex:0];
    memcpy(_buf.mutableBytes, r.bytes, r.length);
    IOUSBHostCompletionHandler h = _handler;
    NSUInteger n = r.length;
    _handler = nil; _buf = nil;
    dispatch_async(_q, ^{ if (is("FAIL", "dropped-reply")) box_dropped(); h(kIOReturnSuccess, n); });
}
- (void)reply:(const uint8_t *)r { @synchronized (self) { [_replies addObject:[NSData dataWithBytes:r length:STANDIN_REPORT]]; [self deliver]; } }
- (BOOL)clearStallWithError:(NSError **)error { return YES; }
- (BOOL)abortWithError:(NSError **)error {
    IOUSBHostCompletionHandler h;
    @synchronized (self) { h = _handler; _handler = nil; _buf = nil; }
    if (h) dispatch_async(_q, ^{ h(kIOReturnAborted, 0); });
    return YES;
}
- (BOOL)sendIORequestWithData:(NSMutableData *)data bytesTransferred:(NSUInteger *)sent
            completionTimeout:(NSTimeInterval)timeout error:(NSError **)error {
    uint8_t reply[STANDIN_REPORT];
    if (is("FAIL", "dropped-query")) box_dropped();
    if (g_dropped) {
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:ENXIO userInfo:nil];
        return NO;
    }
    bool third = ((const uint8_t *)data.bytes)[0] == CMD_WRITE && (be32((const uint8_t *)data.bytes + 5) & 0xFF) == 0x40;
    if (updater_answer(data.bytes, reply)) [g_in_pipe reply:reply];
    *sent = data.length;
    if (third && is("FAIL", "dropped-write")) box_dropped();   /* a page's third block taken */
    return YES;
}
- (BOOL)enqueueIORequestWithData:(NSMutableData *)data completionTimeout:(NSTimeInterval)timeout
                           error:(NSError **)error completionHandler:(IOUSBHostCompletionHandler)handler {
    if (g_dropped) return NO;
    @synchronized (self) { _buf = data; _handler = handler; [self deliver]; }
    return YES;
}
@end

static uint8_t g_cfg[9];          /* a configuration descriptor, there so the device counts as configured */

@implementation StandInUSBHostDevice
- (instancetype)initWithIOService:(io_service_t)service options:(IOUSBHostObjectInitOptions)options
                            queue:(dispatch_queue_t)queue error:(NSError **)error
                  interestHandler:(IOUSBHostInterestHandler)handler {
    return [super init];
}
- (io_service_t)ioService { return SVC_DEVICE; }
- (const IOUSBConfigurationDescriptor *)configurationDescriptor { return (const IOUSBConfigurationDescriptor *)g_cfg; }
- (BOOL)configureWithValue:(NSUInteger)value matchInterfaces:(BOOL)match error:(NSError **)error { return YES; }
- (void)destroy {}
@end

@implementation StandInUSBHostInterface {
    dispatch_queue_t _q;
}
/* FAIL=open: the HID interface can't be opened. */
- (instancetype)initWithIOService:(io_service_t)service options:(IOUSBHostObjectInitOptions)options
                            queue:(dispatch_queue_t)queue error:(NSError **)error
                  interestHandler:(IOUSBHostInterestHandler)handler {
    if (is("FAIL", "open")) {
        if (error) *error = [NSError errorWithDomain:NSPOSIXErrorDomain code:EBUSY userInfo:nil];
        return nil;
    }
    if ((self = [super init])) _q = queue;
    return self;
}
/* No descriptors: the flasher takes the usual endpoints, 0x01 OUT and 0x81 IN. */
- (const IOUSBConfigurationDescriptor *)configurationDescriptor { return NULL; }
- (const IOUSBInterfaceDescriptor *)interfaceDescriptor { return NULL; }
- (StandInUSBHostPipe *)copyPipeWithAddress:(NSUInteger)address error:(NSError **)error {
    StandInUSBHostPipe *p = [[StandInUSBHostPipe alloc] initWithQueue:_q];
    if (address == 0x81) g_in_pipe = p;
    return p;
}
- (NSMutableData *)ioDataWithCapacity:(NSUInteger)capacity error:(NSError **)error { return [[StandInIOData alloc] initWithCapacity:capacity]; }
- (void)destroy {}
@end

const IOUSBEndpointDescriptor *IOUSBGetNextEndpointDescriptor(const IOUSBConfigurationDescriptor *cfg,
    const IOUSBInterfaceDescriptor *ifd, const IOUSBDescriptorHeader *current) { return NULL; }
uint8_t IOUSBGetEndpointDirection(const IOUSBEndpointDescriptor *descriptor) { return 0; }
uint8_t IOUSBGetEndpointType(const IOUSBEndpointDescriptor *descriptor) { return 0; }
