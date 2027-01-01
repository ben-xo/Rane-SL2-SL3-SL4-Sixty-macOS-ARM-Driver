// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * backend_real.m — the test kit's way to the Mac, the mixer, CoreAudio and CoreMIDI (KitBackend, kit.h).
 *
 * The mixer is reached only through the driver, as sixtypanel and sixtydump reach it: 'sixs' for its status,
 * 'sixh' for the queries and Hidi messages kit.m allows, 'sixq' for its reports (tools/SixtyPassthrough.h).
 * The USB registry is only read: no USB device is opened. Audio is the driver's CoreAudio device, MIDI the MIDI
 * driver's CoreMIDI device. The Api frameworks are probed in a child process (sixtykit --api-probe), so their
 * own 'sixq' reader doesn't take this process's reports.
 */
#include <stdatomic.h>
#import "kit.h"
#import "SixtyPassthrough.h"
#import <AVFoundation/AVFoundation.h>
#import <CoreMIDI/CoreMIDI.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <IOKit/IOMessage.h>
#import <IOKit/usb/IOUSBLib.h>
#include <mach/mach_time.h>
#include <mach-o/dyld.h>
#include <libproc.h>
#include <spawn.h>
#include <sys/select.h>
#include <sys/sysctl.h>
#include "common.h"
#include "hidi.h"
#include "ump.h"

extern char **environ;


/* ---- Audio IO, on the IO thread: no allocation, no locks ---- */

typedef struct {
    __unsafe_unretained KitGenerator gen;   /* the backend's _spec holds it while IO runs */
    float *in;                       /* capture: max_frames x nch, by input sample time */
    size_t max_frames, frames;
    UInt32 nch, nch_out;
    double first_in, first_out, last_in_end;
    KitCycle *cycles;
    size_t max_cycles, ncycles;
    _Atomic int gaps, overloads;
} IOState;

static OSStatus io_proc(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *it,
                        AudioBufferList *out, const AudioTimeStamp *ot, void *ctx) {
    IOState *s = ctx;
    UInt32 frames = 0;
    /* Input: every channel, placed by its sample time. */
    if (in && in->mNumberBuffers) {
        const AudioBuffer *ab = &in->mBuffers[0];
        UInt32 nch = ab->mNumberChannels;
        frames = nch ? ab->mDataByteSize / (nch * sizeof(float)) : 0;
        if (s->first_in < 0) s->first_in = it->mSampleTime;
        if (s->last_in_end >= 0 && it->mSampleTime != s->last_in_end) s->gaps++;
        s->last_in_end = it->mSampleTime + frames;
        const float *src = ab->mData;
        for (UInt32 f = 0; f < frames; f++) {
            double idx = it->mSampleTime + f - s->first_in;
            if (idx < 0 || idx >= s->max_frames) continue;
            size_t i = (size_t)idx;
            for (UInt32 c = 0; c < nch && c < s->nch; c++) s->in[i * s->nch + c] = src[f * nch + c];
            if (i + 1 > s->frames) s->frames = i + 1;
        }
    }
    /* Output: the generator, or silence. */
    if (out && out->mNumberBuffers) {
        AudioBuffer *ab = &out->mBuffers[0];
        UInt32 nch = ab->mNumberChannels, of = nch ? ab->mDataByteSize / (nch * sizeof(float)) : 0;
        if (s->first_out < 0) s->first_out = ot->mSampleTime;
        if (s->gen) s->gen(ab->mData, nch, of, ot->mSampleTime);
        else memset(ab->mData, 0, ab->mDataByteSize);
        if (!frames) frames = of;
    }
    /* This cycle's timestamps. */
    if (s->ncycles < s->max_cycles && it && ot)
        s->cycles[s->ncycles++] = (KitCycle){ it->mSampleTime, ot->mSampleTime, now ? AudioConvertHostTimeToNanos(now->mHostTime) : 0, frames };
    return 0;
}

static OSStatus overload_listener(AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a, void *ctx) {
    ((IOState *)ctx)->overloads++;
    return 0;
}

/* ---- Helpers ---- */

/* A registry or CF value as JSON: numbers, strings and booleans as they are, data as hex, the rest left out. */
static id json_value(CFTypeRef v) {
    if (!v) return nil;
    CFTypeID t = CFGetTypeID(v);
    if (t == CFStringGetTypeID() || t == CFNumberGetTypeID()) return (__bridge id)v;
    if (t == CFBooleanGetTypeID()) return @(CFBooleanGetValue(v));
    if (t == CFDataGetTypeID()) {
        NSData *d = (__bridge NSData *)v;
        NSMutableString *s = [NSMutableString string];
        for (NSUInteger i = 0; i < d.length && i < 512; i++) [s appendFormat:@"%02x", ((const uint8_t *)d.bytes)[i]];
        return s;
    }
    if (t == CFDictionaryGetTypeID()) {
        NSMutableDictionary *o = [NSMutableDictionary dictionary];
        [(__bridge NSDictionary *)v enumerateKeysAndObjectsUsingBlock:^(id k, id x, BOOL *stop) {
            id j = json_value((__bridge CFTypeRef)x);
            if (j && [k isKindOfClass:[NSString class]]) o[k] = j;
        }];
        return o;
    }
    if (t == CFArrayGetTypeID()) {
        NSMutableArray *o = [NSMutableArray array];
        for (id x in (__bridge NSArray *)v) { id j = json_value((__bridge CFTypeRef)x); if (j) [o addObject:j]; }
        return o;
    }
    return nil;
}

static NSDictionary *entry_props(io_registry_entry_t e) {
    CFMutableDictionaryRef p = NULL;
    if (IORegistryEntryCreateCFProperties(e, &p, kCFAllocatorDefault, 0) != KERN_SUCCESS || !p) return @{};
    NSDictionary *d = json_value(p);
    CFRelease(p);
    return d ?: @{};
}

static NSString *sysctl_str(const char *name) {
    char buf[256] = "";
    size_t n = sizeof buf;
    return sysctlbyname(name, buf, &n, NULL, 0) == 0 ? @(buf) : @"";
}
static int sysctl_int(const char *name) {
    int v = 0;
    size_t n = sizeof v;
    return sysctlbyname(name, &v, &n, NULL, 0) == 0 ? v : 0;
}

/* Run a program and take its output (nil if it couldn't start or failed), recorded (kit_run_program). */
static NSString *run(NSString *path, NSArray *args) { return kit_run_program(path, args, nil); }

static UInt32 u32prop(AudioObjectID d, AudioObjectPropertySelector sel, AudioObjectPropertyScope sc) {
    AudioObjectPropertyAddress a = { sel, sc, kAudioObjectPropertyElementMain };
    UInt32 v = 0, sz = sizeof v;
    return AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, &v) == noErr ? v : 0;
}
static NSString *strprop(AudioObjectID d, AudioObjectPropertySelector sel) {
    AudioObjectPropertyAddress a = { sel, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFStringRef s = NULL;
    UInt32 sz = sizeof s;
    if (AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, &s) != noErr || !s) return nil;
    return (__bridge_transfer NSString *)s;
}

