// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * backend_sim.m — the test kit's simulation (sixtykit --simulate <model>): a stand-in for the mixer, the driver,
 * CoreAudio, CoreMIDI and the tester, so a whole run, its results and its zip can be made and checked with no
 * mixer and no driver. It opens no device and reads no USB or audio state: everything here is canned, and
 * marked so in the results ("simulated": true).
 *
 * Time is simulated too: sleep: moves the clock on and delivers what falls due, so a run takes seconds.
 * The tester's answers are scripted per prompt key (with --answers FILE to change them); each prompt that
 * asks for an action also acts it out on the simulated mixer (a replug, a source played into a channel, the
 * loopback set up).
 *
 * What the simulated mixer answers and sends comes from the simulator's facts, tools/sim/simdata.json
 * (docs/SIMULATOR.md), which the debug driver's simulator uses too: the replies to the queries, when the
 * reports are on, the state dump, what each control sends and the handshake's answer. On top of them the
 * kit's simulation has a few deliberate oddities for the kit's checks to find: the state dump's messages
 * packed in pairs with running status, a serial number that isn't RH.01.00 on the Sixty-Two Z, and the
 * user's home folder and name in the driver's log (which the results must not keep).
 */
#import "kit.h"
#include "hidi.h"
#include "simdata.h"
#include <math.h>

/* A report or MIDI message due at a time. */
@interface SimEvent : NSObject
@property double t;
@property NSData *report;      /* a 64-byte report for 'sixq' */
@end
@implementation SimEvent
@end

@interface KitSim : NSObject <KitBackend>
@end

@implementation KitSim {
    const KitModelName *_m;
    const RaneModel *_sm;
    NSDictionary *_answers;
    double _t;
    BOOL _attached, _loopback, _insert, _otherComputer, _uninstalled, _midiOffline;
    BOOL _noDriver;                 /* the answer sim.driver_device: never: the driver never has a device for the mixer */
    uint64_t _lastFrames;           /* the frame counts the last stream left: the driver keeps them after a stop and
                                       resets them at the next start; the answer sim.earlier_stream_s plays an earlier
                                       client's stream before the run, as a tester's Mac may (#8) */
    uint32_t _driverSim;            /* standing in for a debug driver's simulator too: its status's simulated (kit_sim_backend) */
    int _port;                      /* 0 = A, 1 = B */
    int _source;                    /* the channel a source plays into (1-4), 0 = none */
    double _sourceAmp;
    double _connectedAt;            /* when the mixer was last connected */
    double _clockAt;                /* the Sixty-Four's next beat-clock report */
    BOOL _streamCut;                /* the mixer has been unplugged from a stream */
    BOOL _fullSpeed;                /* the mixer is on a full-speed link, through a USB 1.1 hub */
    BOOL _bpmSysex;                 /* the answer sim.bpm_sysex: on: the state dump starts with the BPM sysex, as #8's had one */
    double _bpm;                    /* the mixer's BPM, and its source: 0 manual, 1 Serato. The simulated tester's track plays at
                                       128; the answer sim.bpm: manual: the mixer never leaves its manual source; own: on
                                       Serato's source it shows its own 120.00, as with no BPM from Serato */
    int _bpmSource;
    BOOL _sameLocation;             /* the answer sim.usb_location: same: the mixer is at one USB location on either jack */
    BOOL _noDump;                   /* the answer sim.dump: never: the mixer sends no state dump, and its clock goes on */
    NSMutableDictionary<NSString *, NSNumber *> *_cc;   /* where each control the tester has set stands, by its name in the
                                       facts; the others are at the facts' defaults */
    NSArray<NSString *> *_forgets;  /* the answer sim.forgets: the controls the tester doesn't set where a prompt asks for
                                       several things ("fader1", "input1"), until the kit asks for that one alone */
    BOOL _toneLost;                 /* the answer sim.tone: lost: the loopback never carries the tone, whatever is set */
    BOOL _noSource;                 /* the answer sim.source: none: the tester's source is never playing */
    BOOL _clockToHost;              /* the answer sim.beat_clock_send: on: the MIDI driver's beat-clock send setting, off by
                                       default, so the clock reaches CoreMIDI too */
    NSString *_mic;                 /* the answer sim.mic: refused, macOS has refused the kit the microphone from the start;
                                       refused_at_prompt, it refuses at the first capture, as a tester's "Don't Allow" does;
                                       refused_at_answer:<key>, once the prompt <key> is answered, as a "Don't Allow" left
                                       until then. Every capture is silence either way. Or undecided, not
                                       asked yet: allowed once the tester answers the kit's prompt about it (<step>.microphone);
                                       undecided_refused, refused then. A stream started before that is held, then fails */
    BOOL _micAnswered;              /* the prompt that answers macOS (refused_at_answer's, or undecided's) has been answered */
    int _startsFail;                /* the answer sim.start_fails: n: the first n streams fail as one macOS holds does */
    NSMutableArray<SimEvent *> *_due;
    void (^_reports)(double, NSData *);
    void (^_midi)(double, NSData *);
    NSMutableArray *_log, *_power;
    NSArray *_rclk;
    /* Audio */
    KitAudioSpec *_spec;
    double _audioStart;
    int _streams;
    /* Serato DJ Pro: running, and how many more times each quit prompt leaves it running (the answer
       sim.serato_stays: {"start.quit": n, "serato.quit": n}); its copies on the Mac (the answer sim.serato_copies:
       [{version, path}], a path under ~ in the home folder; one 2.5.5 in /Applications if not given), and the
       version the tester opens (sim.serato_opened; 2.5.5 if not given). */
    BOOL _seratoUp;
    NSMutableDictionary *_seratoStays;
    NSArray<NSDictionary *> *_seratoCopies;
}

