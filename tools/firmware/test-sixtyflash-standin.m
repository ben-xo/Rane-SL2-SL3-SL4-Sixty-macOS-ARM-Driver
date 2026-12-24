// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * Stand-ins for everything sixtyflash reaches a mixer through, for tools/firmware/test-sixtyflash-standin.sh:
 * - the USB registry: the calls sixtyflash.m makes are renamed to fake_* when it is built for the test;
 * - the driver's passthrough, for a running mixer (tools/SixtyPassthrough.h, in place of SixtyPassthrough.m);
 * - IOUSBHost, for a mixer in its firmware updater, which sixtyflash opens directly (test-sixtyflash-standin.h, in
 *   place of <IOUSBHost/IOUSBHost.h>): the updater's HID interface and its two interrupt pipes;
 * - usleep, renamed to fake_usleep, which returns at once: sixtyflash counts its waits for a mixer in polls, so a
 *   wait for one that never comes ends at once.
 * Nothing here opens a device, so the test can't reach one. The mixer is a Sixty-Two; the rest is what the
 * environment says:
 *   BOX        none, running, updater, two (two Sixty-Twos), alt (under its alternate product ID, as 0x1a leaves it)
 *              or odd (bcdDevice 0x0200)
 *   DRIVER     no: the driver has no device for it; other: the driver's device is for a Sixty-Four
 *   VERSION    the version the running mixer gives, "2.40"; "": it doesn't answer. AFTER: the one it gives once 0x16
 *              has restarted it
 *   BOOT       the running mixer's answer to 0x13 ("" or 0: running firmware)
 *   OTHER      yes: a computer is on the mixer's other USB port
 *   STREAMING  yes: an app is using the mixer
 *   FLASH      a 512 KiB file, the mixer's flash: what 0x15 reads and 0x14 writes, what 0x17 marks, and what the boot
 *              program checks at the reset after 0x16, as docs/SIXTY-COMMANDS.md ("Firmware update") gives them
 *   FAIL       at most one thing that goes wrong (each named where it is done below): enter, gone, query, open,
 *              read, write, port, echo, verify, finish, boot, restart, driver, flag
 * Each command that changes the mixer (0x17, each 0x14 page by its address, 0x16, and any command the stand-in
 * doesn't know) is logged to the file WROTE, every command sent to SENT, and each look for the mixer (the USB
 * registry's, the driver's) to LOOK, so a test can tell what was sent, in order, and that nothing was.
 */
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/IOUSBLib.h>
#import <IOUSBHost/IOUSBHost.h>
#include <errno.h>
#include <stdlib.h>
#include <string.h>
#import "SixtyPassthrough.h"

#define PID_SIXTY_TWO  0x0009
#define PID_ALT        0x000A     /* the Sixty-Two's alternate product ID */
#define PID_SIXTY_FOUR 0x0017
#define ITER_MATCH     1          /* the registry's iterators: the mixers found, and the device's interfaces */
#define ITER_CHILDREN  2
#define SVC_BOX        11         /* the mixer's registry entry; the second Sixty-Two's is 12 */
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
/* The summary table's CRC, as the boot program computes it (sixtyflash.m's crc_raw). */
static uint32_t crc_raw(const uint8_t *p, size_t n) {
    uint32_t c = 0xFFFFFFFFu, r = 0;
    for (size_t i = 0; i < n; i++) { c ^= p[i]; for (int k = 0; k < 8; k++) c = (c >> 1) ^ (0xEDB88320u & (0u - (c & 1u))); }
    for (int i = 0; i < 32; i++) { r = (r << 1) | (c & 1u); c >>= 1; }
    return r;
}

/* ---- the mixer ---- */

enum { GONE, RUNNING, UPDATER };
static int g_state = -1;
static int g_gen;                 /* counts its enumerations: each gives it a new registry entry ID */
static bool g_restarted;          /* 0x16 has restarted it */
static bool g_written;            /* a 0x14 has reached it */
static bool g_erased[FLASH_SIZE / SECTOR];   /* sectors erased since the last reset */
static uint8_t g_flash[FLASH_SIZE];