@interface KitReal : NSObject <KitBackend>
@end

@implementation KitReal {
    uint64_t _t0;
    NSDate *_wall0;
    NSString *_logPath;          /* the streamed driver log (startDriverLog), and when its stream began */
    NSDate *_logFrom;
    NSTask *_logTask;
    dispatch_source_t _logSync;
    dispatch_queue_t _q;
    dispatch_source_t _poll;
    AudioObjectID _qdev;
    AudioObjectPropertyListenerBlock _listener;
    void (^_reports)(double, NSData *);
    MIDIClientRef _client;
    MIDIPortRef _inPort, _outPort;
    MIDIEndpointRef _src, _dst;
    NSMutableData *_sysex;
    /* Audio */
    IOState _io;
    AudioObjectID _adev;
    AudioDeviceIOProcID _proc;
    UInt32 _oldBuffer;
    KitAudioSpec *_spec;
    /* Power */
    NSMutableArray *_power;
    io_connect_t _pm;
    IONotificationPortRef _pmPort;
    io_object_t _pmNotifier;
    BOOL _simMixer;                 /* the driver's status has said simulated (simulatedMixer) */
    BOOL _replayMixer;              /* ... and RANE_SIMULATED_REPLAY (replayMixer) */
    const KitBox *_box;             /* the box the run tests: its driver's log, host and diagnostic */
    NSTask *_panelTask;             /* the box's panel, run in the background (panelStart:), and its output's file */
    NSString *_panelOut;
}

/* Whether the box is the Sixty-series, whose driver the kit reads through its passthrough ('sixs', 'sixh'). Another box
   (the SL boxes) is read through its own panel, read only (KitRun's panel:). */
- (BOOL)sixty { return !strcmp(_box->key, "sixty"); }

- (instancetype)initWithBox:(const KitBox *)box {
    if ((self = [super init])) {
        _box = box;
        _t0 = mach_absolute_time();
        _wall0 = [NSDate date];
        _q = dispatch_queue_create("sixtykit.reports", DISPATCH_QUEUE_SERIAL);
        _power = [NSMutableArray array];
        [self watchPower];
    }
    return self;
}

- (BOOL)isSimulation { return NO; }

/* The driver's status says a debug driver's simulator stands in for the mixer, now or earlier in the run. */
- (BOOL)simulatedMixer {
    RaneStatusPacket st;
    if (!_simMixer) [self status:&st];
    return _simMixer;
}

/* ... replaying another run's results (sixtysim replay), now or earlier in the run. */
- (BOOL)replayMixer {
    RaneStatusPacket st;
    if (!_replayMixer) [self status:&st];
    return _replayMixer;
}

/* sixtysim, where the debug run-through package installs it; through kit_run_program, so programs.txt records it. */
- (BOOL)simulatorMove:(NSArray<NSString *> *)args {
    NSString *tool = @"/usr/local/bin/sixtysim";
    if (!_simMixer || _replayMixer || ![[NSFileManager defaultManager] isExecutableFileAtPath:tool]) return NO;
    return kit_run_program(tool, args, nil) != nil;
}

static double host_seconds(uint64_t t, uint64_t t0) {
    static mach_timebase_info_data_t tb;
    if (!tb.denom) mach_timebase_info(&tb);
    return (double)(t - t0) * tb.numer / tb.denom / 1e9;
}
- (double)now { return host_seconds(mach_absolute_time(), _t0); }
- (void)sleep:(double)s {
    if (s > 0) usleep((useconds_t)(s * 1e6));
    kit_check_stop();
}

/* ---- The tester ---- */

- (void)say:(NSString *)text { kit_print("%s\n", text.UTF8String); fflush(stdout); }

- (NSString *)ask:(NSString *)key text:(NSString *)text kind:(KitAskKind)kind {
    double limit = kit_ask_wait(self);
    for (;;) {
        kit_prompt_ask(key, text, kind);
        BOOL late;
        NSString *a = kit_read_line(limit, &late);
        kit_check_stop();
        if (late) { kit_say_no_answer(limit); return nil; }
        if (!a || [a.lowercaseString isEqual:@"x"]) return nil;
        if (kind == KitAskDo || kind == KitAskOptional) return kind == KitAskDo ? @"" : a;
        if (kind == KitAskText) { if (a.length) return a; continue; }
        NSString *l = a.lowercaseString;
        if ([l hasPrefix:@"y"] || [l hasPrefix:@"s"]) return @"y";
        if ([l hasPrefix:@"n"]) return @"n";
    }
}

- (BOOL)waitFor:(NSString *)key text:(NSString *)text until:(BOOL (^)(void))cond timeout:(double)seconds {
    kit_prompt_wait(key, text, seconds);
    double end = [self now] + seconds;
    while ([self now] < end) {
        if (cond()) return YES;
        fd_set fds;
        FD_ZERO(&fds);
        FD_SET(STDIN_FILENO, &fds);
        struct timeval tv = { 0, 200000 };
        kit_check_stop();
        if (select(STDIN_FILENO + 1, &fds, NULL, NULL, &tv) > 0) {
            NSString *l = kit_read_line(0, NULL);
            if (!l || [l.lowercaseString isEqual:@"x"]) return NO;
        }
    }
    kit_print("    %s\n", kit_l(@"(timed out)", @"(tiempo agotado)").UTF8String);
    fflush(stdout);
    return NO;
}

/* ---- The Mac ---- */

- (NSDictionary *)macInfo {
    BOOL arm = sysctl_int("hw.optional.arm64") == 1;
    BOOL translated = sysctl_int("sysctl.proc_translated") == 1;
    NSString *ros = arm ? run(@"/usr/bin/arch", @[ @"-x86_64", @"/usr/bin/true" ]) : nil;
    return @{ @"macos": sysctl_str("kern.osproductversion"), @"arch": arm ? @"Apple silicon" : @"Intel",
              @"process_arch": arm && !translated ? @"arm64" : @"x86_64", @"mac_model": sysctl_str("hw.model"), @"rosetta": @(ros != nil && arm) };
}

/* What the package installs (Installer/package/payload.txt), and what an uninstall also removes (the flasher, installed
   from the source; the diagnostic and the kit, which earlier packages installed and which run from the download), to
   see that an uninstall leaves none of it. */
static NSArray *kit_payload_paths(void) {
    return @[ @"/Library/Audio/Plug-Ins/HAL/SixtyDevice.driver", @"/Library/Audio/MIDI Drivers/SixtyMidiDriver.plugin",
              @"/Library/Frameworks/SixtyOneApi.framework", @"/Library/Frameworks/SixtyTwoApi.framework",
              @"/Library/Frameworks/SIXTY-EIGHTApi.framework", @"/Library/Extensions/SixtyOne.10.9.kext",
              @"/Library/Extensions/SixtyTwo.10.9.kext", @"/Library/Extensions/SixtyFour.10.9.kext",
              @"/Library/Extensions/SIXTY-EIGHT.10.9.kext", @"/Applications/Sixty Control Panel.app",
              @"/usr/local/bin/sixtypanel", @"/usr/local/bin/sixtydump", @"/usr/local/bin/sixtyflash",
              @"/usr/local/bin/sixtydiag", @"/usr/local/bin/sixtykit" ];
}