- (instancetype)initWithModel:(const KitModelName *)m answers:(NSDictionary *)answers driverSim:(uint32_t)driverSim {
    if ((self = [super init])) {
        _m = m;
        _driverSim = driverSim;
        _sm = sixty_model_for_pid(m->pid);
        _answers = answers ?: @{};
        _seratoStays = [_answers[@"sim.serato_stays"] isKindOfClass:[NSDictionary class]] ? [_answers[@"sim.serato_stays"] mutableCopy]
                                                                                        : [NSMutableDictionary dictionary];
        _seratoUp = [_seratoStays[@"start.quit"] intValue] > 0;
        NSMutableArray *sc = [NSMutableArray array];
        id given = _answers[@"sim.serato_copies"];
        for (NSDictionary *c in [given isKindOfClass:[NSArray class]] ? given : @[ @{ @"version": @"2.5.5", @"path": @"/Applications/Serato DJ Pro.app" } ])
            [sc addObject:@{ @"version": c[@"version"] ?: @"", @"path": [c[@"path"] stringByExpandingTildeInPath] }];
        _seratoCopies = [sc sortedArrayUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"path" ascending:YES selector:@selector(compare:)] ]];
        /* The answer sim.usb: late: the mixer isn't connected as the kit starts, until the tester connects it at the
           kit's prompt (start.plug). */
        _attached = ![_answers[@"sim.usb"] isEqual:@"late"];
        _noDriver = [_answers[@"sim.driver_device"] isEqual:@"never"];
        _noDump = [_answers[@"sim.dump"] isEqual:@"never"];
        /* The answer sim.at: {control: value}: where the controls stand at the start, over the facts' defaults. */
        _cc = [_answers[@"sim.at"] isKindOfClass:[NSDictionary class]] ? [_answers[@"sim.at"] mutableCopy] : [NSMutableDictionary dictionary];
        _forgets = [_answers[@"sim.forgets"] isKindOfClass:[NSArray class]] ? _answers[@"sim.forgets"] : @[];
        _toneLost = [_answers[@"sim.tone"] isEqual:@"lost"];
        _noSource = [_answers[@"sim.source"] isEqual:@"none"];
        _bpmSysex = [_answers[@"sim.bpm_sysex"] isEqual:@"on"];
        _bpm = 98.10;
        _sameLocation = [_answers[@"sim.usb_location"] isEqual:@"same"];
        _clockToHost = [_answers[@"sim.beat_clock_send"] isEqual:@"on"];
        _mic = [_answers[@"sim.mic"] isKindOfClass:[NSString class]] ? _answers[@"sim.mic"] : nil;
        _startsFail = [_answers[@"sim.start_fails"] intValue];
        _lastFrames = (uint64_t)([_answers[@"sim.earlier_stream_s"] doubleValue] * KIT_RATE);
        _connectedAt = -600;
        _due = [NSMutableArray array];
        _log = [NSMutableArray array];
        _power = [NSMutableArray array];
        _rclk = @[];
        [self log:[NSString stringWithFormat:@"SixtyDevice 0.0.0 (release) AudioServerPlugIn Initialized"] at:-900];
        if (_attached && !_noDriver) [self log:[NSString stringWithFormat:@"%s USB connected", _sm->product] at:-600];
        /* The answer sim.safety_net: the MIDI driver's line about lost notifications, from this driver ("now"), or from
           an older one before this was installed ("older"). */
        NSString *net = @"Reports were found by the 250 ms safety-net read: 'sixq' change notifications may not be reaching MIDIServer";
        if ([_answers[@"sim.safety_net"] isEqual:@"older"]) {
            [self log:@"SixtyMidiDriver 0.1.1 started (interface version 3)" at:-900];
            [self log:net at:-895];
        }
        [self log:[NSString stringWithFormat:@"SixtyMidiDriver %s started (interface version 3)", SIXTY_VERSION] at:-890];
        if ([_answers[@"sim.safety_net"] isEqual:@"now"]) [self log:net at:-880];
        /* A path and a name the results must not keep (the scrubber's test). */
        [self log:[NSString stringWithFormat:@"SixtyMidiDriver: settings read from %@/Library/Preferences for %@", NSHomeDirectory(), NSUserName()] at:-590];
    }
    return self;
}

- (BOOL)isSimulation { return YES; }
- (BOOL)simulatedMixer { return _driverSim != 0; }
- (BOOL)replayMixer { return _driverSim == RANE_SIMULATED_REPLAY; }

/* A name as the driver gives it: with " (SIMULATED)" when standing in for its simulator, " (SIMULATED REPLAY)"
   for a replay. */
- (NSString *)named:(const char *)name {
    return [NSString stringWithFormat:@"%s%@", name, _driverSim == RANE_SIMULATED_REPLAY ? @" (SIMULATED REPLAY)" : _driverSim ? @" (SIMULATED)" : @""];
}
- (double)now { return _t; }

- (void)log:(NSString *)line at:(double)t {
    [_log addObject:@{ @"t": @(t), @"line": [NSString stringWithFormat:@"2026-12-03 10:%02d:%02d.000 Df coreaudiod[123:456] [com.rane.sixty:HAL] %@",
                                                                       (int)fmod(fabs(t) / 60, 60), (int)fmod(fabs(t), 60), line] }];
}

/* ---- Time, and what falls due ---- */

- (void)deliverUntil:(double)t {
    [self clockUntil:t];
    [_due sortUsingComparator:^NSComparisonResult(SimEvent *a, SimEvent *b) { return a.t < b.t ? NSOrderedAscending : a.t > b.t ? NSOrderedDescending : NSOrderedSame; }];
    while (_due.count && _due[0].t <= t) {
        SimEvent *e = _due[0];
        [_due removeObjectAtIndex:0];
        if (_reports) _reports(e.t, e.report);
        /* The MIDI driver passes the Hidi bytes on, a millisecond later; a beat clock only with its setting on. */
        const uint8_t *b = e.report.bytes;
        if (_midi && b[0] == 0x40 && !_midiOffline && (b[6] < 0xF8 || _clockToHost)) _midi(e.t + 0.0008, [NSData dataWithBytes:b + 6 length:b[5]]);
    }
}

- (void)sleep:(double)s {
    kit_check_stop();
    if (s < 0) s = 0;
    _t += s;
    [self deliverUntil:_t];
}

/* ---- The mixer's reports ---- */

- (NSData *)report:(uint8_t)op hidi:(const uint8_t *)b length:(size_t)n {
    uint8_t r[KIT_REPORT_LEN] = { op, kSimdataReportHeader[0], kSimdataReportHeader[1], kSimdataReportHeader[2], (uint8_t)(_sm->pid & 0xFF) };
    if (op == 0x40) { r[5] = (uint8_t)n; memcpy(r + 6, b, n); }
    else if (n) memcpy(r + 5, b, MIN(n, (size_t)59));
    return [NSData dataWithBytes:r length:KIT_REPORT_LEN];
}

- (void)queue:(NSData *)report at:(double)t {
    SimEvent *e = [SimEvent new];
    e.t = t;
    e.report = report;
    [_due addObject:e];
}

/* Reports are on once the driver's 0x36 lands, off again as the mixer finishes starting up (the facts'
   reports_off_after_ms), and on for good after the driver's settle check 2 s after the connect (START-04). */
- (BOOL)reportsOn:(double)t {
    double since = t - _connectedAt;
    return _attached && (since < SIMDATA_REPORTS_OFF_AFTER_MS / 1000.0 ? since > 0.3 : since > 2.0);
}

/* The Sixty-Four's beat clock (the facts' beat_clock_ms): an F8 in a report of its own. The bytes after a report's
   length are left over from earlier ones, as a mixer's are [measured: #8]: here a whole control message. */
- (void)clockUntil:(double)t {
    if (_m->bit != KM64) return;
    for (; _clockAt <= t; _clockAt += SIMDATA_BEAT_CLOCK_MS / 1000.0) {
        if (![self reportsOn:_clockAt]) continue;
        NSMutableData *r = [[self report:0x40 hidi:(const uint8_t[]){ 0xF8 } length:1] mutableCopy];
        memcpy((uint8_t *)r.mutableBytes + 7, (const uint8_t[]){ 0xB0, 0x00, 0x40 }, 3);
        [self queue:r at:_clockAt];
    }
}

/* The state dump: every control's value (the facts' defaults, until the tester moves it) and, on the Sixty-Eight, its active port. The
   kit's oddity: messages with the same status go in pairs, the second with running status. */
