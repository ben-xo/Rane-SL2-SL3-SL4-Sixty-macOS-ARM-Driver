// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * kit.h — the community test kit, sixtykit (docs/COMMUNITY-TESTING.md): its run, its results, and the one
 * interface through which it reaches the world.
 *
 * Everything the kit's steps use of the Mac, the mixer, CoreAudio and CoreMIDI goes through KitBackend:
 * backend_real.m talks to them; backend_sim.m stands in for all of them with canned inputs
 * (sixtykit --simulate), so a whole run, its results and its zip can be made and checked on a Mac with no
 * mixer and no driver, opening no device. The steps (steps.m) never know which backend they run on.
 *
 * What the kit sends the mixer is checked before any backend sees it (kit_hid_allowed, kit_midi_allowed in
 * kit.m): only the read-only queries sixtydump and sixtypanel make, and the MIDI Serato DJ Pro 2.5.5 sends
 * on every connect. Anything else stops the kit. The results file's layout is docs/KIT-RESULTS.md.
 */
#import <Foundation/Foundation.h>
#include <CoreAudio/CoreAudio.h>
#include "SixtyModels.h"
#include "RaneStatus.h"
#include "SixtyMidiSettings.h"

#define KIT_REPORT_LEN     64
#define KIT_SCHEMA_VERSION 1
#define KIT_RATE           48000.0

/* ---- What the tester reads: English or Spanish (docs/LOCALISATION.md, section 4) ---- */

/* YES when UI_LANG is es (the download's Español/Pruebas.command sets it). Results stay English. */
extern BOOL g_kit_es;
NSString *kit_l(NSString *en, NSString *es);

/* ---- Serato DJ Pro's copies (KitBackend's seratoCopies: {version, path} each) ---- */

/* A path with the home folder as ~, as the results and the diagnostic give it. */
NSString *kit_tilde(NSString *path);
/* The versions of the copies, in their order, "2.5.5, 5.1.0", or "not installed". */
NSString *kit_serato_versions(NSArray<NSDictionary *> *copies);
/* A version's copy, one in an Applications folder (/Applications, ~/Applications) first; nil if none. */
NSDictionary *kit_serato_pick(NSArray<NSDictionary *> *copies, NSString *version);
/* Where a copy is, for a prompt: "from Applications" for /Applications and ~/Applications, else "from <its
   folder>" (the home folder as ~); in Spanish "desde Aplicaciones", "desde <its folder>". */
NSString *kit_serato_from(NSString *path, BOOL es);

/* ---- Boxes and models ---- */

/* The kit's engine is the same for every Rane box it tests (the Sixty-series mixers, the SL 2, SL 3 and SL 4): each
   box is a table, tools/kit/boxes/<box>.json, made a C header at build time (tools/kit/gen-boxes.py, KitBoxes.h,
   included at the end of steps.m), with its models, its questions, its steps as rows, its facts and the texts that
   name it. The engine reads the run's box (KitRun.box, a model's box) and never names one. */
typedef struct KitBox KitBox;
typedef struct KitStep KitStep;   /* a step: a row of a box's table (below) */

/* The models a question or step applies to: a bit per model, in the order of its box's table. The Sixty-series' bits
   have names, as its steps (steps.m) test them; tools/kit/gen-boxes.py checks the table's order matches. The
   Sixty-Two Z is its own bit: it reports the Sixty-Two's product ID [inferred], so only the tester can say which it
   is. */
typedef enum { KM61 = 1, KM62 = 2, KM62Z = 4, KM64 = 8, KM68 = 16, KMALL = 31, KM62S = KM62 | KM62Z } KitModels;

typedef struct {
    const char *key;      /* --simulate's name, and the results file's model_key */
    const char *title;    /* "Sixty-Two Z" */
    KitModels bit;
    uint16_t pid;
    const char *api;      /* the Api framework's name and its functions' prefix, or NULL (the Sixty-Four, the SL boxes) */
    const char *prefix;
    const char *askEn, *askEs;  /* the question that tells it from a model before it with the same product ID, or NULL */
    const KitBox *box;
} KitModelName;
/* A model by its key, in any box; NULL if none has it. */
const KitModelName *kit_model_named(const char *key);
/* The box a real run tests: the one this build is for (KIT_DEFAULT_BOX, set by the Makefile). */
const KitBox *kit_default_box(void);
/* The model of the box with this product ID (its first, where two share one); NULL if none. */
const KitModelName *kit_model_for_pid(const KitBox *b, uint16_t pid);
/* The box's models a bit set names: "the Sixty-One and Sixty-Eight". */
NSString *kit_models_text(const KitBox *b, KitModels m);

/* ---- The mixer's own words (labels.m): every control a prompt names, by the text printed on the model's panel
   (tools/sim/simdata.json's panel; docs/TEST-DESIGN.md, goal 5) ---- */

/* A prompt's template with each {placeholder} filled for the model (labels.m lists them): ch is the channel a {ch...}
   means (1 = the leftmost), port the USB port this Mac is on (1 = A, 2 = B, 0 = not known); es the language. */
NSString *kit_fill(const KitModelName *m, int port, int ch, NSString *tmpl, BOOL es);
/* A channel's place: "the leftmost channel". */
NSString *kit_place(const KitModelName *m, int ch, BOOL es);
/* Whether the model has the control ("fx.usb_insert_b"). */
BOOL kit_has_control(const KitModelName *m, NSString *id);
/* The labels no drawing shows that the kit names on the model (the panel's "?"): each {id, ids (its
   docs/OPEN-QUESTIONS.md PANEL questions), guess (the manual's own name), tag, source}. */
