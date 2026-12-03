// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * sixtysim — drive the debug driver's simulated mixer (plugin/SixtySim.m, docs/SIMULATOR.md): switch it on as a
 * model, off, and make the mixer's controls move. A development harness, installed only by the debug
 * run-through package (make package-sim), never by the release package; against a release driver it says
 * there is no simulator.
 *
 * It talks to the driver through the plug-in object's 'sixS' property, which a debug driver declares. What
 * each control sends, and every other canned fact, comes from tools/sim/simdata.json, generated into
 * SixtySimData.h, which the driver's simulator is built from too. Each command is one call of command(), so a
 * script of them is a list of argument lines.
 *
 * sixtysim replay plays a tester's results back as their mixer (tools/sim/replay.m): the zip is read, checked
 * and scrubbed here, in user space, and the driver is handed only facts, timed reports and samples.
 */
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include "SixtyModels.h"
#include "simdata.h"
#include "replay.h"

#ifndef SIXTY_VERSION
#error "SIXTY_VERSION is set by the Makefile, from VERSION"
#endif

#define kPropSim         'sixS'                            /* the plug-in object's (SixtySim.m, "'sixS'") */
#define DRIVER_BUNDLE_ID CFSTR("io.github.ben-xo.sixtydevice")
#define WAIT_MS          3000                              /* for the device to come or go after on and off */

static void help(FILE *f) {
    fprintf(f,
        "sixtysim %s — the debug driver's simulated Sixty-series mixer (docs/SIMULATOR.md)\n"
        "A development harness: it stands in for a mixer with no USB device, with canned facts, many of them\n"
        "guesses (sixtysim facts). Nothing it shows was measured on a mixer. Needs the debug run-through\n"
        "package's driver.\n"
        "\n"
        "Usage: sixtysim on 61|62|62z|64|68 [A|B]   switch it on as that model (on USB port A unless B): the\n"
        "                                           device \"<model> (SIMULATED)\" appears; switching to another\n"
        "                                           model replaces it, as a mixer unplugged and another plugged in\n"
        "       sixtysim off                        switch it off: the device goes\n"
        "       sixtysim status                     whether it is on, as what, and what it has done\n"
        "       sixtysim facts                      its facts, by evidence: which are still guesses\n"
        "       sixtysim controls [61|62|64|68]     the model's controls, and what each sends\n"
        "The mixer's events (each reaches the driver as the mixer's report, so apps see it as MIDI):\n"
        "       sixtysim fader <channel> <0-127>    the fader of a channel, 1 = the leftmost\n"
        "       sixtysim xfader <0-127>             the crossfader\n"
        "       sixtysim knob <name> <0-127>        eq-hi<n>, eq-mid<n>, eq-low<n>, filter<n>\n"
        "       sixtysim switch <name> <0-127>      input<n> (the channel's source selector), xfassign<n> (Sixty-Eight)\n"
        "       sixtysim button <name>              cue<n>, fx<n>, insert: pressed and released\n"
        "       sixtysim midi <hex bytes>           any MIDI from the mixer, 1-58 bytes: midi b0 53 7f\n"
        "       sixtysim port A|B                   move the simulated cable to the other USB port (the device goes\n"
        "                                           and comes back, as with a real cable)\n"
        "       sixtysim other-port on|off          a computer connects to the mixer's other USB port, or leaves\n"
        "A tester's results, played back as their mixer (docs/SIMULATOR.md, \"Replay\"):\n"
        "       sixtysim replay <results zip> [--speed x] [--loop] [--audio <clip>|all|none]\n"
        "                                           the device becomes \"<model> (SIMULATED REPLAY)\", with their\n"
        "                                           facts where the results give them, their reports at their\n"
        "                                           times (x times as fast), and their clips as the capture\n"
        "       sixtysim replay status              its source, which facts are theirs, and how far it has played\n"
        "       sixtysim replay off                 back to the plain simulator; the replay's cache is removed\n"
        "       sixtysim --version | --help\n"
        "\n"
        "Switched off by sixtysim off, and by a restart of coreaudiod. Never beside a real mixer: with one\n"
        "attached it won't switch on, and one plugged in while it is on is left alone until it goes off.\n"
        "A replay's zip is read only to a cache in your own Library, which replay off, on and off remove.\n",
        SIXTY_VERSION);
}

/* ---- The driver ---- */