- (void)stateDumpAt:(double)t {
    if (![self reportsOn:t] || _noDump) return;
    NSMutableArray<NSData *> *msgs = [NSMutableArray array];
    if (_bpmSysex || (_seratoUp && _m->bit != KM61)) {
        int v = (int)lround(_bpm * 100);
        [msgs addObject:[NSData dataWithBytes:(const uint8_t[]){ 0xF0, 0x17, 0x54, 0x00, (uint8_t)_bpmSource, v >> 12 & 15, v >> 8 & 15, v >> 4 & 15, v & 15, 0x00, 0x05, 0xF7 } length:12]];
    }
    SimdataCtl ctl[64];
    int n = simdata_controls(_sm, ctl, 64);
    uint8_t (^at)(const SimdataCtl *) = ^uint8_t(const SimdataCtl *c) { NSNumber *v = self->_cc[@(c->name)]; return v ? v.unsignedCharValue : c->c->def; };
    for (int i = 0; i < n; i++) {
        if (ctl[i].c->cls == SIMDATA_BUTTON) continue;
        const SimdataCtl *a = &ctl[i], *b = i + 1 < n && ctl[i + 1].c->cls != SIMDATA_BUTTON && ctl[i + 1].status == a->status ? &ctl[i + 1] : NULL;
        if (b) {
            [msgs addObject:[NSData dataWithBytes:(const uint8_t[]){ a->status, a->number, at(a), b->number, at(b) } length:5]];
            i++;
        } else {
            [msgs addObject:[NSData dataWithBytes:(const uint8_t[]){ a->status, a->number, at(a) } length:3]];
        }
    }
    if (_m->bit == KM68) [msgs addObject:[NSData dataWithBytes:(const uint8_t[]){ 0xF0, 0x17, SIMDATA_PORT_SYSEX, (uint8_t)_port, 0xF7 } length:5]];
    for (NSUInteger i = 0; i < msgs.count; i++)
        [self queue:[self report:0x40 hidi:msgs[i].bytes length:msgs[i].length] at:t + 0.003 + SIMDATA_DUMP_SPACING_MS / 1000.0 * i];
}

/* What the mixer does with MIDI from the host. */
- (void)takeMidi:(const uint8_t *)b length:(size_t)n at:(double)t {
    static NSMutableData *pending;
    NSMutableData *d = [NSMutableData dataWithBytes:b length:n];
    /* The firmware joins a sysex cut across two messages [simulated]. */
    if (n == 2 && b[0] == 0xF0) { pending = d; return; }
    if (pending && n && b[0] < 0x80) { [pending appendData:d]; d = pending; pending = nil; }
    const uint8_t *m = d.bytes;
    size_t len = d.length;
    for (size_t i = 0; i + 3 < len + 1; i++)
        if (len - i >= 4 && m[i] == 0xF0 && m[i + 1] == 0x17 && m[i + 2] == 0x04 && m[i + 3] == 0xF7) [self stateDumpAt:t];
    /* The Sixty-Four answers the handshake request: the request's header, with the answer's last byte, its random
       byte, and the facts' fixed, fake 16 nibbles (no key, no cipher). */
    if (_m->bit == KM64 && len == 26 && m[0] == 0xF0 && m[1] == 0x00 && [self reportsOn:t]) {
        uint8_t a[26];
        memcpy(a, m, 9);
        a[7] = SIMDATA_HANDSHAKE_REPLY_TYPE;
        memcpy(a + 9, kSimdataHandshakeNibbles, 16);
        a[25] = 0xF7;
        [self queue:[self report:0x40 hidi:a length:26] at:t + SIMDATA_HANDSHAKE_REPLY_MS / 1000.0];
    }
}

/* sixtysim's control commands, as the debug driver's simulator takes them: fader <channel> <v>, xfader <v>,
   knob|switch <name> <v>, button <name> (pressed and released). The leftmost fader opens the loopback, as the
   simulator's loop_route does. */
- (BOOL)simulatorMove:(NSArray<NSString *> *)args {
    if (!_driverSim || _driverSim == RANE_SIMULATED_REPLAY || !args.count) return NO;
    NSString *cmd = args[0], *name = nil;
    int v = -1;
    if ([cmd isEqual:@"fader"] && args.count == 3) { name = [@"fader" stringByAppendingString:args[1]]; v = args[2].intValue; }
    else if ([cmd isEqual:@"xfader"] && args.count == 2) { name = @"xfader"; v = args[1].intValue; }
    else if (([cmd isEqual:@"knob"] || [cmd isEqual:@"switch"]) && args.count == 3) { name = args[1]; v = args[2].intValue; }
    else if ([cmd isEqual:@"button"] && args.count == 2) name = args[1];
    SimdataCtl ctl;
    if (!name || !simdata_find(_sm, name.UTF8String, &ctl) || v > 127) return NO;
    if (v >= 0) _cc[name] = @(v);
    if ([name isEqual:@"fader1"]) _loopback = v > 0;
    for (int i = 0; i < (v < 0 ? 2 : 1); i++) {
        uint8_t msg[3] = { ctl.status, ctl.number, v < 0 ? kSimdataButtonPress[i] : (uint8_t)v };
        [self queue:[self report:0x40 hidi:msg length:3] at:_t + 0.01 * (i + 1)];
    }
    [self sleep:0.05];
    return YES;
}

/* ---- The tester ---- */

- (NSString *)answerFor:(NSString *)key kind:(KitAskKind)kind {
    id a = _answers[key];
    if (a == [NSNull null] || [a isEqual:@"x"]) return nil;
    if ([a isKindOfClass:[NSString class]]) return a;
    /* What a tester with one mixer and no USB 1.1 hub can't do. */
    if ([key isEqual:@"phys.swap"] || [key isEqual:@"phys.usb11.unplug"]) return nil;
    /* The changeover needs a second Mac: only where the answers say there is one (sim.second_mac). */
    if ([key isEqual:@"phys.change.ready"]) return _answers[@"sim.second_mac"] ? @"y" : nil;
    if (kind == KitAskDo || kind == KitAskOptional) return @"";
    if ([key isEqual:@"serato.bpm.star"]) return _bpmSource ? @"y" : @"n";
    if (kind == KitAskYesNo) return [key isEqual:@"serato.offer"] || [key isEqual:@"start.left"] ? @"n" : @"y";
    /* Text: what a tester would type, given the layout the docs expect. */
    if ([key hasPrefix:@"out.pairs.check"]) return @"ok";
    if ([key hasPrefix:@"out.pair"]) {
        /* Pair p on the pth channel from the left, by its place and its label as printed (the panel data). */
        int p = [key substringFromIndex:8].intValue;
        const SimdataLabel *f = panel_label(_sm->uid, [NSString stringWithFormat:@"channel%d.fader", p].UTF8String);
        const SimdataLabel *n = panel_label(_sm->uid, [NSString stringWithFormat:@"channel%d.name", p].UTF8String);
        const char *l = f && f->label && f->label[0] ? f->label : n && n->label ? n->label : NULL;
        return l ? [NSString stringWithFormat:@"%d %s", p, l] : @"none";
    }
    if ([key hasPrefix:@"panel."]) {
        /* A label no drawing shows: the simulated tester reads the manual's own name for it. */
        const SimdataLabel *l = panel_label(_sm->uid, [key substringFromIndex:6].UTF8String);
        return l && l->guess[0] ? @(l->guess) : @"none";
    }
    if ([key hasPrefix:@"serato.bpm.source"]) return _bpmSource ? @"S" : @"*";
    if ([key hasPrefix:@"serato.bpm"]) return [key hasSuffix:@".now"] ? @"128,2" : @"128";
    if ([key isEqual:@"serato.numbering"]) return @"b";
    if ([key isEqual:@"serato.lamps"]) return @"the FLEXFX lamp of the leftmost channel";
    if ([key isEqual:@"phys.twomacs"]) return @"this";
    if ([key isEqual:@"out.aux"]) return @"the aux output only; no meter moves";
    return @"no";
}

