// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * sixstest: host-side checks of the debug driver's simulated mixer (plugin/SixtySim.m, docs/SIMULATOR.md), with
 * no mixer and no coreaudiod (make sixstest): the driver's own source built with SIXTY_DEBUG, a stand-in for
 * the HAL's host interface, and the simulator switched on through the plug-in object's 'sixS', as sixtysim
 * does.
 *
 * It checks:
 *   - off, the driver lists no device; on, it lists one of the model asked for, named with " (SIMULATED)",
 *     whose status says simulated and connected, with the facts' firmware, link and port, and no input missed
 *     from before it connected, and the HAL is told the device list changed;
 *   - 'sixh' queries are answered from the facts (tools/sim/simdata.json): the version and build stamp, the
 *     port speed, the boot device, the port status, the fake 0x37 answer, 0xFF for an opcode the mixer
 *     lacks; each with the client's tag;
 *   - the ⚠ commands (0x14, 0x16, 0x17, 0x1a, 0x1b) are refused (0xFE) and counted;
 *   - once the reports are on, an injected fader move reaches 'sixq' as a 0x40 report (1C C5 00 and the
 *     product ID, the length, the MIDI), with 'sixq's listeners told; with the reports off it is dropped;
 *   - F0 17 04 F7 through 'sixh' brings the state dump, with the fader's new value; the other port's
 *     computer comes and goes as 0x49 and 0x46, in the status and 0x45;
 *   - bridge packets, both ways, whole and in order, while a computer is on the other port; with nobody there the
 *     Sixty-Eight takes one and drops it, the Sixty-Two refuses it (0xFE), and the Sixty-Four has no such command (0xFF);
 *   - the audio clock: the stream starts and stops through StartIO and StopIO, GetZeroTimeStamp gives a
 *     period boundary on the line, each input pair carries its tone (its level and frequency), the DSP's
 *     copy of bit 0 is there, and playback on the leftmost channel's pair comes back on Record In, through
 *     its fader, the loop delay later; with the fader down, Record In is silent;
 *   - switching the model takes the device away and brings it back as the new model; off takes it away;
 *   - the Sixty-Four, and no other model, sends its beat clock, at the facts' rate, not counted as sent.
 * Then a replay of the kit's own simulated results (sixtykit --simulate, made here), loaded by sixtysim's
 * loader (tools/sim/replay.m) into a cache in a temporary folder and handed over through 'sixS' as sixtysim
 * does, with the Sixty-Eight zip's config and records changed so that its facts differ from the facts file's:
 *   - the kit's own config comes through whole, none of it scrubbed (the driver's host, in either of its forms,
 *     included);
 *   - the device presents the zip's model and facts (the version, build stamp, port, other port, port speed,
 *     boot device, hub depth), and the summary says which facts are the results' and which the facts file's;
 *   - it is marked: named " (SIMULATED REPLAY)", the status's simulated RANE_SIMULATED_REPLAY;
 *   - its reports reach 'sixq' in order, with their relative times (at 40x) within a tolerance, none dropped;
 *   - the capture is the zip's clips, frame for frame;
 *   - a zip with a home path, a user name and a computer's name planted is taken with them scrubbed or not
 *     kept (none of them in the cache); one with a planted serial number, MIDI unique ID or link is refused,
 *     and so is one that breaks the schema, and a run against a replay (sixtykit --driver-replay), each
 *     leaving no cache;
 *   - replay-off brings back the plain simulator, with the facts file's facts, and the cache is removed.
 * The Makefile also checks that a release build of the same source has no sim_ symbols and no 'sixS'.
 * Prints PASS or FAIL and exits 0 or 1.
 */