/* The box's diagnostic (its table's driver.diag): that path if it is absolute, else that file beside this program (the
   download's tools/kit/) or, from a checkout, where make kit builds the kit at the top, in tools/kit/. nil: none there. */
static NSString *kit_diag_path(const KitBox *b) {
    NSString *d = @(b->diag);
    if (d.isAbsolutePath) return d;
    char self_path[4096];
    uint32_t sz = sizeof self_path;
    if (_NSGetExecutablePath(self_path, &sz) != 0) return nil;
    NSString *dir = [@(self_path) stringByResolvingSymlinksInPath].stringByDeletingLastPathComponent;
    for (NSString *p in @[ [dir stringByAppendingPathComponent:d], [[dir stringByAppendingPathComponent:@"tools/kit"] stringByAppendingPathComponent:d] ])
        if ([[NSFileManager defaultManager] fileExistsAtPath:p]) return p;
    return nil;
}

- (NSDictionary *)installed {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableDictionary *paths = [NSMutableDictionary dictionary];
    NSDictionary *drv = [NSDictionary dictionaryWithContentsOfFile:@(_box->driverPlist)];
    /* Another box: its driver's version, and its panel's (the first word of --version's output after the name). */
    if (![self sixty]) {
        NSArray *w = [[[self panelRun:@[ @"--version" ]] ?: @"" stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]
                      componentsSeparatedByString:@" "];
        for (NSString *p in @[ @(_box->driverPlist), @(_box->panel), kit_diag_path(_box) ?: @(_box->diag) ]) paths[p] = @([fm fileExistsAtPath:p]);
        return @{ @"driver_version": drv[@"CFBundleVersion"] ?: @"not installed", @"panel_version": w.count > 1 ? w[1] : @"",
                  @"kit_paths": paths, @"serato_version": kit_serato_versions([self seratoCopies]) };
    }
    for (NSString *p in kit_payload_paths()) paths[p] = @([fm fileExistsAtPath:p]);
    NSMutableDictionary *rane = [NSMutableDictionary dictionary];
    for (NSString *n in @[ @"SixtyOneMidiDriver", @"SixtyTwoMidiDriver", @"SixtyFourMidiDriver", @"SixtyEightMidiDriver" ]) {
        NSBundle *b = [NSBundle bundleWithPath:[NSString stringWithFormat:@"/Library/Audio/MIDI Drivers/%@.plugin", n]];
        if (b) rane[n] = [b.executableArchitectures valueForKey:@"stringValue"] ?: @[];
    }
    return @{ @"driver_version": drv[@"CFBundleVersion"] ?: @"not installed", @"kit_paths": paths,
              @"serato_version": kit_serato_versions([self seratoCopies]), @"rane_midi_plugins": rane };
}

- (NSArray<NSString *> *)privateStrings {
    NSMutableArray *p = [kit_user_strings() mutableCopy];
    /* The Mac's serial number and hardware UUID, read only to keep them out. */
    io_service_t pe = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"));
    if (pe) {
        for (NSString *key in @[ @"IOPlatformSerialNumber", @"IOPlatformUUID" ]) {
            CFTypeRef v = IORegistryEntryCreateCFProperty(pe, (__bridge CFStringRef)key, NULL, 0);
            if (v && CFGetTypeID(v) == CFStringGetTypeID()) [p addObject:(__bridge NSString *)v];
            if (v) CFRelease(v);
        }
        IOObjectRelease(pe);
    }
    return p;
}

/* ---- The USB registry: read only ---- */

/* One of the box's product IDs: a model's, or an alternate identity's (the box's table). */
static BOOL box_pid(const KitBox *b, int pid) {
    for (size_t i = 0; i < b->nModels; i++) if (b->models[i].pid == pid) return YES;
    for (size_t i = 0; i < b->nAltPids; i++) if (b->altPids[i] == pid) return YES;
    return NO;
}

- (NSArray<NSDictionary *> *)usbDevices {
    /* The driver's simulator has no USB device: the registry's view of the model it simulates, marked so. */
    RaneStatusPacket st;
    const RaneModel *sim = [self sixty] && [self status:&st] && st.simulated ? sixty_model_for_pid((int)st.model_pid) : NULL;
    if (sim) return @[ kit_sim_usb_entry(sim, st.port_a == 2, st.streaming, @((const char *)st.serial)) ];
    NSMutableArray *out = [NSMutableArray array];
    /* Every USB device, the mixers picked out below by vendor and product ID: a dictionary with the vendor ID
       alone matches no device (USB matching takes the vendor ID only with the product ID: plugin/engine/usb-close.inc.m,
       usb_matching). */
    CFMutableDictionaryRef m = IOServiceMatching(kIOUSBHostDeviceClassName);
    if (!m) return out;
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, m, &it) != KERN_SUCCESS) return out;
    io_service_t dev;
    while ((dev = IOIteratorNext(it))) {
        NSDictionary *props = entry_props(dev);
        if ([props[@"idVendor"] intValue] == _box->vendor && box_pid(_box, [props[@"idProduct"] intValue])) {
            /* Its interfaces, and whatever the registry has under them. */
            NSMutableArray *ifs = [NSMutableArray array];
            io_iterator_t kids = 0;
            if (IORegistryEntryGetChildIterator(dev, kIOServicePlane, &kids) == KERN_SUCCESS) {
                io_registry_entry_t k;
                while ((k = IOIteratorNext(kids))) {
                    io_name_t cls;
                    IOObjectGetClass(k, cls);
                    NSMutableDictionary *ip = [entry_props(k) mutableCopy];
                    ip[@"class"] = @(cls);
                    NSMutableArray *sub = [NSMutableArray array];
                    io_iterator_t gk = 0;
                    if (IORegistryEntryGetChildIterator(k, kIOServicePlane, &gk) == KERN_SUCCESS) {
                        io_registry_entry_t g;
                        while ((g = IOIteratorNext(gk))) {
                            io_name_t gc;
                            IOObjectGetClass(g, gc);
                            NSDictionary *gp = entry_props(g);
                            [sub addObject:@{ @"class": @(gc), @"props": gp }];
                            if (gp[@"bEndpointAddress"]) {
                                NSMutableArray *eps = ip[@"endpoints"] ?: (ip[@"endpoints"] = [NSMutableArray array]);
                                [eps addObject:gp];
                            }
                            IOObjectRelease(g);
                        }
                        IOObjectRelease(gk);
                    }
                    ip[@"children"] = sub;
                    if ([ip[@"class"] containsString:@"Interface"]) [ifs addObject:ip];
                    IOObjectRelease(k);
                }
                IOObjectRelease(kids);
            }
            io_name_t cls;
            IOObjectGetClass(dev, cls);
            [out addObject:@{ @"props": props, @"interfaces": ifs, @"class": @(cls) }];
        }
        IOObjectRelease(dev);
    }
    IOObjectRelease(it);
    return out;
}