/* The tester sets a control as a prompt asks: how it should be is the end of the kit's own key for it (steps.m, settle),
   up, down, middle, some, usb, analogue or moved. The leftmost fader opens the loopback. */
- (void)set:(NSString *)name to:(NSString *)want {
    SimdataCtl c;
    if (!simdata_find(_sm, name.UTF8String, &c)) return;
    const SimdataLabel *l = c.n ? panel_label(_sm->uid, [NSString stringWithFormat:@"channel%d.source", c.n].UTF8String) : NULL;
    int v = [want isEqual:@"up"] ? 127 : [want isEqual:@"down"] ? 0 : [want isEqual:@"middle"] ? 64 : [want isEqual:@"some"] ? 40 : -1;
    if (v < 0 && l && l->label && l->sends[0])
        v = panel_sends(l, [[[@([want isEqual:@"analogue"] ? l->analogue : l->positions) componentsSeparatedByString:@"|"]
                             objectAtIndex:![want isEqual:@"analogue"] && _port ? 3 : 0] UTF8String]);
    /* A selector whose values aren't known: stand-ins, 1 for USB as the facts' default, and others off it. */
    if (v < 0 && c.c->cls == SIMDATA_SWITCH) v = [want isEqual:@"usb"] ? c.c->def : [want isEqual:@"analogue"] ? 2 : 3;
    if (v < 0) return;
    _cc[name] = @(v);
    uint8_t msg[3] = { c.status, c.number, (uint8_t)v };
    [self queue:[self report:0x40 hidi:msg length:3] at:_t + 0.05];
    if ([name isEqual:@"fader1"]) _loopback = v > 0 && !_toneLost;
}
/* Several, as one prompt asks for them, but those the tester forgets: ["fader1", "up", ...]. */
- (void)setAll:(NSArray<NSString *> *)pairs {
    for (NSUInteger i = 0; i + 1 < pairs.count; i += 2) if (![_forgets containsObject:pairs[i]]) [self set:pairs[i] to:pairs[i + 1]];
}

/* Act out what the prompt asks of the tester. */
- (void)act:(NSString *)key {
    double t = _t;
    if ([key hasPrefix:@"loop.setup"]) {
        [self setAll:@[ @"input1", @"usb", @"fader1", @"up", @"xfader", @"middle", @"filter1", @"middle", @"fader2", @"down", @"fader3", @"down", @"fader4", @"down" ]];
    }
    else if ([key isEqual:@"serato.bpm.flexfx"] || [key isEqual:@"serato.bpm.tap"]) {
        SimdataCtl c;
        if (simdata_find(_sm, "fx1", &c)) {
            uint8_t press[3] = { c.status, c.number, 64 };
            [self queue:[self report:0x40 hidi:press length:3] at:t + 0.05];
        }
        if (![_answers[@"sim.bpm"] isEqual:@"manual"]) { _bpmSource = 1; _bpm = [_answers[@"sim.bpm"] isEqual:@"own"] ? 120.0 : 128.0; }
    }
    else if ([key isEqual:@"out.setup"]) [self setAll:@[ @"input1", @"usb", @"input2", @"usb", @"input3", @"usb", @"input4", @"usb" ]];
    else if ([key isEqual:@"in.set.fader"]) [self setAll:@[ @"fader1", @"down" ]];
    else if ([key isEqual:@"in.set.eq"]) [self setAll:@[ @"fader1", @"up" ]];
    else if ([key isEqual:@"in.set.selector"]) [self setAll:@[ @"input1", @"usb" ]];
    else if ([key isEqual:@"in.set.record"]) [self setAll:@[ @"input1", @"analogue" ]];
    else if ([key isEqual:@"loop.done"]) _loopback = NO;
    else if ([key hasPrefix:@"in.channel"] || [key hasPrefix:@"in.set.base"] || [key isEqual:@"in.clip"] || [key isEqual:@"in.clip.again"]) {
        int ch = [key hasPrefix:@"in.channel"] ? [key substringFromIndex:10].intValue : 1;
        _source = ch;
        _sourceAmp = _noSource ? 0.001 : [key hasPrefix:@"in.clip"] ? 1.05 : 0.1;   /* with nothing playing, an input's noise: -60 dBFS */
        [self setAll:@[ [NSString stringWithFormat:@"input%d", ch], @"analogue" ]];
        if ([key hasPrefix:@"in.set.base"]) [self setAll:@[ @"fader1", @"up" ]];
    }
    else if ([key isEqual:@"in.stop"] || [key isEqual:@"in.clip.done"] || [key isEqual:@"in.set.done"]) _source = 0;
    /* The answer sim.insert: none: the insert never works, whatever the tester presses. */
    else if ([key isEqual:@"out.insert"]) _insert = ![_answers[@"sim.insert"] isEqual:@"none"];
    else if ([key isEqual:@"out.insert.off"]) _insert = NO;
    else if ([key isEqual:@"end.uninstall"]) _uninstalled = YES;
    else if ([key isEqual:@"serato.open"] || [key isEqual:@"phys.change.setup"]) [self seratoUp:YES];   /* opened by the kit, or else by the tester */
    else if ([key isEqual:@"phys.change.both_heard"] || ([key isEqual:@"phys.change.controls_follow"] && _answers[@"sim.controls_here"])) {
        /* The second of the two channels' source knob turns to the other computer, which the mixer still tells this Mac;
           its controls then go to that computer alone, unless the answers say they don't (sim.controls_here). */
        int ch = _sm->nch_out == 8 ? 2 : 3;
        SimdataCtl ctl;
        BOOL knob = [key hasSuffix:@"both_heard"];
        if (simdata_find(_sm, [NSString stringWithFormat:knob ? @"input%d" : @"eq-hi%d", ch].UTF8String, &ctl)) {
            uint8_t msg[3] = { ctl.status, ctl.number, knob ? 4 : 127 };   /* 4: USB B, by the Sixty-Four's order (simdata.json, input) */
            [self queue:[self report:0x40 hidi:msg length:3] at:t + 0.1];
        }
    }
    else if ([key isEqual:@"start.quit"] || [key isEqual:@"serato.open.quit"] || [key isEqual:@"serato.quit"] || [key isEqual:@"phys.change.quit"]) {
        int n = [_seratoStays[key] intValue];
        if (n > 0) _seratoStays[key] = @(n - 1);
        else [self seratoUp:NO];
    }
    else if ([key hasPrefix:@"midi.ctl."]) {
        /* The control the prompt names moves, as the facts say it sends: a CC swept up and down, or a button
           pressed and released (each channel's FLEXFX button in turn). */
        NSString *c = [key substringFromIndex:9];
        NSDictionary *names = @{ @"crossfader": @"xfader", @"fader2": @"fader2", @"eq1": @"eq-hi1", @"filter1": @"filter1",
                                 @"cue1": @"cue1", @"fx": @"fx1" };
        NSMutableArray *moved = [NSMutableArray array];
        if ([c hasPrefix:@"selector"]) [moved addObject:[NSString stringWithFormat:@"input%d", [c substringFromIndex:8].intValue]];
        else if ([c isEqual:@"flexfx"]) for (int i = 1; i <= 4; i++) [moved addObject:[NSString stringWithFormat:@"fx%d", i]];
        else if (names[c]) [moved addObject:names[c]];
        int k = 0;
        for (NSString *name in moved) {
            SimdataCtl ctl;
            if (!simdata_find(_sm, name.UTF8String, &ctl)) continue;
            BOOL button = ctl.c->cls == SIMDATA_BUTTON;
            for (int i = 0; i < (button ? 4 : 16); i++, k++) {
                uint8_t v = button ? kSimdataButtonPress[i % 2] : (uint8_t)(i < 8 ? i * 16 : (15 - i) * 16);
                uint8_t msg[3] = { ctl.status, ctl.number, v };
                [self queue:[self report:0x40 hidi:msg length:3] at:t + 0.05 + 0.02 * k];
            }
        }
        _t += 0.5;
        [self deliverUntil:_t];
    }
}

