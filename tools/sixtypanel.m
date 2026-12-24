// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * sixtypanel.m — a Rane Sixty-series mixer's status and settings from the command line
 *
 * Works while CoreAudio / Serato is streaming: everything goes through the SixtyDevice HAL plug-in
 * ('sixs' status, 'sixi' input safety offset, 'sixc' MIDI settings), which holds the mixer. The model's
 * facts (its name, channels, USB ports and settings) come from plugin/SixtyModels.h.
 *
 *   sixtypanel [status]                   the mixer's and the driver's state
 *   sixtypanel channels                   the model's input and output channels, numbered
 *   sixtypanel midi                       the MIDI settings the model has
 *   sixtypanel midi in|out <off|1-16>     the MIDI channel to the mixer (in) or from it (out)
 *   sixtypanel midi clock-send|clock-receive on|off
 *                                         beat clock from the mixer to the computer (send), or back (receive)
 *   sixtypanel safety [ms]                the input safety offset setting
 *   sixtypanel stream [seconds] [pair]    silence, or a quiet tone on one USB playback pair, and each USB
 *                                         record pair's peak every second
 *
 * The mixers run at 48 kHz only, have no thru, and have their own faders and master level, so there is
 * no rate, thru or volume command. Its exit statuses are in help(), below.
 */
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/IOUSBLib.h>
#import <IOKit/usb/IOUSBHostFamilyDefinitions.h>
#import "SixtyPassthrough.h"
#include <ctype.h>
#include <float.h>
#include <math.h>
#include <signal.h>
#include <stdatomic.h>
#include <sys/time.h>
#include <unistd.h>
#include "RaneStatus.h"          /* the driver's status packet ('sixs') */
#include "SixtyMidiSettings.h"   /* its MIDI settings ('sixc') */

#ifndef SIXTY_VERSION
#error "SIXTY_VERSION is set by the Makefile, from VERSION"
#endif
#define kSixtyPropStatus       'sixs'
#define kSixtyPropInSafety     'sixi'
#define kSixtyPropMidiSettings 'sixc'

#define SIXTY_VENDOR_ID     0x1cc5
#define SIXTY_BCD_BOOT      0x9900    /* bcdDevice of a mixer in its firmware updater */

/* ANSI colours for warnings, used only when stdout is a terminal. */
static const char *warn_on(void)  { return isatty(STDOUT_FILENO) ? "\033[31m" : ""; }
static const char *warn_off(void) { return isatty(STDOUT_FILENO) ? "\033[0m" : ""; }

/* The model's name for messages, from its uid: "sixty-two" -> "Sixty-Two". */
static const char *model_title(const SixtyModel *m) {
    static char buf[SIXTY_NMODELS][32];
    char *t = buf[m - kSixtyModels];
    if (!t[0]) {
        bool start = true;
        for (size_t i = 0; m->uid[i] && i < sizeof buf[0] - 1; i++) {
            t[i] = start ? (char)toupper((unsigned char)m->uid[i]) : m->uid[i];
            start = m->uid[i] == '-';
        }
    }
    return t;
}

/* A Sixty-series mixer in the USB registry, under its product ID or its alternate one. The driver only
   lists its device while a mixer is attached, so this tells "no mixer" from "driver not loaded". Sets
   *boot_mode if the mixer is in its firmware updater (bcdDevice 0x9900). Only the registry is read:
   nothing is opened. */
static const SixtyModel *mixer_on_usb(bool *boot_mode) {
    for (size_t i = 0; i < SIXTY_NMODELS; i++) {
        const int pids[] = { kSixtyModels[i].pid, kSixtyModels[i].alt_pid };
        for (size_t k = 0; k < 2; k++) {
            if (!pids[k]) continue;
            /* Match USB devices with the model's vendor and product IDs. */
            CFMutableDictionaryRef m = IOServiceMatching(kIOUSBHostDeviceClassName);   /* the entry the driver opens (usb_matching) */
            if (!m) return NULL;
            int v = SIXTY_VENDOR_ID, p = pids[k];
            CFNumberRef vn = CFNumberCreate(NULL, kCFNumberIntType, &v);
            CFNumberRef pn = CFNumberCreate(NULL, kCFNumberIntType, &p);
            CFDictionarySetValue(m, CFSTR(kUSBVendorID), vn);
            CFDictionarySetValue(m, CFSTR(kUSBProductID), pn);
            CFRelease(vn); CFRelease(pn);
            io_service_t svc = IOServiceGetMatchingService(kIOMainPortDefault, m);
            if (!svc) continue;
            /* Found: read its bcdDevice to tell the firmware updater from running firmware. */
            int bcd = 0;
            CFTypeRef r = IORegistryEntryCreateCFProperty(svc, CFSTR(kUSBDeviceReleaseNumber), NULL, 0);
            if (r) {
                if (CFGetTypeID(r) == CFNumberGetTypeID()) CFNumberGetValue(r, kCFNumberIntType, &bcd);
                CFRelease(r);
            }
            *boot_mode = bcd == SIXTY_BCD_BOOT;
            IOObjectRelease(svc);
            return &kSixtyModels[i];
        }
    }
    return NULL;
}

