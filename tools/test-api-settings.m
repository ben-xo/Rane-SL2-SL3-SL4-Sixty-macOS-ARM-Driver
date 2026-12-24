// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * apisettest: host-side checks of how the Api frameworks pass on MIDI-setting sets (make apisettest),
 * with no mixer: SixtyTwoApi's own source (the framework with both kinds of callback), against a stand-in
 * for the driver whose 'sixc' returns the blocks the test sets, and which tells its listeners of each
 * change as the driver does (prop_notify).
 *
 * It checks that every handle's callback of a kind is called once for every set the driver counted
 * since the settings were last read, as Rane's are for every notification:
 *   - the read as the mixer connects only notes the counts;
 *   - a notification with no set since calls nothing;
 *   - a set of the value already there calls the callback;
 *   - two sets told in one notification (the driver coalesces them) call it twice, both with the value
 *     read then (the values in between aren't kept);
 *   - a channel set calls only the channel callbacks, a beat-clock set only the beat-clock ones;
 *   - every open handle gets its callbacks, and a NULL callback is skipped;
 *   - a burst beyond MIDI_CALLBACKS_MAX is passed on as that many, and a count wrapping round is counted;
 *   - at a device-list change the settings' listener moves to the device, and the settings are read again
 *     and only noted (a restarted driver's counts start again from 0); the next set is passed on.
 * And what it makes of the mixer's reports about the computer on its other USB port: a bridge packet (0x43) reaches every
 * handle's callback whole, and its coming (0x49) and going (0x46) the port-status callback, as Rane's numbers give them.
 * CoreAudio's property calls go to the stand-in, and IOKit's notifications to a stand-in that never fires: nothing
 * reaches the HAL (coreaudiod) or the USB registry, and the build doesn't link CoreAudio.
 * Prints PASS or FAIL and exits 0 or 1.
 */
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/IOKitLib.h>
#include "RaneStatus.h"
#include "SixtyMidiSettings.h"

/* The stand-in driver: one device, the model's, open (its status), answering 0x13 and 0x45 as a mixer running its
   firmware on port A with no other computer; its 'sixc' is g_block; no reports queued. The listeners added and not
   removed are kept, to be called as the HAL would. */
#define DEV 77
static SixtyMidiSettingsBlock g_block;
static uint8_t g_reply[64];
typedef struct { AudioObjectID o; AudioObjectPropertySelector sel; AudioObjectPropertyListenerProc p; } Listener;
static Listener g_listeners[16];
static int g_nlisteners;
static OSStatus stub_get(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *sz, void *out) {
    switch (a->mSelector) {
    case kAudioHardwarePropertyTranslateUIDToDevice: *(AudioObjectID *)out = DEV; return noErr;
    case kAudioHardwarePropertyTranslateBundleIDToPlugIn: *(AudioObjectID *)out = 5; return noErr;
    case 'sixs': {
        RaneStatusPacket st = { .connected = 1, .model_pid = 0x0009, .status_layout = RANE_STATUS_LAYOUT, .dev_regid = 7 };
        *(CFDataRef *)out = CFDataCreate(NULL, (const UInt8 *)&st, sizeof st);
        return noErr;
    }
    case 'sixh': *(CFDataRef *)out = CFDataCreate(NULL, g_reply, sizeof g_reply); return noErr;
    case 'sixc': {
        @synchronized ([NSNull null]) { *(CFDataRef *)out = CFDataCreate(NULL, (const UInt8 *)&g_block, sizeof g_block); }
        return noErr;
    }
    }
    return kAudioHardwareUnknownPropertyError;
}
static OSStatus stub_set(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 sz, const void *in) {
    if (a->mSelector != 'sixh') return kAudioHardwareUnknownPropertyError;
    memset(g_reply, 0, sizeof g_reply);
    memcpy(g_reply, CFDataGetBytePtr(*(CFDataRef *)in), 5);   /* the request's opcode and tag; [5], [6] 0: not a boot device, port A, alone */
    return noErr;
}
static OSStatus stub_listen(AudioObjectID o, const AudioObjectPropertyAddress *a, AudioObjectPropertyListenerProc p, void *c) {
    @synchronized ([NSNull null]) { if (g_nlisteners < 16) g_listeners[g_nlisteners++] = (Listener){ o, a->mSelector, p }; }
    return noErr;
}
static OSStatus stub_unlisten(AudioObjectID o, const AudioObjectPropertyAddress *a, AudioObjectPropertyListenerProc p, void *c) {
    @synchronized ([NSNull null]) {
        for (int i = 0; i < g_nlisteners; i++)
            if (g_listeners[i].o == o && g_listeners[i].sel == a->mSelector && g_listeners[i].p == p) { g_listeners[i] = g_listeners[--g_nlisteners]; break; }
    }
    return noErr;
}
#define AudioObjectGetPropertyData stub_get
#define AudioObjectSetPropertyData stub_set
#define AudioObjectAddPropertyListener stub_listen
#define AudioObjectRemovePropertyListener stub_unlisten
static kern_return_t stub_add_match(IONotificationPortRef port, const char *type, CFDictionaryRef m, IOServiceMatchingCallback cb, void *rc, io_iterator_t *it) {
    CFRelease(m);
    *it = 0;
    return KERN_SUCCESS;
}
#define IONotificationPortCreate(port) ((IONotificationPortRef)(uintptr_t)1)
#define IONotificationPortSetDispatchQueue(port, q) ((void)(q))
#define IOServiceAddMatchingNotification stub_add_match
#define IOIteratorNext(it) ((io_object_t)0)
#define IOServiceGetMatchingService(port, m) (CFRelease(m), (io_service_t)0)

#define SIXTY_API_MODEL 62
#include "SixtyApi.m"
#include <stdio.h>

static int g_fails;
#define CHECK(cond, ...) do { if (!(cond)) { if (g_fails++ < 20) { printf("FAIL: " __VA_ARGS__); printf("\n"); } } } while (0)

/* The HAL calling every listener for sel, as the driver's prop_notify (or the device list changing) makes it; then the
   framework's event queue run dry, so what the notification brought has been done. */
static void fire(AudioObjectPropertySelector sel) {
    AudioObjectPropertyAddress a = { sel, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    Listener ls[16];
    int n = 0;
    @synchronized ([NSNull null]) { for (int i = 0; i < g_nlisteners; i++) if (g_listeners[i].sel == sel) ls[n++] = g_listeners[i]; }
    for (int i = 0; i < n; i++) ls[i].p(ls[i].o, 1, &a, NULL);
    dispatch_sync(g_event_q, ^{});
}
static void set_block(SixtyMidiSettingsBlock b) { @synchronized ([NSNull null]) { g_block = b; } }
static int listening(AudioObjectPropertySelector sel) {
    int n = 0;
    @synchronized ([NSNull null]) { for (int i = 0; i < g_nlisteners; i++) n += g_listeners[i].o == DEV && g_listeners[i].sel == sel; }
    return n;
}

static int g_ch_calls[2], g_clock_calls[2];
static RH_midi_ch_data_t g_ch_last;
static void ch_cb0(RH_midi_ch_data_t *d) { g_ch_calls[0]++; g_ch_last = *d; }
static void ch_cb1(RH_midi_ch_data_t *d) { g_ch_calls[1]++; }
static void clock_cb0(MP26_midi_beat_clock_data_t *d) { g_clock_calls[0]++; }
static int g_bridge_calls[2], g_port_calls;
static RH_bridgepacket_data_t g_bridge_last[2];
static RH_usb_port_status_t g_port_last;
static void bridge_cb0(RH_bridgepacket_data_t *b) { g_bridge_calls[0]++; g_bridge_last[0] = *b; }
static void bridge_cb1(RH_bridgepacket_data_t *b) { g_bridge_calls[1]++; g_bridge_last[1] = *b; }
static void port_cb(RH_usb_port_status_t *p) { g_port_calls++; g_port_last = *p; }
static void reset(void) { memset(g_ch_calls, 0, sizeof g_ch_calls); memset(g_clock_calls, 0, sizeof g_clock_calls); }

int main(void) {
    SixtyMidiSettingsBlock b = { .model_pid = PID, .channel_sets = 7, .clock_sets = 3, .s = SIXTY_MIDI_SETTINGS_DEFAULT };
    set_block(b);
    void *h0 = RH62_open(), *h1 = RH62_open();
    CHECK(h0 && h1, "open failed");
    RH62_set_midi_ch_callback(h0, ch_cb0);
    RH62_set_midi_ch_callback(h1, ch_cb1);
    RH62_set_midi_beat_clock_callback(h0, clock_cb0);
    RH62_set_midi_beat_clock_callback(h1, NULL);
    RH62_set_usb_port_status_callback(h0, port_cb);

    /* Connecting (20 ms after the first open): the port status told, the settings' listener on the device, the counts
       only noted. */
    usleep(150 * 1000);
    dispatch_sync(g_event_q, ^{});
    CHECK(g_port_calls == 1 && g_port_last.this_port == 1 && g_port_last.other_port == 0, "the connect: %d port-status calls, {%d, %d}",
          g_port_calls, g_port_last.this_port, g_port_last.other_port);
    CHECK(listening('sixc') == 1, "%d listeners on 'sixc', not 1", listening('sixc'));
    CHECK(!g_ch_calls[0] && !g_clock_calls[0], "callbacks on connecting");

    /* Told with no set since: nothing. */
    fire('sixc');
    CHECK(!g_ch_calls[0] && !g_ch_calls[1] && !g_clock_calls[0], "callbacks with no set");

    /* A set of the same channels: one call to each handle's channel callback, none to beat clock. */
    reset(); b.channel_sets++; set_block(b);
    fire('sixc');
    CHECK(g_ch_calls[0] == 1 && g_ch_calls[1] == 1, "same-value set: %d, %d channel calls, not 1, 1", g_ch_calls[0], g_ch_calls[1]);
    CHECK(g_clock_calls[0] == 0, "a channel set called the beat-clock callback");
    CHECK(g_ch_last.in_channel == 1 && g_ch_last.out_channel == 1, "the callback's value isn't the current one");

    /* Two sets told in one notification: two calls each, with the value read then. */
    reset(); b.channel_sets += 2; b.s.in_channel = 9; b.s.out_channel = 10; set_block(b);
    fire('sixc');
    CHECK(g_ch_calls[0] == 2 && g_ch_calls[1] == 2, "two sets: %d, %d channel calls, not 2, 2", g_ch_calls[0], g_ch_calls[1]);
    CHECK(g_ch_last.in_channel == 9 && g_ch_last.out_channel == 10, "two sets: not the value read");

    /* A beat-clock set: the beat-clock callback only, and the NULL one skipped. */
    reset(); b.clock_sets++; set_block(b);
    fire('sixc');
    CHECK(g_clock_calls[0] == 1 && g_ch_calls[0] == 0, "beat-clock set: %d clock, %d channel calls", g_clock_calls[0], g_ch_calls[0]);

    /* A burst: capped. */
    reset(); b.channel_sets += 1000; set_block(b);
    fire('sixc');
    CHECK(g_ch_calls[0] == MIDI_CALLBACKS_MAX, "burst: %d calls, not %d", g_ch_calls[0], MIDI_CALLBACKS_MAX);

    /* The count wrapping round. */
    reset(); b.channel_sets = UINT32_MAX; set_block(b);
    fire('sixc');
    reset(); b.channel_sets += 2; set_block(b);   /* wraps to 1 */
    fire('sixc');
    CHECK(g_ch_calls[0] == 2, "wrap: %d calls, not 2", g_ch_calls[0]);

    /* The device list changes (a driver restarted: its counts start again from 0): the listener moved, the settings
       read again and only noted; the next set passed on. */
    reset(); b.channel_sets = 0; b.clock_sets = 0; set_block(b);
    fire(kAudioHardwarePropertyDevices);
    CHECK(listening('sixc') == 1 && !g_ch_calls[0] && !g_clock_calls[0], "a device-list change: %d listeners on 'sixc', %d channel, %d clock calls",
          listening('sixc'), g_ch_calls[0], g_clock_calls[0]);
    b.channel_sets++; set_block(b);
    fire('sixc');
    CHECK(g_ch_calls[0] == 1, "the set after a device-list change: %d calls, not 1", g_ch_calls[0]);

    /* A bridge packet: both handles' callbacks, its 59 bytes whole; none once they are NULL. */
    RH62_set_bridgepacket_callback(h0, bridge_cb0);
    RH62_set_bridgepacket_callback(h1, bridge_cb1);
    uint8_t pkt[HID_REPORT_LEN] = { SIXTY_REPORT_BRIDGE, 0x1C, 0xC5, 0x00, 0x09 };
    for (int i = 5; i < HID_REPORT_LEN; i++) pkt[i] = (uint8_t)(i * 3);
    dispatch_report(pkt);
    for (int i = 0; i < 2; i++)
        CHECK(g_bridge_calls[i] == 1 && !memcmp(g_bridge_last[i].data, pkt + 5, sizeof g_bridge_last[i].data), "handle %d: %d calls, or not the packet", i, g_bridge_calls[i]);
    RH62_set_bridgepacket_callback(h0, NULL);
    RH62_set_bridgepacket_callback(h1, NULL);
    dispatch_report(pkt);
    CHECK(g_bridge_calls[0] == 1 && g_bridge_calls[1] == 1, "a packet reached a callback taken away");

    /* The other computer, seen from each port: {this, other} as it comes, {this, 0} as it goes. */
    for (int me = 1; me <= 2; me++) {
        g_this_port = me; g_port_calls = 0;
        dispatch_report((const uint8_t[HID_REPORT_LEN]){ SIXTY_REPORT_OTHER_CAME, 0x1C, 0xC5, 0x00, 0x09, (uint8_t)(2 - me) });
        CHECK(g_port_calls == 1 && g_port_last.this_port == me && g_port_last.other_port == 3 - me, "0x49 on port %d: {%d, %d}", me, g_port_last.this_port, g_port_last.other_port);
        dispatch_report((const uint8_t[HID_REPORT_LEN]){ SIXTY_REPORT_OTHER_GONE, 0x1C, 0xC5, 0x00, 0x09, (uint8_t)(2 - me) });
        CHECK(g_port_calls == 2 && g_port_last.this_port == me && g_port_last.other_port == 0, "0x46 on port %d: {%d, %d}", me, g_port_last.this_port, g_port_last.other_port);
    }

    RH62_close(h0); RH62_close(h1);
    printf(g_fails ? "apisettest: FAIL (%d)\n" : "apisettest: PASS (%d failures)\n", g_fails);
    return g_fails ? 1 : 0;
}