NSArray<NSDictionary *> *kit_unconfirmed(const KitModelName *m);
/* Why the model has no such step, with its source, for a procedure the model doesn't have; nil if it has it. */
NSString *kit_none(const KitModelName *m, NSString *procedure);
/* The model whose labels the prompts' reminder uses: called once the model is known, before the plan. */
void kit_prompts_for(const KitModelName *m);

/* ---- Audio ---- */

/* Fills the output buffer: nch channels interleaved, frames frames, the first at sampleTime. Runs on the
   IO thread (or the simulation's), so it must not allocate or block. */
typedef void (^KitGenerator)(float *out, UInt32 nch, UInt32 frames, double sampleTime);

@interface KitAudioSpec : NSObject
@property (copy) KitGenerator generator;   /* nil: silence */
@property UInt32 bufferFrames;             /* the IO buffer size to ask for; 0 = the device's */
@property double maxSeconds;               /* room for this much capture */
@end

/* One IO cycle's timestamps. */
typedef struct { double in_sample, out_sample; uint64_t host_ns; UInt32 frames; } KitCycle;

@interface KitCapture : NSObject
@property UInt32 nch;                      /* input channels */
@property UInt32 nchOut;                   /* output channels */
@property NSMutableData *samples;          /* float, frames x nch, interleaved */
@property size_t frames;
@property NSMutableData *cycles;           /* KitCycle, one per IO cycle */
@property double firstInSample, firstOutSample;
@property UInt32 bufferFrames;             /* the IO buffer size in use */
@property double rate;
@property int inputGaps;                   /* cycles whose input didn't follow on from the last */
@property int overloads;                   /* the HAL's IO overloads */
- (const float *)data;
@end

/* ---- The backend ---- */

/* How a prompt is answered. */
typedef enum {
    KitAskDo,         /* do something, then Return */
    KitAskText,       /* type an answer */
    KitAskOptional,   /* the same, where Return alone skips it: its text says so */
    KitAskYesNo,      /* y/s or n */
} KitAskKind;

/* How long a prompt that waits on a condition gives the tester: at least KIT_WAIT_PERSON for anything a person
   walks over to do, at the mixer or the Mac (docs/TEST-DESIGN.md, goal 7); KIT_WAIT_FETCH for an optional step that may
   mean fetching another device (a hub, a second computer or mixer, an SL box). A typed answer waits without
   limit. */
#define KIT_WAIT_PERSON 300.0
#define KIT_WAIT_FETCH  600.0
/* How long the kit waits for the driver to have a device for a mixer the USB registry shows, before it carries on
   with only the steps that need no driver. The driver connects a mixer as its hot-plug watch sees it appear,
   retrying for about a second (plugin/engine/lifecycle.inc.m, connect_box), so a minute leaves room for a slow Mac and for
   coreaudiod restarting the driver [inferred]. */
#define KIT_UNTIMED (-1)   /* a step's time (KitStep.est) when no run has timed it yet */
#define KIT_WAIT_DRIVER 60.0

/* The two checks that say why a run tested less than it could, named by the box's table: the box in the USB registry
   (recorded by the start, and failed by a safety stop), and the driver's device for it (failed once it has had none
   for KIT_WAIT_DRIVER). */
#define KIT_CHECK_MIXER(k)  kit_text_en((k).box, KT_CHECK_MIXER)
#define KIT_CHECK_DRIVER(k) kit_text_en((k).box, KT_CHECK_DRIVER)
/* A control step ends once the control has moved and then sent nothing for this long: the move is done, with no
   Return to press (steps.m, capture_control). */
#define KIT_CONTROL_QUIET 3.0
/* How far a knob or fader must go in a control step to count as moved: one left alone still sends a step or two now and
   then [measured: #12, a Sixty-Two: its MID between 93 and 98 through the whole run]. */
#define KIT_CONTROL_LEAST 16
/* A setting the kit waits for (steps.m, settle) is right once the mixer has reported it right for this long: the move is over. */
#define KIT_SETTING_HELD 1.5
/* The least peak, in dBFS on any input, that counts as a source playing, and as a loud one [measured: #8, a Sixty-Four: a
   source on the leftmost channel -24, and -9 with its meter's top lamp lit; its other inputs, with nothing playing, -77
   to -80; #12, a Sixty-Two: -72 to -79 with nothing playing, and -55 of an empty input's noise on Record In]. */
#define KIT_SOURCE_DBFS (-45.0)
#define KIT_LOUD_DBFS   (-20.0)

/* Everything the kit shows a tester is printed with kit_print: whole lines, as printf would print them, none over
   KIT_COLUMNS columns, the width of a new Terminal window (docs/LOCALISATION.md, "80 columns"). A longer line is broken
   at its spaces and carries on under its own text, past a prompt's >>>, a result's PASS or a list's dash, as wrap80
   does for the download's commands; the kit does it itself, since a line that is piped arrives late. A word is never cut:
   one longer than a line, as a path can be, has a line to itself. A line that carries on ends with a space, which
   doesn't show, and no other does: kittest.py puts the lines together again by it. What a program reads (--probe,
   --list-ids, --check-loopback) is printed with printf.
   kit_keep(text): text, in a line for kit_print, isn't broken at its own spaces: for a path. */
#define KIT_COLUMNS 80
void kit_print(const char *fmt, ...) __attribute__((format(printf, 1, 2)));
NSString *kit_wrap(NSString *text);
NSString *kit_keep(NSString *text);

/* Every prompt, whichever backend shows it, in the format shared by the kit and the hwtest scripts
   (docs/TEST-DESIGN.md, goals 5 and 6; docs/LOCALISATION.md): two lines from one print, newline-terminated and
   flushed before the kit waits,
       >>> <instruction>
           (waits up to <n> s for the change; <key>)      or      (waits for your answer; <key>)
   The instruction is in the tester's language (a typed answer's keys end it); the second line is never
   translated. kit_prompt_ask is for an answer (it waits without limit, except as kit_ask_wait says);
   kit_prompt_wait for a condition the kit watches for, up to seconds. */