/* The driver's status ('sixs'); a shorter packet (an older driver) is zero-filled. */
static bool read_status(AudioObjectID dev, RaneStatusPacket *s) {
    AudioObjectPropertyAddress a = { kSixtyPropStatus, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef d = NULL;
    UInt32 sz = sizeof(d);
    if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &d) != noErr || !d) return false;
    memset(s, 0, sizeof *s);
    CFIndex n = CFDataGetLength(d);
    memcpy(s, CFDataGetBytePtr(d), (size_t)(n < (CFIndex)sizeof *s ? n : (CFIndex)sizeof *s));
    CFRelease(d);
    return true;
}

/* The model the driver's status names; the one its device is for (dflt) if the status hasn't one. */
static const SixtyModel *attached_model(AudioObjectID dev, const SixtyModel *dflt) {
    RaneStatusPacket s;
    const SixtyModel *m = read_status(dev, &s) ? sixty_model_for_pid((int)s.model_pid) : NULL;
    return m ? m : dflt;
}

/* The attached model's MIDI settings ('sixc'); false if the driver has none, or they are another
   model's. */
static bool read_midi(AudioObjectID dev, const SixtyModel *model, SixtyMidiSettings *ms) {
    AudioObjectPropertyAddress a = { kSixtyPropMidiSettings, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef d = NULL;
    UInt32 sz = sizeof(d);
    if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &d) != noErr || !d) return false;
    SixtyMidiSettingsBlock b;
    bool ok = CFDataGetLength(d) == (CFIndex)sizeof b;
    if (ok) memcpy(&b, CFDataGetBytePtr(d), sizeof b);
    CFRelease(d);
    if (!ok || b.model_pid != model->pid) return false;
    *ms = b.s;
    return true;
}

/* Change one MIDI setting: the write names only that field (SIXTY_MIDI_FIELD_*), so the driver leaves
   the others as they are, whoever else is setting them. False if the driver refused it. */