#include "../plugin/SixtyDevice.m"
#include "replay.h"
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
static RaneStatusPacket status(void) {
    RaneStatusPacket st = { 0 };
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

static void check_audio(const RaneModel *m) {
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

/* ---- A replay: the kit's simulated results, changed and replayed ---- */

static NSString *g_tmp;

/* Run a tool in dir; true if it exited 0. */
static bool run_in(NSString *dir, NSString *tool, NSArray *args) {
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:tool];
    t.arguments = args;
    if (dir) t.currentDirectoryURL = [NSURL fileURLWithPath:dir];
    t.standardOutput = t.standardError = [NSFileHandle fileHandleWithNullDevice];
    t.standardInput = [NSFileHandle fileHandleWithNullDevice];
    if (![t launchAndReturnError:nil]) return false;
    [t waitUntilExit];
    return t.terminationStatus == 0;
}

/* The kit's simulated run of a model (with more of its arguments, if any): its results zip. */
static NSString *kit_zip(NSString *model, NSArray *more) {
    NSString *out = [g_tmp stringByAppendingPathComponent:[model stringByAppendingString:more.count ? @"-more" : @""]];
    NSString *ans = [g_tmp stringByAppendingPathComponent:@"answers.json"];
    [[NSFileManager defaultManager] createDirectoryAtPath:out withIntermediateDirectories:YES attributes:nil error:nil];
    [@"{}" writeToFile:ans atomically:YES encoding:NSUTF8StringEncoding error:nil];
    if (!run_in(nil, [[NSFileManager defaultManager].currentDirectoryPath stringByAppendingPathComponent:@"sixtykit"],
                [@[ @"--simulate", model, @"--answers", ans, @"--out", out ] arrayByAddingObjectsFromArray:more ?: @[]])) return nil;
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:out error:nil])
        if ([f.pathExtension isEqual:@"zip"]) return [out stringByAppendingPathComponent:f];
    return nil;
}

/* A copy of zip, named name, changed by edit (given the unpacked folder). */
static NSString *edited_zip(NSString *zip, NSString *name, void (^edit)(NSString *root)) {
    NSString *dir = [g_tmp stringByAppendingPathComponent:name];
    if (!run_in(nil, @"/usr/bin/unzip", @[ @"-qq", zip, @"-d", dir ])) return nil;
    NSString *top = zip.lastPathComponent.stringByDeletingPathExtension;
    edit([dir stringByAppendingPathComponent:top]);
    NSString *out = [[g_tmp stringByAppendingPathComponent:name] stringByAppendingPathExtension:@"zip"];
    return run_in(dir, @"/usr/bin/zip", @[ @"-qry", out, top ]) ? out : nil;
}

/* Edit a JSON file in place. */
static void edit_json(NSString *path, void (^edit)(NSMutableDictionary *j)) {
    NSMutableDictionary *j = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] options:NSJSONReadingMutableContainers error:nil];
    edit(j);
    [[NSJSONSerialization dataWithJSONObject:j options:NSJSONWritingPrettyPrinted error:nil] writeToFile:path atomically:YES];
}

static NSString *cache_dir(void) { return [[g_tmp stringByAppendingPathComponent:@"cache"] stringByAppendingPathComponent:@"replay"]; }

/* Hand a loaded replay over as sixtysim does, and wait for it to come on as the model. */
static bool replay_on(NSDictionary *r, double speed, bool loop) {
    if (replay_hand_over(r, speed, loop, ^OSStatus(NSDictionary *cmd) { return sim_set(cmd); })) return false;
    /* Listed is not enough: the simulator's device is listed as it comes on, and the status holds its facts only
       once the driver's connect has queried them, which connected says. */
    return wait_for(^bool { NSDictionary *d = sim_get(); return [d[@"replay"] boolValue] && [d[@"pid"] intValue] == [r[@"pid"] intValue] && listed() &&
                            status().connected; });
}

static uint64_t ev_t(NSData *ev, NSUInteger i) {
    const uint8_t *e = (const uint8_t *)ev.bytes + i * SIMREPLAY_EVENT_BYTES;
    uint64_t t = 0;
    for (int k = 7; k >= 0; k--) t = t << 8 | e[k];
    return t;
}