void kit_prompt_ask(NSString *key, NSString *text, KitAskKind kind);
void kit_prompt_wait(NSString *key, NSString *text, double seconds);
/* One line before the run: what the tester will need, and the main and headphone levels down, named as the
   model prints them once kit_prompts_for has been told the model. */
void kit_print_intro(const KitModelName *m, BOOL simulated);
/* How long the first prompt of a guided group that watches for a change waits: the time to walk there
   (SIXTYKIT_GATE_WAIT, default 900 s). */
double kit_gate_wait(void);

/* Serato DJ Pro's bundle ID, the same in every version [read: CFBundleIdentifier in 2.5.5's and 5.1.0's
   Info.plist], and its executable's name. */
#define KIT_SERATO_ID  @"com.serato.seratodj"
#define KIT_SERATO_EXE "Serato DJ Pro"

/* In the driver's log where the system log couldn't be read: without it, that looks like nothing logged. */
#define KIT_LOG_UNREAD @"(the system log couldn't be read)"

@protocol KitBackend <NSObject>
- (BOOL)isSimulation;
/* A debug driver's simulated mixer stands in for the mixer (its status says simulated: docs/SIMULATOR.md, which
   sixtysim drives): the run goes on, with nothing measured, and is stamped SIMULATED throughout (kit.m). Once
   seen, for the rest of the run. */
- (BOOL)simulatedMixer;
/* ... replaying another run's results (its status says RANE_SIMULATED_REPLAY: sixtysim replay): the run is
   stamped SIMULATED REPLAY throughout instead. Once seen, for the rest of the run. */
- (BOOL)replayMixer;
/* A debug driver's simulated mixer (simulatedMixer): move one of its controls as sixtysim does, with sixtysim's own
   arguments (@[@"xfader", @"127"], @[@"button", @"cue1"]), so the mixer's report reaches the driver and the kit
   captures it as a tester's move. NO if it couldn't: sixtysim isn't installed (only the debug run-through package
   installs it), or it refused. */
- (BOOL)simulatorMove:(NSArray<NSString *> *)args;
/* Seconds since the run started, on the clock every timestamp below uses. */
- (double)now;
- (void)sleep:(double)seconds;

/* The tester. text is already in the tester's language. Returns nil if the tester can't do it (skip),
   otherwise what was typed (@"" for KitAskDo; @"y" or @"n" for KitAskYesNo). key names the prompt, so a
   simulation can act it out and give its scripted answer. */
- (NSString *)ask:(NSString *)key text:(NSString *)text kind:(KitAskKind)kind;
/* Show text, then wait until cond holds (YES), the tester skips or the timeout passes (NO). */
- (BOOL)waitFor:(NSString *)key text:(NSString *)text until:(BOOL (^)(void))cond timeout:(double)seconds;
/* Say something to the tester. */
- (void)say:(NSString *)text;

/* The Mac: macos, arch ("Apple silicon" / "Intel"), process_arch, mac_model, rosetta (bool). */
- (NSDictionary *)macInfo;
/* What is installed: driver_version, kit_paths ({path: present}), serato_version, rane_midi_plugins
   ({name: archs}), midiserver_archs. */
- (NSDictionary *)installed;
/* Strings that must never reach the results: the home folder, user names, host names, the Mac's serial. */
- (NSArray<NSString *> *)privateStrings;

/* The USB registry (read only, nothing opened): every Sixty-series device (vendor 0x1cc5, a Sixty product
   ID or alternate ID), each as {props: {...}, interfaces: [{...}], children: [...]}. */
- (NSArray<NSDictionary *> *)usbDevices;
/* IOServiceNameMatching(name), as Serato DJ Pro looks the mixer up: {found, class, idVendor, idProduct}. */
- (NSDictionary *)nameMatch:(NSString *)name;

/* The driver's CoreAudio device for the attached mixer: present (and *pid set), or not. */
- (BOOL)driverDevice:(uint16_t *)pid;
/* 'sixs'. */
- (BOOL)status:(RaneStatusPacket *)st;
/* The device's properties: name, uid, rate, rates, channels in/out, latency and safety offsets, buffer
   frame range, clock domain; other_devices (a count), rane_clock_domains (other Rane devices' clock
   domains, no names). */
- (NSDictionary *)audioDeviceInfo;
/* One 'sixh' write and read: req (64 bytes, already allowed by kit.m) in, the reply out. */
- (BOOL)hid:(const uint8_t *)req reply:(uint8_t *)reply;
/* 'sixq': from now on, every report this process reads is passed to handler, with its time. */
- (void)startReports:(void (^)(double t, NSData *report))handler;

/* CoreMIDI: the mixer's MIDI device {found, name, manufacturer, model, unique_id, offline, entities,
   sources, destinations}, and other_devices (a count). */
- (NSDictionary *)midiInfo;
/* Listen to the mixer's MIDI source; every message received is passed to handler, with its time. */
- (BOOL)midiOpen:(void (^)(double t, NSData *bytes))handler;
/* Send to the mixer's MIDI destination (already allowed by kit.m). */
- (BOOL)midiSend:(NSData *)bytes;
- (void)midiClose;

/* Whether macOS has refused the app running the kit (Terminal, as a tester runs it) the microphone: every capture is
   then silence, whatever the box sends (docs/COMMUNITY-TESTING.md, "The microphone"). nil while it is allowed, or not
   asked yet (macOS asks at the first capture); otherwise why, for the results. Reading it raises no prompt. */