static bool write_midi(AudioObjectID dev, const SixtyModel *model, uint32_t field, int32_t value) {
    SixtyMidiSettingsWrite w = { .model_pid = model->pid, .fields = field };
    if (field == SIXTY_MIDI_FIELD_IN_CHANNEL) w.s.in_channel = value;
    else if (field == SIXTY_MIDI_FIELD_OUT_CHANNEL) w.s.out_channel = value;
    else if (field == SIXTY_MIDI_FIELD_CLOCK_SEND) w.s.clock_send = value;
    else w.s.clock_receive = value;
    AudioObjectPropertyAddress a = { kSixtyPropMidiSettings, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef d = CFDataCreate(NULL, (const UInt8 *)&w, sizeof w);
    OSStatus e = AudioObjectSetPropertyData(dev, &a, 0, NULL, sizeof d, &d);
    CFRelease(d);
    return e == noErr;
}

static const char *port_name(uint8_t port) {
    return port == 1 ? "A" : port == 2 ? "B" : "?";
}

static void print_channel(const char *label, int32_t ch) {
    if (ch == 0) printf("  %-14s: off\n", label);
    else         printf("  %-14s: %d\n", label, ch);
}

/* The MIDI settings the model has, as status lines: the ones the model table offers, which are the ones
   that change its MIDI (no channels on the Sixty-Two, whose MIDI keeps the mixer's: SixtyModels.h). */
static void print_midi(AudioObjectID dev, const SixtyModel *model) {
    SixtyMidiSettings ms;
    if (!(model->offers & (SIXTY_OFFERS_MIDI_CHANNELS | SIXTY_OFFERS_BEAT_CLOCK))) return;
    if (!read_midi(dev, model, &ms)) { printf("  MIDI Settings : not known\n"); return; }
    if (model->offers & SIXTY_OFFERS_MIDI_CHANNELS) {
        print_channel("MIDI Out Ch", ms.out_channel);
        print_channel("MIDI In Ch", ms.in_channel);
    }
    if (model->offers & SIXTY_OFFERS_BEAT_CLOCK) {
        printf("  Clock Send    : %s\n", ms.clock_send ? "on" : "off");
        printf("  Clock Receive : %s\n", ms.clock_receive ? "on" : "off");
    }
}

/* The status; false if the driver's couldn't be read. */
static bool print_status(AudioObjectID dev, const SixtyModel *m) {
    /* Read the driver's status ('sixs'). */
    RaneStatusPacket s;
    if (!read_status(dev, &s)) {
        printf("Error: Could not read the mixer's status from the CoreAudio HAL.\n");
        return false;
    }

    /* Print it; a mixer in its firmware updater has no other status to show. The debug driver's simulator,
       standing in for a mixer (docs/SIMULATOR.md), gets a banner first; a replay of a tester's results says so. */
    if (s.simulated) {
        printf("%s==================================================\n", warn_on());
        printf("  SIMULATED MIXER: no mixer is attached. A debug\n");
        printf("  driver's simulator stands in for one (sixtysim):\n");
        if (s.simulated == RANE_SIMULATED_REPLAY) {
            printf("  a REPLAY of a tester's results (sixtysim replay\n");
            printf("  status says what is theirs).\n");
        }
        printf("  nothing below was measured.\n");
        printf("==================================================%s\n", warn_off());
    }
    printf("==================================================\n");
    printf("  Rane %s — Hardware & CoreAudio Status\n", model_title(m));
    printf("==================================================\n");
    printf("  Model         : %s (product ID 0x%04x)\n", model_title(m), m->pid);
    printf("  Audio Device  : %s\n", m->name);
    printf("  USB Connected : %s\n", s.connected ? "YES" : "NO");
    printf("  Driver Build  : %s\n", s.debug_build ? "DEBUG" : "release");
    if (s.boot_mode) {
        printf("  Firmware      : %sNOT RUNNING — the mixer is in its firmware updater%s\n", warn_on(), warn_off());
        printf("                  it passes no audio until its firmware is written again\n");
        printf("==================================================\n");
        return true;
    }
    printf("  Streaming I/O : %s\n", s.streaming ? "ACTIVE" : "IDLE");
    printf("  Sample Rate   : %u Hz (the mixers' only rate)\n", s.sample_rate);
    printf("  Channels      : %u in, %u out\n", m->nch_in, m->nch_out);
    /* The firmware, flagged if it is older than the newest Rane released for the model. */
    bool known = s.version_maj || s.version_min;
    bool old = known && (s.version_maj < m->fw_maj || (s.version_maj == m->fw_maj && s.version_min < m->fw_min));
    if (!known)   printf("  Firmware Ver  : not known\n");
    else if (old) printf("  Firmware Ver  : %s%u.%02u (older than %u.%02u, Rane's last for the %s)%s\n", warn_on(), s.version_maj, s.version_min,
                         m->fw_maj, m->fw_min, model_title(m), warn_off());
    else          printf("  Firmware Ver  : %u.%02u\n", s.version_maj, s.version_min);
    printf("  Serial Number : %s\n", s.serial[0] ? (const char *)s.serial : "N/A");
    printf("  USB Link      : %s%s%s\n", s.usb_link == 1 ? warn_on() : "",
           s.usb_link == 2 ? "high speed" : s.usb_link == 1 ? "FULL SPEED (no audio: use a USB 2.0 port)" : "not known",
           s.usb_link == 1 ? warn_off() : "");
    /* The mixer's USB ports: which one this Mac is on, and on a two-port model whether a computer is on
       the other. */
    printf("  USB Port      : %s\n", port_name(s.port_a));
    if (m->usb_ports == 2)
        printf("  Other Port    : %s%s\n", s.port_b ? "a computer is connected on " : "no computer",
               s.port_b ? port_name(s.port_b) : "");
    print_midi(dev, m);
    printf("  Captured Frms : %llu\n", s.cap_frames);
    printf("  Playback Frms : %llu\n", s.play_frames);
    if (s.in_safety_us) {
        /* The offset, and whether it is the driver's own for this USB controller or a setting (one kept from an older
           version, say); where the early read isn't possible, whether it allows for that. */
        if (s.in_safety_auto_us && s.in_safety_us != s.in_safety_auto_us)
            printf("  Input Safety  : %g ms (a setting; the driver's own here: %g ms)\n", s.in_safety_us / 1000.0, s.in_safety_auto_us / 1000.0);
        else printf("  Input Safety  : %g ms\n", s.in_safety_us / 1000.0);
        bool short_ = s.in_safety_auto_us && s.in_safety_us < s.in_safety_auto_us;
        char none[96];
        snprintf(none, sizeof none, short_ ? "not possible on this Mac's USB (use an input safety offset of %g ms)"
                                           : "not possible on this Mac's USB (the input safety offset allows for it)", s.in_safety_auto_us / 1000.0);
        printf("  Early Read    : %s\n", s.early_read == 1 ? "working" : s.early_read == 2 ? "NOT WORKING (use an input safety offset of 8 ms)" :
               s.early_read == 3 ? none : "not judged yet");
        printf("  Input Dropouts: %llu\n", s.in_dropouts);
        if (s.in_lost) {
            char at[16];
            time_t t = (time_t)s.in_lost_at;
            strftime(at, sizeof at, "%H:%M:%S", localtime(&t));
            printf("  Input Lost    : %u time%s, last at %s\n", s.in_lost, s.in_lost == 1 ? "" : "s", at);
        } else {
            printf("  Input Lost    : none\n");
        }
        printf("  USB Hubs      : %u%s\n", s.hub_depth, s.hub_depth ? "" : " (connected directly)");
    }
    printf("==================================================\n");
    return true;
}

/* The model's channels, inputs then outputs, numbered as CoreAudio numbers them (from 1). */
static void print_channels(const SixtyModel *m) {
    printf("%s: %u in, %u out\n", model_title(m), m->nch_in, m->nch_out);
    for (unsigned c = 0; c < m->nch_in; c++)  printf("  in  %2u: %s\n", c + 1, m->in_names[c]);
    for (unsigned c = 0; c < m->nch_out; c++) printf("  out %2u: %s\n", c + 1, m->out_names[c]);
}

/* ---- "stream": a stream through the driver, for a test, as the SL drivers' panels have it (docs/TEST-DESIGN.md).
   Plays silence, or a quiet tone (440 Hz at -30 dBFS) on one USB playback pair, and prints each USB record pair's
   peak once a second, by the model's names for them (plugin/SixtyModels.h), so a cut-short run still shows what it
   saw (goal 8). If the mixer goes away it stops and says so, exit status 3 (goal 11). The mixers run at 48 kHz only,
   so the rate can't change under it. */
#define STREAM_TONE_HZ     440.0
#define STREAM_TONE_DBFS   (-30.0)
#define STREAM_MAX_PAIRS   (SIXTY_NCH_OUT_MAX / 2)   /* the playback pairs a model may have, for the argument */
static _Atomic uint32_t g_peak_bits[SIXTY_NCH_IN_MAX];   /* each input channel's peak since the last print, as float bits */
static int g_tone_ch = -1;                               /* the tone's first channel (0-based), -1 for silence */
static double g_tone_phase, g_tone_step;
static float g_tone_amp;
static _Atomic int g_stream_gone;                        /* the device went away */
static volatile sig_atomic_t g_stream_stop;

/* The higher of a peak and a sample's size; a NaN, once met, stays. */
static float peak_of(float pk, float v) { return isnan(pk) || v <= pk ? pk : v; }

/* A NaN's bits are above every number's, so it stays here too. */
static void stream_note_peak(int ch, float v) {
    uint32_t nb, cur;
    memcpy(&nb, &v, sizeof nb);
    cur = atomic_load_explicit(&g_peak_bits[ch], memory_order_relaxed);
    while (nb > cur && !atomic_compare_exchange_weak_explicit(&g_peak_bits[ch], &cur, nb,
                                                              memory_order_relaxed, memory_order_relaxed)) {}
}

static OSStatus stream_io(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in,
                          const AudioTimeStamp *in_time, AudioBufferList *out, const AudioTimeStamp *out_time,
                          void *ctx) {
    (void)d; (void)now; (void)in_time; (void)out_time; (void)ctx;
    /* Each input channel's peak in this buffer. */
    int ch0 = 0;
    for (UInt32 i = 0; in && i < in->mNumberBuffers; i++) {
        const AudioBuffer *b = &in->mBuffers[i];
        UInt32 nc = b->mNumberChannels;
        if (nc && b->mData) {
            UInt32 frames = b->mDataByteSize / (nc * (UInt32)sizeof(float));
            const float *x = b->mData;
            for (UInt32 c = 0; c < nc && ch0 + (int)c < SIXTY_NCH_IN_MAX; c++) {
                float pk = 0;
                for (UInt32 f = 0; f < frames; f++) pk = peak_of(pk, fabsf(x[f * nc + c]));
                stream_note_peak(ch0 + (int)c, pk);
            }
        }
        ch0 += (int)nc;
    }
    /* The outputs: silence, and the tone on its pair; with no output buffers, nothing. */
    ch0 = 0;
    double phase = g_tone_phase;
    for (UInt32 i = 0; out && i < out->mNumberBuffers; i++) {
        AudioBuffer *b = &out->mBuffers[i];
        UInt32 nc = b->mNumberChannels;
        if (!nc || !b->mData) { ch0 += (int)nc; continue; }
        UInt32 frames = b->mDataByteSize / (nc * (UInt32)sizeof(float));
        float *y = b->mData;
        memset(y, 0, b->mDataByteSize);
        phase = g_tone_phase;
        for (UInt32 f = 0; f < frames; f++) {
            float v = g_tone_amp * (float)sin(phase);
            phase += g_tone_step;
            if (phase > 2 * M_PI) phase -= 2 * M_PI;
            for (int c = g_tone_ch; g_tone_ch >= 0 && c < g_tone_ch + 2; c++)
                if (c >= ch0 && c < ch0 + (int)nc) y[f * nc + (UInt32)(c - ch0)] = v;
        }
        ch0 += (int)nc;
    }
    g_tone_phase = phase;
    return noErr;
}

static OSStatus stream_listen(AudioObjectID d, UInt32 n, const AudioObjectPropertyAddress *a, void *ctx) {
    (void)d; (void)ctx;
    for (UInt32 i = 0; i < n; i++)
        if (a[i].mSelector == kAudioDevicePropertyDeviceIsAlive) atomic_store(&g_stream_gone, 1);
    return noErr;
}

static void stream_on_signal(int sig) { (void)sig; g_stream_stop = 1; }

static double stream_rate(AudioObjectID dev) {
    AudioObjectPropertyAddress a = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal,
                                     kAudioObjectPropertyElementMain };
    Float64 hz = 0;
    UInt32 sz = sizeof hz;
    return AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &hz) == noErr ? hz : 0;
}

