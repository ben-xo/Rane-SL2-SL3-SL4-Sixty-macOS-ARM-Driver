// SPDX-License-Identifier: GPL-3.0-or-later
// reporttest.m: what the driver does with the reports the mixer sends (make reporttest): one of a type it doesn't know
// is logged once a connection and goes to no client, and a reply that comes too late isn't taken for one. That each of
// the driver's own properties is declared to the HAL. And that the rate sends the mixer nothing and opens it for nothing.
// The driver's own source, with a stand-in for the mixer's HID interface and the log's lines kept here. Needs no mixer,
// and opens none: usb_ensure_hid looks for one only when it has no device, and the stand-in is there first.
#import <Foundation/Foundation.h>
#import <IOUSBHost/IOUSBHost.h>
#include <os/log.h>
#include <stdarg.h>

static int lines;          // "doesn't know" lines logged
static char line[256];     // the last of them
static void keep(const char *fmt, ...) {
    if (!strstr(fmt, "the driver doesn't know")) return;
    va_list a;
    va_start(a, fmt); vsnprintf(line, sizeof line, fmt, a); va_end(a);
    lines++;
}
#undef os_log
#define os_log(log, fmt, ...) keep(fmt, ##__VA_ARGS__)
#include "../../plugin/SixtyDevice.m"

typedef void (^Done)(IOReturn, NSUInteger);
static bool mixer_answers;
static uint8_t mixer_refuses;   // the mixer answers with this refusal (0: with the command)
static uint8_t last_cmd[HID_REPORT_LEN];
static Done pending;       // the read the driver keeps queued
static NSMutableData *pending_buf;

// Deliver 64 bytes from the mixer on the driver's USB queue, as a completion is.
static void from_mixer(const uint8_t *report) {
    Done d = pending;
    pending = nil;
    if (!d) { printf("FAIL: the driver has no read queued\n"); exit(1); }
    memcpy(pending_buf.mutableBytes, report, HID_REPORT_LEN);
    d(kIOReturnSuccess, HID_REPORT_LEN);
}
// A report of the mixer's own: 1C C5 00 and a Sixty-Four's product ID where a reply has its tag [measured: #8].
static void mixer_sends(uint8_t type, uint8_t first) {
    uint8_t bytes[HID_REPORT_LEN] = {type, 0x1C, 0xC5, 0x00, 0x17, first};
    const uint8_t *r = bytes;
    dispatch_sync(g_q, ^{ from_mixer(r); });
}

@interface Standin : NSObject
@end
@implementation Standin
- (BOOL)enqueueIORequestWithData:(NSMutableData *)b completionTimeout:(NSTimeInterval)t error:(NSError **)e completionHandler:(Done)h {
    pending_buf = b; pending = h;
    return YES;
}
- (BOOL)sendIORequestWithData:(NSMutableData *)b bytesTransferred:(NSUInteger *)n completionTimeout:(NSTimeInterval)t error:(NSError **)e {
    memcpy(last_cmd, b.bytes, HID_REPORT_LEN);
    if (mixer_answers) {
        uint8_t r[HID_REPORT_LEN] = {0};
        memcpy(r, last_cmd, 5);
        if (mixer_refuses) r[0] = mixer_refuses;
        NSData *d = [NSData dataWithBytes:r length:sizeof r];
        dispatch_async(g_q, ^{ from_mixer(d.bytes); });
    }
    return YES;
}
- (BOOL)clearStallWithError:(NSError **)e { return YES; }
- (id)copyPipeWithAddress:(NSUInteger)a error:(NSError **)e { return [Standin new]; }
- (NSMutableData *)ioDataWithCapacity:(NSUInteger)n error:(NSError **)e { return [NSMutableData dataWithLength:n]; }
- (io_service_t)ioService { return IO_OBJECT_NULL; }
- (const void *)configurationDescriptor { static int configured; return &configured; }
- (id)forwardingTargetForSelector:(SEL)s { printf("FAIL: the stand-in has no %s\n", sel_getName(s)); exit(1); }
@end

static int failed;
static void check(const char *what, bool ok) { printf("%s: %s\n", ok ? "PASS" : "FAIL", what); failed += !ok; }
static bool connect_standin(void) {
    g_hpipe_in = g_hpipe_out = nil;
    atomic_store(&g_hw_connected, false);   /* as a close leaves it */
    return usb_ensure_hid();
}