- (NSString *)ask:(NSString *)key text:(NSString *)text kind:(KitAskKind)kind {
    kit_prompt_ask(key, text, kind);
    if ([_mic isEqual:[@"refused_at_answer:" stringByAppendingString:key]]) _micAnswered = YES;
    /* "nobody" in the answers: nobody types, and the terminal is read as the real backend reads it, so a limit
       (kit_ask_wait) runs out, and with none the run waits there (make kittest checks both). */
    if ([_answers[key] isEqual:@"nobody"]) {
        double limit = kit_ask_wait(self);
        BOOL late;
        NSString *a = kit_read_line(limit, &late);
        kit_check_stop();
        if (late) { kit_say_no_answer(limit); [self sleep:limit]; }
        return a.length && ![a.lowercaseString isEqual:@"x"] ? a : nil;
    }
    NSString *a = [self answerFor:key kind:kind];
    kit_print("  [simulated tester] %s -> %s\n", key.UTF8String, a ? (a.length ? a.UTF8String : "(done)") : "(can't do this)");
    if (a) [self act:key];
    [self sleep:1.0];
    return a;
}

- (void)say:(NSString *)text { kit_print("%s\n", text.UTF8String); }

/* "nobody" in the answers: nobody comes, and the wait runs out. */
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
    if ([key hasSuffix:@".microphone"] && [_mic hasPrefix:@"undecided"]) _micAnswered = YES;
    /* The mixer connected at the kit's first prompt. */
    if ([key isEqual:@"start.plug"]) {
        _attached = YES;
        _connectedAt = _t + 1.0;
        if (!_noDriver) [self log:[NSString stringWithFormat:@"%s USB connected", _sm->product] at:_t + 1.0];
    }
    /* The physical steps. */
    else if ([key hasSuffix:@".unplug"] || [key isEqual:@"phys.swap"]) {
        _attached = NO; _midiOffline = YES;
        [self log:[NSString stringWithFormat:@"%s USB disconnected", _sm->product] at:_t];
        if (_spec && _answers[@"sim.input_lost"]) [self log:@"Capture: packets that failed, filled with silence: 3 damaged on the way (counted 1), 0 the Mac didn't collect" at:_t];
        if (_spec) { [self log:@"Streaming stopped (box disconnected)" at:_t]; _streamCut = YES; }
    } else if ([key hasSuffix:@".replug"] || [key isEqual:@"phys.swap.back"]) {
        /* The other model leaves as the first goes back. */
        if ([key isEqual:@"phys.swap.back"]) [self log:[NSString stringWithFormat:@"%s USB disconnected", _sm->product] at:_t];
        if ([key hasPrefix:@"phys.portb"]) _port = 1;
        if ([key hasPrefix:@"phys.porta"]) _port = 0;
        _attached = YES; _midiOffline = NO;
        _connectedAt = _t + 1.0;
        [self log:[NSString stringWithFormat:@"%s opened on attempt 2", _sm->product] at:_t + 1.0];
        [self log:[NSString stringWithFormat:@"%s USB connected", _sm->product] at:_t + 1.0];
        /* The answer sim.usb11: yes: the tester's hub is a USB 1.1 one, so the link through it is full speed. */
        if ([key hasPrefix:@"phys.usb11"]) _fullSpeed = [key isEqual:@"phys.usb11.replug"] && [_answers[@"sim.usb11"] isEqual:@"yes"];
    } else if ([key isEqual:@"phys.sleep"]) {
        [_power addObject:@{ @"t": @(_t + 1), @"e": @"Sleep" }];
        [_power addObject:@{ @"t": @(_t + 16), @"e": @"Wake" }];
        _connectedAt = _t + 17;
        /* The answer sim.sleep: unpowered: a Mac that cuts its ports' power in sleep. */
        if ([_answers[@"sim.sleep"] isEqual:@"unpowered"]) [self dropAt:_t + 2];
        _t += 15;
    } else if ([key isEqual:@"phys.other.connect"] || [key isEqual:@"phys.change.connect"]) {
        _otherComputer = YES;
        uint8_t idx = (uint8_t)!_port;
        [self queue:[self report:0x49 hidi:&idx length:1] at:_t + 0.5];
    } else if ([key isEqual:@"phys.other.disconnect"] || [key isEqual:@"phys.change.clear"] || [key isEqual:@"phys.change.end"]) {
        _otherComputer = NO;
        uint8_t idx = (uint8_t)!_port;
        [self queue:[self report:0x46 hidi:&idx length:1] at:_t + 0.5];
    } else if ([key isEqual:@"phys.slbox"]) {
        _rclk = @[ @((int)'RAN4') ];
    } else if ([key isEqual:@"serato.portb"]) {
        _port = 1;
    } else if ([key hasPrefix:@"midi.ctl."]) {
        /* The control moves, then is still for the kit's quiet time. The answer jitter: it isn't moved, and only a knob
           beside it wobbles by a step, as #12's did. */
        if ([_answers[key] isEqual:@"jitter"]) {
            SimdataCtl c;
            for (int i = 0; i < 4 && simdata_find(_sm, "eq-mid1", &c); i++) {
                uint8_t msg[3] = { c.status, c.number, (uint8_t)(c.c->def - i % 2) };
                [self queue:[self report:0x40 hidi:msg length:3] at:_t + 0.1 * i];
            }
        } else [self act:key];
        [self sleep:KIT_CONTROL_QUIET];
    } else {
        /* A setting the kit asks for alone: "loop.setup.fader1.up". */
        NSArray<NSString *> *part = [key componentsSeparatedByString:@"."];
        SimdataCtl c;
        if (part.count > 2 && simdata_find(_sm, part[part.count - 2].UTF8String, &c)) {
            [self set:part[part.count - 2] to:part.lastObject];
            for (int i = 0; i < 20; i++) { if (cond()) return YES; [self sleep:0.2]; }
        }
    }
    [self sleep:2.0];
    return cond();
}