/* A pair's printed name: its left channel's name in the model table, less its " L" ("Deck 1 In L" -> "Deck 1 In"). */
static const char *pair_name(const char *const *names, int pair, char *buf, size_t n) {
    int len = snprintf(buf, n, "%s", names[pair * 2]);
    if (len > 2 && (size_t)len < n && strcmp(buf + len - 2, " L") == 0) buf[len - 2] = 0;
    return buf;
}

static int stream(AudioObjectID dev, const SixtyModel *m, double secs, int pair) {
    setvbuf(stdout, NULL, _IOLBF, 0);
    /* The rate, for the tone (48 kHz on every model). */
    double hz = stream_rate(dev);
    if (hz <= 0) { printf("Error: could not read the device's sample rate.\n"); return 1; }
    g_tone_ch = pair >= 0 ? pair * 2 : -1;
    g_tone_amp = (float)pow(10.0, STREAM_TONE_DBFS / 20.0);
    g_tone_step = 2 * M_PI * STREAM_TONE_HZ / hz;
    /* Listen for the device going, then start the stream. */
    AudioObjectPropertyAddress aa = { kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal,
                                      kAudioObjectPropertyElementMain };
    AudioObjectAddPropertyListener(dev, &aa, stream_listen, NULL);
    AudioDeviceIOProcID proc = NULL;
    if (AudioDeviceCreateIOProcID(dev, stream_io, NULL, &proc) != noErr || AudioDeviceStart(dev, proc) != noErr) {
        printf("Error: could not start a stream on the %s.\n", model_title(m));
        if (proc) AudioDeviceDestroyIOProcID(dev, proc);
        AudioObjectRemovePropertyListener(dev, &aa, stream_listen, NULL);
        return 1;
    }
    signal(SIGINT, stream_on_signal);
    signal(SIGTERM, stream_on_signal);
    char name[32];
    if (pair >= 0)
        printf("Streaming for %g s at %.0f Hz: a quiet tone (%.0f Hz, %.0f dBFS) on USB playback %d-%d (%s); each input's peak every second.\n",
               secs, hz, STREAM_TONE_HZ, STREAM_TONE_DBFS, pair * 2 + 1, pair * 2 + 2, pair_name(m->out_names, pair, name, sizeof name));
    else
        printf("Streaming silence for %g s at %.0f Hz; each input's peak every second.\n", secs, hz);
    /* Each second, every input pair's peak, until the time is up, the mixer goes or Ctrl-C. */
    int rc = 0;
    struct timeval t0, t;
    gettimeofday(&t0, NULL);
    for (int tick = 1; ; tick++) {
        double elapsed;
        do {
            usleep(20000);
            gettimeofday(&t, NULL);
            elapsed = (double)(t.tv_sec - t0.tv_sec) + (t.tv_usec - t0.tv_usec) / 1e6;
        } while (elapsed < tick && elapsed < secs && !g_stream_stop && !atomic_load(&g_stream_gone));
        if (atomic_load(&g_stream_gone)) { printf("Stopped at %.1f s: the %s went away.\n", elapsed, model_title(m)); rc = 3; break; }
        char line[512];
        int o = snprintf(line, sizeof line, "%4.0f s  inputs (dBFS):", elapsed);
        for (int p = 0; p < m->nch_in / 2; p++) {
            float pk = 0;
            for (int c = p * 2; c < p * 2 + 2; c++) {
                uint32_t nb = atomic_exchange(&g_peak_bits[c], 0);
                float v;
                memcpy(&v, &nb, sizeof v);
                pk = peak_of(pk, v);
            }
            /* Silent allows the lowest mantissa bit: the mixer's DSP can send the smallest denormal for silence
               (docs/SIXTY-AUDIO-ENGINE.md, "Capture samples", [read]). */
            pair_name(m->in_names, p, name, sizeof name);
            if (isnan(pk))                o += snprintf(line + o, sizeof line - (size_t)o, "  %s NaN", name);
            else if (pk <= FLT_TRUE_MIN)  o += snprintf(line + o, sizeof line - (size_t)o, "  %s silent", name);
            else                          o += snprintf(line + o, sizeof line - (size_t)o, "  %s %.1f", name, 20 * log10(pk));
        }
        printf("%s\n", line);
        if (g_stream_stop) { printf("Stopped at %.1f s (interrupted).\n", elapsed); rc = 130; break; }
        if (elapsed >= secs) break;
    }
    /* Stop the stream and the listener. */
    AudioDeviceStop(dev, proc);
    AudioDeviceDestroyIOProcID(dev, proc);
    AudioObjectRemovePropertyListener(dev, &aa, stream_listen, NULL);
    return rc;
}