- (NSDictionary *)nameMatch:(NSString *)name {
    /* The driver's simulator: its model's USB device, as the registry would name it, marked simulated. */
    RaneStatusPacket st;
    const RaneModel *sim = [self status:&st] && st.simulated ? sixty_model_for_pid((int)st.model_pid) : NULL;
    if (sim && [name isEqual:@(sim->product)])
        return @{ @"found": @YES, @"class": @"IOUSBHostDevice", @"idVendor": @(SIXTY_VID), @"idProduct": @(sim->pid), @"simulated": @YES };
    io_service_t s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceNameMatching(name.UTF8String));
    if (!s) return @{ @"found": @NO };
    io_name_t cls;
    IOObjectGetClass(s, cls);
    NSDictionary *p = entry_props(s);
    IOObjectRelease(s);
    NSMutableDictionary *r = [@{ @"found": @YES, @"class": @(cls) } mutableCopy];
    if (p[@"idVendor"]) r[@"idVendor"] = p[@"idVendor"];
    if (p[@"idProduct"]) r[@"idProduct"] = p[@"idProduct"];
    return r;
}

/* ---- The driver ---- */

- (BOOL)driverDevice:(uint16_t *)pid {
    /* Another box: its panel's status says whether the driver has it ("USB Connected : YES"). */
    if (![self sixty]) {
        NSString *st = [self panelRun:@[ @"status" ]];
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"USB Connected\\s*:\\s*YES" options:0 error:nil];
        if (!st || ![re firstMatchInString:st options:0 range:NSMakeRange(0, st.length)]) return NO;
        NSArray *usb = [self usbDevices];
        if (pid && usb.count) *pid = (uint16_t)[usb[0][@"props"][@"idProduct"] intValue];
        return YES;
    }
    const RaneModel *m = NULL;
    if (sixh_find_device(&m) == kAudioObjectUnknown) return NO;
    if (pid && m) *pid = m->pid;
    return YES;
}

- (BOOL)status:(RaneStatusPacket *)st {
    memset(st, 0, sizeof *st);
    if (![self sixty]) return NO;
    AudioObjectID dev = sixh_find_device(NULL);
    if (dev == kAudioObjectUnknown) return NO;
    AudioObjectPropertyAddress a = { kSixtyPropStatus, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef d = NULL;
    UInt32 sz = sizeof d;
    if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &d) != noErr || !d) return NO;
    CFIndex n = CFDataGetLength(d);
    memcpy(st, CFDataGetBytePtr(d), (size_t)(n < (CFIndex)sizeof *st ? n : (CFIndex)sizeof *st));
    CFRelease(d);
    if (st->simulated) _simMixer = YES;
    if (st->simulated == RANE_SIMULATED_REPLAY) _replayMixer = YES;
    return YES;
}

- (NSDictionary *)audioDeviceInfo {
    AudioObjectID dev = find_mixer();
    if (dev == kAudioObjectUnknown) return @{};
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[@"name"] = strprop(dev, kAudioObjectPropertyName) ?: @"";
    d[@"uid"] = strprop(dev, kAudioDevicePropertyDeviceUID) ?: @"";
    AudioObjectPropertyAddress ra = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    Float64 rate = 0;
    UInt32 sz = sizeof rate;
    AudioObjectGetPropertyData(dev, &ra, 0, NULL, &sz, &rate);
    d[@"rate"] = @(rate);
    AudioObjectPropertyAddress la = { kAudioDevicePropertyAvailableNominalSampleRates, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    NSMutableArray *rates = [NSMutableArray array];
    if (AudioObjectGetPropertyDataSize(dev, &la, 0, NULL, &sz) == noErr && sz) {
        AudioValueRange *r = malloc(sz);
        if (AudioObjectGetPropertyData(dev, &la, 0, NULL, &sz, r) == noErr)
            for (UInt32 i = 0; i < sz / sizeof *r; i++) [rates addObject:@(r[i].mMinimum)];
        free(r);
    }
    d[@"rates"] = rates;
    d[@"channels_in"] = @(device_channels(dev, kAudioObjectPropertyScopeInput));
    d[@"channels_out"] = @(device_channels(dev, kAudioObjectPropertyScopeOutput));
    d[@"latency_in"] = @(u32prop(dev, kAudioDevicePropertyLatency, kAudioObjectPropertyScopeInput));
    d[@"latency_out"] = @(u32prop(dev, kAudioDevicePropertyLatency, kAudioObjectPropertyScopeOutput));
    d[@"safety_in"] = @(u32prop(dev, kAudioDevicePropertySafetyOffset, kAudioObjectPropertyScopeInput));
    d[@"safety_out"] = @(u32prop(dev, kAudioDevicePropertySafetyOffset, kAudioObjectPropertyScopeOutput));
    d[@"buffer_frames"] = @(u32prop(dev, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal));
    d[@"clock_domain"] = @(u32prop(dev, kAudioDevicePropertyClockDomain, kAudioObjectPropertyScopeGlobal));
    /* The other devices: a count, and the clock domains of other Rane drivers' devices (SL boxes), never
       their names. */
    AudioObjectPropertyAddress da = { kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    NSMutableArray *rane = [NSMutableArray array];
    int others = 0;
    if (AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &da, 0, NULL, &sz) == noErr && sz) {
        AudioObjectID *ids = malloc(sz);
        if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &da, 0, NULL, &sz, ids) == noErr)
            for (UInt32 i = 0; i < sz / sizeof *ids; i++) {
                if (ids[i] == dev) continue;
                others++;
                NSString *uid = strprop(ids[i], kAudioDevicePropertyDeviceUID);
                if ([uid hasPrefix:@"com.rane."]) [rane addObject:@(u32prop(ids[i], kAudioDevicePropertyClockDomain, kAudioObjectPropertyScopeGlobal))];
            }
        free(ids);
    }
    d[@"other_devices"] = @(others);
    d[@"rane_clock_domains"] = rane;
    return d;
}

- (BOOL)hid:(const uint8_t *)req reply:(uint8_t *)reply {
    AudioObjectID dev = sixh_find_device(NULL);
    memset(reply, 0, KIT_REPORT_LEN);
    if (dev == kAudioObjectUnknown) return NO;
    uint8_t r[KIT_REPORT_LEN];
    memcpy(r, req, KIT_REPORT_LEN);
    return sixh_command(dev, r, reply);
}

/* 'sixq': read whenever the driver says reports have come, and every 50 ms besides; the device is looked up
   each time, so a replug or a coreaudiod restart is followed. */
