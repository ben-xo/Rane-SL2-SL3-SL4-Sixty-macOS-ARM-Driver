// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * backend_sim_box.m — the test kit's simulation of a box whose table carries its own simulated facts (its "sim": the SL
 * boxes, whose rows reach the box only through its panel, the USB registry, the driver's log and the Mac): sixtykit
 * --simulate sl2. As backend_sim.m does for the Sixty-series, it stands in for the box, the driver and the tester, opens
 * no device and reads no USB or audio state, and its time is simulated: a run takes seconds.
 *
 * From the table's sim: the panel's status lines (status), the USB registry's view (usb), the state dump watch prints
 * (watch), the input pairs the panel's stream prints by their printed names (pairs: the stream argument -> name), the
 * tester's answers where a prompt needs a particular one (answers), and what a prompt the tester acts out changes in the
 * status (acts) and logs (log_acts). --answers adds to and overrides the answers, and takes the simulation's own:
 *   sim.mic           refused, or refused_at_prompt: macOS refuses the kit the microphone from the start, or at the first
 *                     stream; every input the panel's stream prints is then silent
 *   sim.usb           late: the box isn't connected until the kit's first prompt
 *   sim.second_mac    present: a second Mac for the changeover
 * With the loopback cable in (--leave-out listening), the stream's tone comes back on the pair it plays on, 6 dB down.
 */
#import "kit.h"
#include <math.h>

@interface KitSimBox : NSObject <KitBackend>
@end

@implementation KitSimBox {
    const KitModelName *_m;
    NSDictionary *_sim, *_answers;
    NSMutableDictionary *_status;
    double _t;
    BOOL _attached, _streamed;
    NSMutableArray *_log;
    NSArray *_started;              /* the panel's arguments, while a background stream runs */
    NSArray<NSDictionary *> *_seratoCopies;
    BOOL _seratoUp;
}