/* A number, the whole argument, above 0 and at most max; 0 if it isn't one. */
static double number(const char *arg, double max) {
    char *end;
    double v = strtod(arg, &end);
    return end != arg && *end == 0 && v > 0 && v <= max ? v : 0;
}

/* The models whose table entry offers a MIDI setting (SIXTY_OFFERS_*), for the help: "Sixty-Two,
   Sixty-Four". */
static const char *models_offering(uint8_t setting, char *t, size_t n) {
    t[0] = 0;
    for (size_t i = 0; i < SIXTY_NMODELS; i++) {
        if (!(kSixtyModels[i].offers & setting)) continue;
        if (t[0]) strlcat(t, ", ", n);
        strlcat(t, model_title(&kSixtyModels[i]), n);
    }
    return t;
}

static void help(FILE *f) {
    char channels[128], clock[128];
    fprintf(f,
        "sixtypanel %s — a Rane Sixty-series mixer's status and settings, through this project's driver\n"
        "\n"
        "Usage: sixtypanel [status]                    the mixer's and the driver's state\n"
        "       sixtypanel channels                    the model's input and output channels, numbered\n"
        "       sixtypanel midi                        the MIDI settings the model has\n"
        "       sixtypanel midi in|out <off|1-16>      the MIDI channel to the mixer (in) or from it (out):\n"
        "                                              %s\n"
        "       sixtypanel midi clock-send|clock-receive on|off\n"
        "                                              beat clock from the mixer to the computer (send) or\n"
        "                                              from the computer to the mixer (receive):\n"
        "                                              %s\n"
        "       sixtypanel safety [ms]                 the input safety offset setting (0.5 to 20 ms, set\n"
        "                                              with nothing streaming)\n"
        "       sixtypanel stream [seconds] [pair]     play silence, or a quiet tone on a USB playback pair (1 is\n"
        "                                              channels 1-2, 2 is 3-4 and so on: \"sixtypanel channels\"),\n"
        "                                              and show each input pair's level every second. 10 seconds\n"
        "                                              if none are given.\n"
        "       sixtypanel --version | --help\n"
        "\n"
        "The mixers run at 48 kHz only and have no thru; their volume is set on the mixer.\n"
        "\n"
        "Exit status: 0 it worked; 1 no mixer, no driver, or the driver or the mixer didn't do it; 2 wrong usage;\n"
        "3 the mixer went away during \"stream\".\n", SIXTY_VERSION,
        models_offering(SIXTY_OFFERS_MIDI_CHANNELS, channels, sizeof channels),
        models_offering(SIXTY_OFFERS_BEAT_CLOCK, clock, sizeof clock));
}

