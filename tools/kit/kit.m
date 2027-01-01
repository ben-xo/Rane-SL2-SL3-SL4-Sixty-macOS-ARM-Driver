// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * kit.m — the test kit's run: the safety gate on what it sends, the records it keeps, the results folder
 * and its zip (docs/KIT-RESULTS.md). The steps are in steps.m; the world is behind KitBackend (kit.h).
 */
#import "kit.h"
#include "hidi.h"
#include "simdata.h"
#include <sys/stat.h>

#include <SystemConfiguration/SystemConfiguration.h>
#include <pthread.h>
#include <signal.h>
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

NSString *kit_tilde(NSString *path) {
    NSString *home = NSHomeDirectory();
    if (home.length > 1 && [path hasPrefix:[home stringByAppendingString:@"/"]]) return [@"~" stringByAppendingString:[path substringFromIndex:home.length]];
    return path;
}

NSString *kit_serato_versions(NSArray<NSDictionary *> *copies) {
    if (!copies.count) return @"not installed";
    NSMutableArray *v = [NSMutableArray array];
    for (NSDictionary *c in copies) [v addObject:[c[@"version"] length] ? c[@"version"] : @"version not known"];
    return [v componentsJoinedByString:@", "];
}

NSDictionary *kit_serato_pick(NSArray<NSDictionary *> *copies, NSString *version) {
    NSDictionary *other = nil;
    for (NSDictionary *c in copies) {
        if (![c[@"version"] isEqual:version]) continue;
        NSString *p = kit_tilde(c[@"path"]);
        if ([p hasPrefix:@"/Applications/"] || [p hasPrefix:@"~/Applications/"]) return c;
        if (!other) other = c;
    }
    return other;
}

NSString *kit_serato_from(NSString *path, BOOL es) {
    NSString *d = kit_tilde(path.stringByDeletingLastPathComponent);
    if ([d isEqual:@"/Applications"] || [d isEqual:@"~/Applications"]) return es ? @"desde Aplicaciones" : @"from Applications";
    return [NSString stringWithFormat:es ? @"desde %@" : @"from %@", d];
}

/* ---- Prompts: the shared format (kit.h; docs/TEST-DESIGN.md, goals 5 and 6; docs/LOCALISATION.md) ---- */

static NSString *one_line(NSString *s) {
    return [[s componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]] componentsJoinedByString:@" "];
}

/* ---- What the tester reads, 80 columns wide (kit.h) ---- */

/* A space of kit_keep's, until the line is printed. */
#define KEPT_SPACE @"\x1f"

NSString *kit_keep(NSString *text) { return [text stringByReplacingOccurrencesOfString:@" " withString:KEPT_SPACE]; }

/* A line's columns: an accented letter is one, however it is encoded (a file's name can hold it as two characters). */
static NSUInteger columns(NSString *s) { return s.precomposedStringWithCanonicalMapping.length; }

static void wrap_line(NSString *line, NSMutableString *to) {
    static NSRegularExpression *leads, *words;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        /* What the next lines are indented by: the spaces and the mark a line starts with. A word holds the spaces before it,
           and a "..." stays with the word before it. */
        leads = [NSRegularExpression regularExpressionWithPattern:@"^ *((-+|=+|>>>|PASS|FAIL|SKIP|DONE) +)?" options:0 error:nil];
        words = [NSRegularExpression regularExpressionWithPattern:@" *[^ ]+( \\.\\.\\.)?" options:0 error:nil];
    });
    while ([line hasSuffix:@" "]) line = [line substringToIndex:line.length - 1];
    if (columns(line) <= KIT_COLUMNS) { [to appendString:line]; return; }
    NSUInteger lead = [leads firstMatchInString:line options:0 range:NSMakeRange(0, line.length)].range.length;
    NSMutableString *cur = [[line substringToIndex:lead] mutableCopy];
    BOOL first = YES;
    for (NSTextCheckingResult *m in [words matchesInString:line options:0 range:NSMakeRange(lead, line.length - lead)]) {
        NSString *word = [line substringWithRange:m.range];
        /* Room is left for the space that ends a line carrying on. */
        if (!first && columns(cur) + columns(word) >= KIT_COLUMNS) {
            [to appendFormat:@"%@ \n", cur];
            word = [word stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@" "]];
            [cur setString:lead + columns(word) >= KIT_COLUMNS ? @"" : [@"" stringByPaddingToLength:lead withString:@" " startingAtIndex:0]];
        }
        [cur appendString:word];
        first = NO;
    }
    [to appendString:cur];
}

NSString *kit_wrap(NSString *text) {
    NSMutableString *to = [NSMutableString string];
    NSArray<NSString *> *lines = [text componentsSeparatedByString:@"\n"];
    for (NSUInteger i = 0; i < lines.count; i++) {
        if (i) [to appendString:@"\n"];
        wrap_line(lines[i], to);
    }
    return [to stringByReplacingOccurrencesOfString:KEPT_SPACE withString:@" "];
}

void kit_print(const char *fmt, ...) {
    char *text = NULL;
    va_list ap;
    va_start(ap, fmt);
    int n = vasprintf(&text, fmt, ap);
    va_end(ap);
    if (n < 0) return;
    NSString *s = @(text);   /* nil if it isn't UTF-8: printed as it is */
    fputs(s ? kit_wrap(s).UTF8String : text, stdout);
    free(text);
}

/* ---- The boxes' tables (KitBoxes.h, in steps.m) ---- */

NSString *kit_subst(NSString *tmpl, NSDictionary<NSString *, NSString *> *vars) {
    NSMutableString *s = [tmpl mutableCopy];
    for (NSString *name in vars)
        [s replaceOccurrencesOfString:[NSString stringWithFormat:@"{%@}", name] withString:vars[name] options:0 range:NSMakeRange(0, s.length)];
    return s;
}
NSString *kit_text_en(const KitBox *b, KitTextId t) { return @(b->texts[t].en); }
NSString *kit_text(const KitBox *b, KitTextId t) { return kit_l(@(b->texts[t].en), @(b->texts[t].es)); }