/* The driver's plug-in object, or kAudioObjectUnknown if the driver isn't loaded. */
static AudioObjectID plugin_object(void) {
    AudioObjectPropertyAddress a = { kAudioHardwarePropertyTranslateBundleIDToPlugIn, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFStringRef bid = DRIVER_BUNDLE_ID;
    AudioObjectID pl = kAudioObjectUnknown;
    UInt32 sz = sizeof pl;
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, sizeof bid, &bid, &sz, &pl) != noErr) return kAudioObjectUnknown;
    return pl;
}

static const AudioObjectPropertyAddress kSimAddr = { kPropSim, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };

/* The plug-in object with the simulator, or kAudioObjectUnknown, having said why there is none. */
static AudioObjectID simulator(void) {
    AudioObjectID pl = plugin_object();
    if (pl == kAudioObjectUnknown) {
        printf("The Sixty-series driver isn't loaded in coreaudiod: install the debug run-through package.\n");
        return kAudioObjectUnknown;
    }
    if (!AudioObjectHasProperty(pl, &kSimAddr)) {
        printf("The installed driver has no simulator: it is a release build. The simulator comes only with the\n"
               "debug run-through package (make package-sim).\n");
        return kAudioObjectUnknown;
    }
    return pl;
}

static NSDictionary *simulator_state(AudioObjectID pl) {
    CFPropertyListRef p = NULL;
    UInt32 sz = sizeof p;
    if (AudioObjectGetPropertyData(pl, &kSimAddr, 0, NULL, &sz, &p) != noErr || !p) return nil;
    id d = (__bridge_transfer id)p;
    return [d isKindOfClass:[NSDictionary class]] ? d : nil;
}

static OSStatus simulator_write(AudioObjectID pl, NSDictionary *d) {
    CFPropertyListRef p = (__bridge CFPropertyListRef)d;
    return AudioObjectSetPropertyData(pl, &kSimAddr, 0, NULL, sizeof p, &p);
}

/* ---- Models and controls ---- */

/* "61" ... "68", "62z", or the model table's uid. */
static const SixtyModel *model_arg(const char *a, bool *z) {
    static const struct { const char *arg; uint16_t pid; bool z; } names[] = {
        { "61", 0x0011, false }, { "62", 0x0009, false }, { "62z", 0x0009, true }, { "64", 0x0017, false }, { "68", 0x0004, false },
        { "sixty-two-z", 0x0009, true },
    };
    if (z) *z = false;
    for (size_t i = 0; i < sizeof names / sizeof names[0]; i++)
        if (!strcasecmp(a, names[i].arg)) { if (z) *z = names[i].z; return sixty_model_for_pid(names[i].pid); }
    for (size_t i = 0; i < SIXTY_NMODELS; i++) if (!strcasecmp(a, kSixtyModels[i].uid)) return &kSixtyModels[i];
    return NULL;
}

static const char *class_name(uint8_t cls) {
    switch (cls) {
        case SIMDATA_FADER: return "fader";
        case SIMDATA_XFADER: return "xfader";
        case SIMDATA_KNOB: return "knob";
        case SIMDATA_SWITCH: return "switch";
        case SIMDATA_BUTTON: return "button";
    }
    return "?";
}

/* The model's controls: each with what it sends, its evidence, and what is printed on the panel for it, from
   Rane's owner's manual (the page given). */
static void print_controls(const SixtyModel *m, uint8_t only) {
    SimdataCtl c[64];
    int n = simdata_controls(m, c, 64);
    if (!only) printf("The %s's controls (%d channels, 1 = the leftmost), what each sends [evidence], and what is printed for it on the panel:\n",
                      m->name, simdata_channels(m));
    for (int i = 0; i < n; i++) {
        if (only && c[i].c->cls != only) continue;
        /* Its label: the control's panel id, with its channel. */
        char id[48], text[256];
        const char *at = strstr(c[i].c->panel, "{n}");
        if (at) snprintf(id, sizeof id, "%.*s%d%s", (int)(at - c[i].c->panel), c[i].c->panel, c[i].n, at + 3);
        else snprintf(id, sizeof id, "%s", c[i].c->panel);
        const SimdataLabel *l = c[i].c->panel[0] ? panel_label(m->uid, id) : NULL;
        panel_text(l, text, sizeof text);
        printf("  %-7s %-12s %s %3u on MIDI channel %u  [%s] %s\n          printed: %s%s%s%s\n", class_name(c[i].c->cls), c[i].name,
               (c[i].status & 0xF0) == 0xB0 ? "CC  " : "note", c[i].number, (c[i].status & 0x0F) + 1, c[i].c->tag, c[i].c->ids, text,
               l ? "  [" : "", l ? l->tag : "", l ? [[NSString stringWithFormat:@": %s]", l->src] UTF8String] : "");
    }
}

