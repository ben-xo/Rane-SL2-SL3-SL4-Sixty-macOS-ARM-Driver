// SPDX-License-Identifier: GPL-3.0-or-later
// reporttest.m: the Sixty-series driver against the shared report test (tools/test-reports.inc.m, which says what it
// covers), and the Sixty's own cases: the reports a mixer sends, the other port on either side, and that its one rate
// sends it nothing and opens it for nothing (make reporttest). Needs no mixer, and opens none.
#define DRIVER_SOURCE "SixtyDevice.m"
#define DRIVER(fn)    SIXTY_##fn
#define OWN_PROPS     kSixtyPropHIDCommand, kSixtyPropStatus, kSixtyPropUnsolQueue, kSixtyPropMeters, kSixtyPropInSafety, kSixtyPropMidiSettings
#define KEEP_ALSO     ""
static void box_cases(void);
#include "../test-reports.inc.m"

static void box_cases(void) {
    // The four reports a mixer sends: to the clients, nothing logged.
    static const uint8_t none[1];
    int lines0 = lines;
    uint64_t queued = g_unsol_w;
    box_sends(SIXTY_REPORT_HIDI, (const uint8_t[]){ 0xB0, 0x10, 0x40 }, 3);
    box_sends(SIXTY_REPORT_BRIDGE, none, 0);
    box_sends(SIXTY_REPORT_OTHER_CAME, none, 1); box_sends(SIXTY_REPORT_OTHER_GONE, none, 1);
    check("the four known reports: passed to clients, none logged", g_unsol_w - queued == 4 && lines == lines0);

    // A computer on port A, with this Mac on port B ([5] = 0): the status says A, then none.
    box_sends(SIXTY_REPORT_OTHER_CAME, none, 0);
    bool on_a = g_st.port_b == 1 && other_computer_here();
    box_sends(SIXTY_REPORT_OTHER_GONE, none, 0);
    check("the other port: a computer on port A, then gone", on_a && g_st.port_b == 0 && !other_computer_here() && lines == lines0);

    // Two types it doesn't know: each is logged once (the shared cases send one type twice).
    box_sends(0x3A, none, 0); box_sends(0x1A, none, 0); box_sends(0x1A, none, 0);
    check("two unknown types: each logged once", lines == lines0 + 2 && strstr(line, "0x1a ("));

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

    // Open again, for the shared cases.
    check("the driver connects again", connect_standin());
}