NSDictionary *kit_step_args(const KitStep *s) {
    if (!s->args) return @{};
    NSDictionary *d = [NSJSONSerialization JSONObjectWithData:[@(s->args) dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
    return [d isKindOfClass:[NSDictionary class]] ? d : @{};
}

static NSArray<NSString *> *g_leave_out;
void kit_set_leave_out(NSArray<NSString *> *what) { g_leave_out = what; }
BOOL kit_leave_out(NSString *what) { return [g_leave_out containsObject:what]; }

const KitBox *kit_default_box(void) { return &kKitBoxes[0]; }

const KitModelName *kit_model_named(const char *key) {
    for (size_t b = 0; b < kKitNBoxes; b++)
        for (size_t i = 0; i < kKitBoxes[b].nModels; i++) if (!strcmp(kKitBoxes[b].models[i].key, key)) return &kKitBoxes[b].models[i];
    return NULL;
}

const KitModelName *kit_model_for_pid(const KitBox *b, uint16_t pid) {
    for (size_t i = 0; i < b->nModels; i++) if (b->models[i].pid == pid) return &b->models[i];
    return NULL;
}

NSString *kit_models_text(const KitBox *b, KitModels m) {
    NSMutableArray *names = [NSMutableArray array];
    for (size_t i = 0; i < b->nModels; i++) if (m & b->models[i].bit) [names addObject:@(b->models[i].title)];
    if (names.count == 1) return [NSString stringWithFormat:@"the %@", names[0]];
    NSString *last = names.lastObject;
    [names removeLastObject];
    return [NSString stringWithFormat:@"the %@ and %@", [names componentsJoinedByString:@", "], last];
}

/* The intro's reminder, in the model's words once kit_prompts_for has been told it; before that, the default box's. */
static NSString *g_reminder_en, *g_reminder_es;

void kit_prompts_for(const KitModelName *m) {
    g_reminder_en = kit_fill(m, 0, 1, @(m->box->texts[KT_REMINDER].en), NO);
    g_reminder_es = kit_fill(m, 0, 1, @(m->box->texts[KT_REMINDER].es), YES);
}

static BOOL applies(const KitStep *s, const KitModelName *m);
static NSString *minutes(int secs);
/* A step's time in seconds for the sums, 0 if no run has timed it (KIT_UNTIMED: the sums then say so). */
static int step_secs(const KitStep *s) { return s->est == KIT_UNTIMED ? 0 : s->est; }

/* The intro, before the first step: what to expect, what is needed, what to do. The time, as docs/PHRASES.md
   section 2 gives it, is the steps' times for the model as sixtykit --plan adds them up, on the model the box's times
   come from (its table's timed_model); for any other model the intro gives the timed model's, naming it. Against the
   driver's simulator the time is the one run-through that timed it (the box's text); nothing is needed. */
void kit_print_intro(const KitModelName *m, BOOL simulated) {
    const KitBox *b = m->box;
    int guided = 0, automatic = 0, timedTotal = 0;
    const KitModelName *tm = b->timedModel ? kit_model_named(b->timedModel) : NULL;
    for (size_t i = 0; i < b->nSteps; i++) {
        if (applies(&b->steps[i], m)) {
            if (b->steps[i].kind == 'g') guided += step_secs(&b->steps[i]); else automatic += step_secs(&b->steps[i]);
        }
        if (tm && applies(&b->steps[i], tm)) timedTotal += step_secs(&b->steps[i]);
    }
    BOOL timed = tm && m && !strcmp(m->key, tm->key);
    if (!g_reminder_en) { g_reminder_en = @(b->texts[KT_REMINDER_DEFAULT].en); g_reminder_es = @(b->texts[KT_REMINDER_DEFAULT].es); }
    if (simulated) {
        kit_print("%s\n", kit_text(b, KT_INTRO_SIMULATED).UTF8String);
    } else {
        kit_print("%s\n%s\n%s %s %s\n",
                   (timed ? kit_subst(kit_text(b, KT_INTRO_TIMED), @{ @"total": minutes(automatic + guided), @"auto": minutes(automatic),
                                                                       @"guided": minutes(guided) })
                          : kit_subst(kit_text(b, KT_INTRO_UNTIMED), @{ @"timed_total": minutes(timedTotal),
                                                                         @"timed_model": tm ? @(tm->title) : @"" })).UTF8String,
                   kit_text(b, KT_INTRO_NEED).UTF8String,
                   kit_l(@"What to do: follow each line that starts >>>.", @"Qué hacer: sigue cada línea que empieza por >>>.").UTF8String,
                   kit_l(g_reminder_en, g_reminder_es).UTF8String,
                   kit_l(@"To skip a step: x and Return. To stop: Ctrl-C; run the kit again to carry on.",
                         @"Para saltar un paso: x y Retorno. Para parar: Ctrl-C; vuelve a ejecutar el kit para seguir.").UTF8String);
    }
    fflush(stdout);
}

/* Whether the last line printed was a result line (a check's, or a step's own): a step whose last line isn't gets one
   that sums it up (kit_run_all). */
static BOOL g_lastWasResult;

static void kit_prompt(NSString *key, NSString *text, NSString *waits) {
    g_lastWasResult = NO;
    kit_print("\n>>> %s\n    (%s; %s)\n", one_line(text).UTF8String, waits.UTF8String, key.UTF8String);
    fflush(stdout);
}

void kit_prompt_ask(NSString *key, NSString *text, KitAskKind kind) {
    NSString *keys = kind == KitAskDo ? kit_l(@"[Return when done; x and Return if you can't do this]", @"[Retorno cuando termines; x y Retorno si no puedes hacerlo]")
                   : kind == KitAskYesNo ? kit_l(@"[y or n, then Return; x if you can't tell]", @"[s o n, y Retorno; x si no lo sabes]")
                                         : kit_l(@"[type your answer and Return; x if you can't do this]", @"[escribe tu respuesta y Retorno; x si no puedes hacerlo]");
    kit_prompt(key, kind == KitAskOptional ? one_line(text) : [NSString stringWithFormat:@"%@ %@", one_line(text), keys], @"waits for your answer");
}

void kit_prompt_wait(NSString *key, NSString *text, double seconds) {
    /* The keys end the instruction, as a typed answer's do: every wait takes x and Return to skip it (waitFor:). */
    kit_prompt(key, [NSString stringWithFormat:@"%@ %@", one_line(text), kit_l(@"[x and Return to skip]", @"[x y Retorno para saltarlo]")],
               [NSString stringWithFormat:@"waits up to %.0f s for the change", ceil(seconds)]);
}

double kit_gate_wait(void) {
    const char *e = getenv("SIXTYKIT_GATE_WAIT");
    double w = e ? atof(e) : 0;
    return w >= KIT_WAIT_PERSON ? w : 900;
}

double kit_ask_wait(id<KitBackend> be) {
    const char *e = getenv("SIXTYKIT_ASK_WAIT");
    double w = e ? atof(e) : 0;
    /* A tester's run, with a mixer, always waits for the person (docs/TEST-DESIGN.md). */
    return w > 0 && [be simulatedMixer] ? w : 0;
}

NSString *kit_read_line(double limit, BOOL *late) {
    if (late) *late = NO;
    /* With a limit: wait for the terminal to have a line, up to limit. */
    if (limit > 0) {
        fd_set fds;
        FD_ZERO(&fds);
        FD_SET(STDIN_FILENO, &fds);
        struct timeval tv = { (time_t)limit, (suseconds_t)((limit - floor(limit)) * 1e6) };
        if (select(STDIN_FILENO + 1, &fds, NULL, NULL, &tv) == 0) {
            if (late) *late = YES;
            return nil;
        }
    }
    /* The line, trimmed: the whole of it, or its rest would answer the next prompt. Bytes that aren't UTF-8 are read as Latin-1. */
    char *buf = NULL;
    size_t cap = 0;
    ssize_t n = getline(&buf, &cap, stdin);
    NSString *s = nil;
    if (n >= 0) s = [[NSString alloc] initWithBytes:buf length:(NSUInteger)n encoding:NSUTF8StringEncoding]
                 ?: [[NSString alloc] initWithBytes:buf length:(NSUInteger)n encoding:NSISOLatin1StringEncoding] ?: @"";
    free(buf);
    return [s stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
}

void kit_say_no_answer(double limit) {
    kit_print("    %s\n", [NSString stringWithFormat:kit_l(@"(no answer within %.0f s: the run goes on as if x was typed)",
                                                             @"(sin respuesta en %.0f s: la prueba sigue como si se hubiera escrito x)"), ceil(limit)].UTF8String);
    fflush(stdout);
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

BOOL kit_hid_allowed(const uint8_t req[KIT_REPORT_LEN], const RaneModel *sm, NSString **why) {
    uint8_t op = req[0];
    /* A box that isn't a Sixty-series mixer: its steps send it nothing through the driver. */
    if (!sm) { if (why) *why = [NSString stringWithFormat:@"opcode 0x%02x to a box whose steps send nothing through the driver", op]; return NO; }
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

BOOL kit_midi_allowed(const uint8_t *b, size_t n, const RaneModel *sm, NSString **why) {
    if (!sm) { if (why) *why = @"MIDI to a box whose steps send it none"; return NO; }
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

/* The mixer's answer to that request, by its shape: the request's length and its header but for the last byte, which
   is 02 where the request's is 01, then a byte, 16 nibbles and F7 [measured: #8]. Not whether the answer is right. */
BOOL kit_is_handshake_answer(const uint8_t *b, size_t n) {
    if (n != KIT_HANDSHAKE_LEN || memcmp(b, kHandshakeHead, 7) || b[7] != SIMDATA_HANDSHAKE_REPLY_TYPE || b[8] > 0x7F || b[25] != 0xF7) return NO;
    for (int i = 9; i < 25; i++) if (b[i] > 0x0F) return NO;
    return YES;
}

BOOL kit_has_message(const uint8_t *bytes, size_t n) {
    for (size_t i = 0; i < n; i++) if (bytes[i] < 0xF8) return YES;
    return NO;
}

/* A send the gate refused is a bug in the kit, never a reason to try something else: stop at once. */
static void kit_safety_abort(NSString *why) {
    fprintf(stderr, "%s\n", kit_wrap([NSString stringWithFormat:@"sixtykit: refusing to send %@. Nothing was sent; stopping.", why]).UTF8String);
    exit(3);
}

static NSString *hex(const uint8_t *b, size_t n) {
    NSMutableString *s = [NSMutableString string];
    for (size_t i = 0; i < n; i++) [s appendFormat:i ? @" %02x" : @"%02x", b[i]];
    return s;
}

/* ============================================================================
 * The programs the kit runs (kit_run_program)
 * ============================================================================ */

static NSFileHandle *g_programs_log;   /* captures/programs.txt, once a run has opened its logs */
static __weak KitRun *g_programs_run;  /* that run: its clock and its scrub: */

/* Record a program, then start it: the one place the kit starts one. The record comes first, so that a program
   which never returns is in it too. out: where its output goes (nil: a pipe, returned in *pipe). */
static NSTask *kit_launch(NSString *path, NSArray<NSString *> *args, NSString *cwd, NSFileHandle *out, NSPipe **pipe) {
    @synchronized ([KitRun class]) {
        KitRun *k = g_programs_run;
        if (g_programs_log && k) {
            NSData *j = [NSJSONSerialization dataWithJSONObject:args ?: @[] options:NSJSONWritingWithoutEscapingSlashes error:nil];
            NSString *line = [NSString stringWithFormat:@"t=%.6f %@ %@\n", [k.be now], path, [[NSString alloc] initWithData:j encoding:NSUTF8StringEncoding]];
            [g_programs_log writeData:[[k scrub:line] dataUsingEncoding:NSUTF8StringEncoding]];
        }
    }
    NSTask *t = [NSTask new];
    t.executableURL = [NSURL fileURLWithPath:path];
    t.arguments = args ?: @[];
    if (cwd) t.currentDirectoryURL = [NSURL fileURLWithPath:cwd];
    if (out) {
        t.standardOutput = out;
    } else {
        *pipe = [NSPipe pipe];
        t.standardOutput = *pipe;
    }
    t.standardError = [NSFileHandle fileHandleWithNullDevice];
    return [t launchAndReturnError:nil] ? t : nil;
}

NSString *kit_run_program(NSString *path, NSArray<NSString *> *args, NSString *cwd) {
    NSPipe *p = nil;
    NSTask *t = kit_launch(path, args, cwd, nil, &p);
    if (!t) return nil;
    NSData *d = [p.fileHandleForReading readDataToEndOfFile];
    [t waitUntilExit];
    if (t.terminationStatus != 0) return nil;
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"";
}

NSTask *kit_start_program(NSString *path, NSArray<NSString *> *args, NSFileHandle *out) {
    /* No file for its output (one that couldn't be opened): not started, as when it can't be launched. */
    if (!out) return nil;
    return kit_launch(path, args, nil, out, NULL);
}

/* ============================================================================
 * A run the tester ends early
 * ============================================================================ */

NSString *const KitStopped = @"KitStopped";
/* The signal that asked for the run to end, 0 for none: taken by kit_check_stop. */
static volatile sig_atomic_t g_stop_signal, g_stop_taken;
static pthread_t g_run_thread;   /* the run's own thread, the main one */
static BOOL g_in_step;   /* a step is running, inside kit_run_all's @try */
/* The background programs' process IDs, for the signal handler, which can't use an NSTask. */
static volatile pid_t g_background[8];

static void stop_background(void) {
    for (size_t i = 0; i < sizeof g_background / sizeof g_background[0]; i++) if (g_background[i] > 0) kill(g_background[i], SIGTERM);
}
/* A second Ctrl-C ends the kit at once. A closed window sends SIGHUP more than once (its shell passes it on), so that and
   SIGTERM never do. */
static void on_stop(int sig) {
    /* A signal may come to any thread: hand it to the run's own, whose read or sleep it must end. */
    if (!pthread_main_np()) {
        pthread_kill(g_run_thread, sig);
        return;
    }
    if (sig == SIGINT && (g_stop_signal || g_stop_taken)) {
        stop_background();
        _exit(128 + sig);
    }
    if (!g_stop_taken) g_stop_signal = sig;
}

static void on_pipe(int sig) { (void)sig; }

void kit_catch_stop(void) {
    g_run_thread = pthread_self();
    /* No SA_RESTART: a read or a sleep under way ends, so the run sees it at once. */
    struct sigaction a = { .sa_handler = on_stop };
    sigemptyset(&a.sa_mask);
    for (size_t i = 0; i < 3; i++) sigaction((int[]){ SIGINT, SIGHUP, SIGTERM }[i], &a, NULL);
    /* A closed window's terminal takes no more output: that mustn't end the kit before its zip is made. Caught, not ignored:
       the programs the kit starts would inherit an ignored signal, and the diagnostic's pipelines rely on it. */
    signal(SIGPIPE, on_pipe);
}

void kit_check_stop(void) {
    if (!g_stop_signal || !g_in_step || !pthread_main_np()) return;
    g_stop_taken = 1;
    g_stop_signal = 0;
    @throw [NSException exceptionWithName:KitStopped reason:@"the run was ended early" userInfo:nil];
}

void kit_stop_with_kit(NSTask *t) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{ atexit(stop_background); });
    for (size_t i = 0; i < sizeof g_background / sizeof g_background[0]; i++)
        if (!g_background[i]) { g_background[i] = t.processIdentifier; return; }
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
    [self.stepParts addObject:@{ @"qid": qid, @"name": part, @"status": status, @"notes": notes ?: @"" }];
}

- (void)resultLine:(NSString *)mark text:(NSString *)text {
    kit_print("    %s  %s\n", mark.UTF8String, text.UTF8String);
    [self.stepChecks addObject:mark];
    g_lastWasResult = YES;
}

- (void)check:(NSString *)name result:(NSString *)result detail:(NSString *)detail {
    /* A check run again (a resumed step) replaces the earlier result. */
    NSIndexSet *old = [self.validation indexesOfObjectsPassingTest:^BOOL(NSDictionary *v, NSUInteger i, BOOL *stop) {
        return [v[@"name"] isEqual:name];
    }];
    [self.validation removeObjectsAtIndexes:old];
    [self.validation addObject:@{ @"name": name, @"result": result, @"detail": detail ?: @"" }];
    const char *mark = [result isEqual:@"pass"] ? "PASS" : [result isEqual:@"fail"] ? "FAIL" : "SKIP";
    [self.stepChecks addObject:@(mark)];
    [self.stepCheckNames addObject:name];
    g_lastWasResult = YES;
    kit_print("    %s  %s%s%s\n", mark, name.UTF8String, detail.length ? "  — " : "", detail.length ? detail.UTF8String : "");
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

/* ---- Audio ---- */

- (NSString *)audioStart:(KitAudioSpec *)spec {
    /* With macOS's question left unanswered, a start would only wait on it, for minutes. */
    if (self.micAsked && [[self.be microphoneStatus] isEqual:@"undecided"]) return @"not started: macOS's question about the microphone wasn't answered";
    NSString *err = [self.be audioStart:spec];
    if (!err) self.scratch[@"streams_run"] = @([self.scratch[@"streams_run"] intValue] + 1);
    return err;
}

/* ---- What comes from it ---- */

- (void)openLogs {
    NSString *cap = [self.outDir stringByAppendingPathComponent:@"captures"];
    [[NSFileManager defaultManager] createDirectoryAtPath:cap withIntermediateDirectories:YES attributes:nil error:nil];
    NSFileHandle *(^open)(NSString *, NSString *) = ^NSFileHandle *(NSString *name, NSString *head) {
        NSString *p = [self.outDir stringByAppendingPathComponent:[self capture:name]];
        if (self.simulatedMixer) head = [NSString stringWithFormat:@"# %@\n%@", [self stamp], head];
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
    NSFileHandle *programs = open(@"programs.txt", @"# Every program the kit started, recorded before it started (kit_run_program): t= seconds, "
                                  "the program's path, its arguments as a JSON array.\n");
    @synchronized ([KitRun class]) { g_programs_log = programs; g_programs_run = self; }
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

/* What the USB registry shows of the box (the backend gives only the box's own vendor and product IDs): nothing, more
   than one device, an alternate identity, the firmware updater or no firmware running, or one box running its
   firmware. Running firmware is bcdDevice > 0 (not the updater's), or for a box whose table says so, a USB product
   name (the SL 3 runs at bcdDevice 0). */
typedef enum { KitUSBNone, KitUSBMany, KitUSBAlternate, KitUSBUpdater, KitUSBReady } KitUSBState;
static KitUSBState usb_state(const KitBox *b, NSArray *devs, uint16_t *pid) {
    if (devs.count == 0) return KitUSBNone;
    if (devs.count > 1) return KitUSBMany;
    NSDictionary *p = devs[0][@"props"];
    int id = [p[@"idProduct"] intValue], bcd = [p[@"bcdDevice"] intValue];
    if (!kit_model_for_pid(b, (uint16_t)id)) return KitUSBAlternate;
    if (b->updaterBcd && bcd == b->updaterBcd) return KitUSBUpdater;
    if (b->firmwareByName ? ![p[@"kUSBProductString"] length] : bcd == 0) return KitUSBUpdater;
    if (pid) *pid = (uint16_t)id;
    return KitUSBReady;
}
static NSString *usb_why(const KitBox *b, KitUSBState u) {
    switch (u) {
    case KitUSBNone: return kit_text(b, KT_USB_NONE);
    case KitUSBMany: return kit_text(b, KT_USB_MANY);
    case KitUSBAlternate: return kit_text(b, KT_USB_ALTERNATE);
    case KitUSBUpdater: return kit_text(b, KT_USB_UPDATER);
    case KitUSBReady: return nil;
    }
    return nil;
}

- (NSString *)usbProblem { return usb_why(self.box, usb_state(self.box, [self.be usbDevices], NULL)); }

- (BOOL)statusNow:(RaneStatusPacket *)st {
    memset(st, 0, sizeof *st);
    return [self.be status:st];
}

/* ---- A box's own panel ---- */

/* The panel's read-only commands, as each SL driver's panel has them: its status, a stream (silence, or a quiet tone on
   one output pair) printing the inputs' peaks, its watch of the box's reports, and its version. Every other command of
   the panel (its thru, MIDI, debug and firmware commands) is refused with a safety stop, as a command the gate refuses
   is (kit_hid_allowed). */
static void panel_allowed(NSArray<NSString *> *args) {
    static NSSet *ok;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ ok = [NSSet setWithObjects:@"status", @"stream", @"watch", @"--version", nil]; });
    if (!args.count || ![ok containsObject:args[0]])
        kit_safety_abort([NSString stringWithFormat:@"the box's panel, with %@: only its status, stream, watch and --version are allowed",
                          args.count ? args[0] : @"no command"]);
    for (NSString *a in [args subarrayWithRange:NSMakeRange(1, args.count - 1)])
        if ([a hasPrefix:@"-"]) kit_safety_abort([NSString stringWithFormat:@"the box's panel, with the option %@", a]);
}

- (void)logPanel:(NSArray<NSString *> *)args {
    NSString *line = [NSString stringWithFormat:@"t=%.6f panel %@\n", [self.be now], [args componentsJoinedByString:@" "]];
    [_lock lock];
    [_sentLog writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
    [_lock unlock];
}

- (NSString *)panel:(NSArray<NSString *> *)args {
    panel_allowed(args);
    [self logPanel:args];
    return [self.be panelRun:args];
}

- (BOOL)panelStart:(NSArray<NSString *> *)args {
    panel_allowed(args);
    [self logPanel:args];
    return [self.be panelStart:args];
}

- (NSString *)panelStop:(int *)status { return [self.be panelStop:status]; }

/* The panel's status: each "  Field : value" line. */
- (NSDictionary<NSString *, NSString *> *)boxStatus {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSString *line in [[self panel:@[ @"status" ]] ?: @"" componentsSeparatedByString:@"\n"]) {
        NSRange c = [line rangeOfString:@" : "];
        if (c.location == NSNotFound) c = [line rangeOfString:@": "];
        if (c.location == NSNotFound) continue;
        NSString *f = [[line substringToIndex:c.location] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        NSString *v = [[line substringFromIndex:NSMaxRange(c)] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
        if (f.length && !d[f]) d[f] = v;
    }
    return d;
}

/* ---- The tester ---- */

/* The first prompt of a guided group is its gate (docs/TEST-DESIGN.md, goal 2): an answer, or a change seen,
   means the tester is there. A change the kit watches for waits up to the gate wait then; if nothing comes,
   nobody is at the mixer, and every guided step from there on is skipped with that reason (kit_run_all). */
/* The steps at the mixer are timed from the first change the tester makes, not from the first prompt, so the wait
   for someone to get there is in neither: the first prompt of a step for the tester (at_box_prompt), and the
   first answer or change seen after one (at_box_start), each once a run, in seconds since the run started. */
- (void)markTester:(NSString *)mark {
    if (self.forTester && !self.scratch[mark]) self.scratch[mark] = @([self.be now] - self.runStart);
}

- (NSString *)ask:(NSString *)key en:(NSString *)en es:(NSString *)es kind:(KitAskKind)kind {
    [self markTester:@"at_box_prompt"];
    NSString *a = [self.be ask:key text:kit_l(en, es) kind:kind];
    if (a) [self markTester:@"at_box_start"];
    self.awaitingTester = nil;
    return a;
}

- (BOOL)waitFor:(NSString *)key en:(NSString *)en es:(NSString *)es until:(BOOL (^)(void))cond timeout:(double)s {
    NSString *group = self.awaitingTester;
    double t = group ? MAX(s, kit_gate_wait()) : s, t0 = [self.be now];
    [self markTester:@"at_box_prompt"];
    BOOL ok = [self.be waitFor:key text:kit_l(en, es) until:cond timeout:t];
    if (ok) [self markTester:@"at_box_start"];
    if (group && !ok && [self.be now] - t0 >= t - 1)
        self.nobody = kit_subst(kit_text_en(self.box, KT_NOBODY), @{ @"seconds": [NSString stringWithFormat:@"%.0f", t], @"group": group, @"key": key });
    self.awaitingTester = nil;
    return ok;
}

- (void)sayEn:(NSString *)en es:(NSString *)es { [self.be say:kit_l(en, es)]; g_lastWasResult = NO; }

/* ---- Files ---- */

/* What a run against the driver's simulator says in every file and record; against a replay of another run's
   results, both words. ingest.py refuses either, and a replay always. */
static NSString *const kSimulatedStamp = @"SIMULATED: a debug driver's simulated mixer (sixtysim) stood in for the mixer; "
                                          "nothing here was measured (docs/SIMULATOR.md)";
static NSString *const kReplayStamp = @"SIMULATED REPLAY: a debug driver's simulated mixer replayed another run's results "
                                       "(sixtysim replay); nothing here was measured, and none of it is a tester's results "
                                       "(docs/SIMULATOR.md)";

- (NSString *)stamp { return self.replayMixer ? kReplayStamp : kSimulatedStamp; }

/* A file's path in the folder, stamped in a run against the driver's simulator: every file but the results
   and the summary takes SIMULATED- before its name, or SIMULATED-REPLAY- against a replay. */
- (NSString *)stamped:(NSString *)name {
    if (!self.simulatedMixer || [name isEqual:@"results.json"] || [name isEqual:@"summary.txt"] ||
        [name.lastPathComponent hasPrefix:@"SIMULATED-"]) return name;
    NSString *dir = name.stringByDeletingLastPathComponent;
    NSString *file = [(self.replayMixer ? @"SIMULATED-REPLAY-" : @"SIMULATED-") stringByAppendingString:name.lastPathComponent];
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
    if (![name isEqual:was] && ![was hasSuffix:@".json"]) text = [NSString stringWithFormat:@"# %@\n%@", [self stamp], text];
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
        return [self writeText:[NSString stringWithFormat:@"{\n  \"SIMULATED\" : \"%@\",\n  \"capture\" : %@\n}\n", [self stamp], json_text(obj)] name:name];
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
        NSMutableData *cmt = [[[self stamp] dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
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

static NSString *steps_for(const KitBox *b, const char *qid) {
    NSMutableArray *keys = [NSMutableArray array];
    for (size_t i = 0; i < b->nSteps; i++) {
        NSArray *ids = [@(b->steps[i].ids) componentsSeparatedByString:@","];
        if ([ids containsObject:@(qid)]) [keys addObject:@(b->steps[i].key)];
    }
    return [keys componentsJoinedByString:@","];
}

NSDictionary *kit_records(KitRun *k) {
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (size_t i = 0; i < k.box->nQuestions; i++) {
        const KitQuestion *q = &k.box->questions[i];
        NSString *qid = @(q->id);
        NSMutableDictionary *r = [@{ @"id": qid, @"kind": [NSString stringWithFormat:@"%c", q->kind],
                                     @"value": [NSNull null], @"evidence": @[], @"notes": @"", @"parts": @{} } mutableCopy];
        NSString *steps = steps_for(k.box, q->id);
        r[@"steps"] = steps.length ? [steps componentsSeparatedByString:@","] : @[];
        NSDictionary *parts = k.parts[qid];
        /* Unsafe and none questions are never asked; nor a special one no step asks (a setup the kit doesn't ask for), nor
           one no step asks whose row says why (an SL box's guided question that needs the loopback cable). */
        if (q->kind == 'u' || q->kind == 'n' || (!steps.length && (q->kind == 's' || q->reason))) {
            r[@"status"] = @"not-asked";
            r[@"notes"] = [NSString stringWithFormat:@"not asked: %s", q->reason ?: "a special setup the kit doesn't ask for"];
        } else if (!(q->models & k.model->bit)) {
            r[@"status"] = @"not-asked";
            r[@"notes"] = [NSString stringWithFormat:@"not asked: applies to %@ only", kit_models_text(k.box, q->models)];
        } else if (!parts.count) {
            r[@"status"] = @"skipped";
            r[@"notes"] = k.scratch[@"only"] ? @"not in this run, which did only what the run before it left out"
                                             : @"not reached: the step that answers it didn't run";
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
        if (k.simulatedMixer) r[@"notes"] = [r[@"notes"] length] ? [NSString stringWithFormat:@"%@\n%@", [k stamp], r[@"notes"]] : [k stamp];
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
    /* Once the driver's simulator is seen, the whole run is stamped (the config says so too); a replay, both ways. */
    if ([self.be simulatedMixer]) self.simulatedMixer = YES;
    if ([self.be replayMixer]) self.simulatedMixer = self.replayMixer = YES;
    if (self.simulatedMixer) self.config[@"simulator"] = [self stamp];
    NSDictionary *records = kit_records(self);
    NSMutableArray *steps = [NSMutableArray array];
    for (size_t i = 0; i < self.box->nSteps; i++) {
        const KitStep *st = &self.box->steps[i];
        NSString *key = @(st->key);
        NSDictionary *s = self.stepState[key];
        NSString *status = !(st->models & self.model->bit) ? @"not-applicable" : s ? s[@"status"] : @"not-run";
        [steps addObject:@{ @"key": key, @"section": @(st->section), @"status": status,
                            @"seconds": s[@"seconds"] ?: @0 }];
    }
    NSMutableDictionary *results = [@{
        @"schema": @"rane-sixty-kit-results", @"schema_version": @(KIT_SCHEMA_VERSION),
        @"simulated": @((BOOL)([self.be isSimulation] || self.simulatedMixer)), @"config": self.config, @"validation": self.validation,
        @"records": records, @"steps": steps, @"files": folder_files(self.outDir),
    } mutableCopy];
    /* The run's times (tools/timings.sh reads them), each to a tenth of a second: the whole run so far, from its start
       (a break between sessions included); the time at the mixer, from the first change the tester makes in a step for
       them to the end of the last such step; when the first of those steps' prompts came, in seconds since the run
       started; and the wait from that prompt to that change, someone getting to the mixer, which is in neither. */
    double runSecs = -1, atBoxSecs = -1;
    NSNumber *prompt = self.scratch[@"at_box_prompt"], *start = self.scratch[@"at_box_start"], *end = self.scratch[@"at_box_end"];
    if (self.scratch[@"run_started"]) results[@"run_seconds"] = @(runSecs = round(([self.be now] - self.runStart) * 10) / 10);
    if (start && end) results[@"at_box_seconds"] = @(atBoxSecs = round((end.doubleValue - start.doubleValue) * 10) / 10);
    if (prompt) results[@"at_box_prompt_seconds"] = @(round(prompt.doubleValue * 10) / 10);
    if (prompt && start) results[@"at_box_wait_seconds"] = @(round((start.doubleValue - prompt.doubleValue) * 10) / 10);
    /* Where the tester heard of the project (ask_heard). */
    NSString *heard = self.scratch[@"heard"];
    if (heard.length) results[@"heard_about"] = heard;
    [self writeJSON:results name:@"results.json"];

    /* summary.txt: the same, for a person to read before attaching the zip. */
    NSMutableString *t = [NSMutableString string];
    [t appendFormat:@"%@%@\n\n", kit_text_en(self.box, KT_SUMMARY_TITLE), self.simulatedMixer ? [NSString stringWithFormat:@" (%@)", [self stamp]] :
                                   [self.be isSimulation] ? [NSString stringWithFormat:@" (%@)", kit_text_en(self.box, KT_SIMULATED_NOTE)] : @""];
    for (NSString *key in [self.config.allKeys sortedArrayUsingSelector:@selector(compare:)])
        [t appendFormat:@"  %-16@ %@\n", key, self.config[key]];
    /* The Time line, in the tester's language (docs/PHRASES.md, section 2): the whole run, and the time with the mixer. */
    if (runSecs >= 0 && atBoxSecs >= 0)
        [t appendFormat:@"\n%@\n", [NSString stringWithFormat:kit_l(@"Time: %.1f min in all; %.1f min of it with the %s.",
                                                                     @"Tiempo: %.1f min en total; %.1f min de ellos con el %s."),
                                                               runSecs / 60, atBoxSecs / 60, self.model->title]];
    else if (runSecs >= 0)
        [t appendFormat:@"\n%@\n", [NSString stringWithFormat:kit_l(@"Time: %.1f min in all.", @"Tiempo: %.1f min en total."), runSecs / 60]];
    [t appendString:@"\nChecks of what is built:\n"];
    for (NSDictionary *v in self.validation)
        [t appendFormat:@"  %-4@  %@%@%@\n", [v[@"result"] uppercaseString], v[@"name"], [v[@"detail"] length] ? @"  — " : @"", v[@"detail"]];
    [t appendString:@"\nQuestions (docs/OPEN-QUESTIONS.md):\n"];
    for (size_t i = 0; i < self.box->nQuestions; i++) {
        NSDictionary *r = records[@(self.box->questions[i].id)];
        NSString *note = [[r[@"notes"] componentsSeparatedByString:@"\n"] firstObject];
        [t appendFormat:@"  %-10s %-9@ %@\n", self.box->questions[i].id, r[@"status"], note ?: @""];
    }
    if (heard.length)
        [t appendFormat:@"\nHeard about the project: %@\n", heard];
    [t appendString:@"\nEverything here is in results.json and the captures folder: read them before you attach the zip.\n"];
    [self writeText:t name:@"summary.txt"];
}

/* ---- The phases and the plan ---- */

/* Each phase's tag (never translated: kittest and a watcher read it); its title is the box's (its table's phases). */
static const char *const kPhaseTags[KitNPhases] = {
    [KitPhaseStart] = "start", [KitPhaseAuto] = "auto", [KitPhaseMac] = "mac", [KitPhaseMixer] = "mixer",
    [KitPhasePhysical] = "phys", [KitPhaseFinish] = "finish",
};
static NSString *phase_title(const KitBox *b, KitPhase ph) { return kit_l(@(b->phases[ph].en), @(b->phases[ph].es)); }

static BOOL phase_guided(KitPhase p) { return p == KitPhaseMac || p == KitPhaseMixer || p == KitPhasePhysical; }
static BOOL applies(const KitStep *s, const KitModelName *m) { return (s->models & m->bit) != 0; }
static int step_wait(const KitStep *s, const KitModelName *m) {
    return s->wait && (!s->waitOnly || (s->waitOnly & m->bit)) ? s->wait : 0;
}
/* A time as docs/PHRASES.md section 2 gives it: minutes, rounded to the nearest; under 2 minutes, seconds. */
static NSString *minutes(int seconds) {
    return seconds < 120 ? [NSString stringWithFormat:@"%d s", seconds] : [NSString stringWithFormat:@"%d min", (seconds + 30) / 60];
}

/* A phase's steps for the model, as plan lines: "- <key> ~<time> wait=<n>s|none|auto <what the tester does>", each in the
   model's words (labels.m), for the USB port the Mac is on (0: not known yet). */
static void print_phase_plan(const KitModelName *m, int port, KitPhase ph, int *guided, int *guidedSecs, int *autoSecs, int *longest) {
    for (size_t i = 0; i < m->box->nSteps; i++) {
        const KitStep *s = &m->box->steps[i];
        if (s->phase != ph || !applies(s, m)) continue;
        if (s->kind == 'a' && !s->after && ph != KitPhaseFinish) { if (autoSecs) *autoSecs += step_secs(s); continue; }
        int w = step_wait(s, m);
        NSString *wait = s->kind == 'a' ? @"auto" : w ? [NSString stringWithFormat:@"wait=%ds", w] : @"wait=none";
        kit_print("     - %-22s ~%-7s %-10s %s\n", s->key, (s->est == KIT_UNTIMED ? kit_l(@"untimed", @"sin medir") : minutes(s->est)).UTF8String, wait.UTF8String,
                   kit_fill(m, port, 1, kit_l(@(s->planEn ?: s->en), @(s->planEs ?: s->es)), g_kit_es).UTF8String);
        if (s->kind == 'g') { if (guided) (*guided)++; if (guidedSecs) *guidedSecs += step_secs(s); }
        else if (autoSecs) *autoSecs += step_secs(s);
        if (longest && w > *longest) *longest = w;
    }
}

void kit_print_plan(const KitModelName *m) {
    int guided = 0, guidedSecs = 0, autoSecs = 0, longest = 0;
    kit_print("\n== [plan] %s\n", [NSString stringWithFormat:kit_l(@"The run, for the %s: what you will be asked to do, and when",
                                                                   @"La prueba, para el %s: lo que se te pedirá, y cuando"), m->title].UTF8String);
    const KitBox *b = m->box;
    kit_print("   %s\n", kit_text(b, KT_PLAN_LEGEND).UTF8String);
    for (KitPhase ph = 0; ph < KitNPhases; ph++) {
        if (ph == KitPhaseAuto) {
            int a = 0;
            for (size_t i = 0; i < b->nSteps; i++)
                if (b->steps[i].phase == KitPhaseAuto && applies(&b->steps[i], m)) a += step_secs(&b->steps[i]);
            autoSecs += a;
            kit_print("   [auto] %s (%s %s)\n", phase_title(b, ph).UTF8String, kit_l(@"about", @"unos").UTF8String,
                       minutes(a).UTF8String);
            continue;
        }
        /* A phase with no step for the model isn't listed. */
        BOOL any = NO;
        for (size_t i = 0; i < b->nSteps; i++) any |= b->steps[i].phase == ph && applies(&b->steps[i], m);
        if (!any) continue;
        kit_print("   [%s] %s%s\n", kPhaseTags[ph], phase_title(b, ph).UTF8String,
                   phase_guided(ph) ? [NSString stringWithFormat:kit_l(@" (its first step that watches for a change waits up to %.0f s)",
                                                                      @" (su primer paso que espera un cambio espera hasta %.0f s)"), kit_gate_wait()].UTF8String : "");
        print_phase_plan(m, 0, ph, &guided, &guidedSecs, &autoSecs, &longest);
    }
    /* Your time: none to give where no guided step has a time of its own (they are named below). */
    NSString *yours = guided && !guidedSecs ? kit_l(@"no time given for them", @"sin tiempo dado para ellos")
                                            : [NSString stringWithFormat:kit_l(@"about %@ of your time", @"unos %@ de tu tiempo"), minutes(guidedSecs)];
    kit_print("   %s\n", [NSString stringWithFormat:kit_l(@"In all: %d guided steps, %@; about %@ of automatic checks, all before the first guided "
                                                          "group except the measurements named above. The longest wait for you: %d s; a typed answer waits until you give it.",
                                                          @"En total: %d pasos guiados, %@; unos %@ de pruebas automáticas, todas antes del primer grupo "
                                                          "guiado salvo las medidas indicadas arriba. La espera más larga: %d s; una respuesta escrita espera hasta que la des."),
                                    guided, yours, minutes(autoSecs), longest].UTF8String);
    NSMutableArray<NSString *> *untimed = [NSMutableArray array];
    for (size_t i = 0; i < b->nSteps; i++) if (applies(&b->steps[i], m) && b->steps[i].est == KIT_UNTIMED) [untimed addObject:@(b->steps[i].key)];
    if (untimed.count) kit_print("   %s\n", [NSString stringWithFormat:kit_l(@"With no time of their own, so left out of those times: %@.", @"Sin tiempo propio, así que fuera de esos tiempos: %@."),
                                                                       [untimed componentsJoinedByString:@", "]].UTF8String);
    kit_print("== [plan] end\n");
    fflush(stdout);
}

/* The questions a step answers get a skipped part, why in the notes: nobody was at the mixer. */
static void skip_step(KitRun *k, const KitStep *s, NSString *why) {
    for (NSString *qid in [@(s->ids) componentsSeparatedByString:@","])
        if (qid.length) [k part:qid name:@(s->key) status:@"skipped" value:nil evidence:nil notes:why];
}

/* ---- The run, phase by phase ---- */

/* A step's result line, when its last line wasn't one: every step ends with one (docs/TEST-DESIGN.md, goal 8). From
   the checks it printed and the parts it recorded: FAIL if one failed; SKIP with the reason if it ran no check and
   every part was skipped or not asked; otherwise DONE, with its checks counted and each question by its worst
   status. */
static void print_step_result(NSArray<NSDictionary *> *parts, NSArray<NSString *> *checks) {
    g_lastWasResult = YES;
    NSArray *rank = @[ @"not-asked", @"skipped", @"answered", @"partial", @"failed" ];
    NSMutableArray *order = [NSMutableArray array];
    NSMutableDictionary *worst = [NSMutableDictionary dictionary];
    for (NSDictionary *p in parts) {
        NSString *q = p[@"qid"], *w = worst[q];
        if (!w) [order addObject:q];
        if (!w || [rank indexOfObject:p[@"status"]] > [rank indexOfObject:w]) worst[q] = p[@"status"];
    }
    NSMutableArray *groups = [NSMutableArray array];
    NSCountedSet *counted = [[NSCountedSet alloc] initWithArray:checks];
    if (checks.count) {
        NSMutableArray *c = [NSMutableArray array];
        for (NSString *m in @[ @"PASS", @"FAIL", @"SKIP" ])
            if ([counted countForObject:m]) [c addObject:[NSString stringWithFormat:@"%lu %@", (unsigned long)[counted countForObject:m],
                                                         [m isEqual:@"PASS"] ? @"passed" : [m isEqual:@"FAIL"] ? @"failed" : @"skipped"]];
        [groups addObject:[@"checks: " stringByAppendingString:[c componentsJoinedByString:@", "]]];
    }
    if (!order.count && !checks.count) { kit_print("    DONE  %s\n", kit_l(@"nothing to record", @"nada que registrar").UTF8String); return; }
    NSSet *quiet = [NSSet setWithArray:@[ @"skipped", @"not-asked" ]];
    BOOL allQuiet = order.count > 0 && !checks.count, failed = [counted countForObject:@"FAIL"] > 0;
    for (NSString *q in order) { allQuiet &= [quiet containsObject:worst[q]]; failed |= [worst[q] isEqual:@"failed"]; }
    if (allQuiet) {
        NSString *why = parts[0][@"notes"];
        for (NSString *pre in @[ @"not run: ", @"not asked: " ]) if ([why hasPrefix:pre]) why = [why substringFromIndex:pre.length];
        kit_print("    SKIP  %s\n", (why.length ? why : kit_l(@"skipped", @"saltado")).UTF8String);
        return;
    }
    for (NSString *st in @[ @"failed", @"partial", @"answered", @"skipped", @"not-asked" ]) {
        NSArray *qs = [order filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSString *q, NSDictionary *b) { return [worst[q] isEqual:st]; }]];
        if (qs.count) [groups addObject:[NSString stringWithFormat:@"%@: %@", st, [qs componentsJoinedByString:@", "]]];
    }
    kit_print("    %s  %s\n", failed ? "FAIL" : "DONE", [groups componentsJoinedByString:@"; "].UTF8String);
}

/* Steps not run, one after another for the same reason, are said once: their keys, then SKIP and the reason. */
static NSMutableArray<NSString *> *g_skipKeys;
static NSString *g_skipWhy, *g_skipTitle;
static void flush_skips(void) {
    if (!g_skipKeys.count) return;
    NSString *why = [g_skipWhy hasPrefix:@"not run: "] ? [g_skipWhy substringFromIndex:9] : g_skipWhy;
    if (g_skipKeys.count == 1) kit_print("\n-- [%s] %s\n", g_skipKeys[0].UTF8String, g_skipTitle.UTF8String);
    else kit_print("\n-- %s: %s\n", [NSString stringWithFormat:kit_l(@"%lu steps", @"%lu pasos"), (unsigned long)g_skipKeys.count].UTF8String,
                    [g_skipKeys componentsJoinedByString:@", "].UTF8String);
    kit_print("    SKIP  %s\n", why.UTF8String);
    fflush(stdout);
    g_lastWasResult = YES;
    [g_skipKeys removeAllObjects];
}
static void note_skip(NSString *key, NSString *title, NSString *why) {
    if (!g_skipKeys) g_skipKeys = [NSMutableArray array];
    if (g_skipKeys.count && ![why isEqual:g_skipWhy]) flush_skips();
    [g_skipKeys addObject:key];
    g_skipWhy = why;
    g_skipTitle = title;
}

/* The steps that need no driver (their rows' no_driver): what the Mac, the USB registry and the system log show, and the
   diagnostic. With no driver device for the box (noDriver), only these run. After a safety stop, the closing ones among
   them (closes_run) run: they need no box either. */
static BOOL needs_no_driver(const KitStep *s) { return s->noDriver; }
static BOOL closes_run(const KitStep *s) { return s->phase == KitPhaseFinish && needs_no_driver(s); }

/* The driver's device for the mixer, waited for up to KIT_WAIT_DRIVER: YES once it is there. */
static BOOL wait_driver(KitRun *k) {
    if ([k.be driverDevice:NULL]) return YES;
    [k sayEn:@(k.box->texts[KT_WAIT_DRIVER].en) es:@(k.box->texts[KT_WAIT_DRIVER].es)];
    for (double t0 = [k.be now]; [k.be now] - t0 < KIT_WAIT_DRIVER; ) {
        [k.be sleep:1.0];
        if ([k.be driverDevice:NULL]) return YES;
    }
    return NO;
}

/* ---- The microphone ---- */

/* The check that names macOS's refusal, in the results; and what the tester is told. */
static NSString *const kMicCheck = @"macOS lets the kit record (System Settings → Privacy & Security → Microphone)";

/* Whether the step's results come from the capture: always, or with the loopback cable in. */
static BOOL measures_capture(const KitStep *s) {
    return s->capture == KitCaptureAlways || (s->capture == KitCaptureCable && kit_leave_out(@"listening"));
}

static NSString *const kMicUnanswered = @"not run: macOS's question about the microphone wasn't answered, so no stream can start";

void kit_microphone(KitRun *k, NSString *step) {
    if (k.micAsked || k.noDriver) return;
    NSString *before = [k.be microphoneStatus];
    if (![before isEqual:@"undecided"]) { k.config[@"microphone"] = before; return; }
    k.micAsked = YES;
    /* macOS asks as a stream starts. One it gave up on is started again, so that its question is there for as long as the
       kit waits. */
    double t0 = [k.be now];
    BOOL answered = NO;
    if (!k.nobody) {
        [k.be askMicrophone];
        __weak KitRun *w = k;
        answered = [k waitFor:[step stringByAppendingString:@".microphone"]
                           en:@"When macOS asks about the microphone, click Allow (or OK): macOS treats the mixer's input as one."
                           es:@"Cuando macOS pregunte por el micrófono, haz clic en Permitir (u OK): macOS trata la entrada del mezclador como uno."
                        until:^BOOL {
                            if (![[w.be microphoneStatus] isEqual:@"undecided"]) return YES;
                            [w.be askMicrophone];
                            return NO;
                        } timeout:kit_gate_wait()];
    }
    k.config[@"microphone"] = [k.be microphoneStatus];
    k.config[@"microphone_question"] = @{ @"answered": @(answered), @"seconds": @(round(([k.be now] - t0) * 10) / 10) };
    if (!answered) {
        [k.validation addObject:@{ @"name": kMicCheck, @"result": @"fail",
                                   @"detail": [[kMicUnanswered substringFromIndex:9] stringByAppendingString:@"; the steps that need one were skipped"] }];
        [k sayEn:@"macOS's question about the microphone wasn't answered, so the steps that need audio from the mixer are skipped. To include them, answer "
                  "it, or turn on Terminal in System Settings → Privacy & Security → Microphone, quit Terminal, and run the kit again: it carries on where it was."
              es:@"No se ha contestado a la pregunta de macOS sobre el micrófono, así que se saltan los pasos que necesitan audio del mezclador. Para incluirlos, "
                  "contéstala, o activa Terminal en Ajustes del Sistema → Privacidad y seguridad → Micrófono, cierra Terminal y vuelve a ejecutar el kit: sigue donde estaba."];
    }
    [k save];
}

/* AudioDeviceStart's own timeout is Mach's (mach/message.h, MACH_RCV_TIMED_OUT): coreaudiod didn't answer. An unanswered
   question about the microphone gives it [measured: this kit run with nobody to answer, 2026-12-04: macOS's log has the
   question and no answer]. */
NSString *kit_start_error(int e) {
    if (e == 0x10004003)
        return @"IO didn't start: CoreAudio gave no answer in time (error 268451843, 0x10004003), as when macOS is waiting for its question about the microphone to be answered";
    return [NSString stringWithFormat:@"IO didn't start (error %d, 0x%08x)", e, (unsigned)e];
}

/* Whether macOS has refused the kit the microphone, asked of the backend until it says so (macOS asks at the first
   capture, so a refusal can come in the middle of a run): the reason every step that measures the capture is skipped
   from then on, or nil. The first time, the tester is told how to put it right (the steps skipped for it aren't done,
   so a run carried on after that does them), and the config and a check say so. */
NSString *kit_mic_refused(KitRun *k) {
    if (k.micRefused) return k.micRefused;
    NSString *why = [k.be microphoneRefusal];
    /* Asked, and still not answered: the same for the steps, for as long as that lasts. */
    if (!why && k.micAsked && [[k.be microphoneStatus] isEqual:@"undecided"]) return kMicUnanswered;
    if (!why) return nil;
    k.micRefused = [@"not run: " stringByAppendingString:why];
    k.config[@"microphone"] = @"refused";
    [k.validation addObject:@{ @"name": kMicCheck, @"result": @"fail",
                               @"detail": [why stringByAppendingString:@"; the steps that measure a recording were skipped"] }];
    flush_skips();
    [k sayEn:@"\nmacOS has refused the microphone to the app running the kit, so everything it records is silence: the steps that measure a recording are "
              "skipped. To include them, turn on Terminal in System Settings → Privacy & Security → Microphone, quit Terminal, and run the kit again: it "
              "carries on where it was."
          es:@"\nmacOS ha negado el micrófono a la app que ejecuta el kit, así que todo lo que graba es silencio: se saltan los pasos que miden una "
              "grabación. Para incluirlos, activa Terminal en Ajustes del Sistema → Privacidad y seguridad → Micrófono, cierra Terminal y vuelve a "
              "ejecutar el kit: sigue donde estaba."];
    [k save];
    return k.micRefused;
}

/* ---- Serato DJ Pro's deck numbering ---- */

/* With four decks, Serato DJ Pro numbers them as the user sets it, (a) 1-2 the leftmost pair of channels and 3-4 the
   rightmost, or (b) 1-2 the centre pair and 3-4 the outer pair (docs/SIXTY-MIXERS.md, "Serato's deck numbers are a user setting"):
   its descriptions offer the setting (allow_channel_setup) for the four-deck boxes alone, the Sixty-Four,
   Sixty-Eight and SL 4 [read: Serato DJ Pro 2.5.5's device descriptions]. A tester's answers about Serato's decks are
   read through it, and a prompt names the channels by their place, never by a Serato deck number alone. */
NSString *kit_serato_numbering(KitRun *k, NSString *key, int decks, BOOL ofMixer, NSString *fixed) {
    if (k.config[@"serato_deck_numbering"]) return k.config[@"serato_deck_numbering"];
    /* Nothing to choose: recorded as the caller says why. */
    if (decks != 4) return k.config[@"serato_deck_numbering"] = fixed;
    /* The setting, in the words the tester's Serato and their channels give it. */
    NSString *n = [k ask:key en:[NSString stringWithFormat:@"Which deck numbering is Serato set to? Type a (decks 1-2 on the leftmost pair of %@, 3-4 on the rightmost), "
                                  "b (1-2 on the centre pair, 3-4 on the outer pair), or ? if you don't know.", ofMixer ? @"your mixer's channels" : @"channels"]
                      es:[NSString stringWithFormat:@"¿Qué numeración de decks usa Serato? Escribe a (decks 1-2 en el par de canales de la izquierda%@, 3-4 en el de la derecha), "
                                  "b (1-2 en el par central, 3-4 en el par exterior), o ? si no lo sabes.", ofMixer ? @" de tu mezclador" : @""] kind:KitAskText];
    n = n.lowercaseString;
    return k.config[@"serato_deck_numbering"] = [n hasPrefix:@"a"] ? @"a: decks 1-2 leftmost pair, 3-4 rightmost pair"
                                              : [n hasPrefix:@"b"] ? @"b: decks 1-2 centre pair, 3-4 outer pair" : @"don't know";
}

NSString *kit_serato_pair(KitRun *k, int first, BOOL ofMixer, BOOL es, BOOL record) {
    NSString *n = k.config[@"serato_deck_numbering"];
    BOOL a = [n hasPrefix:@"a:"], b = [n hasPrefix:@"b:"], low = first < 3;
    if (!a && !b && ![n isEqual:@"don't know"]) return nil;
    /* The pair's place, and whose channels they are: in English, "of channels" ... */
    NSString *whose = !ofMixer ? @"channels" : record ? @"the mixer's channels" : @"your mixer's channels";
    NSString *en = a ? [NSString stringWithFormat:@"the %@ pair of %@", low ? @"leftmost" : @"rightmost", whose]
                 : b ? [NSString stringWithFormat:@"the %@ pair of %@", low ? @"centre" : @"outer", whose]
                     : [NSString stringWithFormat:@"the %@ pair of %@, as Serato is set", low ? @"leftmost or the centre" : @"rightmost or the outer", whose];
    if (record || !es) return en;
    /* ... and in Spanish, "de canales", with "de tu mezclador" where they are the mixer's. */
    NSString *de = ofMixer ? @" de tu mezclador" : @"";
    return a ? [NSString stringWithFormat:@"el par de canales de la %@%@", low ? @"izquierda" : @"derecha", de]
         : b ? [NSString stringWithFormat:@"el par %@ de canales%@", low ? @"central" : @"exterior", de]
             : [NSString stringWithFormat:@"el par de canales de la %@%@, según cómo esté Serato", low ? @"izquierda o el central" : @"derecha o el exterior", de];
}

/* A step that measures the capture, during which macOS refused the microphone: what it recorded came from silence, so
   each part it recorded is skipped and each check it made, with the reason, and it says so last. */
static void set_aside(KitRun *k, NSArray<NSDictionary *> *parts, NSArray<NSString *> *checks) {
    NSString *why = kit_mic_refused(k);
    for (NSDictionary *p in parts)
        k.parts[p[@"qid"]][p[@"name"]] = @{ @"status": @"skipped", @"value": [NSNull null], @"evidence": @[], @"notes": why };
    for (NSUInteger i = 0; i < k.validation.count; i++)
        if ([checks containsObject:k.validation[i][@"name"]])
            k.validation[i] = @{ @"name": k.validation[i][@"name"], @"result": @"skip", @"detail": why };
    kit_print("    SKIP  %s; what this step recorded is set aside\n", [why substringFromIndex:9].UTF8String);
    fflush(stdout);
}

/* The driver's log, scrubbed, into the results, for a run that ends before the whole run's analysis writes it
   (step_end_analysis): the reason the driver had no device is most likely there. */
static void write_driver_log(KitRun *k) {
    if ([[NSFileManager defaultManager] fileExistsAtPath:[k.outDir stringByAppendingPathComponent:@"driver-log.txt"]]) return;
    [k writeText:[k.be driverLogSince:-1800] name:@"driver-log.txt"];
}

/* The steps for the tester, which a run of only what an earlier one left out (scratch only) takes from that run; every
   other step runs again, as they need what it finds and take about a minute. */
static BOOL for_tester(const KitStep *s) { return s->phase != KitPhaseStart && (s->kind == 'g' || s->after); }
static BOOL left_out_here(KitRun *k, const KitStep *s) {
    NSArray *only = k.scratch[@"only"];
    return only && for_tester(s) && ![only containsObject:@(s->key)];
}

/* What this run asked of the tester and didn't get, by step key: the steps not run, and those with a part skipped. With one
   of Serato's, opening and quitting it too; with the loopback's set-up, what measures it. */
static NSArray<NSString *> *steps_left(KitRun *k) {
    NSMutableSet *left = [NSMutableSet set];
    BOOL serato = NO;
    for (size_t i = 0; i < k.box->nSteps; i++) {
        const KitStep *s = &k.box->steps[i];
        NSString *key = @(s->key);
        if (!applies(s, k.model) || !for_tester(s) || left_out_here(k, s) || (k.simulatedMixer && s->simSkip)) continue;
        if (k.stepState[key] && ![k.stepState[key][@"skipped"] boolValue]) continue;
        [left addObject:key];
        serato |= [key hasPrefix:@"serato."];
    }
    NSMutableArray *out = [NSMutableArray array];
    for (size_t i = 0; i < k.box->nSteps; i++) {
        const KitStep *s = &k.box->steps[i];
        NSString *key = @(s->key);
        if (applies(s, k.model) && ([left containsObject:key] || (serato && ([key isEqual:@"serato.open"] || [key isEqual:@"serato.quit"])) || (s->after && [left containsObject:@(s->after)])))
            [out addObject:key];
    }
    return out;
}

/* Where the tester heard of the project: not a test, so no result and no question of docs/OPEN-QUESTIONS.md. Asked once,
   after every test and before the offer to uninstall; not in a run that ended early, with nobody there or no driver
   device, that does only what an earlier one left out, or that is a maintainer's (validate's, by its leave-out file, or against
   the driver's simulator). The answer is kept as typed, less the characters that would break its line, and up to KIT_HEARD_MAX
   characters of it. */
#define KIT_HEARD_MAX 300
static void ask_heard(KitRun *k) {
    if (kit_leave_out(@"heard") || k.scratch[@"heard"] || k.scratch[@"only"] || k.stopped || k.nobody || k.noDriver || k.simulatedMixer) return;
    kit_print("\n");
    NSString *a = [k ask:@"end.heard" en:@"Optional: where did you hear about this project? Type your answer, or press Return to skip."
                      es:@"Opcional: ¿dónde oíste hablar de este proyecto? Escribe tu respuesta, o pulsa Retorno para saltarla." kind:KitAskOptional];
    NSMutableCharacterSet *breaks = [NSMutableCharacterSet controlCharacterSet];
    [breaks formUnionWithCharacterSet:[NSCharacterSet newlineCharacterSet]];
    a = [[a componentsSeparatedByCharactersInSet:breaks] componentsJoinedByString:@""];
    a = [a stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
    if (a.length > KIT_HEARD_MAX)
        a = [[a substringWithRange:[a rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, KIT_HEARD_MAX)]] stringByAppendingString:@"..."];
    k.scratch[@"heard"] = a ?: @"";
    [k save];
}

NSString *kit_steps_named(const KitBox *b, NSArray *keys) {
    NSMutableArray *names = [NSMutableArray array];
    for (size_t i = 0; i < b->nSteps; i++) {
        const KitStep *s = &b->steps[i];
        if ([keys containsObject:@(s->key)] && !s->after && strcmp(s->key, "serato.open") && strcmp(s->key, "serato.quit")) [names addObject:kit_l(@(s->en), @(s->es))];
    }
    return [names componentsJoinedByString:@"; "];
}

NSString *kit_run_all(KitRun *k) {
    /* Against the driver's simulator: stamped from the first file on; against a replay, both ways. */
    k.simulatedMixer = k.simulatedMixer || [k.be simulatedMixer];
    k.replayMixer = k.replayMixer || [k.be replayMixer];
    [[NSFileManager defaultManager] createDirectoryAtPath:k.outDir withIntermediateDirectories:YES attributes:nil error:nil];
    /* When the run started, on this session's clock: the wall clock's start of the first session, kept for a
       resume, against this session's. */
    double wall = [[NSDate date] timeIntervalSince1970];
    if (!k.scratch[@"run_started"]) k.scratch[@"run_started"] = @(wall);
    k.runStart = [k.be now] - (wall - [k.scratch[@"run_started"] doubleValue]);
    /* Carrying on after a safety stop: the stop, and the closing steps it ran, are undone, so the closing steps run
       again at the end of this session, with everything it adds. */
    if (k.scratch[@"stopped"]) {
        [k.scratch removeObjectForKey:@"stopped"];
        for (size_t i = 0; i < k.box->nSteps; i++) if (closes_run(&k.box->steps[i])) [k.stepState removeObjectForKey:@(k.box->steps[i].key)];
        [k.validation filterUsingPredicate:[NSPredicate predicateWithFormat:@"NOT (name IN %@)", @[ KIT_CHECK_MIXER(k), KIT_CHECK_DRIVER(k) ]]];
        [[NSFileManager defaultManager] removeItemAtPath:[k.outDir stringByAppendingPathComponent:@"driver-log.txt"] error:nil];
    }
    [k openLogs];
    [k.be startDriverLog:[k.outDir stringByAppendingPathComponent:@".driver-log-stream.txt"]];
    [k startListening];
    k.usbSince = [k.be now];
    for (KitPhase ph = 0; ph < KitNPhases; ph++) {
        /* This phase's steps for the model, not done in an earlier session of this run; after a safety stop, only the
           closing steps that need no mixer. */
        NSMutableArray<NSValue *> *todo = [NSMutableArray array];
        for (size_t i = 0; i < k.box->nSteps; i++) {
            const KitStep *s = &k.box->steps[i];
            if (s->phase == ph && applies(s, k.model) && !k.stepState[@(s->key)] && !left_out_here(k, s) && (!k.stopped || closes_run(s)))
                [todo addObject:[NSValue valueWithPointer:s]];
        }
        if (!todo.count) continue;
        flush_skips();
        NSString *title = phase_title(k.box, ph);
        if (ph == KitPhaseAuto) {
            int a = 0;
            for (NSValue *v in todo) a += step_secs(v.pointerValue);
            title = [NSString stringWithFormat:@"%@ (%@ %@)", title, kit_l(@"about", @"unos"), minutes(a)];
        }
        kit_print("\n=== [%s] %s\n", kPhaseTags[ph], title.UTF8String);
        fflush(stdout);
        /* No gate and no list (docs/TEST-DESIGN.md, goal 2): the group's first prompt is its gate. */
        if (phase_guided(ph) && !k.nobody) k.awaitingTester = @(kPhaseTags[ph]);
        for (NSValue *v in todo) {
            const KitStep *s = v.pointerValue;
            if (k.stopped && !closes_run(s)) continue;
            if (!strcmp(s->key, "end.uninstall")) ask_heard(k);
            NSString *key = @(s->key);
            /* Against a debug driver's simulated mixer, a step its row says can't test anything there isn't run, saying
               why (its row's against_simulator: no USB device to unplug, a driver an install would replace, a panel to
               read). */
            NSString *simSkip = k.simulatedMixer && s->simSkip ? @(s->simSkip) : nil;
            /* A safety stop: nothing more that needs the mixer runs without one running its firmware, alone. The closing
               steps that need no mixer still run, and the zip is made, so the tester has a file to attach. */
            NSString *why = k.stopped ? nil : [k usbProblem];
            if (why) {
                flush_skips();
                kit_print("\n%s\n", why.UTF8String);
                [k sayEn:@"The kit has stopped. It saves what it has found, with the diagnostic and the driver's log, in a zip to attach to your report."
                      es:@"El kit se ha detenido. Guarda lo encontrado, con el diagnóstico y el registro del driver, en un zip para adjuntar a tu informe."];
                k.stopped = YES;
                k.scratch[@"stopped"] = [k scrub:why];
                [k check:KIT_CHECK_MIXER(k) result:@"fail" detail:[k scrub:why]];
                [k save];
                if (!closes_run(s)) continue;
            }
            /* No driver device for the mixer: waited for once, then every step that needs the driver is skipped. */
            if (!k.stopped && !k.noDriver && !wait_driver(k)) {
                k.noDriver = kit_text_en(k.box, KT_NO_DRIVER_WHY);
                [k sayEn:@(k.box->texts[KT_NO_DRIVER].en) es:@(k.box->texts[KT_NO_DRIVER].es)];
                [k check:KIT_CHECK_DRIVER(k) result:@"fail"
                  detail:kit_subst(kit_text_en(k.box, KT_NO_DRIVER_DETAIL), @{ @"seconds": [NSString stringWithFormat:@"%.0f", KIT_WAIT_DRIVER] })];
                [k save];
            }
            /* Nobody at the mixer: a guided step, or one that measures a guided setup, is skipped; and with no driver,
               every step that needs it. */
            NSString *skip = simSkip;
            if (!skip && k.nobody && (s->kind == 'g' || s->after)) skip = k.nobody;
            if (!skip && k.noDriver && !needs_no_driver(s)) skip = k.noDriver;
            /* macOS refusing the microphone: a step that measures the capture would measure silence. */
            if (!skip && measures_capture(s)) skip = kit_mic_refused(k);
            if (skip) {
                note_skip(key, kit_l(@(s->en), @(s->es)), skip);
                skip_step(k, s, skip);
                [k save];
                continue;
            }
            flush_skips();
            kit_print("\n-- [%s] %s\n", s->key, kit_l(@(s->en), @(s->es)).UTF8String);
            fflush(stdout);
            /* Run it; a step that fails is recorded and the run goes on. The steps for the tester (the guided phases'
               guided steps, and the ones that measure a guided setup) are the time at the mixer: from the first change
               the tester makes in one (markTester) to the last one's end, in seconds since the run started. */
            double t0 = [k.be now];
            BOOL forTester = phase_guided(ph) && (s->kind == 'g' || s->after);
            k.forTester = forTester;
            NSString *status = @"done";
            k.stepParts = [NSMutableArray array];
            k.stepChecks = [NSMutableArray array];
            k.stepCheckNames = [NSMutableArray array];
            g_lastWasResult = NO;
            @try {
                k.step = s;
                g_in_step = YES;
                kit_check_stop();
                /* A step that measures the capture, with macOS's question not asked yet: asked now, and with no answer the step
                   has nothing to measure. */
                if (measures_capture(s)) kit_microphone(k, key);
                if (measures_capture(s) && kit_mic_refused(k)) skip_step(k, s, kit_mic_refused(k));
                else s->run(k);
                g_in_step = NO;
            } @catch (NSException *e) {
                g_in_step = NO;
                /* The tester ended the run: this step is left undone, for a run carried on later, and only the closing steps
                   that need no mixer are still to run, as after a safety stop. */
                if ([e.name isEqual:KitStopped]) {
                    [k.be audioStop];
                    [k sayEn:@"\nEnding the run: the kit saves what it has found, with the diagnostic and the driver's log, in a zip to attach to your report. It can "
                              "take up to about 2 minutes. Press Ctrl-C again to end it now, without the zip."
                          es:@"\nTerminando la prueba: el kit guarda lo encontrado, con el diagnóstico y el registro del driver, en un zip para adjuntar a tu "
                              "informe. Puede tardar hasta unos 2 minutos. Pulsa Ctrl-C otra vez para terminar ya, sin el zip."];
                    [k resultLine:@"SKIP" text:kit_l(@"the run was ended here", @"la prueba se ha terminado aquí")];
                    k.stopped = YES;
                    k.scratch[@"stopped"] = @"the tester ended the run";
                    k.stepParts = nil;
                    k.stepChecks = nil;
                    k.stepCheckNames = nil;
                    k.step = NULL;
                    k.forTester = NO;
                    [k save];
                    continue;
                }
                status = @"failed";
                for (NSString *qid in [@(s->ids) componentsSeparatedByString:@","])
                    if (qid.length) [k part:qid name:@"error" status:@"failed" value:nil evidence:nil
                                      notes:[NSString stringWithFormat:@"%@ failed: %@", key, e.reason]];
                [k resultLine:@"FAIL" text:[NSString stringWithFormat:kit_l(@"the step failed (%@); going on", @"el paso fallo (%@); se sigue"), e.reason]];
            }
            /* macOS refused the microphone while it ran (its prompt, at the first capture): its results are set aside,
               saying so as its result line. */
            BOOL aside = measures_capture(s) && kit_mic_refused(k), skipped = aside;
            for (NSDictionary *p in k.stepParts) skipped |= [p[@"status"] isEqual:@"skipped"];
            if (aside) set_aside(k, k.stepParts, k.stepCheckNames);
            else if (!g_lastWasResult) print_step_result(k.stepParts, k.stepChecks);
            k.stepParts = nil;
            k.stepChecks = nil;
            k.stepCheckNames = nil;
            k.step = NULL;
            k.stepState[key] = @{ @"status": status, @"seconds": @(round(([k.be now] - t0) * 10) / 10), @"skipped": @(skipped) };
            k.forTester = NO;
            if (forTester && k.scratch[@"at_box_start"]) k.scratch[@"at_box_end"] = @([k.be now] - k.runStart);
            [k save];
        }
    }
    flush_skips();

    /* The results, then the zip beside the folder. */
    ask_heard(k);
    if (k.stopped || k.noDriver) write_driver_log(k);
    /* What the next run can do alone (sixtykit.m, results_folder); a run with no driver device has it all still to do. */
    k.scratch[@"left"] = k.noDriver ? @[] : steps_left(k);
    [k save];
    NSString *zip = [k.outDir stringByAppendingPathExtension:@"zip"];
    [[NSFileManager defaultManager] removeItemAtPath:zip error:nil];
    NSString *folder = k.outDir.lastPathComponent;
    return kit_run_program(@"/usr/bin/zip", @[ @"-qrX", zip, folder, @"-x", [folder stringByAppendingPathComponent:@".*"] ],
                           k.outDir.stringByDeletingLastPathComponent) ? zip : nil;
}

@end

uint16_t kit_preflight(id<KitBackend> be, const KitBox *b, NSString *dir) {
    /* Up to four rounds: each asks the tester to put right what the registry shows, and waits for it to change. */
    KitUSBState u = KitUSBNone;
    uint16_t pid = 0;
    for (int round = 0; round < 4; round++) {
        u = usb_state(b, [be usbDevices], &pid);
        if (u == KitUSBReady) return pid;
        if (u == KitUSBUpdater) break;
        KitUSBState was = u;
        BOOL (^changed)(void) = ^BOOL { return usb_state(b, [be usbDevices], NULL) != was; };
        if (u == KitUSBNone)
            [be waitFor:@"start.plug" text:kit_text(b, KT_PLUG) until:changed timeout:KIT_WAIT_PERSON];
        else if (u == KitUSBMany)
            [be waitFor:@"start.one" text:kit_text(b, KT_ONE) until:changed timeout:KIT_WAIT_PERSON];
        else
            [be waitFor:@"start.power" text:kit_text(b, KT_POWER)
                  until:^BOOL { return usb_state(b, [be usbDevices], NULL) == KitUSBReady; } timeout:KIT_WAIT_PERSON];
        if (!changed()) break;
    }
    /* It never came right: the diagnostic, to attach to an issue, so the tester still has a file to send. */
    u = usb_state(b, [be usbDevices], NULL);
    kit_print("\n%s\n", usb_why(b, u).UTF8String);
    /* Say what comes next: the diagnostic reads the Mac's log and USB, about 2 minutes on a 2010 MacBook Air [measured:
       121 and 122 s, 0.2.0]. */
    kit_print("%s\n", kit_l(@"Taking the diagnostic instead, to attach to an issue: up to about 2 minutes...",
                              @"Tomando el diagnóstico en su lugar, para adjuntarlo a un issue: hasta unos 2 minutos...").UTF8String);
    fflush(stdout);
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyy-MM-dd-HHmmss";
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    NSString *path = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"rane-%s-diagnostic-%@%@.txt", b->slug,
                                                          [be isSimulation] ? @"SIMULATED-" : @"", [f stringFromDate:[NSDate date]]]];
    NSString *d = [be diagnosticNow];
    if (!d.length || ![d writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil]) {
        kit_print("%s\n", [NSString stringWithFormat:kit_l(@"The diagnostic couldn't be taken: run Diagnostic-Capture.command, and attach the file it writes to your Desktop to a new issue at "
                                                             "https://github.com/%s/issues",
                                                             @"No se ha podido tomar el diagnóstico: ejecuta Diagnostic-Capture.command, y adjunta el archivo que deja en tu Escritorio a un "
                                                             "issue nuevo en https://github.com/%s/issues"), b->repo].UTF8String);
        return 0;
    }
    kit_print("%s\n", kit_subst(kit_text(b, KT_DIAG_SAVED), @{ @"path": kit_keep(path), @"repo": @(b->repo) }).UTF8String);
    fflush(stdout);
    [be reveal:path];
    return 0;
}
