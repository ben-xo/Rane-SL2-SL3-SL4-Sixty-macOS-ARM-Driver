// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * sixtykit — the Rane Sixty-series community test kit (docs/COMMUNITY-TESTING.md).
 *
 * It does two things in one run, phase by phase (COMMUNITY-TESTING.md, section 8: every automatic step first,
 * then the guided steps grouped by where the tester is, with no gate: each group's first prompt is one): it checks
 * what is built (as hwtest does), and it gathers what docs/OPEN-QUESTIONS.md still asks, one record per
 * question ID. It writes one folder, zipped on the Desktop (rane-sixty-results-<model>-<date>.zip): results.json
 * (docs/KIT-RESULTS.md), summary.txt, the captures and the driver's log.
 *
 *   sixtykit [--out DIR] [--level DBFS] [--fresh]      a run with the mixer attached
 *   sixtykit --simulate MODEL [--answers FILE] [--driver-simulator | --driver-replay] [--out DIR] [--fresh]
 *                                                      a run with everything simulated: no device is opened
 *   sixtykit --list-ids                                every question and the steps that answer it
 *   sixtykit --plan MODEL                              every step for the model, by phase (for maintainers and kittest)
 *   sixtykit --self-test                               the safety gate's checks
 *   sixtykit --probe                                   the driver's audio and MIDI devices, for sixtydiag
 *   sixtykit --help | --version
 *
 * It sends the mixer only the read-only queries sixtydump and sixtypanel make (0x01, 0x0a, 0x13, 0x45) and the
 * MIDI Serato DJ Pro 2.5.5 sends on every connect (the model's init_midi_string; on the Sixty-Four the
 * handshake request, with a random challenge): kit.m checks every send, and stops the kit on any other. It
 * plays test tones at -30 dBFS unless told lower or a little higher (--level, -60 to -20 dBFS). What the tester
 * reads is in English or Spanish, by the Mac's language; the results stay English.
 */
#import "kit.h"
#include <dlfcn.h>

#ifndef SIXTY_VERSION
#error "SIXTY_VERSION is set by the Makefile, from VERSION"
#endif

static void help(FILE *f) {
    fprintf(f,
        "sixtykit %s: the Rane Sixty-series community test kit (docs/COMMUNITY-TESTING.md)\n"
        "\n"
        "usage: sixtykit [--out DIR] [--level DBFS] [--fresh] [--leave-out FILE]\n"
        "       sixtykit --simulate MODEL [--answers FILE] [--out DIR] [--fresh] [--leave-out FILE]\n"
        "       sixtykit --plan MODEL | --list-ids | --self-test | --probe | --check-loopback |\n"
        "                --help | --version\n"
        "\n"
        "With a mixer attached, it checks the driver step by step and asks you to do a few things (plug and unplug,\n"
        "move controls, play a source), recording the answers to docs/OPEN-QUESTIONS.md by question ID. It runs\n"
        "every automatic check first, then the guided steps in groups (at the Mac, at the mixer, the physical\n"
        "steps). There is no gate: a group's first step that watches for a change waits up to SIXTYKIT_GATE_WAIT\n"
        "(default 900 s) for you to get there, and if nothing comes, the guided steps from there on are skipped.\n"
        "A typed answer waits until you give it (against a debug driver's simulated mixer, SIXTYKIT_ASK_WAIT\n"
        "seconds, if set: then no answer is taken as x).\n"
        "Each step can be skipped; a run can be stopped and started again, and carries on where it was. The\n"
        "driver's log is written to the results as the run goes. The results go to\n"
        "~/Desktop/rane-sixty-results-<model>-<date>/ and a zip of it beside it: read them, then attach the zip to\n"
        "your GitHub issue. Nothing private is kept: home paths become ~, and no user, host or serial is recorded.\n"
        "\n"
        "It sends the mixer only the read-only queries 0x01, 0x0a, 0x13 and 0x45, and the MIDI Serato DJ Pro 2.5.5\n"
        "sends on every connect; never a firmware write or a command marked unsafe. Test tones are quiet.\n"
        "\n"
        "  --out DIR        put the results folder in DIR (default: the Desktop; with --simulate, here)\n"
        "  --level DBFS     the test tone level, -60 to -20 (default -30)\n"
        "  --fresh          start a new run even if an unfinished one is in the folder\n"
        "  --simulate MODEL simulate the mixer (sixty-one, sixty-two, sixty-two-z, sixty-four, sixty-eight), the\n"
        "                   driver, CoreAudio, CoreMIDI and the tester; opens no device. The SL boxes' tables (sl2, sl3,\n"
        "                   sl4) simulate the same way, for make kittest\n"
        "  --leave-out FILE what a maintainer's validation does itself, one word a line: listening (the loopback\n"
        "                   cable is in, so a step that listens measures through it instead), serato, heard\n"
        "  --answers FILE   with --simulate: a JSON object of prompt keys and answers (\"x\" = can't do this;\n"
        "                   \"nobody\" on a prompt that watches for a change = nobody comes)\n"
        "  --driver-simulator\n"
        "                   with --simulate: stand in for a debug driver's simulated mixer too, whose runs are\n"
        "                   stamped SIMULATED throughout (for make kittest)\n"
        "  --driver-replay  with --simulate: stand in for that simulator replaying another run's results\n"
        "                   (sixtysim replay), whose runs are stamped SIMULATED REPLAY throughout (for make kittest)\n"
        "  --plan MODEL     every step for the model, by phase, with its rough time and wait (never printed in a run)\n"
        "  --list-ids       every question in docs/OPEN-QUESTIONS.md as the kit treats it, with its steps\n"
        "  --self-test      check the safety gate: what the kit may and may not send\n"
        "  --probe          print the driver's audio and MIDI devices (sends nothing to the mixer)\n"
        "  --check-loopback for hwtest: ask the mixer for its controls' state, and print the first setting the loopback\n"
        "                   needs that is wrong, with what to do (\"<what is wrong>|<what to do>\"), or nothing\n"
        "\n"
        "Exit status: 0 a run finished (its zip written) or a check passed; 1 a run stopped (no mixer, or one in its\n"
        "firmware updater) or a check failed; 2 bad arguments.\n", SIXTY_VERSION);
}

/* ---- --list-ids ---- */

/* Every question a box's step names is in its table: 0 if so, else 1 (each one said on stderr). */
static int list_ids_quiet(const KitBox *b) {
    int bad = 0;
    for (size_t s = 0; s < b->nSteps; s++)
        for (NSString *id in [@(b->steps[s].ids) componentsSeparatedByString:@","]) {
            if (!id.length) continue;
            BOOL known = NO;
            for (size_t i = 0; i < b->nQuestions; i++) if (!strcmp(b->questions[i].id, id.UTF8String)) known = YES;
            if (!known) { fprintf(stderr, "%s's step %s names %s, which isn't in the question table\n", b->key, b->steps[s].key, id.UTF8String); bad = 1; }
        }
    return bad;
}

/* The box with this key; NULL if none. */
static const KitBox *box_named(const char *key) {
    for (size_t i = 0; i < kKitNBoxes; i++) if (!strcmp(kKitBoxes[i].key, key)) return &kKitBoxes[i];
    return NULL;
}

static int list_ids(const KitBox *b) {
    for (size_t i = 0; i < b->nQuestions; i++) {
        const KitQuestion *q = &b->questions[i];
        NSMutableArray *steps = [NSMutableArray array];
        for (size_t s = 0; s < b->nSteps; s++)
            if ([[@(b->steps[s].ids) componentsSeparatedByString:@","] containsObject:@(q->id)]) [steps addObject:@(b->steps[s].key)];
        printf("%s\t%c\t%s\t%s\n", q->id, q->kind, steps.count ? [steps componentsJoinedByString:@","].UTF8String : "-",
               q->reason ? q->reason : "");
    }
    /* A step's ID the table doesn't have is a bug: say so. */
    return list_ids_quiet(b);
}

/* Every model key, for a message: "sixty-one, ..., sl4". */
static NSString *model_keys(void) {
    NSMutableArray *a = [NSMutableArray array];
    for (size_t b = 0; b < kKitNBoxes; b++) for (size_t i = 0; i < kKitBoxes[b].nModels; i++) [a addObject:@(kKitBoxes[b].models[i].key)];
    return [a componentsJoinedByString:@", "];
}

/* ---- --self-test: the safety gate ---- */

static int self_test(void) {
    int fails = 0;
    const RaneModel *m61 = sixty_model_for_pid(0x0011), *m64 = sixty_model_for_pid(0x0017), *m68 = sixty_model_for_pid(0x0004);
    uint8_t r[KIT_REPORT_LEN];
#define EXPECT(what, ...) do { if (!(__VA_ARGS__)) { printf("FAIL: %s\n", what); fails++; } } while (0)
    /* The queries are allowed, alone. */
    for (int op = 0; op < 256; op++) {
        memset(r, 0, sizeof r);
        r[0] = (uint8_t)op;
        BOOL ok = kit_hid_allowed(r, m68, NULL);
        BOOL want = op == 0x01 || op == 0x0a || op == 0x13 || op == 0x45;
        if (ok != want) { printf("FAIL: opcode 0x%02x %s\n", op, ok ? "allowed" : "refused"); fails++; }
    }
    /* Never the unsafe commands, whatever their arguments. */
    uint8_t unsafe[] = { 0x14, 0x15, 0x16, 0x17, 0x1a, 0x1b, 0x37, 0x42, 0x44, 0x4a, 0xf3, 0xf4, 0xf5 };
    for (size_t i = 0; i < sizeof unsafe; i++) {
        memset(r, 0, sizeof r);
        r[0] = unsafe[i];
        r[5] = 1;
        const char *what = [NSString stringWithFormat:@"0x%02x allowed", unsafe[i]].UTF8String;
        EXPECT(what, !kit_hid_allowed(r, m68, NULL));
    }
    memset(r, 0, sizeof r); r[0] = 0x01; r[9] = 1;
    EXPECT("a query with arguments allowed", !kit_hid_allowed(r, m68, NULL));
    /* Hidi: the init_midi_string and each of its messages, whole; nothing else, not half a sysex. */
    EXPECT("the Sixty-Eight's init_midi_string refused", kit_midi_allowed(m68->init_midi, m68->init_midi_len, m68, NULL));
    EXPECT("F0 17 04 F7 refused", kit_midi_allowed((const uint8_t[]){ 0xF0, 0x17, 0x04, 0xF7 }, 4, m61, NULL));
    EXPECT("F0 17 55 00 F7 refused (Sixty-One)", kit_midi_allowed((const uint8_t[]){ 0xF0, 0x17, 0x55, 0x00, 0xF7 }, 5, m61, NULL));
    EXPECT("B0 2E 7F allowed on the Sixty-One, whose string hasn't it", !kit_midi_allowed((const uint8_t[]){ 0xB0, 0x2E, 0x7F }, 3, m61, NULL));
    EXPECT("half a sysex (F0 17) allowed", !kit_midi_allowed((const uint8_t[]){ 0xF0, 0x17 }, 2, m61, NULL));
    EXPECT("half a sysex (04 F7) allowed", !kit_midi_allowed((const uint8_t[]){ 0x04, 0xF7 }, 2, m61, NULL));
    EXPECT("set control point allowed", !kit_midi_allowed((const uint8_t[]){ 0xF0, 0x17, 0x52, 0x01, 0xF7 }, 5, m68, NULL));
    EXPECT("a lamp note allowed", !kit_midi_allowed((const uint8_t[]){ 0x90, 0x5C, 0x7F }, 3, m68, NULL));
    EXPECT("beat clock allowed", !kit_midi_allowed((const uint8_t[]){ 0xF8 }, 1, m64, NULL));
    /* The handshake request's format, on the Sixty-Four only. */
    uint8_t hs[26] = { 0xF0, 0x00, 0x20, 0x7F, 0x01, 0x02, 0x01, 0x01, 0x42 };
    for (int i = 9; i < 25; i++) hs[i] = (uint8_t)(i & 0x0F);
    hs[25] = 0xF7;
    EXPECT("the handshake request refused on the Sixty-Four", kit_midi_allowed(hs, 26, m64, NULL));
    EXPECT("the handshake request allowed on the Sixty-Eight", !kit_midi_allowed(hs, 26, m68, NULL));
    hs[12] = 0x10;
    EXPECT("a handshake request with a byte past a nibble allowed", !kit_midi_allowed(hs, 26, m64, NULL));
    /* A Hidi report: its length and the bytes after it checked too. */
    memset(r, 0, sizeof r); r[0] = 0x41; r[5] = 4; memcpy(r + 6, (const uint8_t[]){ 0xF0, 0x17, 0x04, 0xF7 }, 4);
    EXPECT("the state request in a 0x41 report refused", kit_hid_allowed(r, m61, NULL));
    r[20] = 0x14;
    EXPECT("a 0x41 report with bytes after its message allowed", !kit_hid_allowed(r, m61, NULL));
    memset(r, 0, sizeof r); r[0] = 0x41; r[5] = 59;
    EXPECT("a 0x41 report of 59 bytes allowed", !kit_hid_allowed(r, m61, NULL));
    /* Every question the steps name is in their box's table. */
    for (size_t b = 0; b < kKitNBoxes; b++) EXPECT("a step names a question its box's table hasn't", list_ids_quiet(&kKitBoxes[b]) == 0);
    /* The intro is printed for the Sixty-Two before the tester says whether it is a Z: the Z's must read the same,
       and so must its steps (sixtykit --plan for either gives the same list). */
    const KitModelName *k62 = kit_model_named("sixty-two"), *k62z = kit_model_named("sixty-two-z");
    NSString *lv = @"{main.level} {phones.level}";
    EXPECT("the Sixty-Two's intro names its levels differently from the Sixty-Two Z's",
           [kit_fill(k62, 0, 1, lv, NO) isEqual:kit_fill(k62z, 0, 1, lv, NO)] && [kit_fill(k62, 0, 1, lv, YES) isEqual:kit_fill(k62z, 0, 1, lv, YES)]);
    const KitBox *sixty = k62->box;
    BOOL samePlan = YES;
    for (size_t i = 0; i < sixty->nSteps; i++) {
        const KitStep *s = &sixty->steps[i];
        if (!(s->models & KM62) != !(s->models & KM62Z) || !(s->waitOnly & KM62) != !(s->waitOnly & KM62Z)) samePlan = NO;
    }
    EXPECT("the Sixty-Two's plan differs from the Sixty-Two Z's", samePlan);
    /* Every box's phases: a guided step has its plan line; one that measures names a guided step before it. */
    for (size_t b = 0; b < kKitNBoxes; b++) {
        const KitStep *steps = kKitBoxes[b].steps;
        for (size_t i = 0; i < kKitBoxes[b].nSteps; i++) {
            const KitStep *s = &steps[i];
            if ((s->kind == 'g' || s->after) && !(s->planEn && s->planEs)) { printf("FAIL: %s has no plan line\n", s->key); fails++; }
            if (i && s->phase < steps[i - 1].phase) { printf("FAIL: %s is out of its phase's order\n", s->key); fails++; }
            if (s->after) {
                BOOL before = NO;
                for (size_t j = 0; j < i; j++) if (!strcmp(steps[j].key, s->after) && steps[j].kind == 'g' && steps[j].phase == s->phase) before = YES;
                if (!before) { printf("FAIL: %s measures %s, which isn't a guided step before it\n", s->key, s->after); fails++; }
            }
            if (s->wait && s->wait < KIT_WAIT_PERSON) { printf("FAIL: %s waits %d s, under %.0f\n", s->key, s->wait, KIT_WAIT_PERSON); fails++; }
        }
    }
    /* A box that isn't a Sixty-series mixer (no driver model entry): its steps send it nothing through the driver. */
    memset(r, 0, sizeof r);
    for (int op = 0; op < 256; op++) { r[0] = (uint8_t)op; if (kit_hid_allowed(r, NULL, NULL)) { printf("FAIL: opcode 0x%02x allowed to a box with no model entry\n", op); fails++; } }
    EXPECT("MIDI allowed to a box with no model entry", !kit_midi_allowed((const uint8_t[]){ 0xF0, 0x17, 0x04, 0xF7 }, 4, NULL, NULL));
    /* A beat clock is no message; one beside a message doesn't hide it. */
    EXPECT("a beat clock is taken for a message", !kit_has_message((const uint8_t[]){ 0xF8 }, 1) && !kit_has_message((const uint8_t[]){ 0xF8, 0xFE }, 2) &&
           !kit_has_message(NULL, 0));
    EXPECT("a message beside a beat clock is missed", kit_has_message((const uint8_t[]){ 0xF8, 0xB0, 0x35, 0x20 }, 4) &&
           kit_has_message((const uint8_t[]){ 0xF0, 0x17, 0xF7 }, 3) && kit_has_message((const uint8_t[]){ 0x20, 0x40 }, 2));
    /* The handshake's answer, by its shape: its header's last byte isn't the request's. */
    uint8_t ha[26] = { 0xF0, 0x00, 0x20, 0x7F, 0x01, 0x02, 0x01, 0x01, 0x42 };
    ha[25] = 0xF7;
    EXPECT("the handshake request is taken for its answer", !kit_is_handshake_answer(ha, 26));
    ha[7] = 0x02;
    EXPECT("the handshake's answer isn't recognised", kit_is_handshake_answer(ha, 26));
    EXPECT("a cut-off handshake answer is taken for one", !kit_is_handshake_answer(ha, 25));
    ha[12] = 0x10;
    EXPECT("a handshake answer with a byte past a nibble is taken for one", !kit_is_handshake_answer(ha, 26));
    EXPECT("the BPM sysex is taken for the handshake's answer", !kit_is_handshake_answer((const uint8_t[]){ 0xF0, 0x17, 0x54, 0x00, 0xF7 }, 5));
    /* Lines at 80 columns (kit_wrap): broken at spaces and carried on under their own text, each broken line ending in a space;
       an accented letter is one column; a kept path isn't broken, nor a word cut; and a short line is left as it is. */
    NSString *w = @"palabra áéí ";   /* 12 columns */
    NSString *w6 = [@"" stringByPaddingToLength:72 withString:w startingAtIndex:0], *w5 = [@"" stringByPaddingToLength:60 withString:w startingAtIndex:0];
    EXPECT("a prompt isn't carried on under its instruction", [kit_wrap([NSString stringWithFormat:@">>> %@%@b\n    (waits; k)", w6, w6])
           isEqual:[NSString stringWithFormat:@">>> %@\n    %@b\n    (waits; k)", w6, w6]]);
    EXPECT("a result isn't carried on under its text", [kit_wrap([NSString stringWithFormat:@"    PASS  %@palabra áéí b", w5])
           isEqual:[NSString stringWithFormat:@"    PASS  %@palabra \n          áéí b", w5]]);
    EXPECT("a letter with its accent apart isn't one column", [kit_wrap([w6 stringByAppendingString:@"e\u0301e\u0301e\u0301e\u0301 bbb"])
           isEqual:[w6 stringByAppendingString:@"e\u0301e\u0301e\u0301e\u0301 bbb"]]);
    EXPECT("a kept path is broken", [kit_wrap([w6 stringByAppendingString:kit_keep(@"/A folder/A file")]) isEqual:[w6 stringByAppendingString:@"\n/A folder/A file"]]);
    NSString *path = [@"/" stringByPaddingToLength:90 withString:@"a" startingAtIndex:0];
    EXPECT("a long path is cut", [kit_wrap([NSString stringWithFormat:@"    at %@ now", path]) isEqual:[NSString stringWithFormat:@"    at \n%@ \n    now", path]]);
    EXPECT("a short line is changed", [kit_wrap(@"   a  b\n\n  c") isEqual:@"   a  b\n\n  c"]);
    printf("sixtykit self-test: %s (%d failures)\n", fails ? "FAIL" : "PASS", fails);
    return fails ? 1 : 0;
}

/* ---- --api-probe MODEL (run by the real backend, in a child process) ---- */

typedef struct { int this_port, other_port; } RHPort;
typedef struct { uint8_t length; uint8_t data[58]; } RHHidi;
static _Atomic int g_port_calls, g_hidi_calls;
static RHPort g_port_seen;
static void port_cb(RHPort *p) { if (p) g_port_seen = *p; g_port_calls++; }
/* The reports with a message in them: the beat clock a mixer sends all the time isn't the state dump. */
static void hidi_cb(RHHidi *m) { if (m && kit_has_message(m->data, MIN((size_t)m->length, sizeof m->data))) g_hidi_calls++; }

/* Only the calls that send what the kit allows: open (0x13 and 0x45 at connect), get_usb_port_status
   (0x45) and get_all_controls (F0 17 04 F7). Never driver_timer (0x37). */
static int api_probe(const char *key) {
    const KitModelName *m = kit_model_named(key);
    NSMutableDictionary *r = [NSMutableDictionary dictionary];
#if defined(__arm64__)
    r[@"arch"] = @"arm64";
#else
    r[@"arch"] = @"x86_64";
#endif
    if (!m || !m->api) { r[@"error"] = @"no Api framework for this model"; goto out; }
    {
        NSString *path = [NSString stringWithFormat:@"/Library/Frameworks/%s.framework/%s", m->api, m->api];
        r[@"framework"] = path;
        void *lib = dlopen(path.UTF8String, RTLD_NOW);
        r[@"loaded"] = @(lib != NULL);
        if (!lib) { r[@"error"] = @(dlerror() ?: "dlopen failed"); goto out; }
#define SYM(name) dlsym(lib, [NSString stringWithFormat:@"%s%s", m->prefix, name].UTF8String)
        void *(*open_f)(void) = SYM("open");
        void (*close_f)(void *) = SYM("close");
        int (*status_f)(void *, RHPort *) = SYM("get_usb_port_status");
        int (*portcb_f)(void *, void (*)(RHPort *)) = SYM("set_usb_port_status_callback");
        int (*hidicb_f)(void *, void (*)(RHHidi *)) = (int (*)(void *, void (*)(RHHidi *)))dlsym(lib, "RH_set_hidimsg_callback");
        int (*all_f)(void *) = (int (*)(void *))dlsym(lib, "RH_get_all_controls");
        if (!open_f || !close_f || !status_f || !portcb_f || !hidicb_f || !all_f) { r[@"error"] = @"a function is missing"; goto out; }
        void *h = open_f();
        r[@"opened"] = @(h != NULL);
        if (!h) goto out;
        portcb_f(h, port_cb);
        hidicb_f(h, hidi_cb);
        usleep(500000);
        r[@"port_callback"] = @(g_port_calls > 0);
        RHPort st = { 0, 0 };
        int e = status_f(h, &st);
        r[@"port_status"] = @[ @(st.this_port), @(st.other_port) ];
        r[@"port_status_result"] = @(e);
        r[@"port_callback_value"] = @[ @(g_port_seen.this_port), @(g_port_seen.other_port) ];
        r[@"get_all_controls_result"] = @(all_f(h));
        usleep(1500000);
        r[@"hidimsg_reports"] = @(g_hidi_calls);
        close_f(h);
    }
out:;
    NSData *d = [NSJSONSerialization dataWithJSONObject:r options:0 error:nil];
    fwrite(d.bytes, 1, d.length, stdout);
    printf("\n");
    return 0;
}

/* ---- --probe (for sixtydiag): nothing is sent to the mixer ---- */

static void print_dict(const char *head, NSDictionary *d) {
    printf("%s\n", head);
    for (NSString *k in [d.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        id v = d[k];
        if ([v isKindOfClass:[NSArray class]]) v = [v componentsJoinedByString:@", "];
        printf("  %s: %s\n", k.UTF8String, [v description].UTF8String);
    }
}

static int probe(void) {
    id<KitBackend> be = kit_real_backend(kit_default_box());
    uint16_t pid = 0;
    printf("driver_device: %s\n", [be driverDevice:&pid] ? [NSString stringWithFormat:@"yes (product ID 0x%04x)", pid].UTF8String : "none");
    print_dict("audio_device:", [be audioDeviceInfo]);
    print_dict("midi_device:", [be midiInfo]);
    return 0;
}

/* ---- A run ---- */

static NSString *date_today(void) {
    NSDateFormatter *f = [NSDateFormatter new];
    f.dateFormat = @"yyyy-MM-dd";
    f.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    return [f stringFromDate:[NSDate date]];
}

/* What the run in folder p kept for a later one: its state's part under key, a dictionary (empty if there is none). */
static NSDictionary *run_kept(NSString *p, NSString *key) {
    NSData *d = [NSData dataWithContentsOfFile:[p stringByAppendingPathComponent:@".kit-state.json"]];
    NSDictionary *s = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
    return [s isKindOfClass:[NSDictionary class]] && [s[key] isKindOfClass:[NSDictionary class]] ? s[key] : @{};
}
/* Whether it stopped early, at a safety stop or by the tester. */
static BOOL stopped_run(NSString *p) { return run_kept(p, @"scratch")[@"stopped"] != nil; }

/* The folder for this model: an unfinished one to carry on with (unless fresh), or a new one. *only: the steps of a new run
   of what the last one, finished with this version of the kit, left out, if that is all the tester wants to do. */
static NSString *results_folder(NSString *dir, const KitModelName *m, BOOL fresh, id<KitBackend> be, BOOL *resume, NSArray **only) {
    /* A run against a debug driver's simulator says so in its name; against a replay, both ways. */
    NSString *base = [NSString stringWithFormat:@"rane-%s-results-%s%s-", m->box->slug,
                      [be replayMixer] ? "SIMULATED-REPLAY-" : [be simulatedMixer] ? "SIMULATED-" : "", m->key];
    NSFileManager *fm = [NSFileManager defaultManager];
    *resume = NO;
    if (!fresh) {
        NSArray *names = [[fm contentsOfDirectoryAtPath:dir error:nil] sortedArrayUsingSelector:@selector(compare:)];
        BOOL newest = YES;
        for (NSString *n in names.reverseObjectEnumerator) {
            NSString *p = [dir stringByAppendingPathComponent:n];
            if (![n hasPrefix:base] || [n hasSuffix:@".zip"] || ![fm fileExistsAtPath:[p stringByAppendingPathComponent:@".kit-state.json"]]) continue;
            /* A finished run has its zip; so does one that stopped early (a safety stop), which can be carried on. */
            if ([fm fileExistsAtPath:[p stringByAppendingPathExtension:@"zip"]] && !stopped_run(p)) {
                NSArray *left = run_kept(p, @"scratch")[@"left"];
                NSString *what = newest && [left isKindOfClass:[NSArray class]] && [run_kept(p, @"config")[@"kit_version"] isEqual:@SIXTY_VERSION]
                               ? kit_steps_named(m->box, left) : @"";
                newest = NO;
                if (what.length && [[be ask:@"start.left" text:kit_l([NSString stringWithFormat:@"Your last run, %@, left these out: %@. Do only those this time?", n, what],
                                                                    [NSString stringWithFormat:@"Tu última prueba, %@, dejó esto sin hacer: %@. ¿Quieres hacer solo eso esta vez?", n, what])
                                          kind:KitAskYesNo] isEqual:@"y"]) { *only = left; break; }
                continue;
            }
            NSString *a = [be ask:@"start.resume" text:kit_l([NSString stringWithFormat:@"An unfinished run is in %@. Carry on with it?", n],
                                                            [NSString stringWithFormat:@"Hay una prueba sin terminar en %@. ¿Quieres continuarla?", n])
                             kind:KitAskYesNo];
            if ([a isEqual:@"y"]) { *resume = YES; return p; }
            break;
        }
    }
    NSString *p = [dir stringByAppendingPathComponent:[base stringByAppendingString:date_today()]];
    for (int i = 2; [fm fileExistsAtPath:p] || [fm fileExistsAtPath:[p stringByAppendingPathExtension:@"zip"]]; i++)
        p = [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@%@-%d", base, date_today(), i]];
    return p;
}

/* The model, where the product ID leaves two (a Sixty-Two or a Sixty-Two Z: the later one's table row has the question,
   its ask): only the tester can say. With no answer it is the first, as for a no, and *variant says it isn't known. */
static const KitModelName *which_model(id<KitBackend> be, const KitModelName *m, NSString **variant) {
    const KitBox *box = m->box;
    for (const KitModelName *o = m + 1; o < box->models + box->nModels; o++) {
        if (o->pid != m->pid || !o->askEn) continue;
        NSString *a = [be ask:@"start.z" text:kit_l(@(o->askEn), @(o->askEs)) kind:KitAskYesNo];
        if ([a isEqual:@"y"]) { *variant = nil; return o; }
        if (![a isEqual:@"n"]) *variant = [NSString stringWithFormat:@"a %s or not: not known", o->title];
    }
    return m;
}

/* variant: what the tester didn't say of the model (which_model), or nil: the results' config.model_variant. */
static int run_kit(id<KitBackend> be, const KitModelName *m, NSString *variant, NSString *dir, double level, BOOL fresh) {
    KitRun *k = [KitRun new];
    k.be = be;
    k.model = m;
    k.box = m->box;
    k.sm = !strcmp(m->box->key, "sixty") ? sixty_model_for_pid(m->pid) : NULL;
    k.level = pow(10.0, level / 20.0);
    BOOL resume = NO;
    NSArray *only = nil;
    k.outDir = results_folder(dir, m, fresh, be, &resume, &only);
    k.scratch[@"only"] = only;
    if (resume && ![k load]) resume = NO;
    k.config[@"model_variant"] = variant;   /* asked again in each session: this one's answer */
    kit_print("%s\n", kit_l([NSString stringWithFormat:@"Results: %@%@", kit_keep(k.outDir), resume ? @" (carrying on)" : @""],
                         [NSString stringWithFormat:@"Resultados: %@%@", kit_keep(k.outDir), resume ? @" (continuando)" : @""]).UTF8String);
    kit_catch_stop();
    NSString *zip = kit_run_all(k);
    if (!zip) {
        kit_print("\n%s\n", kit_l([NSString stringWithFormat:@"The results zip couldn't be made. Attach the files in %@ to a new issue at "
                                     "https://github.com/%s/issues", kit_keep(k.outDir), k.box->repo],
                                    [NSString stringWithFormat:@"No se ha podido crear el zip de resultados. Adjunta los archivos de %@ a un issue nuevo en "
                                     "https://github.com/%s/issues", kit_keep(k.outDir), k.box->repo]).UTF8String);
        return 1;
    }
    /* The last lines: what to do now. A run against the driver's simulator is for checking the kit, never for an issue
       (ingest.py refuses it), so it opens nothing. A real run says a Finder window will open, then opens it on the
       zip's folder with the zip selected: the zip sits beside the results folder, not in it. A run that stopped early,
       or that had no driver device, says so first: its zip is what the issue needs all the same. */
    NSString *how = k.stopped ? kit_l(@"Stopped early: the kit could test only part of the run. The zip holds what it found, the diagnostic and the driver's log.",
                                      @"Detenido antes de tiempo: el kit solo pudo probar parte de la prueba. El zip tiene lo encontrado, el diagnóstico y el registro del driver.")
                  : k.noDriver ? kit_text(k.box, KT_DONE_NO_DRIVER)
                  : kit_l(@"Done.", @"Terminado.");
    NSString *again = k.stopped ? kit_l(@"\nTo carry on later from where it stopped, run Test-Kit.command again.",
                                        @"\nPara seguir más tarde desde donde se detuvo, ejecuta otra vez Pruebas.command.") : @"";
    NSString *left = kit_steps_named(k.box, k.scratch[@"left"]);
    if (!k.stopped && left.length)
        again = kit_l([NSString stringWithFormat:@"\nNot done: %@. To do only those later, run Test-Kit.command again and answer y when it asks.", left],
                      [NSString stringWithFormat:@"\nSin hacer: %@. Para hacer solo eso más tarde, ejecuta otra vez Pruebas.command y responde s cuando lo pregunte.", left]);
    if (k.simulatedMixer) {
        kit_print("\n%s\n", kit_l([NSString stringWithFormat:@"Done: SIMULATED, for checking the kit; never attach it to an issue.\nResults: %@ and %@",
                                    kit_keep(k.outDir), kit_keep(zip)],
                                   [NSString stringWithFormat:@"Terminado: SIMULADO, para comprobar el kit; no lo adjuntes nunca a un issue.\nResultados: %@ y %@",
                                    kit_keep(k.outDir), kit_keep(zip)]).UTF8String);
        return 0;
    }
    kit_print("\n%s\n", kit_subst(kit_text(k.box, KT_WHAT_NOW), @{ @"how": how, @"dir": kit_keep(k.outDir), @"zip": kit_keep(zip), @"repo": @(k.box->repo),
                                                              @"again": again }).UTF8String);
    fflush(stdout);
    [be reveal:zip];
    return k.stopped || k.noDriver ? 1 : 0;
}

/* ---- --check-loopback (for hwtest): what the mixer reports of the loopback's set-up ---- */

/* One line, "<what is wrong>|<what to do>", for the first setting the mixer reports wrong; nothing when all are right, when
   it doesn't say, or with no Sixty-series mixer. It sends only the state request, and writes no file. */
static int check_loopback(id<KitBackend> be, const KitModelName *m) {
    uint16_t pid = 0;
    if (!m && [be driverDevice:&pid]) m = kit_model_for_pid(kit_default_box(), pid);
    if (!m || strcmp(m->box->key, "sixty")) return 0;
    KitRun *k = [KitRun new];
    k.be = be;
    k.model = m;
    k.box = m->box;
    k.sm = sixty_model_for_pid(m->pid);
    [k startListening];
    NSString *wrong = kit_loopback_wrong(k);
    if (wrong) printf("%s\n", wrong.UTF8String);
    return 0;
}

int main(int argc, char **argv) {
  @autoreleasepool {
    /* Spanish when UI_LANG is es (the download's Español/Pruebas.command sets it), English otherwise, whatever
       the Mac's language: the rule every end-user script follows (docs/LOCALISATION.md). */
    const char *lang = getenv("UI_LANG");
    g_kit_es = lang && !strcmp(lang, "es");
    const char *simulate = NULL, *answers = NULL, *out = NULL;
    double level = -30;
    BOOL fresh = NO, checkLoopback = NO;
    uint32_t driverSim = 0;
    for (int i = 1; i < argc; i++) {
        const char *a = argv[i];
        BOOL more = i + 1 < argc;
        if (!strcmp(a, "--help") || !strcmp(a, "-h")) { help(stdout); return 0; }
        else if (!strcmp(a, "--version")) { printf("sixtykit %s\n", SIXTY_VERSION); return 0; }
        else if (!strcmp(a, "--list-ids")) {
            const KitBox *b = more && argv[i + 1][0] != '-' ? box_named(argv[++i]) : kit_default_box();
            if (!b) { fprintf(stderr, "sixtykit: --list-ids takes a box's key (sixty, sl2, sl3, sl4)\n"); return 2; }
            return list_ids(b);
        }
        else if (!strcmp(a, "--plan") && more) {
            const KitModelName *m = kit_model_named(argv[++i]);
            if (!m) { fprintf(stderr, "sixtykit: --plan takes %s\n", model_keys().UTF8String); return 2; }
            kit_prompts_for(m);
            kit_print_plan(m);
            return 0;
        }
        else if (!strcmp(a, "--self-test")) return self_test();
        else if (!strcmp(a, "--probe")) return probe();
        else if (!strcmp(a, "--api-probe") && more) return api_probe(argv[++i]);
        else if (!strcmp(a, "--simulate") && more) simulate = argv[++i];
        else if (!strcmp(a, "--answers") && more) answers = argv[++i];
        else if (!strcmp(a, "--out") && more) out = argv[++i];
        else if (!strcmp(a, "--level") && more) {
            char *end = NULL;
            level = strtod(argv[++i], &end);
            if (!end || *end || level < -60 || level > -20) { fprintf(stderr, "sixtykit: --level takes -60 to -20 (dBFS)\n"); return 2; }
        }
        else if (!strcmp(a, "--fresh")) fresh = YES;
        else if (!strcmp(a, "--check-loopback")) checkLoopback = YES;
        else if (!strcmp(a, "--leave-out") && more) {
            /* The parts of the run a maintainer's validation does itself or doesn't need: one word a line (listening: the
               loopback cable is in; serato; heard: the optional question). */
            NSString *t = [NSString stringWithContentsOfFile:@(argv[++i]) encoding:NSUTF8StringEncoding error:nil];
            if (!t) { fprintf(stderr, "sixtykit: --leave-out takes a file it can read\n"); return 2; }
            NSMutableArray *w = [NSMutableArray array];
            for (NSString *x in [t componentsSeparatedByCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]]) if (x.length) [w addObject:x];
            kit_set_leave_out(w);
        }
        else if (!strcmp(a, "--driver-simulator")) driverSim = RANE_SIMULATED;
        else if (!strcmp(a, "--driver-replay")) driverSim = RANE_SIMULATED_REPLAY;
        else { help(stderr); return 2; }
    }
    if ((answers || driverSim) && !simulate) { fprintf(stderr, "sixtykit: --answers, --driver-simulator and --driver-replay need --simulate\n"); return 2; }

    /* A simulated run: everything stands in, nothing is opened. */
    if (simulate) {
        const KitModelName *m = kit_model_named(simulate);
        if (!m) { fprintf(stderr, "sixtykit: --simulate takes %s\n", model_keys().UTF8String); return 2; }
        NSDictionary *ans = nil;
        if (answers) {
            NSData *d = [NSData dataWithContentsOfFile:@(answers)];
            ans = d ? [NSJSONSerialization JSONObjectWithData:d options:0 error:nil] : nil;
            if (![ans isKindOfClass:[NSDictionary class]]) { fprintf(stderr, "sixtykit: %s isn't a JSON object of answers\n", answers); return 2; }
        }
        if (checkLoopback) return check_loopback(kit_sim_backend(m, ans, driverSim), m);
        kit_print("sixtykit %s: %s\n", SIXTY_VERSION, kit_subst(kit_text_en(m->box, KT_SIM_HEADER), @{ @"model": @(m->title) }).UTF8String);
        id<KitBackend> be = kit_sim_backend(m, ans, driverSim);
        NSString *dir = out ? @(out) : [[NSFileManager defaultManager] currentDirectoryPath];
        if (!kit_preflight(be, m->box, dir)) return 1;
        kit_prompts_for(m);
        kit_print_intro(m, driverSim != 0);
        /* Which of two models it is, as a real run asks, only where the answers have one for it. */
        NSString *variant = nil;
        if (ans[@"start.z"]) m = which_model(be, m, &variant);
        return run_kit(be, m, variant, dir, level, fresh);
    }

    /* A real run: say what it is, then find the mixer, asking the tester to connect it if it isn't; if it never comes
       right, the diagnostic is saved instead, to attach to an issue. */
    if (checkLoopback) {
        g_kit_es = NO;
        return check_loopback(kit_real_backend(kit_default_box()), NULL);
    }
    const KitBox *box = kit_default_box();
    kit_print("%s\n", kit_text(box, KT_WELCOME).UTF8String);
    id<KitBackend> be = kit_real_backend(box);
    NSString *dir = out ? @(out) : [NSHomeDirectory() stringByAppendingPathComponent:@"Desktop"];
    /* The model, from the product ID; which of two with the same one, once the intro is printed (which_model). */
    const KitModelName *m = kit_model_for_pid(box, kit_preflight(be, box, dir));
    if (!m) return 1;
    /* What the tester will need, in the model's words (the Sixty-Two's are the Z's: --self-test checks it). */
    kit_prompts_for(m);
    kit_print_intro(m, [be simulatedMixer]);
    NSString *variant = nil;
    m = which_model(be, m, &variant);
    return run_kit(be, m, variant, dir, level, fresh);
  }
}
