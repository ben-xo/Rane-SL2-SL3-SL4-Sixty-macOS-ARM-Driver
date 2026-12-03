// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * kit.m — the test kit's run: the safety gate on what it sends, the records it keeps, the results folder
 * and its zip (docs/KIT-RESULTS.md). The steps are in steps.m; the world is behind KitBackend (kit.h).
 */
#import "kit.h"
#include "hidi.h"
#include <sys/stat.h>

#include <SystemConfiguration/SystemConfiguration.h>
#include <unistd.h>

BOOL g_kit_es;

NSArray<NSString *> *kit_user_strings(void) {
    NSMutableArray *p = [NSMutableArray array];
    if (NSHomeDirectory().length > 1) [p addObject:NSHomeDirectory()];
    if (NSUserName().length) [p addObject:NSUserName()];
    for (NSString *w in [NSFullUserName() componentsSeparatedByString:@" "]) if (w.length >= 3) [p addObject:w];
    if (NSFullUserName().length) [p addObject:NSFullUserName()];
    char host[256] = "";
    if (!gethostname(host, sizeof host) && host[0]) {
        NSString *h = @(host);
        [p addObject:h];
        NSString *shortName = [h componentsSeparatedByString:@"."].firstObject;
        if (shortName.length) [p addObject:shortName];
    }
    CFStringRef cn = SCDynamicStoreCopyComputerName(NULL, NULL), ln = SCDynamicStoreCopyLocalHostName(NULL);
    if (cn) { [p addObject:(__bridge NSString *)cn]; CFRelease(cn); }
    if (ln) { [p addObject:(__bridge NSString *)ln]; CFRelease(ln); }
    return p;
}
NSString *kit_l(NSString *en, NSString *es) { return g_kit_es ? es : en; }

/* ---- Prompts: the shared format (kit.h) ---- */