/* ---- The Mac ---- */

- (NSDictionary *)macInfo {
    return @{ @"macos": @"27.0.1", @"arch": @"Apple silicon", @"process_arch": @"arm64", @"mac_model": @"Mac14,2", @"rosetta": @YES };
}

- (NSDictionary *)installed {
    NSMutableDictionary *paths = [NSMutableDictionary dictionary];
    for (NSString *p in @[ @"/Library/Audio/Plug-Ins/HAL/SixtyDevice.driver", @"/usr/local/bin/sixtypanel" ]) paths[p] = @(!_uninstalled);
    return @{ @"driver_version": @(SIXTY_VERSION), @"kit_paths": paths, @"serato_version": kit_serato_versions(_seratoCopies), @"rane_midi_plugins": @{}, @"midiserver_archs": @"arm64e" };
}

- (NSArray<NSString *> *)privateStrings { return kit_user_strings(); }

- (NSArray<NSDictionary *> *)usbDevices {
    if (!_attached) return @[];
    NSDictionary *d = kit_sim_usb_entry(_sm, _sameLocation ? 0 : _port, _spec != nil, _m->bit == KM62Z ? @"SIMULATED-SERIAL-0042" : @SIMDATA_SERIAL);
    if (_fullSpeed) {
        /* Only the HID interface, as the firmware's full-speed configuration is thought to be. */
        NSMutableDictionary *full = [d mutableCopy], *props = [d[@"props"] mutableCopy];
        props[@"Device Speed"] = @1;
        full[@"props"] = props;
        full[@"interfaces"] = @[ [d[@"interfaces"] lastObject] ];
        d = full;
    }
    return @[ d ];
}

- (NSDictionary *)nameMatch:(NSString *)name {
    if (!_attached || ![name isEqual:@(_sm->product)]) return @{ @"found": @NO };
    return @{ @"found": @YES, @"class": @"IOUSBHostDevice", @"idVendor": @(SIXTY_VID), @"idProduct": @(_sm->pid) };
}

/* ---- The driver ---- */

- (BOOL)driverDevice:(uint16_t *)pid {
    if (!_attached || _noDriver) return NO;
    if (pid) *pid = _sm->pid;
    return YES;
}

- (BOOL)status:(RaneStatusPacket *)st {
    if (!_attached || _noDriver) { memset(st, 0, sizeof *st); return NO; }
    memset(st, 0, sizeof *st);
    st->simulated = _driverSim;
    st->connected = _t >= _connectedAt;
    st->streaming = _spec != nil;
    st->sample_rate = 48000;
    st->version_maj = _sm->fw_maj;
    st->version_min = _sm->fw_min;
    memcpy(st->serial, SIMDATA_SERIAL, strlen(SIMDATA_SERIAL));
    st->port_a = (uint8_t)(_port + 1);
    st->port_b = _otherComputer ? (uint8_t)(2 - _port) : 0;
    /* The frame counts as the driver keeps them: from 0 at each stream's start, and after a stop, the last stream's. */
    double run = _spec ? _t - _audioStart - 0.01 : 0;
    st->cap_frames = _spec ? (uint64_t)(fmax(0, run) * KIT_RATE) : _lastFrames;
    st->play_frames = st->cap_frames;
    st->in_safety_us = 1500;
    /* The answer sim.input_lost: n: the driver has counted n gaps in the input, until the mixer is unplugged from a stream. */
    st->in_lost = _streamCut ? 0 : (uint32_t)[_answers[@"sim.input_lost"] intValue];
    /* The driver's simulator has no USB timing to judge the early read by: never judged there. */
    st->early_read = _driverSim ? 0 : run > 1.0 || _streams ? 1 : 0;
    st->usb_link = 2;
    st->status_layout = RANE_STATUS_LAYOUT;
    st->box_rate = (uint32_t)KIT_RATE;
    st->model_pid = _sm->pid;
    return YES;
}

- (NSDictionary *)audioDeviceInfo {
    return @{ @"name": [self named:_sm->name], @"uid": [NSString stringWithFormat:@"com.rane.sixty.hal.device.%s", _sm->uid], @"rate": @48000, @"rates": @[ @48000 ],
              @"channels_in": @(_sm->nch_in), @"channels_out": @(_sm->nch_out), @"latency_in": @32, @"latency_out": @29,
              @"safety_in": @72, @"safety_out": @16, @"clock_domain": @((int)'RAN6'), @"other_devices": @3, @"rane_clock_domains": _rclk };
}

- (BOOL)hid:(const uint8_t *)req reply:(uint8_t *)reply {
    memset(reply, 0, KIT_REPORT_LEN);
    _t += 0.0021;
    [self deliverUntil:_t];
    if (!_attached || _noDriver) return NO;
    reply[0] = req[0];
    memcpy(reply + 1, req + 1, 4);
    switch (req[0]) {
    case 0x01: reply[5] = _sm->fw_maj; reply[6] = _sm->fw_min; memcpy(reply + 7, kSimdataBuildStamp, 4); break;
    case 0x0a: reply[5] = SIMDATA_PORT_SPEED; break;
    case 0x13: reply[5] = SIMDATA_BOOT_DEVICE; break;
    case 0x45: reply[5] = (uint8_t)_port; reply[6] = _otherComputer; break;
    case 0x41: [self takeMidi:req + 6 length:req[5] at:_t]; break;
    }
    return YES;
}

- (void)startReports:(void (^)(double, NSData *))handler { _reports = handler; }

/* ---- CoreMIDI ---- */

- (NSDictionary *)midiInfo {
    return @{ @"found": @YES, @"name": [self named:_sm->midi_name], @"manufacturer": @"Rane", @"model": @(_sm->midi_name), @"unique_id": @(-1234567),
              @"offline": @(_midiOffline), @"entities": @1, @"sources": @1, @"destinations": @1, @"other_devices": @2 };
}

- (BOOL)midiOpen:(void (^)(double, NSData *))handler { _midi = handler; return YES; }
- (BOOL)midiSend:(NSData *)bytes {
    _t += 0.0003;
    [self deliverUntil:_t];
    if (_midiOffline) return NO;
    [self takeMidi:bytes.bytes length:bytes.length at:_t + 0.0012];
    return YES;
}
- (void)midiClose { _midi = nil; }

/* ---- Audio ---- */

/* The Sixty-series has no panel of its own for the kit to run (the driver's passthrough is how it reads the mixer). */
- (NSString *)panelRun:(NSArray<NSString *> *)args { return nil; }
- (BOOL)panelStart:(NSArray<NSString *> *)args { return NO; }
- (NSString *)panelStop:(int *)status { return nil; }