static int usage(void) {
    help(stderr);
    return 2;
}

/* A MIDI channel on the command line: "off" = 0, or 1-16; -1 if it isn't one. */
static int channel_arg(const char *arg) {
    if (strcmp(arg, "off") == 0) return 0;
    char *end = NULL;
    long n = strtol(arg, &end, 10);
    return (end != arg && end && *end == 0 && n >= 1 && n <= 16) ? (int)n : -1;
}

/* A "midi" command line: true if it is one, with the field it sets (SIXTY_MIDI_FIELD_*) and its new value, or
   field 0 to show the settings. */
static bool midi_args(int argc, const char *argv[], uint32_t *field, int32_t *value) {
    /* No setting named: show them. */
    *field = 0;
    *value = 0;
    if (argc == 2) return true;
    if (argc != 4) return false;
    /* Which field, and its new value. */
    const char *what = argv[2], *val = argv[3];
    if (strcmp(what, "in") == 0 || strcmp(what, "out") == 0) {
        *field = what[0] == 'i' ? SIXTY_MIDI_FIELD_IN_CHANNEL : SIXTY_MIDI_FIELD_OUT_CHANNEL;
        *value = channel_arg(val);
        return *value >= 0;
    }
    if (strcmp(what, "clock-send") == 0 || strcmp(what, "clock-receive") == 0) {
        *field = what[6] == 's' ? SIXTY_MIDI_FIELD_CLOCK_SEND : SIXTY_MIDI_FIELD_CLOCK_RECEIVE;
        *value = strcmp(val, "on") == 0 ? 1 : strcmp(val, "off") == 0 ? 0 : -1;
        return *value >= 0;
    }
    return false;
}