int main(void) { @autoreleasepool {
    g_dev = (id)[Standin new]; g_hid = (id)[Standin new];
    mixer_answers = true;
    check("the driver connects to the stand-in", connect_standin());

    // The four reports it knows reach the clients and log nothing.
    uint64_t queued = g_unsol_w;
    mixer_sends(SIXTY_REPORT_HIDI, 0); mixer_sends(SIXTY_REPORT_BRIDGE, 0);
    mixer_sends(SIXTY_REPORT_OTHER_CAME, 1); mixer_sends(SIXTY_REPORT_OTHER_GONE, 1);
    check("the four known reports: passed to clients, none logged", g_unsol_w - queued == 4 && lines == 0);

    // The other USB port's reports (port_report), as a two-port mixer sends them ([5]: the other port's index, 0 = A,
    // 1 = B): the status follows, clients get each, none is logged as unknown.
    queued = g_unsol_w;
    mixer_sends(SIXTY_REPORT_OTHER_CAME, 1);   // a computer came on port B
    bool came = g_st.port_b == 2 && other_computer_here();
    mixer_sends(SIXTY_REPORT_BRIDGE, 0);       // a packet from it
    mixer_sends(SIXTY_REPORT_OTHER_GONE, 1);   // it went
    bool went = g_st.port_b == 0 && !other_computer_here();
    mixer_sends(SIXTY_REPORT_OTHER_CAME, 0);   // a computer came on port A (this Mac on B)
    bool on_a = g_st.port_b == 1;
    mixer_sends(SIXTY_REPORT_OTHER_GONE, 0);
    check("the other port: a computer coming and going, and its packet, reach the status and the clients",
          came && went && on_a && g_st.port_b == 0 && g_unsol_w - queued == 5 && lines == 0);

    // A type it doesn't know.
    queued = g_unsol_w;
    mixer_sends(0x3A, 0x55);
    check("an unknown type is logged", lines == 1 && strstr(line, "0x3a (55 00 00 00 00 00 00 00, not passed on"));
    printf("      %s\n", line);
    mixer_sends(0x3A, 0x66);
    check("a second of the same type isn't", lines == 1);
    mixer_sends(0x1A, 0);
    check("another unknown type is", lines == 2 && strstr(line, "0x1a ("));
    check("none of them goes to a client", g_unsol_w == queued);

    // A reply after hid_cmd gave up (150 ms), and a refusal: each has the command's tag.
    mixer_answers = false;
    uint8_t reply[HID_REPORT_LEN];
    __block struct { uint8_t b[HID_REPORT_LEN]; } late = {{0}};
    check("a command with no answer fails", !hid_cmd(SIXTY_CMD_VERSION, NULL, 0, reply, NULL));
    memcpy(late.b, last_cmd, 5);
    dispatch_sync(g_q, ^{ from_mixer(late.b); });
    late.b[0] = SIXTY_REJECTED;
    dispatch_sync(g_q, ^{ from_mixer(late.b); });
    check("its late reply isn't logged, nor a late refusal", lines == 2);

    // The same type after a reconnect.
    mixer_answers = true;
    check("the driver connects again", connect_standin() && lines == 2);
    mixer_sends(0x3A, 0x55); mixer_sends(0x3A, 0x55);
    check("the same type is logged again, once", lines == 3 && strstr(line, "0x3a ("));
    check("and a command is still answered", hid_cmd(SIXTY_CMD_VERSION, NULL, 0, reply, NULL));
    mixer_refuses = 0xFE;
    check("a refusal of 0xFD to 0xFF, with the command's tag, refuses it", !hid_cmd(SIXTY_CMD_VERSION, NULL, 0, reply, NULL) && reply[0] == 0xFE);
    mixer_refuses = 0;
    static uint8_t zero_tag[HID_REPORT_LEN] = { 0x47 };   // a report type no mixer sends, its tag bytes zero
    dispatch_sync(g_q, ^{ from_mixer(zero_tag); });
    check("a report with a zero tag is the mixer's own: logged once as one", lines == 4);

    // Each of the driver's own properties is in the list the HAL reads: one left out can't be read or set by any client.
    AudioObjectPropertyAddress pa = { kAudioObjectPropertyCustomPropertyInfoList, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioServerPlugInCustomPropertyInfo listed[16];
    UInt32 size = 0, got = 0;
    SIXTY_GetPropertyDataSize(NULL, kObjDevice, 0, &pa, 0, NULL, &size);
    check("the list fits the test's room for it", size <= sizeof listed);   /* else make `listed` bigger */
    SIXTY_GetPropertyData(NULL, kObjDevice, 0, &pa, 0, NULL, sizeof listed, &got, listed);
    const UInt32 own[] = { kSixtyPropHIDCommand, kSixtyPropStatus, kSixtyPropUnsolQueue, kSixtyPropMeters, kSixtyPropInSafety, kSixtyPropMidiSettings };
    int there = 0;
    for (size_t i = 0; i < sizeof own / sizeof *own; i++) {
        AudioObjectPropertyAddress oa = { own[i], kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        for (UInt32 k = 0; k < got / sizeof *listed; k++) there += listed[k].mSelector == own[i] && SIXTY_HasProperty(NULL, kObjDevice, 0, &oa);
    }
    check("each of the driver's own properties is declared, once", size == got && there == sizeof own / sizeof *own && got == sizeof own / sizeof *own * sizeof *listed);

    // The rate (engine/rate.inc.m): a mixer has one, 48 kHz, and no rate command. Nothing is sent to it at connect, at a
    // stream start, in the settle check, or when a client sets 48 kHz or asks for another rate, and none of these opens
    // it: with the stand-in closed (as after a close), an open would set g_hw_connected and a command would overwrite
    // last_cmd's marker (an opcode 0x00 too).
    atomic_store(&g_hw_connected, false);
    g_hpipe_in = g_hpipe_out = nil;
    memset(last_cmd, 0xAA, sizeof last_cmd);
    pthread_mutex_lock(&g_mutex); rate_at_connect(); rate_at_stream_start(); rate_reconcile("Test"); pthread_mutex_unlock(&g_mutex);
    check("the rate: nothing sent at connect, at a stream start or in the settle check", last_cmd[0] == 0xAA);
    check("48 kHz: taken, nothing sent", request_sample_rate(48000.0) == kAudioHardwareNoError && last_cmd[0] == 0xAA);
    check("44.1 kHz: refused, by a client's request and by a configuration change, nothing sent",
          request_sample_rate(44100.0) == kAudioDeviceUnsupportedFormatError &&
          config_change(kObjDevice, 44100) == kAudioHardwareBadObjectError && last_cmd[0] == 0xAA && g_sr == 48000.0);
    check("and the mixer isn't opened", !atomic_load(&g_hw_connected) && g_hpipe_out == nil);

    printf("reporttest: %s\n", failed ? "FAIL" : "PASS");
    return failed != 0;
} }
