// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * sixstest: host-side checks of the debug driver's simulated mixer (plugin/SixtySim.m, docs/SIMULATOR.md), with
 * no mixer and no coreaudiod (make sixstest): the driver's own source built with SIXTY_DEBUG, a stand-in for
 * the HAL's host interface, and the simulator switched on through the plug-in object's 'sixS', as sixtysim
 * does.
 *
 * It checks:
 *   - off, the driver lists no device; on, it lists one of the model asked for, named with " (SIMULATED)",
 *     whose status says simulated and connected, with the facts' firmware, link and port, and the HAL is
 *     told the device list changed;
 *   - 'sixh' queries are answered from the facts (tools/sim/simdata.json): the version and build stamp, the
 *     port speed, the boot device, the port status, the fake 0x37 answer, 0xFF for an opcode the mixer
 *     lacks, 0xFE for a bridge packet with nobody on the other port; each with the client's tag;
 *   - the ⚠ commands (0x14, 0x16, 0x17, 0x1a, 0x1b) are refused (0xFE) and counted;
 *   - once the reports are on, an injected fader move reaches 'sixq' as a 0x40 report (1C C5 00 and the
 *     product ID, the length, the MIDI), with 'sixq's listeners told; with the reports off it is dropped;
 *   - F0 17 04 F7 through 'sixh' brings the state dump, with the fader's new value; the other port's
 *     computer comes and goes as 0x49 and 0x46, in the status and 0x45;
 *   - the audio clock: the stream starts and stops through StartIO and StopIO, GetZeroTimeStamp gives a
 *     period boundary on the line, each input pair carries its tone (its level and frequency), the DSP's
 *     copy of bit 0 is there, and playback on the leftmost channel's pair comes back on Record In, through
 *     its fader, the loop delay later; with the fader down, Record In is silent;
 *   - switching the model takes the device away and brings it back as the new model; off takes it away.
 * The Makefile also checks that a release build of the same source has no sim_ symbols and no 'sixS'.
 * Prints PASS or FAIL and exits 0 or 1.
 */
#include "../../plugin/SixtyDevice.m"
#include <stdio.h>

static int g_fails;
#define CHECK(cond, ...) do { if (!(cond)) { if (g_fails++ < 30) { printf("FAIL: " __VA_ARGS__); printf("\n"); } } } while (0)

/* ---- The stand-in host: no storage, and a count of PropertiesChanged by selector ---- */
static _Atomic int g_list_changed, g_queue_changed;
static OSStatus h_changed(AudioServerPlugInHostRef h, AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a) {
    for (UInt32 i = 0; i < n; i++) {
        if (a[i].mSelector == kAudioPlugInPropertyDeviceList) g_list_changed++;
        if (a[i].mSelector == kSixtyPropUnsolQueue) g_queue_changed++;
    }
    return 0;
}
static OSStatus h_copy(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef *v) { *v = NULL; return kAudioHardwareUnknownPropertyError; }
static OSStatus h_write(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef v) { return 0; }
static OSStatus h_delete(AudioServerPlugInHostRef h, CFStringRef k) { return 0; }
static OSStatus h_config(AudioServerPlugInHostRef h, AudioObjectID o, UInt64 a, void *i) { return 0; }
static AudioServerPlugInHostInterface g_stub = { h_changed, h_copy, h_write, h_delete, h_config };