static void box_init(void) {
    if (g_state >= 0) return;
    g_state = is("BOX", "none") ? GONE : is("BOX", "updater") ? UPDATER : RUNNING;
    FILE *f = fopen(env("FLASH"), "rb");
    if (!f || fread(g_flash, 1, sizeof g_flash, f) != sizeof g_flash) { printf("stand-in: no FLASH file\n"); exit(99); }
    fclose(f);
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

/* 0x16's reset: running if the boot program accepts the flash, else in the updater (FAIL=boot: in the updater
   whatever the flash holds; FAIL=restart: the mixer doesn't come back). */
static void box_restart(void) {
    g_restarted = true;
    memset(g_erased, 0, sizeof g_erased);
    if (is("FAIL", "restart")) { g_state = GONE; return; }
    g_gen++;
    g_state = !is("FAIL", "boot") && flash_valid() ? RUNNING : UPDATER;
}

/* A command to the mixer in its updater; true if it answers. */
static bool updater_answer(const uint8_t *req, uint8_t reply[SIXTY_REPORT]) {
    static uint8_t page[256];
    static bool first_page = true;
    char s[16];
    snprintf(s, sizeof s, "0x%02x", req[0]);
    note("SENT", s);
    memset(reply, 0, SIXTY_REPORT);
    memcpy(reply, req, 5);
    switch (req[0]) {
    case SIXTY_CMD_BOOT_DEV:
        reply[5] = 1;
        return true;
    case SIXTY_CMD_VERSION:       /* the updater's own version */
        reply[5] = 0; reply[6] = 1;
        return true;
    case 0x15: {                  /* FAIL=read: refused until the first 0x14 */
        uint32_t addr = be32(req + 5), n = req[9];
        if ((is("FAIL", "read") && !g_written) || n > 54 || addr < TABLE || addr + n > TABLE + SECTOR) { reply[0] = 0xFE; return true; }
        put_be32(reply + 5, addr);
        reply[9] = (uint8_t)n;
        memcpy(reply + 10, g_flash + addr, n);
        return true;
    }
    case 0x14: {                  /* blocks 0-6 are posted; the eighth programs the page and is answered */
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
    case 0x16:                    /* FAIL=finish: refused, but the mixer restarts all the same */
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
    g_left = g_state != GONE && pid == (is("BOX", "alt") ? PID_ALT : PID_SIXTY_TWO) ? (is("BOX", "two") ? 2 : 1) : 0;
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

/* ---- the driver's passthrough: the running mixer ---- */

AudioObjectID sixh_find_device(const SixtyModel **model) {
    box_init();
    note("LOOK", "driver");
    /* FAIL=driver: no device for the mixer once 0x16 has restarted it */
    if (g_state != RUNNING || is("DRIVER", "no") || (g_restarted && is("FAIL", "driver"))) return kAudioObjectUnknown;
    if (model) *model = sixty_model_for_pid(is("DRIVER", "other") ? PID_SIXTY_FOUR : PID_SIXTY_TWO);
    return 42;
}
bool sixh_version(AudioObjectID dev, uint8_t *maj, uint8_t *min) {
    unsigned a, b;
    note("SENT", "0x01");
    if (g_state != RUNNING || sscanf(env(g_restarted ? "AFTER" : "VERSION"), "%u.%u", &a, &b) != 2) return false;
    *maj = (uint8_t)a; *min = (uint8_t)b;
    return true;
}
bool sixh_is_streaming(AudioObjectID dev) { return is("STREAMING", "yes"); }
bool sixh_command(AudioObjectID dev, uint8_t req[SIXTY_REPORT], uint8_t reply[SIXTY_REPORT]) {
    char s[16];
    snprintf(s, sizeof s, "0x%02x", req[0]);
    note("SENT", s);
    memset(reply, 0, SIXTY_REPORT);
    if (g_state != RUNNING) return false;
    reply[0] = req[0];
    switch (req[0]) {
    case SIXTY_CMD_BOOT_DEV:      /* FAIL=query: not answered; FAIL=flag: "updater" once restarted */
        if (is("FAIL", "query") && !g_restarted) { reply[0] = 0; return false; }
        reply[5] = g_restarted ? is("FAIL", "flag") : (uint8_t)atoi(env("BOOT"));
        return true;
    case SIXTY_CMD_PORTS:
        reply[6] = is("OTHER", "yes");
        return true;
    case SIXTY_CMD_USB_STATE:
        reply[5] = 2;
        return true;
    case 0x17:                    /* FAIL=enter: refused, and the mixer keeps running; FAIL=gone: it doesn't come back */
        note("WROTE", s);
        if (is("FAIL", "enter")) { reply[0] = 0xFE; return false; }
        g_flash[TABLE + 0x0A]++;
        g_state = is("FAIL", "gone") ? GONE : UPDATER;
        g_gen++;
        return true;
    default:
        note("WROTE", s);
        reply[0] = 0xFF;
        return false;
    }
}

/* ---- IOUSBHost: the mixer in its updater ---- */

static StandInUSBHostPipe *g_in_pipe;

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
    dispatch_async(_q, ^{ h(kIOReturnSuccess, n); });
}
- (void)reply:(const uint8_t *)r { @synchronized (self) { [_replies addObject:[NSData dataWithBytes:r length:SIXTY_REPORT]]; [self deliver]; } }
- (BOOL)clearStallWithError:(NSError **)error { return YES; }
- (BOOL)abortWithError:(NSError **)error {
    IOUSBHostCompletionHandler h;
    @synchronized (self) { h = _handler; _handler = nil; _buf = nil; }
    if (h) dispatch_async(_q, ^{ h(kIOReturnAborted, 0); });
    return YES;
}
- (BOOL)sendIORequestWithData:(NSMutableData *)data bytesTransferred:(NSUInteger *)sent
            completionTimeout:(NSTimeInterval)timeout error:(NSError **)error {
    uint8_t reply[SIXTY_REPORT];
    if (updater_answer(data.bytes, reply)) [g_in_pipe reply:reply];
    *sent = data.length;
    return YES;
}
- (BOOL)enqueueIORequestWithData:(NSMutableData *)data completionTimeout:(NSTimeInterval)timeout
                           error:(NSError **)error completionHandler:(IOUSBHostCompletionHandler)handler {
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
/* No descriptors: sixtyflash takes the usual endpoints, 0x01 OUT and 0x81 IN. */
- (const IOUSBConfigurationDescriptor *)configurationDescriptor { return NULL; }
- (const IOUSBInterfaceDescriptor *)interfaceDescriptor { return NULL; }
- (StandInUSBHostPipe *)copyPipeWithAddress:(NSUInteger)address error:(NSError **)error {
    StandInUSBHostPipe *p = [[StandInUSBHostPipe alloc] initWithQueue:_q];
    if (address == 0x81) g_in_pipe = p;
    return p;
}
/* Ordinary memory: nothing here reaches the kernel. */
- (NSMutableData *)ioDataWithCapacity:(NSUInteger)capacity error:(NSError **)error {
    NSMutableData *d = [NSMutableData data];
    d.length = capacity;
    return d;
}
- (void)destroy {}
@end

const IOUSBEndpointDescriptor *IOUSBGetNextEndpointDescriptor(const IOUSBConfigurationDescriptor *cfg,
    const IOUSBInterfaceDescriptor *ifd, const IOUSBDescriptorHeader *current) { return NULL; }
uint8_t IOUSBGetEndpointDirection(const IOUSBEndpointDescriptor *descriptor) { return 0; }
uint8_t IOUSBGetEndpointType(const IOUSBEndpointDescriptor *descriptor) { return 0; }