/* As the real backend gives it: refused from the start, or once the first capture has asked (sim.mic). */
- (NSString *)microphoneRefusal {
    if ([_mic isEqual:@"refused"] || ([_mic isEqual:@"refused_at_prompt"] && _streams + (_spec != nil) > 0) || (_micAnswered && ![_mic isEqual:@"undecided"]))
        return @"macOS has refused the microphone to the app running the kit (System Settings → Privacy & Security → Microphone), so every capture is silence";
    return nil;
}
- (NSString *)microphoneStatus {
    if ([self microphoneRefusal]) return @"refused";
    return [_mic hasPrefix:@"undecided"] && !_micAnswered ? @"undecided" : @"allowed";
}
- (void)askMicrophone {}

- (NSString *)audioStart:(KitAudioSpec *)spec {
    if (!_attached || _noDriver) return @"no device";
    /* macOS holds a stream while its question isn't answered, and CoreAudio gives up on it (#13: after 180 s). */
    if ([[self microphoneStatus] isEqual:@"undecided"] || _startsFail > 0) {
        if (_startsFail > 0) _startsFail--;
        [self sleep:180];
        return kit_start_error(0x10004003);
    }
    _spec = spec;
    _audioStart = _t;
    [self log:[NSString stringWithFormat:@"Streaming started on %s (48000 Hz)", _sm->product] at:_t];
    return nil;
}

/* The capture: as the docs expect the mixer [inferred]: the leftmost channel's USB pair, when the loopback is
   set up, comes back on Record In 6 dB down after the buffer and 2 ms; a source played into a channel shows on
   its Deck In pair (and PGM, on the two-channel models); the DSP copies bit 0 of channel 2k into 2k+1 on odd
   frames. */
- (KitCapture *)audioStop {
    KitAudioSpec *spec = _spec;
    if (!spec) return nil;
    _lastFrames = (uint64_t)(fmax(0, _t - _audioStart - 0.01) * KIT_RATE);
    _spec = nil;
    _streams++;
    if (_attached) {
        /* On demand (the answer sim.nonfinite: n), n of the first stream's capture samples weren't finite: the
           driver's line at that stream's stop (FMT-03). */
        int bad = [_answers[@"sim.nonfinite"] intValue];
        if (_streams == 1 && bad > 0)
            [self log:[NSString stringWithFormat:@"capture: assumption broken: %d of %zu samples were NaN or infinite (replaced with silence)", bad,
                       (size_t)(fmax(0, _t - _audioStart) * KIT_RATE) * _sm->nch_in] at:_t];
        [self log:@"Streaming stopped" at:_t];
    }
    UInt32 buf = spec.bufferFrames ? spec.bufferFrames : 512, nin = _sm->nch_in, nout = _sm->nch_out;
    size_t frames = (size_t)(fmax(0, _t - _audioStart) * KIT_RATE);
    frames -= frames % buf;
    KitCapture *c = [KitCapture new];
    c.nch = nin; c.nchOut = nout; c.rate = KIT_RATE; c.bufferFrames = buf; c.frames = frames;
    c.samples = [NSMutableData dataWithLength:frames * nin * sizeof(float)];
    c.cycles = [NSMutableData data];
    double s0 = 1000000.0 * _streams, gap = buf + 16 + 72;
    c.firstInSample = s0;
    c.firstOutSample = s0 + gap;
    /* Output history, every output channel, by output sample time from firstOutSample. */
    NSMutableData *hist = [NSMutableData dataWithLength:(frames + buf) * nout * sizeof(float)];
    float *h = hist.mutableBytes, *in = c.samples.mutableBytes;
    size_t delay = buf + 96;   /* the loop's latency beyond the cycle gap */
    double gain = 0.5;
    int lo = 0, insertOut = -1, insertIn = -1, recIn = -1;
    for (UInt32 ch = 0; ch < nout; ch++) if (!strcmp(_sm->out_names[ch], "USB Insert Out L")) insertOut = (int)ch;
    for (UInt32 ch = 0; ch < nin; ch++) {
        if (!strcmp(_sm->in_names[ch], "USB Insert In L")) insertIn = (int)ch;
        if (!strcmp(_sm->in_names[ch], "Record In L")) recIn = (int)ch;
    }
    for (size_t f0 = 0; f0 < frames; f0 += buf) {
        /* This cycle's output, from the generator. */
        if (spec.generator) spec.generator(h + f0 * nout, nout, buf, c.firstOutSample + f0);
        KitCycle cy = { s0 + f0, s0 + f0 + gap, (uint64_t)((_audioStart + f0 / KIT_RATE) * 1e9 * (1.0 + 20e-6)), buf };
        [c.cycles appendBytes:&cy length:sizeof cy];
        for (size_t f = f0; f < f0 + buf; f++) {
            float *x = in + f * nin;
            /* The loopback: an input sample at time s holds what was played at s - gap - delay. */
            long src = (long)f - (long)(gap + delay);
            if (_loopback && src >= 0) {
                x[recIn] = (float)(gain * h[src * nout + lo]);
                x[recIn + 1] = (float)(gain * h[src * nout + lo + 1]);
            }
            if (_insert && insertOut >= 0 && insertIn >= 0 && src >= 0) {
                x[insertIn] = (float)(gain * h[src * nout + insertOut]);
                x[insertIn + 1] = (float)(gain * h[src * nout + insertOut + 1]);
            }
            if (_source) {
                float v = (float)(_sourceAmp * sin(2 * M_PI * 220.0 * f / KIT_RATE));
                int deck = -1;
                char want[32];
                snprintf(want, sizeof want, "Deck %d In L", _source);
                for (UInt32 ch = 0; ch < nin; ch++) if (!strcmp(_sm->in_names[ch], want)) deck = (int)ch;
                if (deck >= 0) { x[deck] = v; x[deck + 1] = v; }
                if (nout == 8 && _source <= 2) { x[(_source - 1) * 2] = v; x[(_source - 1) * 2 + 1] = v; }
            }
            /* The DSP's copy of bit 0, on odd frames. */
            if (SIMDATA_BIT0_COPY && (((long long)(s0 + f)) & 1))
                for (UInt32 p = 0; p + 1 < nin; p += 2) {
                    uint32_t a, b;
                    memcpy(&a, &x[p], 4); memcpy(&b, &x[p + 1], 4);
                    b = (b & ~1u) | (a & 1u);
                    memcpy(&x[p + 1], &b, 4);
                }
        }
    }
    /* macOS refusing the microphone: the input is silence, every sample 0, whatever the mixer sent. */
    if (_mic && ![_mic isEqual:@"undecided"]) memset(c.samples.mutableBytes, 0, c.samples.length);
    return c;
}

/* ---- The rest ---- */

/* The simulation's driver log is its own, in memory: driverLogSince reads it, so there is nothing to stream. */
- (void)startDriverLog:(NSString *)path {
    /* The answer sim.log_stream: s: a program running for s seconds stands in for the log stream, for a check that it stops
       with the kit. */
    if (_answers[@"sim.log_stream"])
        kit_stop_with_kit(kit_start_program(@"/bin/sleep", @[ [_answers[@"sim.log_stream"] description] ], [NSFileHandle fileHandleWithNullDevice]));
    /* The answer sim.drops: n: the mixer's connection drops n times by itself, soon after the run starts. */
    for (int i = 0; i < [_answers[@"sim.drops"] intValue]; i++) [self dropAt:_t + 1 + 2 * i];
}