- (NSString *)microphoneRefusal;
/* The same status in a word, for the results: "allowed", "refused", "restricted", or "undecided": not asked yet, or asked
   and not answered. While it is undecided, no stream starts until the question is answered. */
- (NSString *)microphoneStatus;
/* Has macOS ask its question, if it is undecided: a silent stream on the mixer, which macOS holds while it asks, started
   away from the caller and stopped as soon as it runs. Called again while one is still held, it does nothing. */
- (void)askMicrophone;
/* Audio on the mixer's device: start IO (nil = started, else why not); stop it and take the capture. */
- (NSString *)audioStart:(KitAudioSpec *)spec;
- (KitCapture *)audioStop;

/* The driver's log (subsystem com.rane.sixty) since time t, as text: from the stream startDriverLog writes, and
   before it began, from the system log. */
- (NSString *)driverLogSince:(double)t;   /* with the line KIT_LOG_UNREAD in it if the system log couldn't be read */
/* Stream the driver's log to path, appended, for the rest of the run, synced to disk every 5 s
   (docs/TEST-DESIGN.md, goal 12): a crash, even of the Mac, can't take more than the last few seconds. The file
   is the run's own, unscrubbed, so it is a hidden one, kept out of the zip; the zip gets driver-log.txt,
   scrubbed, at the end. */
- (void)startDriverLog:(NSString *)path;
/* The Mac's sleeps and wakes since time t: "Sleep" / "Wake" lines from the power log. */
- (NSArray<NSString *> *)powerEventsSince:(double)t;
/* coreaudiod's process ID (0 if not running). */
- (int)coreaudiodPid;
/* The process CoreAudio runs the driver in, which a crash in the driver restarts, found as
   tools/latency/driver-host.sh finds it (SYS-09): {case, pid, name}. case: own, its own host process, by its
   exact name, "Core Audio Driver (SixtyDevice.driver)", as every macOS runs it [read: Apple's
   AudioServerPlugIn.h]; none, no such process (the driver isn't loaded), pid 0. name: the process name it is looked
   for by. */
- (NSDictionary *)driverHost;
/* Serato DJ Pro is running: a process whose executable is named "Serato DJ Pro", as every version names it
   [read: CFBundleExecutable in 2.5.5's and 5.1.0's Info.plist]. */
- (BOOL)seratoRunning;
/* Every copy of Serato DJ Pro on the Mac, found by its bundle ID (KIT_SERATO_ID), not by its name: a tester can
   rename a copy, or keep several versions side by side. Spotlight finds the copies it has indexed
   (kMDItemCFBundleIdentifier), and a scan of /Applications and ~/Applications (an app there, or in a folder
   there) the ones it hasn't. Each {version, path}, sorted by path; the version "" if its Info.plist gives none. */
- (NSArray<NSDictionary *> *)seratoCopies;
/* Open a copy of Serato DJ Pro (`open`, through kit_run_program): NO if macOS refused at once. Whether it then runs is
   seratoRunningCopy's to say. */
- (BOOL)openSerato:(NSString *)path;
/* The copy of Serato DJ Pro that is running, from its process (its executable's path, then its Info.plist):
   {version, path}, or nil if none runs. */
- (NSDictionary *)seratoRunningCopy;

/* The model's Api framework as Serato DJ Pro 2.5.5 loads it, probed in a child process (its own 'sixq'
   reader), in the given architecture: {loaded, opened, port_callback, port_status, hidimsg_reports, error}.
   Only calls that send the allowed queries are made: open, get_usb_port_status, get_all_controls. */
- (NSDictionary *)apiProbe:(const KitModelName *)m arch:(NSString *)arch;
/* A box with a command-line panel of its own (the SL boxes' slNpanel, the table's driver.panel): the panel run with
   these arguments and its output, or nil if it failed; started in the background, then stopped (Ctrl-C's signal) and
   its output and exit status taken. KitRun's panel: allows only the panel's read-only commands. A Sixty-series backend
   has no such panel: nil and NO. */
- (NSString *)panelRun:(NSArray<NSString *> *)args;
- (BOOL)panelStart:(NSArray<NSString *> *)args;
- (NSString *)panelStop:(int *)status;
/* The counts macOS keeps for the USB ports to the mixer (sixtydiag --ports): a line for the mixer's port and each hub's,
   "port of <what>, location ID 0x<n>: connections <n>, ...", or one line saying why there are none; nil if the
   diagnostic couldn't be run. */
- (NSString *)usbPorts;
/* The text of each diagnostic file (rane-sixty-diagnostic-*.txt) on the Desktop, newest first. */
- (NSArray<NSString *> *)diagnostics;
/* A diagnostic taken now (sixtydiag --stdout: read-only, scrubbed), or nil if it couldn't be. */
- (NSString *)diagnosticNow;
/* A Finder window on the file's folder, with the file selected. */
- (void)reveal:(NSString *)path;
@end

/* The real backend, for the box a run tests (its driver's log, host process and diagnostic come from its table). */
id<KitBackend> kit_real_backend(const KitBox *box);
/* driverSim: the kit's simulation stands in for a debug driver's simulated mixer as well (for make kittest's
   check of the stamping): the status's simulated it gives, 0 for none, RANE_SIMULATED (its names carry
   " (SIMULATED)") or RANE_SIMULATED_REPLAY (" (SIMULATED REPLAY)"). */
id<KitBackend> kit_sim_backend(const KitModelName *model, NSDictionary *answers, uint32_t driverSim);
/* The simulation of a box whose table gives its own (its sim, backend_sim_box.m); kit_sim_backend returns it for such a
   box. */
id<KitBackend> kit_sim_box_backend(const KitModelName *model, NSDictionary *answers);
/* The USB registry's view of a simulated mixer of model sm on port (0 = A), marked simulated: the kit's
   simulation's, and the real backend's for a debug driver's simulator, which has no USB device. */