static NSString *one_line(NSString *s) {
    return [[s componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
}

static void kit_prompt(NSString *key, NSString *text, NSString *hint, double seconds) {
    NSString *wait = seconds < 0 ? @"none" : [NSString stringWithFormat:@"%.0fs", ceil(seconds)];
    NSString *reminder = kit_l(@"(Monitors and master down; raise a fader only when a step asks.)",
                               @"(Monitores y master al minimo; sube un fader solo cuando un paso lo pida.)");
    printf("\n>>> [PROMPT %s wait=%s] %s\n    %s %s\n", key.UTF8String, wait.UTF8String, one_line(text).UTF8String,
           one_line(hint).UTF8String, reminder.UTF8String);
    fflush(stdout);
}

void kit_prompt_ask(NSString *key, NSString *text, KitAskKind kind) {
    NSString *hint = kind == KitAskDo ? kit_l(@"[ENTER when done; x and ENTER if you can't do this]", @"[ENTER cuando termines; x y ENTER si no puedes hacerlo]")
                   : kind == KitAskYesNo ? kit_l(@"[y or n, then ENTER; x if you can't tell]", @"[s o n, y ENTER; x si no lo sabes]")
                                         : kit_l(@"[type your answer and ENTER; x if you can't do this]", @"[escribe tu respuesta y ENTER; x si no puedes hacerlo]");
    kit_prompt(key, text, hint, -1);
}

void kit_prompt_wait(NSString *key, NSString *text, double seconds) {
    kit_prompt(key, text, kit_l(@"[the kit carries on by itself when it sees it; x and ENTER to skip]",
                                @"[el kit sigue solo cuando lo detecta; x y ENTER para saltarlo]"), seconds);
}

const KitModelName kKitModels[5] = {
    { "sixty-one",   "Sixty-One",   KM61,  0x0011, "SixtyOneApi",    "RH61_" },
    { "sixty-two",   "Sixty-Two",   KM62,  0x0009, "SixtyTwoApi",    "RH62_" },
    { "sixty-two-z", "Sixty-Two Z", KM62Z, 0x0009, "SixtyTwoApi",    "RH62_" },
    { "sixty-four",  "Sixty-Four",  KM64,  0x0017, NULL,             NULL },
    { "sixty-eight", "Sixty-Eight", KM68,  0x0004, "SIXTY-EIGHTApi", "RH_" },
};

const KitModelName *kit_model_named(const char *key) {
    for (size_t i = 0; i < 5; i++) if (!strcmp(kKitModels[i].key, key)) return &kKitModels[i];
    return NULL;
}

@implementation KitAudioSpec
@end
@implementation KitCapture
- (const float *)data { return self.samples.bytes; }
@end

/* ============================================================================
 * The safety gate
 * ============================================================================ */

/* The opcodes the kit may send: the read-only queries sixtydump and sixtypanel make
   (docs/SIXTY-COMMANDS.md), with no arguments, and 0x41 (Hidi) with the MIDI kit_midi_allowed takes. */
enum {
    KIT_OP_VERSION = 0x01, KIT_OP_USB_STATE = 0x0a, KIT_OP_BOOT_DEV = 0x13, KIT_OP_PORTS = 0x45, KIT_OP_HIDI = 0x41,
};

BOOL kit_hid_allowed(const uint8_t req[KIT_REPORT_LEN], const SixtyModel *sm, NSString **why) {
    uint8_t op = req[0];
    /* A query: its opcode, and nothing after the tag. */
    if (op == KIT_OP_VERSION || op == KIT_OP_USB_STATE || op == KIT_OP_BOOT_DEV || op == KIT_OP_PORTS) {
        for (int i = 5; i < KIT_REPORT_LEN; i++)
            if (req[i]) { if (why) *why = [NSString stringWithFormat:@"query 0x%02x with arguments", op]; return NO; }
        return YES;
    }
    /* A Hidi message: a length of 1-58, the bytes, zeros after them, and MIDI the kit may send. */
    if (op == KIT_OP_HIDI) {
        uint8_t len = req[5];
        if (len < 1 || len > HIDI_MAX_LEN) { if (why) *why = @"a Hidi message of a bad length"; return NO; }
        for (int i = 6 + len; i < KIT_REPORT_LEN; i++)
            if (req[i]) { if (why) *why = @"bytes after the Hidi message"; return NO; }
        return kit_midi_allowed(req + 6, len, sm, why);
    }
    if (why) *why = [NSString stringWithFormat:@"opcode 0x%02x is not one the kit sends", op];
    return NO;
}

/* Serato DJ Pro 2.5.5's Sixty-Four handshake request [read: docs/SIXTY-MIDI.md]: this header, a random
   byte, an 8-byte challenge as 16 nibbles, F7. The kit sends the format with a challenge of its own and
   checks nothing of the answer: it holds no key. */
static const uint8_t kHandshakeHead[8] = { 0xF0, 0x00, 0x20, 0x7F, 0x01, 0x02, 0x01, 0x01 };
#define KIT_HANDSHAKE_LEN 26

BOOL kit_midi_allowed(const uint8_t *b, size_t n, const SixtyModel *sm, NSString **why) {
    const uint8_t *init = sm->init_midi;
    size_t ni = sm->init_midi_len;
    /* The model's whole init_midi_string, as Serato sends it. */
    if (n == ni && !memcmp(b, init, n)) return YES;
    /* One of its messages alone. */
    for (size_t i = 0; i < ni;) {
        size_t len;
        if (init[i] == 0xF0) { len = 1; while (i + len < ni && init[i + len - 1] != 0xF7) len++; }
        else len = hidi_msg_length(init[i]);
        if (n == len && !memcmp(b, init + i, len)) return YES;
        i += len;
    }
    /* On the Sixty-Four, the handshake request's format. */
    if (sm->pid == 0x0017 && n == KIT_HANDSHAKE_LEN && !memcmp(b, kHandshakeHead, 8) && b[8] <= 0x7F && b[25] == 0xF7) {
        BOOL nibbles = YES;
        for (int i = 9; i < 25; i++) if (b[i] > 0x0F) nibbles = NO;
        if (nibbles) return YES;
    }
    if (why) *why = @"MIDI that isn't the model's init_midi_string or the Sixty-Four's handshake request";
    return NO;
}

/* A send the gate refused is a bug in the kit, never a reason to try something else: stop at once. */
static void kit_safety_abort(NSString *why) {
    fprintf(stderr, "sixtykit: refusing to send %s. Nothing was sent; stopping.\n", why.UTF8String);
    exit(3);
}

static NSString *hex(const uint8_t *b, size_t n) {
    NSMutableString *s = [NSMutableString string];
    for (size_t i = 0; i < n; i++) [s appendFormat:i ? @" %02x" : @"%02x", b[i]];
    return s;
}

/* ============================================================================
 * The run
 * ============================================================================ */

@implementation KitRun {
    NSLock *_lock;
    NSMutableArray *_reports, *_midi;
    NSFileHandle *_reportLog, *_midiLog, *_sentLog;
    NSArray<NSString *> *_private;
}

- (instancetype)init {
    if ((self = [super init])) {
        _lock = [NSLock new];
        _reports = [NSMutableArray array];
        _midi = [NSMutableArray array];
        _config = [NSMutableDictionary dictionary];
        _scratch = [NSMutableDictionary dictionary];
        _parts = [NSMutableDictionary dictionary];
        _validation = [NSMutableArray array];
        _stepState = [NSMutableDictionary dictionary];
        _level = pow(10.0, -30.0 / 20.0);
    }
    return self;
}

/* ---- Records ---- */

- (void)part:(NSString *)qid name:(NSString *)part status:(NSString *)status value:(id)value
    evidence:(NSArray *)evidence notes:(NSString *)notes {
    NSMutableDictionary *p = self.parts[qid] ?: (self.parts[qid] = [NSMutableDictionary dictionary]);
    p[part] = @{ @"status": status, @"value": value ?: [NSNull null], @"evidence": evidence ?: @[],
                 @"notes": notes ?: @"" };
}

- (void)check:(NSString *)name result:(NSString *)result detail:(NSString *)detail {
    /* A check run again (a resumed step) replaces the earlier result. */
    NSIndexSet *old = [self.validation indexesOfObjectsPassingTest:^BOOL(NSDictionary *v, NSUInteger i, BOOL *stop) {
        return [v[@"name"] isEqual:name];
    }];
    [self.validation removeObjectsAtIndexes:old];
    [self.validation addObject:@{ @"name": name, @"result": result, @"detail": detail ?: @"" }];
    const char *mark = [result isEqual:@"pass"] ? "PASS" : [result isEqual:@"fail"] ? "FAIL" : "SKIP";
    printf("    %s  %s%s%s\n", mark, name.UTF8String, detail.length ? "  — " : "", detail.length ? detail.UTF8String : "");
}

/* ---- What goes to the mixer ---- */

- (void)logSent:(NSString *)via bytes:(const uint8_t *)b length:(size_t)n {
    NSString *line = [NSString stringWithFormat:@"t=%.6f %@ %@\n", [self.be now], via, hex(b, n)];
    [_lock lock];
    [_sentLog writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
    [_lock unlock];
}

- (BOOL)send:(uint8_t *)req reply:(uint8_t *)reply {
    NSString *why = nil;
    if (!kit_hid_allowed(req, self.sm, &why)) kit_safety_abort(why);
    [self logSent:@"sixh" bytes:req length:req[0] == KIT_OP_HIDI ? 6u + req[5] : 1u];
    return [self.be hid:req reply:reply];
}

- (BOOL)query:(uint8_t)op reply:(uint8_t *)reply {
    uint8_t req[KIT_REPORT_LEN] = { op };
    return [self send:req reply:reply];
}

- (BOOL)hidi:(NSData *)midi reply:(uint8_t *)reply {
    uint8_t req[KIT_REPORT_LEN] = { KIT_OP_HIDI };
    if (midi.length < 1 || midi.length > HIDI_MAX_LEN) kit_safety_abort(@"a Hidi message of a bad length");
    req[5] = (uint8_t)midi.length;
    memcpy(req + 6, midi.bytes, midi.length);
    return [self send:req reply:reply];
}

- (BOOL)midiSend:(NSData *)midi {
    NSString *why = nil;
    if (!kit_midi_allowed(midi.bytes, midi.length, self.sm, &why)) kit_safety_abort(why);
    [self logSent:@"coremidi" bytes:midi.bytes length:midi.length];
    return [self.be midiSend:midi];
}

/* ---- What comes from it ---- */

- (void)openLogs {
    NSString *cap = [self.outDir stringByAppendingPathComponent:@"captures"];
    [[NSFileManager defaultManager] createDirectoryAtPath:cap withIntermediateDirectories:YES attributes:nil error:nil];
    NSFileHandle *(^open)(NSString *, NSString *) = ^NSFileHandle *(NSString *name, NSString *head) {
        NSString *p = [self.outDir stringByAppendingPathComponent:[self capture:name]];
        if (self.simulatedMixer) head = [NSString stringWithFormat:@"# %@\n%@", kSimulatedStamp, head];
        if (![[NSFileManager defaultManager] fileExistsAtPath:p])
            [head writeToFile:p atomically:NO encoding:NSUTF8StringEncoding error:nil];
        NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:p];
        [h seekToEndOfFile];
        /* Each run of the kit on this folder starts its own clock. */
        [h writeData:[@"# session\n" dataUsingEncoding:NSUTF8StringEncoding]];
        return h;
    };
    _reportLog = open(@"hid-reports.txt", @"# Every report read from the driver's 'sixq' (the mixer's 0x40, 0x43, 0x46, 0x49 reports), as "
                      "they came: t= seconds since the kit started this session, then the 64 bytes in hex.\n");
    _midiLog = open(@"coremidi-in.txt", @"# Every MIDI message received from the mixer's CoreMIDI source: t= seconds since the kit "
                    "started this session, then the bytes in hex.\n");
    _sentLog = open(@"sent.txt", @"# Everything the kit sent the mixer: t= seconds, the path (sixh: a report through the "
                    "driver's passthrough, opcode first; coremidi: MIDI to the mixer's CoreMIDI destination), the bytes.\n");
}

- (void)startListening {
    __weak KitRun *weak = self;
    [self.be startReports:^(double t, NSData *report) {
        KitRun *k = weak;
        if (!k) return;
        NSString *line = [NSString stringWithFormat:@"t=%.6f %@\n", t, hex(report.bytes, report.length)];
        [k->_lock lock];
        [k->_reports addObject:@{ @"t": @(t), @"bytes": report }];
        [k->_reportLog writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [k->_lock unlock];
    }];
    [self reopenMidi];
}

- (void)reopenMidi {
    __weak KitRun *weak = self;
    [self.be midiOpen:^(double t, NSData *bytes) {
        KitRun *k = weak;
        if (!k) return;
        NSString *line = [NSString stringWithFormat:@"t=%.6f %@\n", t, hex(bytes.bytes, bytes.length)];
        [k->_lock lock];
        [k->_midi addObject:@{ @"t": @(t), @"bytes": bytes }];
        [k->_midiLog writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [k->_lock unlock];
    }];
}

static NSArray *between(NSArray *list, NSLock *lock, double t0, double t1) {
    [lock lock];
    NSArray *r = [list filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *e, NSDictionary *b) {
        double t = [e[@"t"] doubleValue];
        return t >= t0 && t <= t1;
    }]];
    [lock unlock];
    return r;
}
- (NSArray<NSDictionary *> *)reportsFrom:(double)t0 to:(double)t1 { return between(_reports, _lock, t0, t1); }
- (NSArray<NSDictionary *> *)midiFrom:(double)t0 to:(double)t1 { return between(_midi, _lock, t0, t1); }

/* ---- The mixer's state ---- */

- (BOOL)mixerReady:(NSString **)why {
    NSArray *devs = [self.be usbDevices];
    NSString *w = nil;
    if (devs.count == 0)
        w = kit_l(@"No Sixty-series mixer is connected.", @"No hay ningun mezclador de la serie Sixty conectado.");
    else if (devs.count > 1)
        w = kit_l(@"More than one Sixty-series USB device is connected (both of a mixer's USB ports, or two mixers): connect only one.",
                  @"Hay mas de un dispositivo USB de la serie Sixty conectado (los dos puertos USB de un mezclador, o dos mezcladores): conecta solo uno.");
    else {
        NSDictionary *p = devs[0][@"props"];
        int pid = [p[@"idProduct"] intValue], bcd = [p[@"bcdDevice"] intValue];
        if (!sixty_model_for_pid(pid))
            w = kit_l(@"The mixer is connected under its alternate USB identity: power it off and on again, then run the kit again.",
                      @"El mezclador esta conectado con su identidad USB alternativa: apagalo y vuelve a encenderlo, y ejecuta el kit de nuevo.");
        else if (bcd == 0x9900)
            w = kit_l(@"The mixer is in its firmware updater (bcdDevice 0x9900): it has no firmware running. The kit stops here; "
                      "say so in your GitHub issue.",
                      @"El mezclador esta en su actualizador de firmware (bcdDevice 0x9900): no tiene firmware en marcha. El kit se "
                      "detiene aqui; indicalo en tu issue de GitHub.");
        else if (![self.be driverDevice:NULL])
            w = kit_l(@"A mixer is connected, but the driver has no device for it: is the driver installed?",
                      @"Hay un mezclador conectado, pero el driver no tiene dispositivo para el: esta instalado el driver?");
    }
    if (why) *why = w;
    return w == nil;
}

- (BOOL)statusNow:(SixtyStatusPacket *)st {
    memset(st, 0, sizeof *st);
    return [self.be status:st];
}

/* ---- The tester ---- */

- (NSString *)ask:(NSString *)key en:(NSString *)en es:(NSString *)es kind:(KitAskKind)kind {
    return [self.be ask:key text:kit_l(en, es) kind:kind];
}

- (BOOL)waitFor:(NSString *)key en:(NSString *)en es:(NSString *)es until:(BOOL (^)(void))cond timeout:(double)s {
    return [self.be waitFor:key text:kit_l(en, es) until:cond timeout:s];
}

- (void)sayEn:(NSString *)en es:(NSString *)es { [self.be say:kit_l(en, es)]; }

/* ---- Files ---- */

/* What a run against the driver's simulator says in every file and record. */
static NSString *const kSimulatedStamp = @"SIMULATED: a debug driver's simulated mixer (sixtysim) stood in for the mixer; "
                                          "nothing here was measured (docs/SIMULATOR.md)";

/* A file's path in the folder, stamped in a run against the driver's simulator: every file but the results
   and the summary takes SIMULATED- before its name. */
- (NSString *)stamped:(NSString *)name {
    if (!self.simulatedMixer || [name isEqual:@"results.json"] || [name isEqual:@"summary.txt"] ||
        [name.lastPathComponent hasPrefix:@"SIMULATED-"]) return name;
    NSString *dir = name.stringByDeletingLastPathComponent;
    NSString *file = [@"SIMULATED-" stringByAppendingString:name.lastPathComponent];
    return dir.length ? [dir stringByAppendingPathComponent:file] : file;
}

- (NSString *)capture:(NSString *)name { return [self stamped:[@"captures" stringByAppendingPathComponent:name]]; }

/* Anything private becomes a placeholder: the home folder ~, any other /Users/<name> too, user and host
   names and the Mac's serial (whole words only). Applied to every file the kit writes. */
- (NSString *)scrub:(NSString *)text {
    if (!_private) {
        NSMutableArray *p = [NSMutableArray array];
        for (NSString *s in [self.be privateStrings]) if (s.length >= 3 && ![s isEqual:@"/"]) [p addObject:s];
        [p sortUsingComparator:^NSComparisonResult(NSString *a, NSString *b) { return a.length < b.length ? NSOrderedDescending : NSOrderedAscending; }];
        _private = p;
    }
    NSMutableString *t = [text mutableCopy];
    NSString *home = NSHomeDirectory();
    if (home.length > 1) [t replaceOccurrencesOfString:home withString:@"~" options:0 range:NSMakeRange(0, t.length)];
    NSRegularExpression *users = [NSRegularExpression regularExpressionWithPattern:@"/Users/[^/\\s\"']+" options:0 error:nil];
    [users replaceMatchesInString:t options:0 range:NSMakeRange(0, t.length) withTemplate:@"~"];
    for (NSString *s in _private) {
        if ([s hasPrefix:@"/"]) { [t replaceOccurrencesOfString:s withString:@"~" options:0 range:NSMakeRange(0, t.length)]; continue; }
        NSString *pat = [NSString stringWithFormat:@"(?<![A-Za-z0-9])%@(?![A-Za-z0-9])", [NSRegularExpression escapedPatternForString:s]];
        NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:pat options:0 error:nil];
        [re replaceMatchesInString:t options:0 range:NSMakeRange(0, t.length) withTemplate:@"<private>"];
    }
    return t;
}

- (NSString *)writeText:(NSString *)text name:(NSString *)name {
    /* Stamped, name and first line, in a run against the driver's simulator. */
    NSString *was = name;
    name = [self stamped:name];
    if (![name isEqual:was] && ![was hasSuffix:@".json"]) text = [NSString stringWithFormat:@"# %@\n%@", kSimulatedStamp, text];
    NSString *path = [self.outDir stringByAppendingPathComponent:name];
    [[NSFileManager defaultManager] createDirectoryAtPath:path.stringByDeletingLastPathComponent
                              withIntermediateDirectories:YES attributes:nil error:nil];
    [[self scrub:text] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    return name;
}

static NSString *json_text(id obj) {
    NSData *d = [NSJSONSerialization dataWithJSONObject:obj
                                                options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys | NSJSONWritingWithoutEscapingSlashes
                                                  error:nil];
    return d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : @"{}";
}

- (NSString *)writeJSON:(id)obj name:(NSString *)name {
    /* A capture in a run against the driver's simulator: wrapped, its first key saying so. */
    if (![[self stamped:name] isEqual:name])
        return [self writeText:[NSString stringWithFormat:@"{\n  \"SIMULATED\" : \"%@\",\n  \"capture\" : %@\n}\n", kSimulatedStamp, json_text(obj)] name:name];
    return [self writeText:[json_text(obj) stringByAppendingString:@"\n"] name:name];
}

/* A 32-bit float WAV (format 3) of every input channel, frames [from, from + n); in a run against the
   driver's simulator, with the stamp as its comment (a LIST INFO ICMT chunk before the data). */
- (NSString *)writeWav:(KitCapture *)cap from:(size_t)from frames:(size_t)n name:(NSString *)name {
    if (!cap || cap.nch == 0 || from >= cap.frames) return nil;
    if (from + n > cap.frames) n = cap.frames - from;
    uint32_t nch = cap.nch, rate = (uint32_t)(cap.rate ? cap.rate : KIT_RATE), bytes = (uint32_t)(n * nch * 4);
    NSMutableData *info = [NSMutableData data];
    if (self.simulatedMixer) {
        NSMutableData *cmt = [[kSimulatedStamp dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
        [cmt appendBytes:"\0" length:1];
        if (cmt.length & 1) [cmt appendBytes:"\0" length:1];
        uint32_t clen = (uint32_t)cmt.length, llen = 4 + 8 + clen;
        [info appendBytes:"LIST" length:4]; [info appendBytes:&llen length:4]; [info appendBytes:"INFO" length:4];
        [info appendBytes:"ICMT" length:4]; [info appendBytes:&clen length:4]; [info appendData:cmt];
    }
    NSMutableData *d = [NSMutableData data];
    void (^u32)(uint32_t) = ^(uint32_t v) { [d appendBytes:&v length:4]; };
    void (^u16)(uint16_t) = ^(uint16_t v) { [d appendBytes:&v length:2]; };
    [d appendBytes:"RIFF" length:4]; u32(36 + (uint32_t)info.length + bytes); [d appendBytes:"WAVEfmt " length:8];
    u32(16); u16(3); u16((uint16_t)nch); u32(rate); u32(rate * nch * 4); u16((uint16_t)(nch * 4)); u16(32);
    [d appendData:info];
    [d appendBytes:"data" length:4]; u32(bytes);
    [d appendBytes:cap.data + from * nch length:bytes];
    NSString *rel = [self capture:name];
    [d writeToFile:[self.outDir stringByAppendingPathComponent:rel] atomically:YES];
    return rel;
}

/* ---- Saving, and resuming ---- */

- (NSString *)statePath { return [self.outDir stringByAppendingPathComponent:@".kit-state.json"]; }

- (void)save {
    NSDictionary *state = @{ @"model_key": @(self.model->key), @"config": self.config, @"parts": self.parts,
                             @"validation": self.validation, @"steps": self.stepState,
                             @"loopback_works": @(self.loopbackWorks), @"scratch": self.scratch };
    [json_text(state) writeToFile:[self statePath] atomically:YES encoding:NSUTF8StringEncoding error:nil];
    [self writeResults];
}

- (BOOL)load {
    NSData *d = [NSData dataWithContentsOfFile:[self statePath]];
    NSDictionary *s = d ? [NSJSONSerialization JSONObjectWithData:d options:NSJSONReadingMutableContainers error:nil] : nil;
    if (![s isKindOfClass:[NSDictionary class]] || ![s[@"model_key"] isEqual:@(self.model->key)]) return NO;
    [self.config addEntriesFromDictionary:s[@"config"]];
    [self.parts addEntriesFromDictionary:s[@"parts"]];
    [self.validation addObjectsFromArray:s[@"validation"]];
    [self.stepState addEntriesFromDictionary:s[@"steps"]];
    self.loopbackWorks = [s[@"loopback_works"] boolValue];
    [self.scratch addEntriesFromDictionary:s[@"scratch"] ?: @{}];
    return YES;
}

static NSString *models_text(KitModels m) {
    NSMutableArray *names = [NSMutableArray array];
    for (size_t i = 0; i < 5; i++) if (m & kKitModels[i].bit) [names addObject:@(kKitModels[i].title)];
    if (names.count == 1) return [NSString stringWithFormat:@"the %@", names[0]];
    NSString *last = names.lastObject;
    [names removeLastObject];
    return [NSString stringWithFormat:@"the %@ and %@", [names componentsJoinedByString:@", "], last];
}

static NSString *steps_for(const char *qid) {
    NSMutableArray *keys = [NSMutableArray array];
    for (size_t i = 0; i < kKitNSteps; i++) {
        NSArray *ids = [@(kKitSteps[i].ids) componentsSeparatedByString:@","];
        if ([ids containsObject:@(qid)]) [keys addObject:@(kKitSteps[i].key)];
    }
    return [keys componentsJoinedByString:@","];
}

NSDictionary *kit_records(KitRun *k) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (size_t i = 0; i < kKitNQuestions; i++) {
        const KitQuestion *q = &kKitQuestions[i];
        NSString *qid = @(q->id);
        NSMutableDictionary *r = [@{ @"id": qid, @"kind": [NSString stringWithFormat:@"%c", q->kind],
                                     @"value": [NSNull null], @"evidence": @[], @"notes": @"", @"parts": @{} } mutableCopy];
        NSString *steps = steps_for(q->id);
        r[@"steps"] = steps.length ? [steps componentsSeparatedByString:@","] : @[];
        NSDictionary *parts = k.parts[qid];
        if (q->kind == 'u' || q->kind == 'n') {
            r[@"status"] = @"not-asked";
            r[@"notes"] = [NSString stringWithFormat:@"not asked: %s", q->reason];
        } else if (!(q->models & k.model->bit)) {
            r[@"status"] = @"not-asked";
            r[@"notes"] = [NSString stringWithFormat:@"not asked: applies to %@ only", models_text(q->models)];
        } else if (!parts.count) {
            r[@"status"] = @"skipped";
            r[@"notes"] = @"not reached: the step that answers it didn't run";
        } else {
            /* The parts, in a stable order, and the record's status from theirs. */
            NSMutableDictionary *value = [NSMutableDictionary dictionary], *pst = [NSMutableDictionary dictionary];
            NSMutableOrderedSet *ev = [NSMutableOrderedSet orderedSet];
            NSMutableArray *notes = [NSMutableArray array], *firstNotes = [NSMutableArray array];
            NSCountedSet *sts = [NSCountedSet set];
            for (NSString *name in [parts.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
                NSDictionary *p = parts[name];
                value[name] = p[@"value"];
                pst[name] = p[@"status"];
                [sts addObject:p[@"status"]];
                [ev addObjectsFromArray:p[@"evidence"]];
                /* The notes of parts not answered come first: they say what is missing. */
                if ([p[@"notes"] length]) [[p[@"status"] isEqual:@"answered"] ? notes : firstNotes addObject:[NSString stringWithFormat:@"%@: %@", name, p[@"notes"]]];
            }
            NSUInteger n = parts.count;
            NSString *status;
            if ([sts countForObject:@"answered"] == n) status = @"answered";
            else if ([sts countForObject:@"skipped"] == n) status = @"skipped";
            else if ([sts countForObject:@"not-asked"] == n) status = @"not-asked";
            else if ([sts countForObject:@"answered"] || [sts countForObject:@"partial"]) status = @"partial";
            else if ([sts countForObject:@"failed"]) status = @"failed";
            else status = @"skipped";
            r[@"status"] = status;
            r[@"value"] = value;
            r[@"parts"] = pst;
            r[@"evidence"] = ev.array;
            [firstNotes addObjectsFromArray:notes];
            r[@"notes"] = [firstNotes componentsJoinedByString:@"\n"];
        }
        /* Against the driver's simulator, every record says so first. */
        if (k.simulatedMixer) r[@"notes"] = [r[@"notes"] length] ? [NSString stringWithFormat:@"%@\n%@", kSimulatedStamp, r[@"notes"]] : kSimulatedStamp;
        out[qid] = r;
    }
    return out;
}

/* The files in the folder, for the results' list (the state file is the kit's own, and stays out). */
static NSArray *folder_files(NSString *dir) {
    NSMutableArray *files = [NSMutableArray array];
    for (NSString *f in [[NSFileManager defaultManager] enumeratorAtPath:dir]) {
        BOOL isDir = NO;
        [[NSFileManager defaultManager] fileExistsAtPath:[dir stringByAppendingPathComponent:f] isDirectory:&isDir];
        if (!isDir && ![f hasPrefix:@"."]) [files addObject:f];
    }
    if (![files containsObject:@"results.json"]) [files addObject:@"results.json"];
    if (![files containsObject:@"summary.txt"]) [files addObject:@"summary.txt"];
    return [files sortedArrayUsingSelector:@selector(compare:)];
}

- (void)writeResults {
    /* Once the driver's simulator is seen, the whole run is stamped (the config says so too). */
    if ([self.be simulatedMixer]) self.simulatedMixer = YES;
    if (self.simulatedMixer) self.config[@"simulator"] = kSimulatedStamp;
    NSDictionary *records = kit_records(self);
    NSMutableArray *steps = [NSMutableArray array];
    for (size_t i = 0; i < kKitNSteps; i++) {
        NSString *key = @(kKitSteps[i].key);
        NSDictionary *s = self.stepState[key];
        NSString *status = !(kKitSteps[i].models & self.model->bit) ? @"not-applicable" : s ? s[@"status"] : @"not-run";
        [steps addObject:@{ @"key": key, @"section": @(kKitSteps[i].section), @"status": status,
                            @"seconds": s[@"seconds"] ?: @0 }];
    }
    NSDictionary *results = @{
        @"schema": @"rane-sixty-kit-results", @"schema_version": @(KIT_SCHEMA_VERSION),
        @"simulated": @((BOOL)([self.be isSimulation] || self.simulatedMixer)), @"config": self.config, @"validation": self.validation,
        @"records": records, @"steps": steps, @"files": folder_files(self.outDir),
    };
    [self writeJSON:results name:@"results.json"];

    /* summary.txt: the same, for a person to read before attaching the zip. */
    NSMutableString *t = [NSMutableString string];
    [t appendFormat:@"Rane Sixty-series test kit results%@\n\n", self.simulatedMixer ? [NSString stringWithFormat:@" (%@)", kSimulatedStamp] :
                                                                  [self.be isSimulation] ? @" (SIMULATED: no mixer)" : @""];
    for (NSString *key in [self.config.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [t appendFormat:@"  %-16@ %@\n", key, self.config[key]];
    [t appendString:@"\nChecks of what is built:\n"];
    for (NSDictionary *v in self.validation)
        [t appendFormat:@"  %-4@  %@%@%@\n", [v[@"result"] uppercaseString], v[@"name"], [v[@"detail"] length] ? @"  — " : @"", v[@"detail"]];
    [t appendString:@"\nQuestions (docs/OPEN-QUESTIONS.md):\n"];
    for (size_t i = 0; i < kKitNQuestions; i++) {
        NSDictionary *r = records[@(kKitQuestions[i].id)];
        NSString *note = [[r[@"notes"] componentsSeparatedByString:@"\n"] firstObject];
        [t appendFormat:@"  %-10s %-9@ %@\n", kKitQuestions[i].id, r[@"status"], note ?: @""];
    }
    [t appendString:@"\nEverything here is in results.json and the captures folder: read them before you attach the zip.\n"];
    [self writeText:t name:@"summary.txt"];
}

/* ---- The run, step by step ---- */

static void say_section(KitRun *k, const char *section) {
    printf("\n== %s\n", section);
}

NSString *kit_run_all(KitRun *k) {
    /* Against the driver's simulator: stamped from the first file on. */
    k.simulatedMixer = k.simulatedMixer || [k.be simulatedMixer];
    if (k.simulatedMixer) printf("\n%s\n", kSimulatedStamp.UTF8String);
    [[NSFileManager defaultManager] createDirectoryAtPath:k.outDir withIntermediateDirectories:YES attributes:nil error:nil];
    [k openLogs];
    [k startListening];
    const char *section = NULL;
    for (size_t i = 0; i < kKitNSteps && !k.stopped; i++) {
        const KitStep *s = &kKitSteps[i];
        NSString *key = @(s->key);
        /* Not for this model, or done in an earlier session of this run. */
        if (!(s->models & k.model->bit) || k.stepState[key]) continue;
        if (!section || strcmp(section, s->section)) { say_section(k, s->section); section = s->section; }
        printf("\n-- %s\n", kit_l(@(s->en), @(s->es)).UTF8String);
        /* A safety stop: nothing more runs without a mixer running its firmware, alone, with the driver. */
        NSString *why = nil;
        if (![k mixerReady:&why]) {
            printf("\n%s\n", why.UTF8String);
            [k sayEn:@"The kit has stopped. What it has found so far is saved: run it again to carry on from here."
                  es:@"El kit se ha detenido. Lo encontrado hasta ahora esta guardado: ejecutalo otra vez para seguir desde aqui."];
            k.stopped = YES;
            [k check:@"a Sixty-series mixer, running its firmware, with the driver" result:@"fail" detail:[k scrub:why]];
            [k save];
            return nil;
        }
        /* Run it; a step that fails is recorded and the run goes on. */
        double t0 = [k.be now];
        NSString *status = @"done";
        @try {
            s->run(k);
        } @catch (NSException *e) {
            status = @"failed";
            for (NSString *qid in [@(s->ids) componentsSeparatedByString:@","])
                if (qid.length) [k part:qid name:@"error" status:@"failed" value:nil evidence:nil
                                  notes:[NSString stringWithFormat:@"%@ failed: %@", key, e.reason]];
            printf("    the step failed (%s); going on\n", e.reason.UTF8String);
        }
        k.stepState[key] = @{ @"status": status, @"seconds": @(round(([k.be now] - t0) * 10) / 10) };
        [k save];
    }
    if (k.stopped) return nil;

    /* The results, then the zip beside the folder. */
    [k save];
    NSString *zip = [k.outDir stringByAppendingPathExtension:@"zip"];
    [[NSFileManager defaultManager] removeItemAtPath:zip error:nil];
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:@"/usr/bin/zip"];
    t.currentDirectoryURL = [NSURL fileURLWithPath:k.outDir.stringByDeletingLastPathComponent];
    NSString *folder = k.outDir.lastPathComponent;
    t.arguments = @[ @"-qrX", zip, folder, @"-x", [folder stringByAppendingPathComponent:@".*"] ];
    NSError *err = nil;
    if (![t launchAndReturnError:&err]) return nil;
    [t waitUntilExit];
    return t.terminationStatus == 0 ? zip : nil;
}

@end