- (void)readQueue {
    if (_qdev == kAudioObjectUnknown || !_reports) return;
    AudioObjectPropertyAddress a = { kSixtyPropUnsolQueue, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef d = NULL;
    UInt32 sz = sizeof d;
    if (AudioObjectGetPropertyData(_qdev, &a, 0, NULL, &sz, &d) != noErr || !d) return;
    double t = [self now];
    const uint8_t *b = CFDataGetBytePtr(d);
    for (CFIndex off = 0; off + KIT_REPORT_LEN <= CFDataGetLength(d); off += KIT_REPORT_LEN)
        _reports(t, [NSData dataWithBytes:b + off length:KIT_REPORT_LEN]);
    CFRelease(d);
}

- (void)followDevice {
    AudioObjectID dev = sixh_find_device(NULL);
    if (dev == _qdev) return;
    AudioObjectPropertyAddress a = { kSixtyPropUnsolQueue, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    if (_qdev != kAudioObjectUnknown && _listener) AudioObjectRemovePropertyListenerBlock(_qdev, &a, _q, _listener);
    _qdev = dev;
    if (dev != kAudioObjectUnknown) {
        __weak KitReal *w = self;
        _listener = ^(UInt32 n, const AudioObjectPropertyAddress *addrs) { [w readQueue]; };
        AudioObjectAddPropertyListenerBlock(dev, &a, _q, _listener);
    }
}

- (void)startReports:(void (^)(double, NSData *))handler {
    _reports = handler;
    _poll = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _q);
    dispatch_source_set_timer(_poll, DISPATCH_TIME_NOW, 50 * NSEC_PER_MSEC, 5 * NSEC_PER_MSEC);
    __weak KitReal *w = self;
    dispatch_source_set_event_handler(_poll, ^{ KitReal *s = w; [s followDevice]; [s readQueue]; });
    dispatch_resume(_poll);
}

/* ---- CoreMIDI ---- */

/* The mixer's MIDI device: the MIDI driver's, with Rane's name and manufacturer (and " (SIMULATED)" or
   " (SIMULATED REPLAY)" after the
   name while a debug driver's simulator stands in for the mixer). */
static MIDIDeviceRef midi_device(const RaneModel **model, int *others) {
    MIDIDeviceRef found = 0;
    ItemCount n = MIDIGetNumberOfDevices();
    if (others) *others = 0;
    for (ItemCount i = 0; i < n; i++) {
        MIDIDeviceRef d = MIDIGetDevice(i);
        CFStringRef name = NULL, maker = NULL;
        MIDIObjectGetStringProperty(d, kMIDIPropertyName, &name);
        MIDIObjectGetStringProperty(d, kMIDIPropertyManufacturer, &maker);
        BOOL ours = NO;
        if (name && maker && [(__bridge NSString *)maker isEqual:@"Rane"])
            for (size_t m = 0; m < RANE_NMODELS; m++)
                if ([(__bridge NSString *)name isEqual:@(kRaneModels[m].midi_name)] ||
                    [(__bridge NSString *)name isEqual:[NSString stringWithFormat:@"%s (SIMULATED)", kRaneModels[m].midi_name]] ||
                    [(__bridge NSString *)name isEqual:[NSString stringWithFormat:@"%s (SIMULATED REPLAY)", kRaneModels[m].midi_name]]) {
                    ours = YES;
                    if (model) *model = &kRaneModels[m];
                }
        if (name) CFRelease(name);
        if (maker) CFRelease(maker);
        if (ours && !found) found = d; else if (others) (*others)++;
    }
    return found;
}

- (NSDictionary *)midiInfo {
    int others = 0;
    MIDIDeviceRef d = midi_device(NULL, &others);
    if (!d) return @{ @"found": @NO, @"other_devices": @(others) };
    CFStringRef name = NULL, maker = NULL, model = NULL;
    SInt32 uid = 0, offline = 0;
    MIDIObjectGetStringProperty(d, kMIDIPropertyName, &name);
    MIDIObjectGetStringProperty(d, kMIDIPropertyManufacturer, &maker);
    MIDIObjectGetStringProperty(d, kMIDIPropertyModel, &model);
    MIDIObjectGetIntegerProperty(d, kMIDIPropertyUniqueID, &uid);
    MIDIObjectGetIntegerProperty(d, kMIDIPropertyOffline, &offline);
    ItemCount ne = MIDIDeviceGetNumberOfEntities(d), ns = 0, nd = 0;
    if (ne) { MIDIEntityRef e = MIDIDeviceGetEntity(d, 0); ns = MIDIEntityGetNumberOfSources(e); nd = MIDIEntityGetNumberOfDestinations(e); }
    NSDictionary *r = @{ @"found": @YES, @"name": (__bridge NSString *)name ?: @"", @"manufacturer": (__bridge NSString *)maker ?: @"",
                         @"model": (__bridge NSString *)model ?: @"", @"unique_id": @(uid), @"offline": @(offline != 0),
                         @"entities": @(ne), @"sources": @(ns), @"destinations": @(nd), @"other_devices": @(others) };
    if (name) CFRelease(name);
    if (maker) CFRelease(maker);
    if (model) CFRelease(model);
    return r;
}

/* The bytes of a run of UMP words, as whole MIDI 1.0 messages: a sysex is kept until its F7. */
- (void)takeWords:(const uint32_t *)w count:(UInt32)n at:(double)t handler:(void (^)(double, NSData *))h {
    uint8_t buf[4 * 64 + 8];
    if (n > 64) n = 64;
    size_t len = ump_to_bytes(w, n, buf);
    for (size_t i = 0; i < len;) {
        uint8_t c = buf[i];
        if (_sysex) {
            [_sysex appendBytes:&c length:1];
            i++;
            if (c == 0xF7) { h(t, _sysex); _sysex = nil; }
            continue;
        }
        if (c == 0xF0) { _sysex = [NSMutableData dataWithBytes:&c length:1]; i++; continue; }
        size_t m = c >= 0x80 ? hidi_msg_length(c) : 1;
        if (i + m > len) m = len - i;
        h(t, [NSData dataWithBytes:buf + i length:m]);
        i += m;
    }
}

- (BOOL)midiOpen:(void (^)(double, NSData *))handler {
    const RaneModel *m = NULL;
    MIDIDeviceRef d = midi_device(&m, NULL);
    if (!d || !MIDIDeviceGetNumberOfEntities(d)) return NO;
    MIDIEntityRef e = MIDIDeviceGetEntity(d, 0);
    _src = MIDIEntityGetNumberOfSources(e) ? MIDIEntityGetSource(e, 0) : 0;
    _dst = MIDIEntityGetNumberOfDestinations(e) ? MIDIEntityGetDestination(e, 0) : 0;
    if (!_client && MIDIClientCreateWithBlock(CFSTR("sixtykit"), &_client, nil) != noErr) return NO;
    __weak KitReal *w = self;
    uint64_t t0 = _t0;
    if (!_inPort && MIDIInputPortCreateWithProtocol(_client, CFSTR("sixtykit in"), kMIDIProtocol_1_0, &_inPort,
            ^(const MIDIEventList *list, void *ref) {
                KitReal *s = w;
                if (!s) return;
                const MIDIEventPacket *p = &list->packet[0];
                for (UInt32 i = 0; i < list->numPackets; i++) {
                    double t = host_seconds(p->timeStamp ? p->timeStamp : mach_absolute_time(), t0);
                    [s takeWords:p->words count:p->wordCount at:t handler:handler];
                    p = MIDIEventPacketNext(p);
                }
            }) != noErr) return NO;
    if (!_outPort) MIDIOutputPortCreate(_client, CFSTR("sixtykit out"), &_outPort);
    if (_src) MIDIPortConnectSource(_inPort, _src, NULL);
    return _src != 0;
}

/* Words for one message, through the MIDI driver's own conversion (midi/hidi.c, midi/ump.c). */
typedef struct { uint32_t w[64]; int n; } Words;
static void on_event(const HidiEvent *ev, void *ctx);
static void on_words(const uint32_t *words, int n, void *ctx) {
    Words *u = ctx;
    for (int i = 0; i < n && u->n < 64; i++) u->w[u->n++] = words[i];
}
static void on_event(const HidiEvent *ev, void *ctx) { ump_from_event(ev, on_words, ctx); }

- (BOOL)midiSend:(NSData *)bytes {
    if (!_outPort || !_dst) return NO;
    HidiIn st;
    hidi_in_reset(&st);
    HidiPolicy all = { .off = false, .drop_realtime = false, .move_from = 0, .move_to = 0 };
    Words u = { .n = 0 };
    hidi_in_feed(&st, &all, bytes.bytes, bytes.length, on_event, &u);
    uint8_t buf[1024];
    MIDIEventList *list = (MIDIEventList *)buf;
    MIDIEventPacket *p = MIDIEventListInit(list, kMIDIProtocol_1_0);
    p = MIDIEventListAdd(list, sizeof buf, p, 0, (ByteCount)u.n, u.w);
    return p && MIDISendEventList(_outPort, _dst, list) == noErr;
}

- (void)midiClose {
    if (_inPort && _src) MIDIPortDisconnectSource(_inPort, _src);
    if (_inPort) MIDIPortDispose(_inPort);
    if (_outPort) MIDIPortDispose(_outPort);
    if (_client) MIDIClientDispose(_client);
    _inPort = _outPort = 0;
    _client = 0;
    _src = _dst = 0;
}

/* ---- Audio ---- */

- (NSString *)audioStart:(KitAudioSpec *)spec {
    AudioObjectID dev = find_mixer();
    if (dev == kAudioObjectUnknown) return @"the mixer's audio device isn't there";
    AudioObjectPropertyAddress ba = { kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    _oldBuffer = u32prop(dev, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal);
    if (spec.bufferFrames) { UInt32 b = spec.bufferFrames; AudioObjectSetPropertyData(dev, &ba, 0, NULL, sizeof b, &b); }
    /* Room for the capture and the cycles, before IO starts. */
    memset(&_io, 0, sizeof _io);
    _io.nch = device_channels(dev, kAudioObjectPropertyScopeInput);
    _io.nch_out = device_channels(dev, kAudioObjectPropertyScopeOutput);
    _io.max_frames = (size_t)(fmax(spec.maxSeconds, 1.0) * KIT_RATE);
    _io.in = calloc(_io.max_frames * (_io.nch ? _io.nch : 1), sizeof(float));
    _io.max_cycles = _io.max_frames / 8 + 64;
    _io.cycles = calloc(_io.max_cycles, sizeof(KitCycle));
    _io.first_in = _io.first_out = _io.last_in_end = -1;
    _spec = spec;
    _io.gen = spec.generator;
    if (!_io.in || !_io.cycles) return @"out of memory";
    AudioObjectPropertyAddress oa = { kAudioDeviceProcessorOverload, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectAddPropertyListener(dev, &oa, overload_listener, &_io);
    OSStatus e = AudioDeviceCreateIOProcID(dev, io_proc, &_io, &_proc);
    if (!e) e = AudioDeviceStart(dev, _proc);
    if (e) {
        if (_proc) AudioDeviceDestroyIOProcID(dev, _proc);
        AudioObjectRemovePropertyListener(dev, &oa, overload_listener, &_io);
        _proc = NULL;
        free(_io.in); free(_io.cycles);
        _io.in = NULL; _io.cycles = NULL;
        _spec = nil;
        return kit_start_error((int)e);
    }
    _adev = dev;
    return nil;
}

/* The app's microphone access as macOS's privacy settings (TCC) have it, for the process responsible for this one: the
   Terminal a tester runs the kit in. authorizationStatusForMediaType: only reads it [read: AVFoundation's
   AVCaptureDevice.h: requestAccessForMediaType: is what asks]; a denied or restricted app's input comes back as silence. */
- (NSString *)microphoneRefusal {
    AVAuthorizationStatus s = [AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio];
    if (s == AVAuthorizationStatusDenied)
        return @"macOS has refused the microphone to the app running the kit (System Settings → Privacy & Security → Microphone), so every capture is silence";
    if (s == AVAuthorizationStatusRestricted)
        return @"macOS restricts the microphone on this Mac (a configuration profile or Screen Time), so every capture is silence";
    return nil;
}

- (NSString *)microphoneStatus {
    switch ([AVCaptureDevice authorizationStatusForMediaType:AVMediaTypeAudio]) {
    case AVAuthorizationStatusNotDetermined: return @"undecided";
    case AVAuthorizationStatusRestricted: return @"restricted";
    case AVAuthorizationStatusDenied: return @"refused";
    case AVAuthorizationStatusAuthorized: return @"allowed";
    }
    return @"allowed";
}

/* The stream that has macOS ask: silence out, its input dropped. A start rather than requestAccessForMediaType:, with
   which macOS ends the program if the app responsible for it gives no reason for using the microphone. AudioDeviceStart
   returns when macOS has its answer or gives up, so it runs away from the kit's own thread. */
static OSStatus silent_proc(AudioObjectID dev, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *inTime,
                            AudioBufferList *out, const AudioTimeStamp *outTime, void *ctx) {
    for (UInt32 i = 0; out && i < out->mNumberBuffers; i++) memset(out->mBuffers[i].mData, 0, out->mBuffers[i].mDataByteSize);
    return noErr;
}
- (void)askMicrophone {
    static atomic_bool asking;
    AudioObjectID dev = find_mixer();
    if (dev == kAudioObjectUnknown || atomic_exchange(&asking, true)) return;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        AudioDeviceIOProcID proc = NULL;
        if (AudioDeviceCreateIOProcID(dev, silent_proc, NULL, &proc) == noErr) {
            if (AudioDeviceStart(dev, proc) == noErr) AudioDeviceStop(dev, proc);
            AudioDeviceDestroyIOProcID(dev, proc);
        }
        atomic_store(&asking, false);
    });
}

- (KitCapture *)audioStop {
    if (!_proc) return nil;
    AudioDeviceStop(_adev, _proc);
    AudioDeviceDestroyIOProcID(_adev, _proc);
    _proc = NULL;
    AudioObjectPropertyAddress oa = { kAudioDeviceProcessorOverload, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectRemovePropertyListener(_adev, &oa, overload_listener, &_io);
    UInt32 used = u32prop(_adev, kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal);
    if (_spec.bufferFrames && _oldBuffer) {
        AudioObjectPropertyAddress ba = { kAudioDevicePropertyBufferFrameSize, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        AudioObjectSetPropertyData(_adev, &ba, 0, NULL, sizeof _oldBuffer, &_oldBuffer);
    }
    KitCapture *c = [KitCapture new];
    c.nch = _io.nch;
    c.nchOut = _io.nch_out;
    c.frames = _io.frames;
    c.samples = [NSMutableData dataWithBytesNoCopy:_io.in length:_io.max_frames * (_io.nch ? _io.nch : 1) * sizeof(float) freeWhenDone:YES];
    c.cycles = [NSMutableData dataWithBytes:_io.cycles length:_io.ncycles * sizeof(KitCycle)];
    free(_io.cycles);
    c.firstInSample = _io.first_in;
    c.firstOutSample = _io.first_out;
    c.bufferFrames = used;
    c.rate = KIT_RATE;
    c.inputGaps = _io.gaps;
    c.overloads = _io.overloads;
    _io.in = NULL; _io.cycles = NULL; _io.gen = nil;
    _spec = nil;
    return c;
}

/* ---- The log, power, processes ---- */

static NSString *log_time(NSDate *d) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    return [f stringFromDate:d];
}

- (void)startDriverLog:(NSString *)path {
    if (_logTask) return;
    int out = open(path.fileSystemRepresentation, O_WRONLY | O_CREAT | O_APPEND, 0644);
    NSFileHandle *h = out < 0 ? nil : [[NSFileHandle alloc] initWithFileDescriptor:out closeOnDealloc:YES];
    _logTask = kit_start_program(@"/usr/bin/log", @[ @"stream", @"--style", @"compact", @"--predicate",
                                                      [NSString stringWithFormat:@"subsystem == \"%s\"", _box->subsystem] ], h);
    if (!_logTask) return;
    _logPath = path;
    _logFrom = [NSDate date];
    int fd = h.fileDescriptor;
    _logSync = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_global_queue(QOS_CLASS_UTILITY, 0));
    dispatch_source_set_timer(_logSync, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), 5 * NSEC_PER_SEC, NSEC_PER_SEC);
    dispatch_source_set_event_handler(_logSync, ^{ fsync(fd); (void)h; });
    dispatch_resume(_logSync);
    /* It doesn't end by itself when the kit does. */
    kit_stop_with_kit(_logTask);
    atexit_b(^{ fsync(fd); });
}