NSDictionary *kit_sim_usb_entry(const RaneModel *sm, int port, BOOL streaming, NSString *serial);

/* How long a typed answer waits, in seconds; 0 is without limit, as in every run with a mixer. Only in a run
   against a debug driver's simulator, and only when SIXTYKIT_ASK_WAIT is set (make runthrough sets it to its own
   questions' limit, tools/runthrough.sh), does it run out: nobody answering is then taken as x. */
double kit_ask_wait(id<KitBackend> be);
/* A line typed at the terminal, without its newline; nil at the end of input, or once limit seconds (> 0) pass
   with nothing typed, *late then set. */
NSString *kit_read_line(double limit, BOOL *late);
/* Says that nobody answered within limit seconds, and that the run goes on as if x had been typed. */
void kit_say_no_answer(double limit);

/* The first setting the loopback needs that the mixer reports wrong, "<what is wrong>|<what to do>"; nil: none (steps.m). */
@class KitRun;
NSString *kit_loopback_wrong(KitRun *k);

/* ---- A run the tester ends early ---- */

/* From now on Ctrl-C (SIGINT), the window closed (SIGHUP) and SIGTERM end the run early instead of the process: the step under
   way is left undone, the closing steps that need no mixer run, and the zip is made (kit_run_all). Ctrl-C once more ends it
   there and then. Either way every program the kit started in the background is stopped. */
void kit_catch_stop(void);
/* On the run's own thread: leaves the step under way (a KitStopped exception) if the run has been told to end; between
   steps, nothing until the next one starts. Called by the backends wherever they wait. */
void kit_check_stop(void);
extern NSString *const KitStopped;
/* A program started by kit_start_program, for the kit's life: stopped with it, however it ends short of being killed. */
void kit_stop_with_kit(NSTask *t);

/* ---- The run ---- */

@interface KitRun : NSObject
@property id<KitBackend> be;
@property const KitModelName *model;      /* what the tester says the box is */
@property const KitBox *box;               /* its box: its table (the model's) */
@property const RaneModel *sm;            /* a Sixty-series mixer's entry in the driver's model table; NULL for another box */
@property NSString *outDir;                /* the results folder */
@property double level;                    /* test tone level, linear (default -30 dBFS) */
@property NSMutableDictionary *config;
@property NSMutableDictionary *scratch;    /* what steps keep for later steps: saved for a resume, never in the results */
@property NSMutableDictionary *parts;      /* id -> {part -> {status, value, evidence, notes}} */
@property NSMutableArray *validation;
@property NSMutableDictionary *stepState;  /* step key -> {status, seconds} */
@property BOOL loopbackWorks;              /* the loopback through the mixer carries the tone (CH-06) */
@property BOOL simulatedMixer;             /* the backend's simulatedMixer, from the start of the run: every file
                                              but the results and the summary is named and headed SIMULATED, and
                                              so is every record */
@property BOOL replayMixer;                /* ... and the backend's replayMixer: stamped SIMULATED REPLAY, and its
                                              files' names start SIMULATED-REPLAY- */
@property NSMutableArray *stepParts;       /* the parts the running step has recorded ({qid, status, notes}), and */
@property NSMutableArray *stepChecks;      /* ... the results of the checks it printed (PASS, FAIL, SKIP): its result line
                                              (kit_run_all) */
@property NSString *awaitingTester;        /* the guided group whose first prompt hasn't been answered yet: its gate */
@property NSString *nobody;                /* set once that prompt saw nobody: why every later guided step is skipped */
@property BOOL stopped;                    /* a safety stop: no more steps but the closing ones, that need no mixer */
@property NSString *noDriver;              /* set once the driver has had no device for the mixer for KIT_WAIT_DRIVER:
                                              why every step that needs the driver is skipped from then on */
@property double runStart;                 /* when the run started, on this session's clock (before 0 in a run carried
                                              on from an earlier session): where a log read over the whole run starts */
@property double usbSince;                 /* when this session's steps started, on its clock: from then on a disconnect
                                              in the driver's log that no step accounts for is asked about (USB-06) */
@property int unplugsExpected;             /* the disconnects this session's steps account for: each unplug they asked
                                              for and saw, and any a sleep they asked for brought */
@property BOOL forTester;                  /* the running step is one for the tester, in a guided phase: its first
                                              prompt and the first change it sees time the steps at the mixer */
@property NSString *micRefused;            /* set once macOS is seen to refuse the kit the microphone (the backend's
                                              microphoneRefusal): why every step that measures the capture is skipped */
@property BOOL micAsked;                   /* this session has asked the tester to answer macOS's question about the
                                              microphone (kit_microphone) */
@property NSMutableArray *stepCheckNames;  /* the names of the checks the running step has made */
@property const KitStep *step;             /* the running step's row: a step that serves several boxes reads its facts */

/* Record one part of a question's answer. status: answered, partial, skipped, not-asked, failed. */
- (void)part:(NSString *)qid name:(NSString *)part status:(NSString *)status value:(id)value
    evidence:(NSArray *)evidence notes:(NSString *)notes;
/* A step's result line, for a step that records no question and runs no check: "    SKIP  <text>". */
- (void)resultLine:(NSString *)mark text:(NSString *)text;
/* Record a validation check: result pass, fail or skip. */
- (void)check:(NSString *)name result:(NSString *)result detail:(NSString *)detail;

/* The mixer, through the driver: send one query or Hidi message (allowed ones only), with its reply. */
- (BOOL)query:(uint8_t)op reply:(uint8_t *)reply;
- (BOOL)hidi:(NSData *)midi reply:(uint8_t *)reply;
- (BOOL)midiSend:(NSData *)midi;