- (instancetype)initWithModel:(const KitModelName *)m answers:(NSDictionary *)answers {
    if ((self = [super init])) {
        _m = m;
        _sim = [NSJSONSerialization JSONObjectWithData:[@(m->box->sim) dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil] ?: @{};
        NSMutableDictionary *a = [_sim[@"answers"] mutableCopy] ?: [NSMutableDictionary dictionary];
        [a addEntriesFromDictionary:answers ?: @{}];
        _answers = a;
        _status = [_sim[@"status"] mutableCopy] ?: [NSMutableDictionary dictionary];
        _attached = ![_answers[@"sim.usb"] isEqual:@"late"];
        _log = [NSMutableArray array];
        _seratoCopies = @[ @{ @"version": @"2.5.5", @"path": @"/Applications/Serato DJ Pro.app" } ];
        [self log:[NSString stringWithFormat:@"%s USB connected", m->title] at:-600];
        /* A path and a name the results must not keep (the scrubber's test). */
        [self log:[NSString stringWithFormat:@"settings read from %@/Library/Preferences for %@", NSHomeDirectory(), NSUserName()] at:-590];
    }
    return self;
}

- (void)log:(NSString *)line at:(double)t {
    [_log addObject:@{ @"t": @(t), @"line": [NSString stringWithFormat:@"2026-12-23 10:%02d:%02d.000 Df coreaudiod[123:456] [%s:HAL] %@",
                                                                       (int)fmod(fabs(t) / 60, 60), (int)fmod(fabs(t), 60), _m->box->subsystem, line] }];
}

- (BOOL)isSimulation { return YES; }
- (BOOL)simulatedMixer { return NO; }
- (BOOL)replayMixer { return NO; }
- (BOOL)simulatorMove:(NSArray<NSString *> *)args { return NO; }
- (double)now { return _t; }
- (void)sleep:(double)s { if (s > 0) _t += s; }

/* ---- The tester ---- */

- (NSString *)answerFor:(NSString *)key kind:(KitAskKind)kind {
    id a = _answers[key];
    if (a == [NSNull null] || [a isEqual:@"x"]) return nil;
    if ([a isKindOfClass:[NSString class]]) return a;
    /* The changeover needs a second Mac: only where the answers say there is one. */
    if ([key isEqual:@"special.changeover.ready"]) return _answers[@"sim.second_mac"] ? @"y" : nil;
    if (kind == KitAskDo || kind == KitAskOptional) return @"";
    if (kind == KitAskYesNo) return @"y";
    return @"no";
}

/* What a prompt the tester acts out changes: the status (acts), the driver's log (log_acts), Serato. */
- (void)act:(NSString *)key {
    [_status addEntriesFromDictionary:_sim[@"acts"][key] ?: @{}];
    for (NSString *l in _sim[@"log_acts"][key]) [self log:l at:_t + 0.5];
    if ([key isEqual:@"guided.serato.open"]) [self openSerato:@""];
    if ([key isEqual:@"guided.serato.quit"]) _seratoUp = NO;
    if ([key isEqual:@"start.plug"] || [key isEqual:@"special.changeover.back"]) _attached = YES;
}

- (NSString *)ask:(NSString *)key text:(NSString *)text kind:(KitAskKind)kind {
    kit_prompt_ask(key, text, kind);
    NSString *a = [self answerFor:key kind:kind];
    kit_print("  [simulated tester] %s -> %s\n", key.UTF8String, a ? (a.length ? a.UTF8String : "(done)") : "(can't do this)");
    if (a) [self act:key];
    [self sleep:1.0];
    return a;
}

- (BOOL)waitFor:(NSString *)key text:(NSString *)text until:(BOOL (^)(void))cond timeout:(double)seconds {
    kit_prompt_wait(key, text, seconds);
    if ([_answers[key] isEqual:@"nobody"]) {
        kit_print("  [simulated tester] %s -> (nobody comes)\n", key.UTF8String);
        [self sleep:seconds];
        return NO;
    }
    NSString *a = [self answerFor:key kind:KitAskDo];
    kit_print("  [simulated tester] %s -> %s\n", key.UTF8String, a ? "(done)" : "(can't do this)");
    if (!a) return NO;
    [self act:key];
    [self sleep:2.0];
    return cond();
}

- (void)say:(NSString *)text { kit_print("%s\n", text.UTF8String); }

/* ---- The Mac ---- */

- (NSDictionary *)macInfo {
    return @{ @"macos": @"27.0.1", @"arch": @"Apple silicon", @"process_arch": @"arm64", @"mac_model": @"Mac14,2", @"rosetta": @YES };
}
- (NSDictionary *)installed {
    return @{ @"driver_version": _sim[@"driver_version"] ?: @"not installed", @"panel_version": _sim[@"panel_version"] ?: @"",
              @"kit_paths": @{}, @"serato_version": kit_serato_versions(_seratoCopies) };
}
- (NSArray<NSString *> *)privateStrings { return kit_user_strings(); }

/* ---- USB, the driver ---- */

- (NSArray<NSDictionary *> *)usbDevices {
    if (!_attached) return @[];
    NSDictionary *u = _sim[@"usb"];
    return @[ @{ @"props": @{ @"idVendor": @(_m->box->vendor), @"idProduct": @(_m->pid), @"bcdDevice": u[@"bcd"] ?: @0,
                              @"kUSBProductString": u[@"product"] ?: @"", @"kUSBSerialNumberString": u[@"serial"] ?: @"",
                              @"Device Speed": u[@"speed"] ?: @2 },
                 @"interfaces": @[], @"class": @"IOUSBHostDevice", @"simulated": @YES } ];
}
- (NSDictionary *)nameMatch:(NSString *)name { return @{ @"found": @NO }; }
- (BOOL)driverDevice:(uint16_t *)pid {
    if (!_attached) return NO;
    if (pid) *pid = _m->pid;
    return YES;
}
- (BOOL)status:(RaneStatusPacket *)st { memset(st, 0, sizeof *st); return NO; }
- (NSDictionary *)audioDeviceInfo { return @{}; }
- (BOOL)hid:(const uint8_t *)req reply:(uint8_t *)reply { return NO; }
- (void)startReports:(void (^)(double, NSData *))handler {}
- (NSDictionary *)midiInfo { return @{ @"found": @NO }; }
- (BOOL)midiOpen:(void (^)(double, NSData *))handler { return NO; }
- (BOOL)midiSend:(NSData *)bytes { return NO; }
- (void)midiClose {}
- (NSString *)audioStart:(KitAudioSpec *)spec { return @"this box's steps stream through its panel"; }
- (KitCapture *)audioStop { return nil; }

- (NSString *)microphoneRefusal {
    if ([_answers[@"sim.mic"] isEqual:@"refused"] || ([_answers[@"sim.mic"] isEqual:@"refused_at_prompt"] && _streamed))
        return @"macOS has refused the microphone to the app running the kit (System Settings → Privacy & Security → Microphone), so every capture is silence";
    return nil;
}
- (NSString *)microphoneStatus { return [self microphoneRefusal] ? @"refused" : @"allowed"; }
- (void)askMicrophone {}

/* ---- The panel ---- */

- (NSDictionary<NSString *, NSString *> *)boxStatus { return _attached ? [_status copy] : @{}; }

/* What the panel's stream prints: a line, then each second every input pair's peak; the tone's pair, with the loopback
   cable in, 6 dB down, unless the microphone is refused. */
- (NSString *)streamOutput:(NSArray<NSString *> *)args seconds:(double)secs {
    _streamed = YES;
    NSString *tonePair = args.count > 2 ? _sim[@"pairs"][args[2]] : nil;
    BOOL refused = _answers[@"sim.mic"] != nil;
    NSMutableString *s = [NSMutableString stringWithFormat:tonePair ? @"Streaming for %.0f s at 48000 Hz: a quiet tone (440 Hz, -30 dBFS) on the %@ output; each input's peak every second.\n"
                                                                     : @"Streaming silence for %.0f s at 48000 Hz; each input's peak every second.\n", secs, tonePair];
    NSArray *names = [[_sim[@"pairs"] allValues] sortedArrayUsingSelector:@selector(compare:)];
    for (int i = 1; i <= (int)secs; i++) {
        [s appendFormat:@"%4d s  inputs (dBFS):", i];
        for (NSString *n in names)
            [s appendFormat:@"  %@ %@", n, tonePair && [n isEqual:tonePair] && kit_leave_out(@"listening") && !refused ? @"-36.1" : @"silent"];
        [s appendString:@"\n"];
    }
    [self log:@"Streaming started" at:_t];
    _t += secs;
    [self log:@"Streaming stopped" at:_t];
    return s;
}

- (NSString *)panelRun:(NSArray<NSString *> *)args {
    if (!_attached || !args.count) return nil;
    if ([args[0] isEqual:@"--version"]) return [NSString stringWithFormat:@"%s %@\n", _m->box->slug, _sim[@"panel_version"]];
    if ([args[0] isEqual:@"status"]) {
        NSMutableString *s = [NSMutableString string];
        for (NSString *f in [_status.allKeys sortedArrayUsingSelector:@selector(compare:)])
            [s appendFormat:@"  %@ : %@\n", [f stringByPaddingToLength:MAX(f.length, 14u) withString:@" " startingAtIndex:0], _status[f]];
        return s;
    }
    if ([args[0] isEqual:@"watch"]) {
        _t += args.count > 1 ? args[1].doubleValue : 0;
        return [NSString stringWithFormat:@"Watching the %s's reports. First, its state now:\n%@\n", _m->title, _sim[@"watch"] ?: @""];
    }
    /* The answer sim.stream: none: no stream runs. */
    if ([args[0] isEqual:@"stream"] && [_answers[@"sim.stream"] isEqual:@"none"]) return nil;
    if ([args[0] isEqual:@"stream"]) return [self streamOutput:args seconds:args.count > 1 ? args[1].doubleValue : 10];
    return nil;
}
- (BOOL)panelStart:(NSArray<NSString *> *)args { if (!_attached) return NO; _started = args; _streamed = YES; return YES; }
- (NSString *)panelStop:(int *)status {
    if (status) *status = 130;
    NSString *s = _started ? [[self streamOutput:_started seconds:3] stringByAppendingString:@"Stopped at 3.0 s (interrupted).\n"] : @"";
    _started = nil;
    return s;
}

/* ---- The rest ---- */

- (void)startDriverLog:(NSString *)path {}
- (NSString *)driverLogSince:(double)t {
    NSMutableString *s = [NSMutableString string];
    for (NSDictionary *e in _log) if ([e[@"t"] doubleValue] >= t) [s appendFormat:@"%@\n", e[@"line"]];
    return s;
}
- (NSArray<NSString *> *)powerEventsSince:(double)t { return @[]; }
- (int)coreaudiodPid { return 123; }
- (BOOL)seratoRunning { return _seratoUp; }
- (NSArray<NSDictionary *> *)seratoCopies { return _seratoCopies; }
/* With a stream on the box, but for the answer sim.serato_stream: none. */
- (BOOL)openSerato:(NSString *)path {
    if (!_seratoUp && ![_answers[@"sim.serato_stream"] isEqual:@"none"]) [self log:@"Streaming started" at:_t];
    _seratoUp = YES;
    return YES;
}
- (NSDictionary *)seratoRunningCopy { return _seratoUp ? _seratoCopies[0] : nil; }
- (NSDictionary *)driverHost {
    if ([_answers[@"sim.host"] isEqual:@"none"])
        return @{ @"case": @"none", @"pid": @0, @"name": [NSString stringWithFormat:@"Core Audio Driver (%s)", _m->box->driverBundle] };
    return @{ @"case": @"own", @"pid": @456, @"name": [NSString stringWithFormat:@"Core Audio Driver (%s)", _m->box->driverBundle], @"simulated": @YES };
}
- (NSDictionary *)apiProbe:(const KitModelName *)m arch:(NSString *)arch { return @{ @"arch": arch, @"error": @"no Api framework for this box" }; }
- (NSArray<NSString *> *)diagnostics { return @[]; }
- (NSString *)usbPorts { return @"this macOS gives no counts for them"; }
- (NSString *)diagnosticNow {
    return [NSString stringWithFormat:@"Rane %s diagnostic (SIMULATED)\ndriver_installed: yes\narch: Apple silicon\nhome: %@\n\n== Run time\n0.00 s\n\n== end\n",
            _m->title, NSHomeDirectory()];
}
- (void)reveal:(NSString *)path {}

@end

id<KitBackend> kit_sim_box_backend(const KitModelName *model, NSDictionary *answers) {
    return [[KitSimBox alloc] initWithModel:model answers:answers];
}