/* ---- Commands ---- */

static int wait_state(AudioObjectID pl, bool (^done)(NSDictionary *)) {
    for (int ms = 0; ms <= WAIT_MS; ms += 50) {
        NSDictionary *s = simulator_state(pl);
        if (s && done(s)) return 0;
        usleep(50000);
    }
    return 1;
}

static void print_status(NSDictionary *s) {
    if (![s[@"on"] boolValue]) {
        printf("Simulator: off (facts %s). sixtysim on 61|62|62z|64|68 switches it on.\n", [s[@"facts"] UTF8String]);
        return;
    }
    const SixtyModel *m = sixty_model_for_pid([s[@"pid"] intValue]);
    printf("Simulator: ON — a simulated %s%s on USB port %s, no USB device (facts %s)%s\n", m ? m->name : "?",
           [s[@"z"] boolValue] ? " (as a Sixty-Two Z)" : "", [s[@"port"] intValue] ? "B" : "A", [s[@"facts"] UTF8String],
           [s[@"replay"] boolValue] ? "\n  A REPLAY of a tester's results: sixtysim replay status says what is theirs" : "");
    printf("  The mixer's reports : %s\n", [s[@"reports"] boolValue] ? "on" : "off (the driver turns them on at connect, and again 2 s later)");
    if (m && m->usb_ports == 2) printf("  Other USB port      : %s\n", [s[@"other"] boolValue] ? "a computer is connected" : "no computer");
    printf("  Streaming           : %s\n", [s[@"streaming"] boolValue] ? "yes (the simulator's clock)" : "no");
    printf("  Reports sent        : %u (%u dropped while the reports were off)\n", [s[@"injected"] unsignedIntValue], [s[@"dropped"] unsignedIntValue]);
    printf("  Unsafe commands     : %u refused (0x14, 0x16, 0x17, 0x1a, 0x1b are never simulated)\n", [s[@"refused"] unsignedIntValue]);
}

static void print_facts(void) {
    static const struct { const char *tag, *title; } groups[] = {
        { "inferred", "Still guesses [inferred]: reasoned, or taken from the SL 4" },
        { "sim", "The simulator's own stand-ins [sim]: not claims about the mixer" },
        { "read", "Read from Rane's or Serato's binaries [read]: not yet seen on a mixer" },
        { "measured", "Measured on a mixer [measured]" },
    };
    printf("The simulated mixer's facts: tools/sim/simdata.json (facts %s), each with the docs/OPEN-QUESTIONS.md\n"
           "questions it stands for. When testers' results answer one, edit the file and rebuild.\n", SIMDATA_SHA);
    for (size_t g = 0; g < sizeof groups / sizeof groups[0]; g++) {
        printf("\n%s:\n", groups[g].title);
        int n = 0;
        for (int i = 0; i < SIMDATA_NFACTS; i++) {
            const SimdataFact *f = &kSimdataFacts[i];
            if (strcmp(f->tag, groups[g].tag)) continue;
            printf("  %-18s %s = %s\n  %18s %s\n", f->ids, f->key, f->value, "", f->what);
            n++;
        }
        int ctl = 0;
        for (int i = 0; i < SIMDATA_NCONTROLS; i++) if (!strcmp(kSimdataControls[i].tag, groups[g].tag)) ctl++;
        if (ctl) printf("  and %d of the control map's entries (sixtysim controls 68 lists them)\n", ctl);
        if (!n && !ctl) printf("  none yet\n");
    }
    printf("\nFrom the model table (plugin/SixtyModels.h) [read]: the version 0x01 answers, Rane's last firmware for\n"
           "the model, and its USB ports:\n");
    for (size_t i = 0; i < SIXTY_NMODELS; i++)
        printf("  %-16s firmware %u.%02u, %u USB port%s\n", kSixtyModels[i].name, kSixtyModels[i].fw_maj, kSixtyModels[i].fw_min,
               kSixtyModels[i].usb_ports, kSixtyModels[i].usb_ports > 1 ? "s" : "");
    printf("\nWhat it can't show (docs/SIMULATOR.md): real USB timing, glitches and latency; the real float format and\n"
           "channel order; the mixer's real MIDI beyond these guesses; its real firmware and port behaviour; the\n"
           "handshake's real answer; sleep and replug.\n");
}