/* Audio on the mixer's device, through the backend (audioStart:), counting the streams the run started
   (scratch streams_run, kept over a resume), which FMT-03 needs the driver's log to show. */
- (NSString *)audioStart:(KitAudioSpec *)spec;

/* The reports read from 'sixq', and the MIDI received from CoreMIDI, between two times: arrays of
   {t, bytes}. */
- (NSArray<NSDictionary *> *)reportsFrom:(double)t0 to:(double)t1;
- (NSArray<NSDictionary *> *)midiFrom:(double)t0 to:(double)t1;

/* Is the mixer here, alone and running its firmware, in the USB registry? nil if so, else what isn't, in the
   tester's language. Nothing is sent: the driver is a separate question (driverDevice:). */
- (NSString *)usbProblem;
- (void)startListening;   /* to the mixer's reports, which reportsFrom:to: gives */
- (BOOL)statusNow:(RaneStatusPacket *)st;

/* A box's own panel (the backend's panelRun:), read only: status, stream, watch and --version, and nothing else (a
   safety stop otherwise), each recorded in sent.txt. boxStatus is its status's fields ("Firmware Ver" -> "2.00"), empty
   if it couldn't be read. */
- (NSString *)panel:(NSArray<NSString *> *)args;
- (BOOL)panelStart:(NSArray<NSString *> *)args;
- (NSString *)panelStop:(int *)status;
- (NSDictionary<NSString *, NSString *> *)boxStatus;

/* The tester, through the backend (kit_prompt_ask, kit_prompt_wait). */
- (NSString *)ask:(NSString *)key en:(NSString *)en es:(NSString *)es kind:(KitAskKind)kind;
- (BOOL)waitFor:(NSString *)key en:(NSString *)en es:(NSString *)es until:(BOOL (^)(void))cond timeout:(double)s;
- (void)sayEn:(NSString *)en es:(NSString *)es;

/* A capture file's path within the folder: captures/<name>, its name stamped SIMULATED- in a run against
   the driver's simulator. */
- (NSString *)capture:(NSString *)name;
/* What a run against the driver's simulator says in every file and record: SIMULATED, or SIMULATED REPLAY
   against a replay. */
- (NSString *)stamp;
/* Files in the results folder, scrubbed of anything private: the path within the folder (stamped too, as
   capture: says). */
- (NSString *)writeText:(NSString *)text name:(NSString *)name;
- (NSString *)writeJSON:(id)obj name:(NSString *)name;
- (NSString *)writeWav:(KitCapture *)cap from:(size_t)frame frames:(size_t)n name:(NSString *)name;
- (NSString *)scrub:(NSString *)text;
- (void)save;
/* Resume from the folder's saved state; NO if there is none for this model. */
- (BOOL)load;
/* Listen to the mixer's MIDI again (after MIDIServer restarted). */
- (void)reopenMidi;
@end

/* Every program the kit starts, in either backend or in kit.m, goes through here (AGENTS.md, "Safety first": no
   flasher runs, in any form):
   it is recorded first, before it starts, in the results' captures/programs.txt (its path, its
   arguments as a JSON array, scrubbed), which make kittest reads; then run, in cwd (nil: the kit's). Returns
   what it printed, or nil if it couldn't start or exited non-zero. */
NSString *kit_run_program(NSString *path, NSArray<NSString *> *args, NSString *cwd);
/* The same, for a program that runs on in the background, its output to out: started, not waited for. Returns nil, and
   starts nothing, if it couldn't start or out is nil (a file that couldn't be opened). */
NSTask *kit_start_program(NSString *path, NSArray<NSString *> *args, NSFileHandle *out);

/* The user's home folder, user names and host names: what kit.m scrubs, whatever the backend. */
NSArray<NSString *> *kit_user_strings(void);

/* The safety gate: what the kit may send the mixer (kit.m). */
BOOL kit_hid_allowed(const uint8_t req[KIT_REPORT_LEN], const RaneModel *sm, NSString **why);
BOOL kit_midi_allowed(const uint8_t *bytes, size_t n, const RaneModel *sm, NSString **why);

/* Whether MIDI from the mixer says anything: a byte that isn't real-time (F8 and above). The Sixty-Four sends its
   beat clock all the time, so a report or a message with only real-time bytes answers nothing. */
BOOL kit_has_message(const uint8_t *bytes, size_t n);
/* Whether a sysex has the shape of the Sixty-Four's answer to the handshake request. */
BOOL kit_is_handshake_answer(const uint8_t *bytes, size_t n);

/* The questions and steps: each box's, from its table (tools/kit/boxes/<box>.json). */
typedef struct {
    const char *id;
    char kind;           /* 'a' auto, 'g' guided, 's' special (a setup a tester may not have), 'u' unsafe, 'n' none: as the
                            box's docs/OPEN-QUESTIONS.md gives it */
    KitModels models;    /* the models it applies to */
    const char *reason;  /* why it isn't asked (unsafe and none, and special with no step) */
} KitQuestion;
/* The phases of a run, in the order they run (docs/TEST-DESIGN.md, goal 2: every automatic part first, then the tester's
   steps, grouped by where the tester is). No gate: each guided group's first prompt is its gate. */
typedef enum {
    KitPhaseStart,       /* at the Mac, as the run starts: nothing else may use the box */
    KitPhaseAuto,        /* automatic: nothing to do */
    KitPhaseMac,         /* at the Mac: typed answers, Serato DJ Pro */
    KitPhaseMixer,       /* at the mixer: controls, selectors, faders, listening to tones */
    KitPhasePhysical,    /* unplug and replug, the jacks, sleep, a hub, a second computer or mixer */
    KitPhaseFinish,      /* to finish, at the Mac: an install again, the whole run's analysis, uninstall */
    KitNPhases
} KitPhase;

