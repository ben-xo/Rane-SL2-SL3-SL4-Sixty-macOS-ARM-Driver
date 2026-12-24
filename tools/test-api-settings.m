// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * apisettest: host-side checks of how the Api frameworks pass on MIDI-setting sets (make apisettest),
 * with no mixer: SixtyTwoApi's own source (the framework with both kinds of callback), fed the blocks
 * the driver's 'sixc' would return at successive polls.
 *
 * It checks that every handle's callback of a kind is called once for every set the driver counted
 * since the last poll, as Rane's are for every notification:
 *   - a set of the value already there calls the callback;
 *   - two sets between polls call it twice, both with the value at the poll (the values in between
 *     aren't kept);
 *   - a channel set calls only the channel callbacks, a beat-clock set only the beat-clock ones;
 *   - every open handle gets its callbacks, and a NULL callback is skipped;
 *   - the poll as the device connects only notes the counts;
 *   - a burst beyond MIDI_CALLBACKS_MAX is passed on as that many.
 * And what it makes of the mixer's reports about the computer on its other USB port: a bridge packet (0x43) reaches every
 * handle's callback whole, and its coming (0x49) and going (0x46) the port-status callback, as Rane's numbers give them.
 * CoreAudio's property calls go to a stand-in for the driver that lists no device, so the framework's poll finds no
 * mixer and the blocks come only from the test; nothing reaches the HAL (coreaudiod), and the build doesn't link
 * CoreAudio. The USB registry lookup is a stand-in too: no mixer attached.
 * Prints PASS or FAIL and exits 0 or 1.
 */
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/IOKitLib.h>

/* The stand-in driver: no device for any UID, no property; a listener is taken and never called. */
static OSStatus stub_get(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *sz, void *out) {
    if (a->mSelector == kAudioHardwarePropertyTranslateUIDToDevice) { *(AudioObjectID *)out = kAudioObjectUnknown; return noErr; }
    return kAudioHardwareUnknownPropertyError;
}
static OSStatus stub_set(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 sz, const void *in) {
    return kAudioHardwareUnknownPropertyError;
}
static OSStatus stub_listen(AudioObjectID o, const AudioObjectPropertyAddress *a, AudioObjectPropertyListenerProc p, void *c) { return noErr; }
#define AudioObjectGetPropertyData stub_get
#define AudioObjectSetPropertyData stub_set
#define AudioObjectAddPropertyListener stub_listen
#define IOServiceGetMatchingService(port, m) (CFRelease(m), (io_service_t)0)

#define SIXTY_API_MODEL 62
#include "SixtyApi.m"
#include <stdio.h>

static int g_fails;
#define CHECK(cond, ...) do { if (!(cond)) { if (g_fails++ < 20) { printf("FAIL: " __VA_ARGS__); printf("\n"); } } } while (0)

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
    void *h0 = RH62_open(), *h1 = RH62_open();
    CHECK(h0 && h1, "open failed");
    RH62_set_midi_ch_callback(h0, ch_cb0);
    RH62_set_midi_ch_callback(h1, ch_cb1);
    RH62_set_midi_beat_clock_callback(h0, clock_cb0);
    RH62_set_midi_beat_clock_callback(h1, NULL);

    SixtyMidiSettingsBlock b = { .model_pid = PID, .channel_sets = 7, .clock_sets = 3, .s = SIXTY_MIDI_SETTINGS_DEFAULT };
    /* Connecting: the counts are noted, nothing is called. */
    midi_settings_seen(&b, true);
    CHECK(!g_ch_calls[0] && !g_clock_calls[0], "callbacks on connecting");

    /* No set since: nothing. */
    midi_settings_seen(&b, false);
    CHECK(!g_ch_calls[0] && !g_ch_calls[1] && !g_clock_calls[0], "callbacks with no set");

    /* A set of the same channels: one call to each handle's channel callback, none to beat clock. */
    reset(); b.channel_sets++;
    midi_settings_seen(&b, false);
    CHECK(g_ch_calls[0] == 1 && g_ch_calls[1] == 1, "same-value set: %d, %d channel calls, not 1, 1", g_ch_calls[0], g_ch_calls[1]);
    CHECK(g_clock_calls[0] == 0, "a channel set called the beat-clock callback");
    CHECK(g_ch_last.in_channel == 1 && g_ch_last.out_channel == 1, "the callback's value isn't the current one");

    /* Two sets between polls: two calls each, with the value at the poll. */
    reset(); b.channel_sets += 2; b.s.in_channel = 9; b.s.out_channel = 10;
    midi_settings_seen(&b, false);
    CHECK(g_ch_calls[0] == 2 && g_ch_calls[1] == 2, "two sets: %d, %d channel calls, not 2, 2", g_ch_calls[0], g_ch_calls[1]);
    CHECK(g_ch_last.in_channel == 9 && g_ch_last.out_channel == 10, "two sets: not the value at the poll");

    /* A beat-clock set: the beat-clock callback only, and the NULL one skipped. */
    reset(); b.clock_sets++;
    midi_settings_seen(&b, false);
    CHECK(g_clock_calls[0] == 1 && g_ch_calls[0] == 0, "beat-clock set: %d clock, %d channel calls", g_clock_calls[0], g_ch_calls[0]);

    /* A burst: capped. */
    reset(); b.channel_sets += 1000;
    midi_settings_seen(&b, false);
    CHECK(g_ch_calls[0] == MIDI_CALLBACKS_MAX, "burst: %d calls, not %d", g_ch_calls[0], MIDI_CALLBACKS_MAX);

    /* The count wrapping round. */
    reset(); b.channel_sets = UINT32_MAX;
    midi_settings_seen(&b, false);
    reset(); b.channel_sets += 2;   /* wraps to 1 */
    midi_settings_seen(&b, false);
    CHECK(g_ch_calls[0] == 2, "wrap: %d calls, not 2", g_ch_calls[0]);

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
    RH62_set_usb_port_status_callback(h0, port_cb);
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