/* Parse 0-127. */
static int value_arg(const char *a) {
    char *end = NULL;
    long v = strtol(a, &end, 10);
    return end != a && end && !*end && v >= 0 && v <= 127 ? (int)v : -1;
}

/* Send MIDI as the mixer: one Hidi report. Says so if it was dropped (the reports were off). */
static int send_midi(AudioObjectID pl, const uint8_t *b, size_t n, const char *what) {
    NSDictionary *before = simulator_state(pl);
    OSStatus e = simulator_write(pl, @{ @"cmd": @"hidi", @"bytes": [NSData dataWithBytes:b length:n] });
    if (e) { printf("Refused (%d): is the simulator on (sixtysim status)?\n", (int)e); return 1; }
    NSDictionary *after = simulator_state(pl);
    if ([after[@"dropped"] unsignedIntValue] > [before[@"dropped"] unsignedIntValue]) {
        printf("%s: dropped, as the mixer drops it: its reports are off (the driver turns them on at connect and 2 s later).\n", what);
        return 1;
    }
    printf("%s:", what);
    for (size_t i = 0; i < n; i++) printf(" %02X", b[i]);
    printf("\n");
    return 0;
}

/* The control `name` of the model on now: false, having said why, if it has none of that class. */
static bool find_control(const SixtyModel *m, const char *name, uint8_t cls, SimdataCtl *c) {
    if (simdata_find(m, name, c) && c->c->cls == cls) return true;
    printf("The %s has no %s called %s. Its %ss:\n", m->name, class_name(cls), name, class_name(cls));
    print_controls(m, cls);
    return false;
}

/* sixtysim replay: load the zip, hand it to the driver, and wait for the mixer to come on as the replay. */
static int replay(AudioObjectID pl, int argc, const char *argv[]) {
    /* The arguments. */
    const char *zip = NULL, *audio = "all";
    double speed = 1;
    BOOL loop = NO;
    for (int i = 1; i < argc; i++) {
        if (!strcmp(argv[i], "--loop")) loop = YES;
        else if (!strcmp(argv[i], "--speed") && i + 1 < argc) {
            char *end = NULL;
            speed = strtod(argv[++i], &end);
            if (!end || *end || !(speed >= 0.01 && speed <= 1000)) { printf("--speed takes 0.01 to 1000.\n"); return 2; }
        } else if (!strcmp(argv[i], "--audio") && i + 1 < argc) audio = argv[++i];
        else if (argv[i][0] != '-' && !zip) zip = argv[i];
        else { help(stderr); return 2; }
    }
    if (!zip) { help(stderr); return 2; }
    /* The zip, read, checked and scrubbed here: refused, or a replay. */
    NSString *cache = replay_cache_dir(), *why = nil;
    NSDictionary *r = replay_load(@(zip), cache, @(audio), &why);
    if (!r) {
        printf("Refused: %s\nNothing of it was kept.\n", why.UTF8String);
        return 1;
    }
    /* Handed over, and on. */
    OSStatus e = replay_hand_over(r, speed, loop, ^OSStatus(NSDictionary *cmd) { return simulator_write(pl, cmd); });
    if (e) {
        printf("The driver refused the replay (%d): a real Sixty-series mixer attached, or a driver without replay.\n", (int)e);
        replay_clean(cache);
        return 1;
    }
    if (wait_state(pl, ^bool(NSDictionary *d) { return [d[@"on"] boolValue] && [d[@"replay"] boolValue] && [d[@"pid"] intValue] == [r[@"pid"] intValue]; })) {
        printf("The replay didn't come on within %d s: see the driver's log (subsystem com.rane.sixty).\n", WAIT_MS / 1000);
        return 1;
    }
    replay_print(replay_summary(cache), simulator_state(pl));
    return 0;
}