/* Whether a step's results come from what the Mac captures, which macOS turns to silence when it has refused the app
   running the kit the microphone (kit_run_all skips such a step then, saying why). */
typedef enum {
    KitCaptureNone = 0,  /* nothing it records depends on the capture */
    KitCaptureAlways,    /* it measures the capture */
    KitCaptureCable,     /* it measures the capture only with the loopback cable in (kit_leave_out "listening"); without it,
                            the tester listens */
} KitCapture_t;

struct KitStep {
    const char *key;
    const char *section;  /* its section of the box's test script (docs/COMMUNITY-TESTING.md), for the results */
    const char *ids;     /* the questions it answers, comma-separated */
    KitModels models;
    void (*run)(KitRun *k);
    const char *en, *es; /* its title, for the tester */
    KitPhase phase;
    char kind;           /* 'g' guided (it asks the tester something), 'a' automatic */
    int est;             /* seconds, as a timed run took (the box's table says which): the tester's time for a guided step,
                            the run's for an automatic one; KIT_UNTIMED if no run has timed it */
    int wait;            /* its longest wait on a condition, in seconds; 0: its prompts only ask (wait=none) */
    KitModels waitOnly;  /* the models that wait applies to (0: all of them; the others ask only) */
    const char *after;   /* an automatic step in a guided group: the guided setup it measures, run just before */
    const char *planEn, *planEs; /* what the tester does, for the plan, in one line (a guided step or one with after) */
    KitCapture_t capture;  /* whether its results come from the capture */
    BOOL noDriver;       /* it needs no driver: it reads the Mac, the USB registry or the system log only */
    const char *simSkip; /* against a debug driver's simulated mixer: why it isn't run there, or NULL if it is */
    const char *args;    /* its row's own facts, as JSON (a step that serves several boxes reads them: kit_step_args) */
};

/* A control or socket as printed on a box whose prompts name it from its table (the SL boxes; the Sixty-series' come
   from tools/sim/simdata.json's panel, labels.m): {<id>} in a prompt is en or es, {q:<id>} the label alone, quoted. */
typedef struct { const char *id, *label, *en, *es, *source; } KitPanelLabel;

typedef struct { const char *en, *es; } KitWords;

/* The texts that name the box, each English and Spanish, from its table's "texts" (tools/kit/gen-boxes.py reads this
   list between its two markers, and checks every box gives each one). */
typedef enum {
    /* >>> kit texts */
    KT_WELCOME,          /* a real run's first line */
    KT_SIM_HEADER,       /* a simulated run's first line, after "sixtykit <version>: ": {model} */
    KT_SUMMARY_TITLE,    /* summary.txt's first line (English) */
    KT_SIMULATED_NOTE,   /* ... after it in brackets, for the kit's own simulation (English) */
    KT_CHECK_MIXER,      /* the check that the box is here, running its firmware, alone (results, English) */
    KT_CHECK_DRIVER,     /* the check that the driver has a device for it (results, English) */
    KT_REMINDER_DEFAULT, /* the intro's reminder of the levels, before the model is known */
    KT_REMINDER,         /* ... once it is: a template, in the model's words (kit_fill) */
    KT_INTRO_TIMED,      /* the intro's time, on the model the box's times come from: {total}, {auto}, {guided} */
    KT_INTRO_UNTIMED,    /* ... on any other: {timed_total} on a {timed_model} */
    KT_INTRO_NEED,       /* what the tester needs */
    KT_INTRO_SIMULATED,  /* against a debug driver's simulated mixer, what to expect and do (two lines) */
    KT_PLAN_LEGEND,      /* the plan's legend: where its times come from */
    KT_USB_NONE,         /* the USB registry shows no box */
    KT_USB_MANY,         /* ... more than one */
    KT_USB_ALTERNATE,    /* ... one under its alternate identity */
    KT_USB_UPDATER,      /* ... one in its firmware updater, or with no firmware */
    KT_PLUG,             /* preflight: connect it */
    KT_ONE,              /* preflight: leave one connected */
    KT_POWER,            /* preflight: switch it off and on */
    KT_DIAG_SAVED,       /* preflight: the diagnostic saved instead: {path}, {repo} */
    KT_WAIT_DRIVER,      /* waiting for the driver to pick it up */
    KT_NO_DRIVER,        /* the driver never did: the run goes on without it */
    KT_NO_DRIVER_WHY,    /* ... the reason the steps that need it give (results, English) */
    KT_NO_DRIVER_DETAIL, /* ... the check's detail: {seconds} (results, English) */
    KT_NOBODY,           /* nobody came to a guided group's first prompt: {seconds}, {group}, {key} (results, English) */
    KT_DONE_NO_DRIVER,   /* the run's last lines, after a run without the driver */
    KT_WHAT_NOW,         /* the run's last lines: {how}, {dir}, {zip}, {repo}, {again} */
    /* <<< kit texts */
    KT_COUNT
} KitTextId;