- (NSString *)driverLogSince:(double)t {
    NSDate *from = [_wall0 dateByAddingTimeInterval:t];
    NSMutableString *log = [NSMutableString string];
    /* Before the stream began (or with none), the system log. */
    if (!_logPath || [from compare:_logFrom] == NSOrderedAscending) {
        NSMutableArray *a = [@[ @"show", @"--style", @"compact", @"--start", log_time(from), @"--predicate",
                                [NSString stringWithFormat:@"subsystem == \"%s\"", _box->subsystem] ] mutableCopy];
        if (_logPath) [a addObjectsFromArray:@[ @"--end", log_time(_logFrom) ]];
        [log appendString:run(@"/usr/bin/log", a) ?: KIT_LOG_UNREAD @"\n"];
        if (!_logPath) return log;
    }
    /* Then the stream's lines from then on: each starts with its time, as the system log's do. */
    NSString *since = log_time(from);
    NSString *file = [NSString stringWithContentsOfFile:_logPath encoding:NSUTF8StringEncoding error:nil] ?: @"";
    for (NSString *line in [file componentsSeparatedByString:@"\n"])
        if (line.length >= 19 && [[line substringToIndex:19] compare:since] != NSOrderedAscending && isdigit([line characterAtIndex:0]))
            [log appendFormat:@"%@\n", line];
    return log;
}