static void check_replay(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    g_tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"sixstest-replay-%d", getpid()]];
    [fm removeItemAtPath:g_tmp error:nil];
    [fm createDirectoryAtPath:g_tmp withIntermediateDirectories:YES attributes:nil error:nil];
    CHECK([replay_cache_dir() hasPrefix:[NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches/"]] &&
          [replay_cache_dir() hasSuffix:@"/replay"], "sixtysim's replay cache isn't under the user's Library/Caches: %s", replay_cache_dir().UTF8String);
    NSString *z68 = kit_zip(@"sixty-eight", nil), *z61 = kit_zip(@"sixty-one", nil);
    CHECK(z68 && z61, "the kit's simulated runs made no results zips (make kit)");
    if (!z68 || !z61) return;

    /* The Sixty-Eight's results, as a tester's whose facts differ from the facts file's, with a beat clock running
       through its state dump, as #8's Sixty-Four's has. */
    __block NSUInteger dumped = 0;
    NSString *tester = edited_zip(z68, @"tester", ^(NSString *root) {
        NSString *dp = [root stringByAppendingPathComponent:@"captures/state-dump.txt"];
        NSString *dump = [NSString stringWithContentsOfFile:dp encoding:NSUTF8StringEncoding error:nil];
        dumped = [dump componentsSeparatedByString:@"40 hidi: "].count - 1;
        [[NSString stringWithFormat:@"   +0.500 ms  40 hidi: f8\n%@  +27.500 ms  40 hidi: f8\n", dump] writeToFile:dp atomically:YES encoding:NSUTF8StringEncoding error:nil];
        edit_json([root stringByAppendingPathComponent:@"results.json"], ^(NSMutableDictionary *j) {
            [j[@"config"] addEntriesFromDictionary:@{ @"firmware": @"1.23", @"firmware_build_stamp": @"0badcafe", @"usb_port": @"B",
                                                       @"hub_depth": @1, @"usb_link": @"full speed",
                                                       @"microphone_question": @{ @"answered": @YES, @"seconds": @4.5 } }];
            j[@"records"][@"FW-02"][@"value"] = [@{ @"boot_device": @{ @"byte5": @3 } } mutableCopy];
            j[@"records"][@"PORT-01"][@"value"][@"start_port"][@"other_port_byte"] = @1;
            j[@"records"][@"HID-02"][@"value"][@"round_trip"][@"queries"][@"0x01"][@"median_ms"] = @4.5;
        });
    });
    NSString *why = nil;
    NSDictionary *r = tester ? replay_load(tester, cache_dir(), @"all", &why) : nil;
    CHECK(r, "the tester's zip wasn't loaded: %s", why.UTF8String);
    if (!r) return;
    NSDictionary *sum = replay_summary(cache_dir());
    NSMutableSet *from = [NSMutableSet set];
    for (NSDictionary *f in sum[@"facts"]) if ([f[@"from"] isEqual:@"results"]) [from addObject:f[@"fact"]];
    CHECK([from containsObject:@"firmware (0x01)"] && [from containsObject:@"USB port (0x45)"] && [from containsObject:@"state dump (F0 17 04 F7)"] &&
          [from containsObject:@"the mixer's reports"] && [from containsObject:@"capture audio"] && ![from containsObject:@"USB serial"],
          "the summary doesn't say which facts are the results' (%lu are)", (unsigned long)from.count);
    CHECK(dumped && [r[@"facts"][@"dump"] count] == dumped, "the replay's state dump has %lu messages, not the %lu without the beat clock's",
          (unsigned long)[r[@"facts"][@"dump"] count], (unsigned long)dumped);
    CHECK([[fm contentsOfDirectoryAtPath:cache_dir() error:nil] isEqual:@[ @"replay.plist" ]], "the cache holds more than the replay's summary");
    /* The kit's own config comes through whole: every key it writes, in its form, none scrubbed. */
    NSMutableArray *lost = [NSMutableArray array];
    for (NSString *note in sum[@"scrubbed"]) if ([note hasPrefix:@"config:"]) [lost addObject:note];
    CHECK(!lost.count && [sum[@"config"][@"driver_host"] isEqual:@"own"] && [sum[@"config"][@"driver_host_name"] isEqual:@"Core Audio Driver (SixtyDevice.driver)"],
          "the kit's own config didn't come through whole: %s", lost.count ? [lost componentsJoinedByString:@"; "].UTF8String : "no driver host");

    /* On as their mixer: marked, with their facts. */
    sixq();
    double speed = 40;
    CHECK(replay_on(r, speed, false), "the replay didn't come on");
    CHECK([device_name() isEqual:@"SIXTY-EIGHT (SIMULATED REPLAY)"], "the replay is named %s", device_name().UTF8String);
    RaneStatusPacket st = status();
    CHECK(st.simulated == RANE_SIMULATED_REPLAY && st.model_pid == 0x0004, "the status's simulated is %u, not RANE_SIMULATED_REPLAY", st.simulated);
    CHECK(st.version_maj == 1 && st.version_min == 23 && st.port_a == 2 && st.port_b == 1 && st.usb_link == 1 && st.hub_depth == 1,
          "the status hasn't the results' facts: firmware %u.%02u, port %u/%u, link %u, hubs %u", st.version_maj, st.version_min, st.port_a,
          st.port_b, st.usb_link, st.hub_depth);
    uint8_t q[64];
    CHECK(query(0x01, q) && q[5] == 1 && q[6] == 23 && !memcmp(q + 7, "\x0b\xad\xca\xfe", 4), "0x01 isn't the results' version and stamp");
    CHECK(query(0x13, q) && q[5] == 3 && query(0x45, q) && q[5] == 1 && q[6] == 1, "0x13 or 0x45 aren't the results'");
    uint64_t t0 = mach_absolute_time();
    query(0x0a, q);
    double reply_ms = (mach_absolute_time() - t0) / ticks_per_ms();
    CHECK(q[5] == 1 && reply_ms >= 4.4, "0x0a isn't the results' port speed (%u), or it answered in %.1f ms, not their 4.5", q[5], reply_ms);
    NSArray *facts = sim_get()[@"replay_facts"];
    CHECK([facts containsObject:@"firmware"] && [facts containsObject:@"reports"] && [facts containsObject:@"audio"], "'sixS' doesn't list the results' facts");

    /* Their reports, in order, at their relative times; none dropped. */
    NSData *ev = r[@"events"];
    NSUInteger n = ev.length / SIMREPLAY_EVENT_BYTES, got = 0;
    NSMutableArray *at = [NSMutableArray array];
    uint64_t start = mach_absolute_time(), limit = (uint64_t)((ev_t(ev, n - 1) / 1e3 / speed + 5000) * ticks_per_ms());
    while (got < n && mach_absolute_time() - start < limit) {
        NSData *in = sixq();
        double now = (mach_absolute_time() - start) / ticks_per_ms();
        for (NSUInteger off = 0; off + 64 <= in.length && got < n; off += 64)
            if (!memcmp((const uint8_t *)in.bytes + off, (const uint8_t *)ev.bytes + got * SIMREPLAY_EVENT_BYTES + 8, 64)) {
                [at addObject:@(now - ev_t(ev, got) / 1e3 / speed)];
                got++;
            }
        usleep(300);
    }
    /* Each report's lateness against the median's: at most 1% more than 25 ms off. One stall of a busy machine
       (another build) moves a few reports; a player that coalesces its waits late (dispatch_after's leeway) moves
       every long wait. */
    double lo = 1e9, hi = -1e9;
    for (NSNumber *d in at) { lo = fmin(lo, d.doubleValue); hi = fmax(hi, d.doubleValue); }
    NSArray *sorted = [at sortedArrayUsingSelector:@selector(compare:)];
    double median = sorted.count ? [sorted[sorted.count / 2] doubleValue] : 0;
    NSUInteger off = 0;
    for (NSNumber *d in at) if (fabs(d.doubleValue - median) > 25.0) off++;
    CHECK(got == n, "%lu of the %lu reports reached 'sixq' in order", (unsigned long)got, (unsigned long)n);
    CHECK(got && off * 100 <= got, "%lu of %lu reports were more than 25 ms off the results' times (at %gx; all within %.1f ms)",
          (unsigned long)off, (unsigned long)got, speed, hi - lo);
    CHECK(wait_for(^bool { return [sim_get()[@"replay_done"] boolValue]; }) && [sim_get()[@"replay_sent"] unsignedIntValue] == n &&
          [sim_get()[@"replay_dropped"] unsignedIntValue] == 0, "the replay didn't finish with every report sent");
    printf("      replay: %lu reports over %.1f s at %gx, within %.1f ms of their times (%lu more than 25 ms off)\n", (unsigned long)n,
           ev_t(ev, n - 1) / 1e6, speed, hi - lo, (unsigned long)off);

    /* The capture: their clips, frame for frame. */
    NSData *audio = r[@"audio"];
    const int nin = sixty_model_for_pid(0x0004)->nch_in;
    CHECK(audio.length && SIXTY_StartIO(NULL, kObjDevice, 1) == 0, "no audio in the replay, or StartIO refused");
    usleep(100000);
    uint64_t p = now_pos();
    static float in[2000 * SIXTY_NCH_IN_MAX];
    wait_head(p + 2000);
    io(kAudioServerPlugInIOOperationReadInput, p, in, 2000);
    CHECK(p + 2000 <= audio.length / (nin * 4) && !memcmp(in, (const float *)audio.bytes + p * nin, 2000 * nin * sizeof(float)),
          "the capture isn't the results' clips at frame %llu", p);
    SIXTY_StopIO(NULL, kObjDevice, 1);

    /* Replay off: the plain simulator, with the facts file's facts; the cache goes. */
    CHECK(sim_set(@{ @"cmd": @"replay-off" }) == 0 && replay_clean(cache_dir()), "replay-off refused, or the cache wasn't removed");
    CHECK(wait_for(^bool { NSDictionary *d = sim_get(); return [d[@"on"] boolValue] && ![d[@"replay"] boolValue] && listed() && status().connected; }) &&
          [device_name() isEqual:@"SIXTY-EIGHT (SIMULATED)"], "replay-off didn't bring back the plain simulator (%s)", device_name().UTF8String);
    st = status();
    const RaneModel *m68 = sixty_model_for_pid(0x0004);
    CHECK(st.simulated == RANE_SIMULATED && st.version_maj == m68->fw_maj && st.version_min == m68->fw_min && st.port_a == 1 && st.hub_depth == 0 &&
          query(0x01, q) && !memcmp(q + 7, kSimdataBuildStamp, 4), "after replay-off the facts aren't the facts file's");
    CHECK(![fm fileExistsAtPath:cache_dir()], "the replay's cache is still there after replay off");

    /* Planted: a home path, a user name and a computer's name are scrubbed or not kept. */
    NSString *planted = edited_zip(z61, @"planted", ^(NSString *root) {
        edit_json([root stringByAppendingPathComponent:@"results.json"], ^(NSMutableDictionary *j) {
            j[@"config"][@"serato_version"] = @"/Users/jdoe/Music/Serato";
            j[@"config"][@"mac_model"] = @"jdoe's MacBook Pro";
            j[@"config"][@"home"] = @"/Users/jdoe";
            j[@"config"][@"driver_host"] = @"coreaudiod";
            j[@"config"][@"driver_host_name"] = @"coreaudiod";
        });
        NSString *log = [root stringByAppendingPathComponent:@"driver-log.txt"];
        [[[NSString stringWithContentsOfFile:log encoding:NSUTF8StringEncoding error:nil] stringByAppendingString:
          @"2026-12-03 10:30:00.000 Df coreaudiod[123:456] read /Users/jdoe/Library/Preferences on jdoe-mbp.local\n"]
            writeToFile:log atomically:YES encoding:NSUTF8StringEncoding error:nil];
    });
    r = planted ? replay_load(planted, cache_dir(), @"none", &why) : nil;
    CHECK(r, "the zip with a planted home path and names was refused (%s), not scrubbed", why.UTF8String);
    NSData *plist = [NSData dataWithContentsOfFile:[cache_dir() stringByAppendingPathComponent:@"replay.plist"]];
    NSString *text = [[NSString alloc] initWithData:plist encoding:NSUTF8StringEncoding];
    sum = replay_summary(cache_dir());
    CHECK(text && ![text containsString:@"jdoe"] && ![text containsString:@"/Users/"] && [sum[@"config"][@"mac_model"] isEqual:@"<scrubbed>"] &&
          !sum[@"config"][@"home"] && [sum[@"not_kept"] count] >= 2, "the planted home path or names are in the replay's cache, or not noted");
    CHECK([sum[@"config"][@"driver_host"] isEqual:@"coreaudiod"] && [sum[@"config"][@"driver_host_name"] isEqual:@"coreaudiod"],
          "the driver hosted in coreaudiod (driver_host, driver_host_name) wasn't kept");
    CHECK(r && replay_on(r, 1000, false) && [device_name() isEqual:@"Sixty-One (SIMULATED REPLAY)"] && [sim_get()[@"z"] boolValue] == NO,
          "the Sixty-One's replay didn't come on as it (%s)", device_name().UTF8String);
    CHECK(sim_set(@{ @"cmd": @"on", @"pid": @0x0004 }) == 0 &&
          wait_for(^bool { NSDictionary *d = sim_get(); return [d[@"pid"] intValue] == 0x0004 && ![d[@"replay"] boolValue] && listed(); }) &&
          [device_name() isEqual:@"SIXTY-EIGHT (SIMULATED)"], "on as another model didn't end the replay");
    replay_clean(cache_dir());

    /* Refused: a planted serial number, a MIDI unique ID, a link, or a results.json that breaks the schema. */
    NSDictionary *refuse = @{
        @"serial": ^(NSString *root) {
            NSString *f = [root stringByAppendingPathComponent:@"captures/usb-registry.json"];
            edit_json(f, ^(NSMutableDictionary *j) { j[@"props"][@"kUSBSerialNumberString"] = @"C02XK1ABJG5H"; });
        },
        @"unique ID": ^(NSString *root) {
            edit_json([root stringByAppendingPathComponent:@"captures/midi-device.json"], ^(NSMutableDictionary *j) { j[@"uniqueID"] = @123456789; });
        },
        @"link": ^(NSString *root) {
            [fm createSymbolicLinkAtPath:[root stringByAppendingPathComponent:@"captures/hosts.txt"] withDestinationPath:@"/etc/hosts" error:nil];
        },
        @"schema": ^(NSString *root) {
            edit_json([root stringByAppendingPathComponent:@"results.json"], ^(NSMutableDictionary *j) { j[@"records"][@"USB-01"][@"status"] = @"probably"; });
        },
    };
    for (NSString *what in [refuse.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *bad = edited_zip(z61, [what stringByReplacingOccurrencesOfString:@" " withString:@"-"], refuse[what]);
        why = nil;
        CHECK(bad && !replay_load(bad, cache_dir(), @"all", &why) && ![fm fileExistsAtPath:cache_dir()],
              "a zip with a planted %s wasn't refused, or left its cache", what.UTF8String);
        CHECK(![what isEqual:@"schema"] || [why containsString:@"schema"], "the schema-breaking zip was refused for another reason: %s", why.UTF8String);
        CHECK(![what isEqual:@"link"] || [why containsString:@"link"], "the zip with a link was refused for another reason: %s", why.UTF8String);
    }
    /* Refused: a run against a replay (the kit's stand-in for one, stamped SIMULATED REPLAY), which holds no
       tester's mixer. */
    NSString *zr = kit_zip(@"sixty-eight", @[ @"--driver-replay" ]);
    why = nil;
    CHECK(zr && [zr.lastPathComponent hasPrefix:@"rane-sixty-results-SIMULATED-REPLAY-"] && !replay_load(zr, cache_dir(), @"all", &why) &&
          [why containsString:@"replay"] && ![fm fileExistsAtPath:cache_dir()], "a run against a replay wasn't refused (%s)", why.UTF8String);
    [fm removeItemAtPath:g_tmp error:nil];
}

int main(void) {
    @autoreleasepool {
        /* The plug-in as Initialize sets it up, without its USB hot-plug and power monitors. */
        g_log = os_log_create("com.rane.sixty", "HAL");
        g_host = &g_stub;
        mach_timebase_info(&g_tb);
        clk_reset();
        g_hotplug_q = dispatch_queue_create("com.rane.sixty.hotplug", DISPATCH_QUEUE_SERIAL);
        midi_settings_load();

        /* Off: no device; the switch is there, and says off. */
        CHECK(!listed(), "a device is listed with the simulator off");
        NSDictionary *s = sim_get();
        CHECK(s && [s[@"available"] boolValue] && ![s[@"on"] boolValue], "'sixS' doesn't say off");
        CHECK(sim_set(@{ @"cmd": @"hidi", @"bytes": [NSData dataWithBytes:"\xB0\x00\x40" length:3] }) != 0, "an event was taken with the simulator off");
        CHECK(sim_set(@{ @"cmd": @"on", @"pid": @0x0011, @"port": @1 }) != 0, "the one-port Sixty-One was switched on on port B");

        /* On as a Sixty-Eight: listed, named, and its status, with no input missed from before it connected. */
        const RaneModel *m68 = sixty_model_for_pid(0x0004), *m61 = sixty_model_for_pid(0x0011);
        int changed = g_list_changed;
        cap_count(&g_in_missed, 1);
        cap_count(&g_in_late, 1);
        cap_count(&g_in_damaged, 1);
        CHECK(sim_set(@{ @"cmd": @"on", @"pid": @0x0004 }) == 0, "'sixS' on refused");
        CHECK(wait_for(^bool { return listed(); }), "no device listed after on");
        CHECK(wait_for(^bool { return g_list_changed > changed; }), "the HAL wasn't told the device list changed");
        /* What CoreAudio asks every device it adds: its control list, in each scope (none here). A device that
           doesn't answer it is dropped as it is added (SixtyDevice.m, kAudioObjectPropertyControlList). */
        {
            static const AudioObjectPropertyScope scopes[] = { kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyScopeInput, kAudioObjectPropertyScopeOutput };
            bool ok = true;
            for (int i = 0; i < 3; i++) {
                AudioObjectPropertyAddress cl = { kAudioObjectPropertyControlList, scopes[i], kAudioObjectPropertyElementMain };
                UInt32 sz = 99, got = 99;
                AudioObjectID ids[4];
                ok = ok && SIXTY_HasProperty(NULL, kObjDevice, getpid(), &cl) &&
                     SIXTY_GetPropertyDataSize(NULL, kObjDevice, getpid(), &cl, 0, NULL, &sz) == 0 && sz == 0 &&
                     SIXTY_GetPropertyData(NULL, kObjDevice, getpid(), &cl, 0, NULL, sizeof ids, &got, ids) == 0 && got == 0;
            }
            CHECK(ok, "the device doesn't answer its control list (empty) in every scope: CoreAudio would drop it");
        }
        CHECK([device_name() isEqual:@"SIXTY-EIGHT (SIMULATED)"], "the device is named %s", device_name().UTF8String);
        RaneStatusPacket st = status();
        CHECK(st.simulated == 1 && st.connected == 1 && st.model_pid == 0x0004 && st.status_layout == RANE_STATUS_LAYOUT &&
              st.dev_regid >> 63, "the status: simulated %u, connected %u, model 0x%04x, layout 0x%08x, device 0x%llx",
              st.simulated, st.connected, st.model_pid, st.status_layout, (unsigned long long)st.dev_regid);
        CHECK(st.version_maj == m68->fw_maj && st.version_min == m68->fw_min && st.usb_link == SIMDATA_PORT_SPEED && st.port_a == 1 && st.port_b == 0 &&
              !strcmp((const char *)st.serial, SIMDATA_SERIAL), "the status's firmware %u.%02u, link %u, port %u/%u, serial %s", st.version_maj, st.version_min,
              st.usb_link, st.port_a, st.port_b, st.serial);
        CHECK(st.in_lost == 0 && st.in_lost_at == 0 && st.in_late == 0 && st.in_damaged == 0 && st.in_damaged_at == 0,
              "the status's input missed, late or damaged is from before the simulated mixer connected: %u, at %llu; %llu; %llu, at %llu",
              st.in_lost, st.in_lost_at, st.in_late, st.in_damaged, st.in_damaged_at);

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
        CHECK(query(0x42, r) && r[0] == 0x42 && ![sim_get()[@"packets"] intValue], "0x42 alone on the Sixty-Eight: %02x, not taken and dropped", r[0]);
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
        /* Serato's three packets to it, each kept whole; and three from it, each a 0x43 report, in order. */
        static const uint8_t packets[3][4] = { { 0x00 }, { 0x01, 0x01, 0xC0 }, { 0x01, 0x01, 0x00, 0x01 } };
        NSMutableData *in = [NSMutableData data];
        for (int i = 0; i < 3; i++) {
            uint8_t out[64] = { 0x42, 0xA1, 0xB2, 0xC3, 0xD4 }, from[64] = { 0x43, 0x1C, 0xC5, 0x00, 0x04 };
            memcpy(out + 5, packets[i], 4); memcpy(from + 5, packets[i], 4);
            out[63] = from[63] = (uint8_t)(0xE0 + i);
            NSMutableString *hex = [NSMutableString string];
            for (int k = 5; k < 64; k++) [hex appendFormat:@"%02x", out[k]];
            CHECK(sixh(out, sizeof out, r) && r[0] == 0x42 && [sim_get()[@"packets"] intValue] == i + 1 && [sim_get()[@"packet"] isEqual:hex],
                  "packet %d to the other computer: answered %02x, %d kept, the last %s", i, r[0], [sim_get()[@"packets"] intValue], [sim_get()[@"packet"] UTF8String]);
            CHECK(sim_set(@{ @"cmd": @"report", @"bytes": [NSData dataWithBytes:from length:64] }) == 0, "packet %d from it refused", i);
            [in appendBytes:from length:64];
        }
        NSData *got = sixq();
        CHECK([got isEqual:in], "its three packets didn't come whole and in order (%lu reports)", (unsigned long)got.length / 64);
        CHECK(sim_set(@{ @"cmd": @"other", @"on": @NO }) == 0 && find_report(sixq(), SIXTY_REPORT_OTHER_GONE, (const uint8_t[]){ 1 }, 1) &&
              status().port_b == 0, "the other port's computer leaving: no 0x46");

        /* Audio. */
        check_audio(m68);

        /* Another model: the device goes, and comes back as it. */
        changed = g_list_changed;
        CHECK(sim_set(@{ @"cmd": @"on", @"pid": @0x0011 }) == 0, "'sixS' on (Sixty-One) refused");
        CHECK(wait_for(^bool { return [sim_get()[@"pid"] intValue] == 0x0011 && listed() && g_list_changed >= changed + 2; }),
              "the Sixty-One didn't take the Sixty-Eight's place, or the HAL wasn't told the device left and came back");
        CHECK([device_name() isEqual:@"Sixty-One (SIMULATED)"] && status().model_pid == m61->pid, "the Sixty-One is named %s", device_name().UTF8String);
        CHECK(sim_set(@{ @"cmd": @"other", @"on": @YES }) != 0, "the one-port Sixty-One took a computer on another port");
        usleep(2200000);   /* past the reports' start-up gap and the driver's settle check */
        CHECK([sim_get()[@"reports"] boolValue], "the Sixty-One's reports aren't on after the settle check");
        check_audio(m61);

        /* The beat clock: from the Sixty-Four, an F8 in a report of its own every beat_clock_ms; from the Sixty-One, none. */
        int beats[2];
        for (int i = 0; i < 2; i++) {
            if (i) {
                CHECK(sim_set(@{ @"cmd": @"on", @"pid": @0x0017 }) == 0 && wait_for(^bool { return [sim_get()[@"pid"] intValue] == 0x0017 && listed(); }), "'sixS' on (Sixty-Four) refused");
                usleep(2200000);
            }
            uint32_t sent0 = [sim_get()[@"injected"] unsignedIntValue];
            sixq();
            usleep(1000000);
            NSData *c = sixq();
            beats[i] = 0;
            for (NSUInteger off = 0; off + 64 <= c.length; off += 64) {
                const uint8_t *b = (const uint8_t *)c.bytes + off;
                if (b[0] == SIXTY_REPORT_HIDI && b[5] == 1 && b[6] == 0xF8) beats[i]++;
            }
            CHECK([sim_get()[@"injected"] unsignedIntValue] == sent0, "the beat clock was counted as sent");
        }
        const double want = 1000.0 / SIMDATA_BEAT_CLOCK_MS;
        CHECK(beats[0] == 0 && beats[1] > want * 0.8 && beats[1] < want * 1.2, "the beat clock in 1 s: %d from the Sixty-One, %d from the Sixty-Four (want 0, %.0f)", beats[0], beats[1], want);

        /* A bridge packet with nobody on the other port, on the Sixty-Four and the Sixty-Two. */
        uint8_t alone[2] = { 0 };
        query(0x42, r); alone[0] = r[0];
        CHECK(sim_set(@{ @"cmd": @"on", @"pid": @0x0009 }) == 0 && wait_for(^bool { return [sim_get()[@"pid"] intValue] == 0x0009 && listed(); }), "'sixS' on (Sixty-Two) refused");
        query(0x42, r); alone[1] = r[0];
        CHECK(alone[0] == SIMDATA_UNKNOWN_REPLY && alone[1] == SIMDATA_BRIDGE_ALONE_REPLY, "0x42 alone: %02x from the Sixty-Four, %02x from the Sixty-Two, not FF and FE", alone[0], alone[1]);

        /* A replay of a tester's results. */
        check_replay();

        /* Off. */
        CHECK(sim_set(@{ @"cmd": @"off" }) == 0, "'sixS' off refused");
        CHECK(wait_for(^bool { return !listed(); }), "the device is still listed after off");
        CHECK(status().simulated == 0 && status().connected == 0, "the status still says simulated or connected");
    }
    printf(g_fails ? "sixstest: FAIL (%d)\n" : "sixstest: PASS (%d failures)\n", g_fails);
    return g_fails ? 1 : 0;
}