struct KitBox {
    const char *key;             /* "sixty", "sl2" */
    const char *slug;            /* in file names: rane-<slug>-results-..., rane-<slug>-diagnostic-... */
    const char *repo;            /* its GitHub repository, for the issues link */
    const char *timedModel;      /* the model its steps' times come from (KIT_UNTIMED where no run timed one) */
    const char *driverBundle;    /* "SixtyDevice.driver": its host process is "Core Audio Driver (<it>)" */
    const char *subsystem;       /* the driver's log subsystem */
    const char *driverPlist;     /* the installed driver's Info.plist */
    const char *panel;           /* the installed command-line panel */
    const char *diag;            /* the diagnostic, run with --stdout: a path, or a file beside the kit (kit_diag_path) */
    const char *serialAll;       /* the USB serial every box gives; any other is recorded only as "other" */
    uint16_t vendor;             /* its USB vendor ID */
    uint16_t updaterBcd;         /* bcdDevice in its firmware updater; 0 if it has none */
    BOOL firmwareByName;         /* running firmware shows as a USB product name (the SL 3), not as bcdDevice > 0 */
    const uint16_t *altPids;     /* product IDs it may show that aren't a model's (an alternate identity) */
    size_t nAltPids;
    const KitModelName *models;
    size_t nModels;
    const KitQuestion *questions;
    size_t nQuestions;
    const KitStep *steps;
    size_t nSteps;
    const KitPanelLabel *panelLabels;   /* NULL: the Sixty-series' labels come from the simulator's panel data */
    size_t nPanel;
    KitWords phases[KitNPhases]; /* each phase's title */
    KitWords texts[KT_COUNT];
    const char *sim;             /* the kit's own simulation of a box the simulator's facts don't cover (kit_sim_backend), as JSON */
};
extern const KitBox kKitBoxes[];
extern const size_t kKitNBoxes;
/* A box's text, in the tester's language (kit_l); with each {name} in it replaced by vars[name]. */
NSString *kit_text(const KitBox *b, KitTextId t);
NSString *kit_text_en(const KitBox *b, KitTextId t);
NSString *kit_subst(NSString *tmpl, NSDictionary<NSString *, NSString *> *vars);
/* The running step's row's own facts (KitStep.args), parsed. */
NSDictionary *kit_step_args(const KitStep *s);
/* What the run leaves out (sixtykit --leave-out FILE, the file tools/validate.sh writes beside the kit): "listening",
   the loopback cable is in, so nothing is to be heard and the audio checks measure through it; "serato", the Serato
   step; "heard", the optional question at the end. The mixers' table has no step that the first two change. */
BOOL kit_leave_out(NSString *what);
void kit_set_leave_out(NSArray<NSString *> *what);

/* The plan, for a maintainer (sixtykit --plan MODEL) and make kittest, never printed in a run (docs/TEST-DESIGN.md,
   goal 2): every guided step for the model, by phase, each with its key, a rough time, its wait and what the
   tester does, and the totals. */
void kit_print_plan(const KitModelName *m);

/* The steps of these keys as the tester knows them, in their language: "Timecode on each deck; The BPM both ways". Not
   Serato's opening and quitting, nor an automatic step that follows a guided one. */
NSString *kit_steps_named(const KitBox *b, NSArray *keys);

/* Run every step, phase by phase, resuming from the folder's state; then the records, the results file and the
   zip. There is no gate: each guided group's first prompt is one (an answer, or a change seen within
   kit_gate_wait). If nobody is there, every guided step from then on is skipped, not failed, with that reason.
   If the driver has no device for the mixer, the run waits up to KIT_WAIT_DRIVER for it; then it runs only the
   steps that need no driver (noDriver). After a safety stop (stopped), it runs the closing steps that need no
   mixer. Either way, it ends with the results and the zip, so the tester always has one file to attach. Returns
   the zip's path, or nil if it couldn't be made. */
NSString *kit_run_all(KitRun *k);

/* Before a run, real or simulated: one box of b, running its firmware under its own product ID, in the USB
   registry. If there's none, or it isn't right, the tester is asked to put it right (connect it, leave one
   connected, switch it off and on) and the kit waits for that, KIT_WAIT_PERSON a time. Returns the box's product
   ID. If it never comes right, it writes the diagnostic to dir, says to attach it to an issue, and returns 0. */
uint16_t kit_preflight(id<KitBackend> be, const KitBox *b, NSString *dir);
/* Whether macOS has refused the kit the microphone, so every capture is silence: "not run: <why>", or nil (kit.m). The
   first time it is seen, the tester is told how to put it right, and the config and a check say so. */
NSString *kit_mic_refused(KitRun *k);
/* If macOS hasn't been told whether the kit may use the microphone, has it ask and waits for the answer, in the prompt
   <step>.microphone; the answer and its time go in the config. Asks once a session, and not with nobody there. */
void kit_microphone(KitRun *k, NSString *step);
/* Why a stream didn't start, from AudioDeviceStart's error: in words where the kit knows them, with the number. */
NSString *kit_start_error(int e);
/* The results file's records, from the parts recorded (kit.m). */
NSDictionary *kit_records(KitRun *k);

/* Serato DJ Pro's deck numbering (kit.m), for every box's Serato step, once Serato DJ Pro 2.5.5 is open and before any
   prompt that names Serato's decks: the config's serato_deck_numbering (docs/KIT-RESULTS.md). Where Serato offers it,
   with four decks, the tester is asked (key) which it is set to: "a: ..." (decks 1-2 on the leftmost pair of channels,
   3-4 on the rightmost), "b: ..." (1-2 the centre pair, 3-4 the outer pair) or "don't know". ofMixer: the channels are
   those of the tester's mixer the box is cabled to, not the box's own. With fewer decks there is nothing to choose,
   and fixed is recorded, unasked. Asked once a run: an answer already in the config stands. Returns the config's
   value. */
NSString *kit_serato_numbering(KitRun *k, NSString *key, int decks, BOOL ofMixer, NSString *fixed);
/* Where Serato's decks first and first + 1 (1 or 3) are by the numbering in the config, as a prompt says it, in English
   or Spanish (es) ("the centre pair of your mixer's channels"), or, record, as the results say it, in English ("the
   centre pair of the mixer's channels"); with "don't know", both places. nil if the numbering wasn't asked. */
NSString *kit_serato_pair(KitRun *k, int first, BOOL ofMixer, BOOL es, BOOL record);