static void power_callback(void *ctx, io_service_t s, natural_t type, void *arg) {
    KitReal *self = (__bridge KitReal *)ctx;
    [self powerEvent:type arg:arg];
}

- (void)powerEvent:(natural_t)type arg:(void *)arg {
    if (type == kIOMessageSystemWillSleep || type == kIOMessageCanSystemSleep) IOAllowPowerChange(_pm, (long)arg);
    NSString *e = type == kIOMessageSystemWillSleep ? @"Sleep" : type == kIOMessageSystemHasPoweredOn ? @"Wake" : nil;
    if (!e) return;
    @synchronized (_power) { [_power addObject:@{ @"t": @([self now]), @"e": e }]; }
}

- (void)watchPower {
    _pm = IORegisterForSystemPower((__bridge void *)self, &_pmPort, power_callback, &_pmNotifier);
    if (_pm) IONotificationPortSetDispatchQueue(_pmPort, dispatch_queue_create("sixtykit.power", DISPATCH_QUEUE_SERIAL));
}

- (NSArray<NSString *> *)powerEventsSince:(double)t {
    NSMutableArray *a = [NSMutableArray array];
    @synchronized (_power) { for (NSDictionary *e in _power) if ([e[@"t"] doubleValue] >= t) [a addObject:e[@"e"]]; }
    return a;
}

/* Every process whose executable is named name, by the last component of its path. proc_pidpath reads any
   process; proc_name reads none of another user's, so it can't see coreaudiod or the driver hosts, which run as
   _coreaudiod [measured: macOS 27.0.1, as a user, proc_name returns 0 for them]. */
static NSArray<NSNumber *> *pids_named(const char *name) {
    NSMutableArray *found = [NSMutableArray array];
    int n = proc_listallpids(NULL, 0);
    if (n <= 0) return found;
    pid_t *pids = calloc((size_t)n * 2, sizeof(pid_t));
    n = proc_listallpids(pids, n * 2 * (int)sizeof(pid_t));
    for (int i = 0; i < n; i++) {
        char path[PROC_PIDPATHINFO_MAXSIZE] = "";
        if (proc_pidpath(pids[i], path, sizeof path) <= 0) continue;
        const char *slash = strrchr(path, '/');
        if (!strcmp(slash ? slash + 1 : path, name)) [found addObject:@(pids[i])];
    }
    free(pids);
    return found;
}

- (int)coreaudiodPid { return [pids_named("coreaudiod").firstObject intValue]; }

- (BOOL)seratoRunning { return pids_named(KIT_SERATO_EXE).count > 0; }

/* An app's version and path if it is a copy of Serato DJ Pro (its bundle ID), else nil. */
static NSDictionary *serato_copy(NSString *app) {
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Contents/Info.plist"]];
    if (![info[@"CFBundleIdentifier"] isEqual:KIT_SERATO_ID]) return nil;
    NSString *v = [info[@"CFBundleShortVersionString"] isKindOfClass:[NSString class]] ? info[@"CFBundleShortVersionString"] : @"";
    return @{ @"version": v, @"path": app };
}