/* A connection that drops and comes back a second later, in the driver's log. */
- (void)dropAt:(double)t {
    [self log:[NSString stringWithFormat:@"%s USB disconnected", _sm->product] at:t];
    [self log:[NSString stringWithFormat:@"%s USB connected", _sm->product] at:t + 1];
}

- (NSString *)driverLogSince:(double)t {
    /* The answer sim.log: unreadable: the system log can't be read. */
    if ([_answers[@"sim.log"] isEqual:@"unreadable"]) return KIT_LOG_UNREAD @"\n";
    NSMutableString *s = [NSMutableString string];
    for (NSDictionary *e in _log) if ([e[@"t"] doubleValue] >= t) [s appendFormat:@"%@\n", e[@"line"]];
    return s;
}

- (NSArray<NSString *> *)powerEventsSince:(double)t {
    NSMutableArray *a = [NSMutableArray array];
    for (NSDictionary *e in _power) if ([e[@"t"] doubleValue] >= t && [e[@"t"] doubleValue] <= _t) [a addObject:e[@"e"]];
    return a;
}

- (int)coreaudiodPid { return 123; }
- (BOOL)seratoRunning { return _seratoUp; }
/* macOS opens it, unless the answers say it doesn't (sim.serato_open: no), and then the tester must. */
- (BOOL)openSerato:(NSString *)path {
    if ([_answers[@"sim.serato_open"] isEqual:@"no"]) return YES;
    [self seratoUp:YES];
    return YES;
}
/* Serato opens, with a stream on the mixer, and quits. The answer sim.serato_stream: none: it opens none. */
- (void)seratoUp:(BOOL)up {
    if (up != _seratoUp && ![_answers[@"sim.serato_stream"] isEqual:@"none"])
        [self log:up ? [NSString stringWithFormat:@"Streaming started on %s (48000 Hz)", _sm->product] : @"Streaming stopped" at:_t];
    _seratoUp = up;
}
- (NSArray<NSDictionary *> *)seratoCopies { return _seratoCopies; }
/* The copy of the version the tester opened, one in an Applications folder first; a version with no copy on the
   Mac (an app that isn't Serato DJ Pro's, as its process name alone would match) answers nil. */
- (NSDictionary *)seratoRunningCopy {
    if (!_seratoUp) return nil;
    return kit_serato_pick(_seratoCopies, [_answers[@"sim.serato_opened"] isKindOfClass:[NSString class]] ? _answers[@"sim.serato_opened"] : @"2.5.5");
}
/* A host of its own, as macOS 27 runs it, marked simulated. */
/* The answer sim.host: none: macOS isn't running the driver. */
- (NSDictionary *)driverHost {
    if ([_answers[@"sim.host"] isEqual:@"none"]) return @{ @"case": @"none", @"pid": @0, @"name": @"Core Audio Driver (SixtyDevice.driver)" };
    return @{ @"case": @"own", @"pid": @456, @"name": @"Core Audio Driver (SixtyDevice.driver)", @"simulated": @YES };
}

- (NSDictionary *)apiProbe:(const KitModelName *)m arch:(NSString *)arch {
    return @{ @"framework": [NSString stringWithFormat:@"/Library/Frameworks/%s.framework/%s", m->api, m->api], @"arch": arch,
              @"loaded": @YES, @"opened": @YES, @"port_callback": @YES, @"port_status": @[ @(_port + 1), @0 ], @"hidimsg_reports": @12 };
}

/* The diagnostics, canned: each ends as sixtydiag's report does, with its run time on the simulation's clock, on
   which they take none. */
- (NSArray<NSString *> *)diagnostics {
    return @[ [NSString stringWithFormat:@"Rane Sixty-series diagnostic (SIMULATED)\nsixtydiag_version: 0.0.0\ndriver_installed: no\narch: Apple silicon\n"
              "home: %@\n\n== Rane's MIDI plug-ins (SYS-08)\nSixtyTwoMidiDriver.plugin: x86_64\nmidiserver: arm64e\n"
              "coremidi_lists_rane_device: no\n\n== Run time\n0.00 s\n\n== end\n", NSHomeDirectory()] ];
}

/* Made-up counts: the mixer's port has one connection for each the driver's log has. The answer sim.ports: none: a macOS
   that keeps none. */
- (NSString *)usbPorts {
    if (!_attached) return @"not on USB\n";
    if ([_answers[@"sim.ports"] isEqual:@"none"]) return @"this macOS gives no counts for them\n";
    int n = 0;
    for (NSDictionary *e in _log) n += [e[@"t"] doubleValue] <= _t && [e[@"line"] containsString:@"USB connected"];
    return [NSString stringWithFormat:@"port of mixer, location ID 0x%08x: connections %d, failed enumerations 0, failed addresses 0, overcurrents 0\n",
            _port ? 0x01200000 : 0x01100000, n];
}

/* The answer sim.slow_stop: yes: a Mac that takes 5 s over it, long enough for a second Ctrl-C. */
- (NSString *)diagnosticNow {
    if ([_answers[@"sim.slow_stop"] isEqual:@"yes"]) sleep(5);
    return [NSString stringWithFormat:@"Rane Sixty-series diagnostic (SIMULATED)\nsixtydiag_version: 0.0.0\ndriver_installed: yes\n"
            "arch: Apple silicon\nhome: %@\n\n== Run time\n0.00 s\n\n== end\n", NSHomeDirectory()];
}

- (void)reveal:(NSString *)path {}

@end

id<KitBackend> kit_sim_backend(const KitModelName *model, NSDictionary *answers, uint32_t driverSim) {
    /* A box whose table gives its own simulation (the SL boxes). */
    if (model->box->sim) return kit_sim_box_backend(model, answers);
    return [[KitSim alloc] initWithModel:model answers:answers driverSim:driverSim];
}

NSDictionary *kit_sim_usb_entry(const RaneModel *sm, int port, BOOL streaming, NSString *serial) {
    /* The interfaces the firmware's descriptors give [read: docs/SIXTY-MIXERS.md, "The platform is the SL 4's"], the streaming ones at
       alternate setting 1 while streaming. */
    NSMutableArray *ifs = [NSMutableArray array];
    int classes[] = { 0xFF, 0xFF, 0xFF, 0x03 }, eps[] = { 0, 1, 1, 2 };
    for (int i = 0; i < 4; i++)
        [ifs addObject:@{ @"bInterfaceNumber": @(i), @"bAlternateSetting": @(i == 1 || i == 2 ? (streaming ? 1 : 0) : 0), @"bInterfaceClass": @(classes[i]),
                          @"bInterfaceSubClass": @0, @"bInterfaceProtocol": @0, @"bNumEndpoints": @(eps[i]) }];
    return @{ @"props": @{ @"idVendor": @(SIXTY_VID), @"idProduct": @(sm->pid), @"bcdDevice": @0x0100, @"kUSBProductString": @(sm->product),
                           @"kUSBVendorString": @"Rane", @"kUSBSerialNumberString": serial ?: @"", @"Device Speed": @(SIMDATA_PORT_SPEED),
                           @"locationID": @(port ? 0x01200000 : 0x01100000) },
              @"interfaces": ifs, @"class": @"IOUSBHostDevice", @"simulated": @YES };
}