static int command(int argc, const char *argv[]) {
    const char *cmd = argc > 0 ? argv[0] : "status";
    /* A replay's off cleans its cache, with or without the driver. */
    if (!strcmp(cmd, "replay") && argc == 2 && !strcmp(argv[1], "off")) {
        AudioObjectID pl = plugin_object();
        int rc = 0;
        if (pl != kAudioObjectUnknown && AudioObjectHasProperty(pl, &kSimAddr) && [simulator_state(pl)[@"replay"] boolValue]) {
            simulator_write(pl, @{ @"cmd": @"replay-off" });
            if (wait_state(pl, ^bool(NSDictionary *d) { return [d[@"on"] boolValue] && ![d[@"replay"] boolValue]; })) {
                printf("The replay didn't go.\n");
                rc = 1;
            }
        }
        if (!replay_clean(replay_cache_dir())) { printf("The replay's cache (%s) couldn't be removed.\n", replay_cache_dir().UTF8String); return 1; }
        if (!rc) printf("Replay: off; its cache is removed. The plain simulator%s.\n", pl != kAudioObjectUnknown ? " stands in, as before" : " isn't loaded");
        return rc;
    }
    /* What needs no driver. */
    if (!strcmp(cmd, "facts") && argc == 1) { print_facts(); return 0; }
    if (!strcmp(cmd, "controls") && argc == 2) {
        const SixtyModel *m = model_arg(argv[1], NULL);
        if (!m) { help(stderr); return 2; }
        print_controls(m, 0);
        return 0;
    }
    AudioObjectID pl = simulator();
    if (pl == kAudioObjectUnknown) return 1;
    NSDictionary *s = simulator_state(pl);
    if (!s) { printf("The driver's simulator didn't answer.\n"); return 1; }
    const SixtyModel *on = [s[@"on"] boolValue] ? sixty_model_for_pid([s[@"pid"] intValue]) : NULL;

    /* On, off, status, and a replay. */
    if (!strcmp(cmd, "status") && argc == 1) { print_status(s); return 0; }
    if (!strcmp(cmd, "replay") && argc == 2 && !strcmp(argv[1], "status")) { replay_print(replay_summary(replay_cache_dir()), s); return 0; }
    if (!strcmp(cmd, "replay") && argc >= 2) return replay(pl, argc, argv);
    if (!strcmp(cmd, "controls") && argc == 1) {
        if (!on) { printf("The simulator is off: sixtysim controls 61|62|64|68 lists a model's.\n"); return 1; }
        print_controls(on, 0);
        return 0;
    }
    if (!strcmp(cmd, "on") && (argc == 2 || argc == 3)) {
        bool z = false;
        const SixtyModel *m = model_arg(argv[1], &z);
        int port = argc == 3 ? (!strcasecmp(argv[2], "B") ? 1 : !strcasecmp(argv[2], "A") ? 0 : -1) : 0;
        if (!m || port < 0) { help(stderr); return 2; }
        if (port == 1 && m->usb_ports == 1) { printf("The %s has one USB port, A.\n", m->name); return 1; }
        if (simulator_write(pl, @{ @"cmd": @"on", @"pid": @(m->pid), @"z": @(z), @"port": @(port) })) {
            printf("Refused: a real Sixty-series mixer is attached. Unplug it first: the simulator never stands in beside one.\n");
            return 1;
        }
        /* A replay on goes, and its cache with it. */
        replay_clean(replay_cache_dir());
        if (wait_state(pl, ^bool(NSDictionary *d) { return [d[@"on"] boolValue] && ![d[@"replay"] boolValue] && [d[@"pid"] intValue] == m->pid &&
                                                           [d[@"z"] boolValue] == z && [d[@"port"] intValue] == port; })) {
            printf("The simulator didn't come on within %d s: see the driver's log (subsystem com.rane.sixty).\n", WAIT_MS / 1000);
            return 1;
        }
        print_status(simulator_state(pl));
        return 0;
    }
    if (!strcmp(cmd, "off") && argc == 1) {
        simulator_write(pl, @{ @"cmd": @"off" });
        replay_clean(replay_cache_dir());
        if (wait_state(pl, ^bool(NSDictionary *d) { return ![d[@"on"] boolValue]; })) { printf("The simulator didn't go off.\n"); return 1; }
        printf("Simulator: off.\n");
        return 0;
    }

    /* The mixer's events: only while it is on. */
    if (!on) { printf("The simulator is off: sixtysim on 61|62|62z|64|68 first.\n"); return 1; }
    char label[64];
    SimdataCtl c;
    if (!strcmp(cmd, "fader") && argc == 3) {
        int v = value_arg(argv[2]);
        snprintf(label, sizeof label, "fader%s", argv[1]);
        if (v < 0) { help(stderr); return 2; }
        if (!find_control(on, label, SIMDATA_FADER, &c)) return 1;
        return send_midi(pl, (const uint8_t[]){ c.status, c.number, (uint8_t)v }, 3, label);
    }
    if (!strcmp(cmd, "xfader") && argc == 2) {
        int v = value_arg(argv[1]);
        if (v < 0) { help(stderr); return 2; }
        if (!find_control(on, "xfader", SIMDATA_XFADER, &c)) return 1;
        return send_midi(pl, (const uint8_t[]){ c.status, c.number, (uint8_t)v }, 3, "xfader");
    }
    if ((!strcmp(cmd, "knob") || !strcmp(cmd, "switch")) && argc == 3) {
        int v = value_arg(argv[2]);
        if (v < 0) { help(stderr); return 2; }
        if (!find_control(on, argv[1], cmd[0] == 'k' ? SIMDATA_KNOB : SIMDATA_SWITCH, &c)) return 1;
        return send_midi(pl, (const uint8_t[]){ c.status, c.number, (uint8_t)v }, 3, argv[1]);
    }
    if (!strcmp(cmd, "button") && argc == 2) {
        if (!find_control(on, argv[1], SIMDATA_BUTTON, &c)) return 1;
        snprintf(label, sizeof label, "%s pressed", argv[1]);
        if (send_midi(pl, (const uint8_t[]){ c.status, c.number, kSimdataButtonPress[0] }, 3, label)) return 1;
        usleep(SIMDATA_BUTTON_MS * 1000);
        snprintf(label, sizeof label, "%s released", argv[1]);
        return send_midi(pl, (const uint8_t[]){ c.status, c.number, kSimdataButtonPress[1] }, 3, label);
    }
    if (!strcmp(cmd, "midi") && argc >= 2) {
        uint8_t b[58];
        size_t n = 0;
        for (int i = 1; i < argc; i++) {
            char *end = NULL;
            long v = strtol(argv[i], &end, 16);
            if (end == argv[i] || *end || v < 0 || v > 255 || n == sizeof b) { help(stderr); return 2; }
            b[n++] = (uint8_t)v;
        }
        return send_midi(pl, b, n, "midi");
    }
    if (!strcmp(cmd, "port") && argc == 2) {
        int port = !strcasecmp(argv[1], "B") ? 1 : !strcasecmp(argv[1], "A") ? 0 : -1;
        if (port < 0) { help(stderr); return 2; }
        if (port == 1 && on->usb_ports == 1) { printf("The %s has one USB port, A.\n", on->name); return 1; }
        if ([s[@"replay"] boolValue]) { printf("A replay's port is the tester's: sixtysim replay off first.\n"); return 1; }
        bool z = [s[@"z"] boolValue];
        simulator_write(pl, @{ @"cmd": @"on", @"pid": @(on->pid), @"z": @(z), @"port": @(port) });
        if (wait_state(pl, ^bool(NSDictionary *d) { return [d[@"on"] boolValue] && [d[@"port"] intValue] == port; })) {
            printf("The simulated mixer didn't come back on port %s.\n", port ? "B" : "A");
            return 1;
        }
        print_status(simulator_state(pl));
        return 0;
    }
    if (!strcmp(cmd, "other-port") && argc == 2 && (!strcmp(argv[1], "on") || !strcmp(argv[1], "off"))) {
        if (on->usb_ports == 1) { printf("The %s has one USB port.\n", on->name); return 1; }
        NSDictionary *before = simulator_state(pl);
        if (simulator_write(pl, @{ @"cmd": @"other", @"on": @(argv[1][1] == 'n') })) { printf("Refused.\n"); return 1; }
        if ([simulator_state(pl)[@"dropped"] unsignedIntValue] > [before[@"dropped"] unsignedIntValue])
            printf("The other port changed, but its report was dropped: the mixer's reports are off.\n");
        else printf("A computer %s the other USB port.\n", argv[1][1] == 'n' ? "connected to" : "left");
        return 0;
    }
    help(stderr);
    return 2;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc >= 2 && (!strcmp(argv[1], "--version") || !strcmp(argv[1], "-v"))) { printf("sixtysim %s\n", SIXTY_VERSION); return 0; }
        if (argc >= 2 && (!strcmp(argv[1], "--help") || !strcmp(argv[1], "-h"))) { help(stdout); return 0; }
        return command(argc - 1, argv + 1);
    }
}