static AudioObjectPropertyAddress addr(AudioObjectPropertySelector s) {
    return (AudioObjectPropertyAddress){ s, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
}

/* ---- 'sixS', as sixtysim writes and reads it ---- */
static OSStatus sim_set(NSDictionary *d) {
    AudioObjectPropertyAddress a = addr(kSixtyPropSim);
    CFPropertyListRef p = (__bridge CFPropertyListRef)d;
    return SIXTY_SetPropertyData(NULL, kObjPlugIn, getpid(), &a, 0, NULL, sizeof p, &p);
}
static NSDictionary *sim_get(void) {
    AudioObjectPropertyAddress a = addr(kSixtyPropSim);
    CFPropertyListRef p = NULL;
    UInt32 sz = sizeof p;
    if (SIXTY_GetPropertyData(NULL, kObjPlugIn, getpid(), &a, 0, NULL, sz, &sz, &p) || !p) return nil;
    return (__bridge_transfer NSDictionary *)p;
}
/* Wait up to 3 s for cond. */
static bool wait_for(bool (^cond)(void)) {
    for (int i = 0; i < 300; i++) { if (cond()) return true; usleep(10000); }
    return cond();
}

/* ---- The device, as a client reads it ---- */
static bool listed(void) {
    AudioObjectPropertyAddress a = addr(kAudioPlugInPropertyDeviceList);
    AudioObjectID ids[2] = { 0 };
    UInt32 sz = sizeof ids;
    return SIXTY_GetPropertyData(NULL, kObjPlugIn, getpid(), &a, 0, NULL, sz, &sz, ids) == 0 && sz == sizeof(AudioObjectID) && ids[0] == kObjDevice;
}
static NSString *device_name(void) {
    AudioObjectPropertyAddress a = addr(kAudioObjectPropertyName);
    CFStringRef s = NULL;
    UInt32 sz = sizeof s;
    if (SIXTY_GetPropertyData(NULL, kObjDevice, getpid(), &a, 0, NULL, sz, &sz, &s) || !s) return nil;
    return (__bridge_transfer NSString *)s;
}
static SixtyStatusPacket status(void) {
    SixtyStatusPacket st = { 0 };
    AudioObjectPropertyAddress a = addr(kSixtyPropStatus);
    CFDataRef d = NULL;
    UInt32 sz = sizeof d;
    if (SIXTY_GetPropertyData(NULL, kObjDevice, getpid(), &a, 0, NULL, sz, &sz, &d) == 0 && d) {
        memcpy(&st, CFDataGetBytePtr(d), MIN((size_t)CFDataGetLength(d), sizeof st));
        CFRelease(d);
    }
    return st;
}
/* One 'sixh' write and read, as SixtyPassthrough makes them: the reply, and whether the write was taken. */
static bool sixh(const uint8_t *req, size_t n, uint8_t reply[64]) {
    AudioObjectPropertyAddress a = addr(kSixtyPropHIDCommand);
    CFDataRef d = CFDataCreate(NULL, req, (CFIndex)n);
    OSStatus st = SIXTY_SetPropertyData(NULL, kObjDevice, getpid(), &a, 0, NULL, sizeof d, &d);
    CFRelease(d);
    CFDataRef r = NULL;
    UInt32 sz = sizeof r;
    memset(reply, 0, 64);
    if (SIXTY_GetPropertyData(NULL, kObjDevice, getpid(), &a, 0, NULL, sz, &sz, &r) == 0 && r) {
        memcpy(reply, CFDataGetBytePtr(r), MIN((size_t)CFDataGetLength(r), (size_t)64));
        CFRelease(r);
    }
    return st == 0;
}
static bool query(uint8_t op, uint8_t reply[64]) {
    uint8_t req[64] = { op, 0xA1, 0xB2, 0xC3, 0xD4 };
    return sixh(req, sizeof req, reply);
}
/* This process's 'sixq' reports since its last read. */
static NSData *sixq(void) {
    AudioObjectPropertyAddress a = addr(kSixtyPropUnsolQueue);
    CFDataRef d = NULL;
    UInt32 sz = sizeof d;
    if (SIXTY_GetPropertyData(NULL, kObjDevice, getpid(), &a, 0, NULL, sz, &sz, &d) || !d) return [NSData data];
    return (__bridge_transfer NSData *)d;
}
/* The first report in q with this opcode whose bytes from [5] start with `with` (n bytes), or NULL. */
static const uint8_t *find_report(NSData *q, uint8_t op, const uint8_t *with, size_t n) {
    for (NSUInteger off = 0; off + 64 <= q.length; off += 64) {
        const uint8_t *r = (const uint8_t *)q.bytes + off;
        if (r[0] == op && (!n || !memcmp(r + 5, with, n))) return r;
    }
    return NULL;
}

/* ---- Audio, as the HAL's IO thread calls it ---- */
static void io(UInt32 op, uint64_t pos, float *buf, UInt32 frames) {
    AudioServerPlugInIOCycleInfo ci = { 0 };
    ci.mInputTime.mSampleTime = (Float64)pos;
    ci.mOutputTime.mSampleTime = (Float64)pos;
    SIXTY_DoIOOperation(NULL, kObjDevice, op == kAudioServerPlugInIOOperationReadInput ? kObjStreamIn : kObjStreamOut, 1, op, frames, &ci, buf, NULL);
}
static uint64_t now_pos(void) { return (uint64_t)clk_sample_at(mach_absolute_time()); }
static void wait_head(uint64_t p) { wait_for(^bool { return atomic_load(&g_sim_cap_head) >= p; }); }

static void check_audio(const SixtyModel *m) {
    const int nin = m->nch_in, nout = m->nch_out;
    int rec = -1;
    for (int c = 0; c < nin; c++) if (!strcmp(m->in_names[c], "Record In L")) rec = c;
    /* The stream starts; the clock runs, and the zero timestamp is a period boundary on the line. */
    CHECK(SIXTY_StartIO(NULL, kObjDevice, 1) == 0, "StartIO refused");
    CHECK(status().streaming == 1, "the status doesn't say streaming");
    usleep(100000);
    Float64 zs = -1; UInt64 zh = 0, seed = 0;
    SIXTY_GetZeroTimeStamp(NULL, kObjDevice, 1, &zs, &zh, &seed);
    CHECK(zs >= 0 && fmod(zs, ZTS_PERIOD_FRAMES) == 0 && fabs(clk_sample_at(zh) - zs) < 1.0 && seed == 1,
          "the zero timestamp isn't a period boundary on the line (%.0f)", zs);
    CHECK(status().cap_frames > 3000, "the clock made %llu frames in 0.1 s", status().cap_frames);

    /* The tones: each input pair but Record In, at its level and frequency (zero crossings over 0.25 s, read
       in parts as the clock makes them, as the HAL reads). */
    uint64_t p0 = now_pos();
    static float in[12000 * SIXTY_NCH_IN_MAX];
    for (int k = 0; k < 12000; k += 2000) {
        wait_head(p0 + k + 2000);
        io(kAudioServerPlugInIOOperationReadInput, p0 + k, in + (size_t)k * nin, 2000);
    }
    double amp = pow(10.0, SIMDATA_TONE_LEVEL_DBFS / 20.0);
    for (int c = 0; c < nin; c += 2) {
        if (c == rec) continue;
        float peak = 0;
        int crossings = 0;
        for (int f = 0; f < 12000; f++) {
            peak = fmaxf(peak, fabsf(in[f * nin + c]));
            if (f && (in[(f - 1) * nin + c] < 0) != (in[f * nin + c] < 0)) crossings++;
        }
        double hz = crossings / 2.0 / 0.25;
        CHECK(fabs(peak - amp) < amp * 0.01, "input pair %d: peak %.5f, not %.5f", c / 2 + 1, peak, amp);
        CHECK(fabs(hz - kSimdataToneHz[c / 2]) < 8, "input pair %d: %.0f Hz, not %u", c / 2 + 1, hz, kSimdataToneHz[c / 2]);
    }
    /* The DSP's copy of bit 0 on odd frames. */
    bool copied = true;
    for (int f = 0; f < 12000; f++) {
        if (!((p0 + f) & 1)) continue;
        uint32_t a, b;
        memcpy(&a, &in[f * nin], 4); memcpy(&b, &in[f * nin + 1], 4);
        if ((a & 1) != (b & 1)) copied = false;
    }
    CHECK(copied, "bit 0 isn't copied from channel 1 to 2 on odd frames");

    /* The loopback: a tone on the leftmost channel's pair (Deck 1 Out), fader up, comes back on Record In
       the loop delay later; then with the fader down, nothing does. */
    for (int up = 1; up >= 0; up--) {
        uint8_t fader[3] = { 0xB0, 83, up ? 127 : 0 };
        CHECK(sim_set(@{ @"cmd": @"hidi", @"bytes": [NSData dataWithBytes:fader length:3] }) == 0, "the fader move wasn't taken");
        uint64_t q = now_pos() + 4800;
        static float out[4800 * SIXTY_NCH_OUT_MAX];
        memset(out, 0, sizeof out);
        for (int f = 0; f < 4800; f++) out[f * nout] = out[f * nout + 1] = (float)(0.25 * sin(2 * M_PI * 1000.0 * f / 48000.0));
        for (int k = 0; k < 4800; k += 512) io(kAudioServerPlugInIOOperationWriteMix, q + k, out + (size_t)k * nout, MIN(512, 4800 - k));
        uint64_t p = q + g_sim_loop_delay;
        wait_head(p + 4800);
        io(kAudioServerPlugInIOOperationReadInput, p, in, 4800);
        double err = 0, level = 0;
        for (int f = 0; f < 4800; f++) {
            for (int k = 0; k < 2; k++) {
                level = fmax(level, fabs(in[f * nin + rec + k]));
                err = fmax(err, fabs(in[f * nin + rec + k] - (up ? out[f * nout + k] : 0)));
            }
        }
        if (up) CHECK(rec >= 0 && err < 1e-6 && level > 0.24, "Record In isn't the playback %llu frames later (error %g, level %g)", g_sim_loop_delay, err, level);
        else CHECK(level == 0, "Record In isn't silent with the fader down (%g)", level);
    }
    CHECK(status().play_frames >= 9600, "the status counted %llu frames played", status().play_frames);
    SIXTY_StopIO(NULL, kObjDevice, 1);
    CHECK(status().streaming == 0 && !atomic_load(&g_sim_io), "StopIO didn't stop the simulator's stream");
}

int main(void) {
    @autoreleasepool {
        /* The plug-in as Initialize sets it up, without its USB hot-plug and power monitors. */
        g_log = os_log_create("com.rane.sixty", "HAL");
        g_host = &g_stub;
        mach_timebase_info(&g_tb);
        clk_reset();
        g_unsol_notify_q = dispatch_queue_create("com.rane.sixty.notify", DISPATCH_QUEUE_SERIAL);
        g_hotplug_q = dispatch_queue_create("com.rane.sixty.hotplug", DISPATCH_QUEUE_SERIAL);
        midi_settings_load();

        /* Off: no device; the switch is there, and says off. */
        CHECK(!listed(), "a device is listed with the simulator off");
        NSDictionary *s = sim_get();
        CHECK(s && [s[@"available"] boolValue] && ![s[@"on"] boolValue], "'sixS' doesn't say off");
        CHECK(sim_set(@{ @"cmd": @"hidi", @"bytes": [NSData dataWithBytes:"\xB0\x00\x40" length:3] }) != 0, "an event was taken with the simulator off");
        CHECK(sim_set(@{ @"cmd": @"on", @"pid": @0x0011, @"port": @1 }) != 0, "the one-port Sixty-One was switched on on port B");

        /* On as a Sixty-Eight: listed, named, and its status. */
        const SixtyModel *m68 = sixty_model_for_pid(0x0004), *m61 = sixty_model_for_pid(0x0011);
        int changed = g_list_changed;
        CHECK(sim_set(@{ @"cmd": @"on", @"pid": @0x0004 }) == 0, "'sixS' on refused");
        CHECK(wait_for(^bool { return listed(); }), "no device listed after on");
        CHECK(wait_for(^bool { return g_list_changed > changed; }), "the HAL wasn't told the device list changed");
        CHECK([device_name() isEqual:@"SIXTY-EIGHT (SIMULATED)"], "the device is named %s", device_name().UTF8String);
        SixtyStatusPacket st = status();
        CHECK(st.simulated == 1 && st.connected == 1 && st.model_pid == 0x0004 && st.nch_out == 10, "the status: simulated %u, connected %u, model 0x%04x",
              st.simulated, st.connected, st.model_pid);
        CHECK(st.version_maj == m68->fw_maj && st.version_min == m68->fw_min && st.usb_link == SIMDATA_PORT_SPEED && st.port_a == 1 && st.port_b == 0 &&
              !strcmp((const char *)st.serial, SIMDATA_SERIAL), "the status's firmware %u.%02u, link %u, port %u/%u, serial %s", st.version_maj, st.version_min,
              st.usb_link, st.port_a, st.port_b, st.serial);

        /* 'sixh': the queries, from the facts, with the client's tag. */
        uint8_t r[64];
        static const uint8_t tag[4] = { 0xA1, 0xB2, 0xC3, 0xD4 };
        CHECK(query(0x01, r) && r[0] == 0x01 && !memcmp(r + 1, tag, 4) && r[5] == m68->fw_maj && r[6] == m68->fw_min && !memcmp(r + 7, kSimdataBuildStamp, 4),
              "0x01: %02x, %u.%u", r[0], r[5], r[6]);
        CHECK(query(0x0a, r) && r[0] == 0x0a && r[5] == SIMDATA_PORT_SPEED, "0x0a: %02x %u", r[0], r[5]);
        CHECK(query(0x13, r) && r[0] == 0x13 && r[5] == SIMDATA_BOOT_DEVICE, "0x13: %02x %u", r[0], r[5]);
        CHECK(query(0x45, r) && r[0] == 0x45 && r[5] == 0 && r[6] == 0, "0x45: %02x %u %u", r[0], r[5], r[6]);
        CHECK(query(0x37, r) && r[0] == 0x37 && !memcmp(r + 5, kSimdataChallengeReply, 8), "0x37 isn't the fake answer");
        CHECK(query(0x4A, r) && r[0] == SIMDATA_UNKNOWN_REPLY && !memcmp(r + 1, tag, 4), "0x4A: %02x, not 0xFF", r[0]);
        CHECK(query(0x42, r) && r[0] == SIMDATA_BRIDGE_ALONE_REPLY, "0x42 alone: %02x, not 0xFE", r[0]);
        /* The ⚠ commands: refused, every one. */
        static const uint8_t unsafe[] = { 0x14, 0x16, 0x17, 0x1a, 0x1b };
        uint32_t refused0 = [sim_get()[@"refused"] unsignedIntValue];
        for (size_t i = 0; i < sizeof unsafe; i++)
            CHECK(query(unsafe[i], r) && r[0] == SIXTY_REFUSED, "command 0x%02x wasn't refused (%02x)", unsafe[i], r[0]);
        CHECK([sim_get()[@"refused"] unsignedIntValue] == refused0 + sizeof unsafe, "the refusals weren't counted");

        /* The reports: on once the driver's settle check has run (2 s after on). */
        CHECK(wait_for(^bool { return [sim_get()[@"reports"] boolValue]; }), "the reports aren't on after the settle check");
        sixq();   /* this process's place in the queue */
        int qchanged = g_queue_changed;
        static const uint8_t move[3] = { 0xB0, 83, 100 };
        CHECK(sim_set(@{ @"cmd": @"hidi", @"bytes": [NSData dataWithBytes:move length:3] }) == 0, "the fader move wasn't taken");
        NSData *q = sixq();
        const uint8_t *rep = find_report(q, SIXTY_REPORT_HIDI, (const uint8_t[]){ 3, 0xB0, 83, 100 }, 4);
        CHECK(rep && !memcmp(rep + 1, kSimdataReportHeader, 3) && rep[4] == 0x04, "the fader move isn't a 0x40 report in 'sixq' (%lu bytes)", (unsigned long)q.length);
        CHECK(wait_for(^bool { return g_queue_changed > qchanged; }), "'sixq's listeners weren't told");
        /* The state dump, with the fader where it was moved, and the Sixty-Eight's port. */
        uint8_t dump[64] = { SIXTY_CMD_HIDI, 1, 2, 3, 4, 4, 0xF0, 0x17, 0x04, 0xF7 };
        CHECK(sixh(dump, sizeof dump, r) && r[0] == SIMDATA_HIDI_REPLY, "F0 17 04 F7: %02x", r[0]);
        usleep(200000);
        q = sixq();
        CHECK(find_report(q, SIXTY_REPORT_HIDI, (const uint8_t[]){ 3, 0xB0, 83, 100 }, 4) &&
              find_report(q, SIXTY_REPORT_HIDI, (const uint8_t[]){ 3, 0xB0, 0, 64 }, 4) &&
              find_report(q, SIXTY_REPORT_HIDI, (const uint8_t[]){ 5, 0xF0, 0x17, SIMDATA_PORT_SYSEX, 0, 0xF7 }, 6),
              "the state dump lacks the fader, the crossfader or the port (%lu reports)", (unsigned long)q.length / 64);
        /* The reports off: an event is dropped. */
        uint8_t off[64] = { SIXTY_CMD_REPORTS, 0, 0, 0, 0, 0 };
        sixh(off, sizeof off, r);
        uint32_t dropped0 = [sim_get()[@"dropped"] unsignedIntValue];
        sim_set(@{ @"cmd": @"hidi", @"bytes": [NSData dataWithBytes:move length:3] });
        CHECK(sixq().length == 0 && [sim_get()[@"dropped"] unsignedIntValue] == dropped0 + 1, "an event got through with the reports off");
        uint8_t on[64] = { SIXTY_CMD_REPORTS, 0, 0, 0, 0, 1 };
        sixh(on, sizeof on, r);
        /* The other port's computer. */
        CHECK(sim_set(@{ @"cmd": @"other", @"on": @YES }) == 0, "other port: refused");
        CHECK(find_report(sixq(), SIXTY_REPORT_OTHER_CAME, (const uint8_t[]){ 1 }, 1) && status().port_b == 2 && query(0x45, r) && r[6] == 1,
              "the other port's computer: no 0x49, or the status or 0x45 don't say so");
        CHECK(sim_set(@{ @"cmd": @"other", @"on": @NO }) == 0 && find_report(sixq(), SIXTY_REPORT_OTHER_GONE, (const uint8_t[]){ 1 }, 1) &&
              status().port_b == 0, "the other port's computer leaving: no 0x46");

        /* Audio. */
        check_audio(m68);

        /* Another model: the device goes, and comes back as it. */
        changed = g_list_changed;
        CHECK(sim_set(@{ @"cmd": @"on", @"pid": @0x0011 }) == 0, "'sixS' on (Sixty-One) refused");
        CHECK(wait_for(^bool { return [sim_get()[@"pid"] intValue] == 0x0011 && listed() && g_list_changed >= changed + 2; }),
              "the Sixty-One didn't take the Sixty-Eight's place, or the HAL wasn't told the device left and came back");
        CHECK([device_name() isEqual:@"Sixty-One (SIMULATED)"] && status().nch_out == m61->nch_out, "the Sixty-One is named %s", device_name().UTF8String);
        CHECK(sim_set(@{ @"cmd": @"other", @"on": @YES }) != 0, "the one-port Sixty-One took a computer on another port");
        usleep(2200000);   /* past the reports' start-up gap and the driver's settle check */
        CHECK([sim_get()[@"reports"] boolValue], "the Sixty-One's reports aren't on after the settle check");
        check_audio(m61);

        /* Off. */
        CHECK(sim_set(@{ @"cmd": @"off" }) == 0, "'sixS' off refused");
        CHECK(wait_for(^bool { return !listed(); }), "the device is still listed after off");
        CHECK(status().simulated == 0 && status().connected == 0, "the status still says simulated or connected");
    }
    printf(g_fails ? "sixstest: FAIL (%d)\n" : "sixstest: PASS (%d failures)\n", g_fails);
    return g_fails ? 1 : 0;
}