- (NSArray<NSDictionary *> *)seratoCopies {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableSet<NSString *> *apps = [NSMutableSet set];
    /* The copies Spotlight has indexed. */
    NSString *md = run(@"/usr/bin/mdfind", @[ [NSString stringWithFormat:@"kMDItemCFBundleIdentifier == '%@'", KIT_SERATO_ID] ]);
    for (NSString *l in [md componentsSeparatedByString:@"\n"]) if (l.length) [apps addObject:l];
    /* The Applications folders: an app there, or in a folder there. */
    for (NSString *dir in @[ @"/Applications", [NSHomeDirectory() stringByAppendingPathComponent:@"Applications"] ])
        for (NSString *n in [fm contentsOfDirectoryAtPath:dir error:nil]) {
            NSString *p = [dir stringByAppendingPathComponent:n];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:p isDirectory:&isDir] || !isDir) continue;
            if ([n.pathExtension isEqual:@"app"]) { [apps addObject:p]; continue; }
            for (NSString *m in [fm contentsOfDirectoryAtPath:p error:nil])
                if ([m.pathExtension isEqual:@"app"]) [apps addObject:[p stringByAppendingPathComponent:m]];
        }
    /* Each one that is Serato DJ Pro, by its bundle ID. */
    NSMutableArray *copies = [NSMutableArray array];
    for (NSString *a in [apps.allObjects sortedArrayUsingSelector:@selector(compare:)]) {
        NSDictionary *c = serato_copy(a);
        if (c) [copies addObject:c];
    }
    return copies;
}

- (BOOL)openSerato:(NSString *)path { return kit_run_program(@"/usr/bin/open", @[ path ], nil) != nil; }
- (NSDictionary *)seratoRunningCopy {
    for (NSNumber *pid in pids_named(KIT_SERATO_EXE)) {
        char path[PROC_PIDPATHINFO_MAXSIZE] = "";
        if (proc_pidpath(pid.intValue, path, sizeof path) <= 0) continue;
        /* The app around its executable: <app>.app/Contents/MacOS/<executable>. */
        NSString *exe = @(path);
        NSRange r = [exe rangeOfString:@".app/Contents/MacOS/" options:NSBackwardsSearch];
        if (r.location == NSNotFound) continue;
        NSDictionary *c = serato_copy([exe substringToIndex:r.location + 4]);
        if (c) return c;
    }
    return nil;
}

/* The driver's bundle (its box's table) is what CoreAudio names its host process after: "Core Audio Driver (<bundle>)". */
- (NSDictionary *)driverHost {
    NSString *name = [NSString stringWithFormat:@"Core Audio Driver (%s)", _box->driverBundle];
    /* Its own host, by its exact name. The name is the host's argv[0], which only an entitled or setuid tool reads
       for another user's process (proc_name and KERN_PROCARGS2 can't [measured: macOS 27.0.1]), so pgrep, part of
       macOS, matches it, as driver-host.sh does. */
    NSString *pat = [NSString stringWithFormat:@"^Core Audio Driver \\(%@\\)$",
                     [@(_box->driverBundle) stringByReplacingOccurrencesOfString:@"." withString:@"\\."]];
    int pid = [[run(@"/usr/bin/pgrep", @[ @"-f", pat ]) componentsSeparatedByString:@"\n"].firstObject intValue];
    if (pid > 0) return @{ @"case": @"own", @"pid": @(pid), @"name": name };
    /* None: the driver isn't loaded. */
    return @{ @"case": @"none", @"pid": @0, @"name": name };
}

/* The model's Api framework, probed by this program in a child process, natively or under Rosetta. */
- (NSDictionary *)apiProbe:(const KitModelName *)m arch:(NSString *)arch {
    char self_path[4096];
    uint32_t sz = sizeof self_path;
    if (_NSGetExecutablePath(self_path, &sz) != 0) return @{ @"error": @"no path to sixtykit" };
    NSString *out = run(@"/usr/bin/arch", @[ [@"-" stringByAppendingString:arch], @(self_path), @"--api-probe", @(m->key) ]);
    NSData *d = [out dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *r = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    return [r isKindOfClass:[NSDictionary class]] ? r : @{ @"arch": arch, @"error": @"the probe gave no answer" };
}

- (NSArray<NSString *> *)diagnostics {
    NSString *desk = [NSHomeDirectory() stringByAppendingPathComponent:@"Desktop"];
    NSMutableArray *files = [NSMutableArray array];
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:desk error:nil])
        if ([f hasPrefix:[NSString stringWithFormat:@"rane-%s-diagnostic-", _box->slug]] && [f hasSuffix:@".txt"]) [files addObject:f];
    [files sortUsingSelector:@selector(compare:)];
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *f in files.reverseObjectEnumerator) {
        NSString *t = [NSString stringWithContentsOfFile:[desk stringByAppendingPathComponent:f] encoding:NSUTF8StringEncoding error:nil];
        if (t) [out addObject:t];
    }
    return out;
}

/* The diagnostic is a script: run through macOS's own bash, so it needs no execute bit. */
- (NSString *)diagnosticNow {
    NSString *d = kit_diag_path(_box);
    return d ? run(@"/bin/bash", @[ d, @"--stdout" ]) : nil;
}

- (NSString *)usbPorts {
    NSString *d = kit_diag_path(_box);
    return d ? run(@"/bin/bash", @[ d, @"--ports" ]) : nil;
}

/* ---- A box's own panel (another box than the Sixty-series) ---- */

- (NSString *)panelRun:(NSArray<NSString *> *)args { return [self sixty] ? nil : run(@(_box->panel), args); }

/* In the background, its output to a file in the temporary folder, read once it is stopped. */
- (BOOL)panelStart:(NSArray<NSString *> *)args {
    if ([self sixty] || _panelTask) return NO;
    _panelOut = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"sixtykit-panel-%d.txt", getpid()]];
    [[NSFileManager defaultManager] createFileAtPath:_panelOut contents:nil attributes:nil];
    _panelTask = kit_start_program(@(_box->panel), args, [NSFileHandle fileHandleForWritingAtPath:_panelOut]);
    return _panelTask != nil;
}

/* Stopped as Ctrl-C stops it (SIGINT: the panel stops its stream and prints its last line), then its output. */
- (NSString *)panelStop:(int *)status {
    if (!_panelTask) return nil;
    if (_panelTask.isRunning) [_panelTask interrupt];
    [_panelTask waitUntilExit];
    if (status) *status = _panelTask.terminationReason == NSTaskTerminationReasonUncaughtSignal ? 128 + _panelTask.terminationStatus
                                                                                                : _panelTask.terminationStatus;
    _panelTask = nil;
    NSString *out = [NSString stringWithContentsOfFile:_panelOut encoding:NSUTF8StringEncoding error:nil];
    [[NSFileManager defaultManager] removeItemAtPath:_panelOut error:nil];
    return out ?: @"";
}

/* A Finder window on the file's folder, with the file selected. */
- (void)reveal:(NSString *)path { run(@"/usr/bin/open", @[ @"-R", path ]); }

@end

id<KitBackend> kit_real_backend(const KitBox *box) { return [[KitReal alloc] initWithBox:box]; }