/* "midi ...": show the model's MIDI settings (field 0), or change one. */
static int midi_command(AudioObjectID dev, const SixtyModel *m, uint32_t field, int32_t value) {
    bool channels = m->offers & SIXTY_OFFERS_MIDI_CHANNELS, clock = m->offers & SIXTY_OFFERS_BEAT_CLOCK;
    SixtyMidiSettings ms;
    /* No setting named: show them. */
    if (!field) {
        if (!channels && !clock) { printf("The %s has no MIDI settings.\n", model_title(m)); return 0; }
        if (!read_midi(dev, m, &ms)) { printf("The driver has no MIDI settings for the %s.\n", model_title(m)); return 1; }
        print_midi(dev, m);
        return 0;
    }
    /* Refused where the model table doesn't offer the setting: on the Sixty-Two, for one, the MIDI keeps the
       channels the mixer sends on, whatever the setting (SixtyModels.h). */
    if ((field & (SIXTY_MIDI_FIELD_IN_CHANNEL | SIXTY_MIDI_FIELD_OUT_CHANNEL)) && !channels) {
        printf("Refused: the %s has no MIDI channel setting%s.\n", model_title(m),
               m->midi_settings & SIXTY_MIDI_CHANNELS ? "" : ": its MIDI keeps the channels the mixer sends on");
        return 1;
    }
    if ((field & (SIXTY_MIDI_FIELD_CLOCK_SEND | SIXTY_MIDI_FIELD_CLOCK_RECEIVE)) && !clock) {
        printf("The %s has no beat-clock setting.\n", model_title(m));
        return 1;
    }
    /* Set it, then show the settings as the driver now has them. */
    if (!write_midi(dev, m, field, value)) {
        printf("Refused: the driver didn't take the setting (is the %s still the mixer attached?).\n", model_title(m));
        return 1;
    }
    print_midi(dev, m);
    return 0;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc >= 2 && (strcmp(argv[1], "--version") == 0 || strcmp(argv[1], "-v") == 0)) {
            if (argc > 2) return usage();
            printf("sixtypanel %s\n", SIXTY_VERSION);
            return 0;
        }
        if (argc >= 2 && (strcmp(argv[1], "--help") == 0 || strcmp(argv[1], "-h") == 0)) {
            help(stdout);
            return 0;
        }
        /* What was typed, checked whole before anything looks for a mixer, so wrong usage is 2 with or without
           one: the command, then its arguments. "stream"'s pair is checked against the model's playback pairs once
           the model is known. */
        const char *cmd = argc >= 2 ? argv[1] : "status";
        double secs = 10, safety_ms = 0;
        int pair = -1, most = 2;
        uint32_t midi_field = 0;
        int32_t midi_value = 0;
        if (strcmp(cmd, "midi") == 0) {
            most = 4;
            if (!midi_args(argc, argv, &midi_field, &midi_value)) return usage();
        } else if (strcmp(cmd, "safety") == 0) {
            most = 3;
            if (argc >= 3 && (safety_ms = number(argv[2], 20)) < 0.5) return usage();
        } else if (strcmp(cmd, "stream") == 0) {
            most = 4;
            if (argc >= 3 && !(secs = number(argv[2], 3600))) return usage();
            if (argc >= 4) {
                pair = (int)number(argv[3], STREAM_MAX_PAIRS) - 1;
                if (pair < 0 || pair + 1 != atof(argv[3])) return usage();
            }
        } else if (strcmp(cmd, "status") && strcmp(cmd, "channels")) {
            return usage();
        }
        if (argc > most) return usage();
        /* Find the driver's device; without it, say whether a mixer is attached at all. */
        const SixtyModel *model = NULL;
        AudioObjectID dev = sixh_find_device(&model);
        if (dev == kAudioObjectUnknown) {
            bool boot_mode = false;
            const SixtyModel *usb = mixer_on_usb(&boot_mode);
            if (!usb)
                printf("No Sixty-series mixer connected.\n");
            else if (boot_mode)
                printf("The %s is in its firmware updater: it passes no audio until its firmware is written again.\n", model_title(usb));
            else
                printf("Error: a %s is connected, but the Sixty-series CoreAudio driver has no device for it (is the driver loaded in coreaudiod?).\n", model_title(usb));
            return 1;
        }
        model = attached_model(dev, model);
        if (strcmp(cmd, "status") == 0) {
            return print_status(dev, model) ? 0 : 1;
        } else if (strcmp(cmd, "channels") == 0) {
            print_channels(model);
        } else if (strcmp(cmd, "midi") == 0) {
            return midi_command(dev, model, midi_field, midi_value);
        } else if (strcmp(cmd, "stream") == 0) {
            if (pair >= model->nch_out / 2) {
                fprintf(stderr, "sixtypanel: the %s has USB playback pairs 1 to %d, not %d.\n", model_title(model), model->nch_out / 2, pair + 1);
                return 2;
            }
            return stream(dev, model, secs, pair);
        } else {
            /* "safety [ms]": the input safety offset setting. The driver takes it only with nothing
               streaming, and sets the device up again with it (about half a second). */
            AudioObjectPropertyAddress a = { kSixtyPropInSafety, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
            if (safety_ms) {
                int us = (int)lround(safety_ms * 1000.0);
                CFNumberRef n = CFNumberCreate(NULL, kCFNumberIntType, &us);
                OSStatus e = AudioObjectSetPropertyData(dev, &a, 0, NULL, sizeof n, &n);
                CFRelease(n);
                if (e) {
                    printf("Refused (error %d): the setting must be 0.5 to 20 ms, with nothing streaming.\n", (int)e);
                    return 1;
                }
                printf("Input safety offset setting: %g ms.\n", us / 1000.0);
            } else {
                CFNumberRef n = NULL;
                UInt32 sz = sizeof n;
                int us = 0;
                if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &n) || !n) {
                    printf("This driver has no input safety offset setting.\n");
                    return 1;
                }
                CFNumberGetValue(n, kCFNumberIntType, &us);
                CFRelease(n);
                printf("Input safety offset setting: %g ms.\n", us / 1000.0);
            }
        }
    }
    return 0;
}
