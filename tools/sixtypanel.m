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
 *
 * The mixers run at 48 kHz only, have no thru, and have their own faders and master level, so there is
 * no rate, thru or volume command.
 */
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/IOUSBLib.h>
#import <IOKit/usb/IOUSBHostFamilyDefinitions.h>
#import "SixtyPassthrough.h"
#include <ctype.h>
#include "SixtyStatus.h"   /* the driver's status packet ('sixs') and MIDI settings ('sixc') */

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
static bool read_status(AudioObjectID dev, SixtyStatusPacket *s) {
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

static void print_status(AudioObjectID dev, const SixtyModel *m) {
    /* Read the driver's status ('sixs'). */
    SixtyStatusPacket s;
    if (!read_status(dev, &s)) {
        printf("Error: Could not read the mixer's status from the CoreAudio HAL.\n");
        return;
    }

    /* Print it; a mixer in its firmware updater has no other status to show. The debug driver's simulator,
       standing in for a mixer (docs/SIMULATOR.md), gets a banner first; a replay of a tester's results says so. */
    if (s.simulated) {
        printf("%s==================================================\n", warn_on());
        printf("  SIMULATED MIXER: no mixer is attached. A debug\n");
        printf("  driver's simulator stands in for one (sixtysim):\n");
        if (s.simulated == SIXTY_SIMULATED_REPLAY) {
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
        return;
    }
    printf("  Streaming I/O : %s\n", s.streaming ? "ACTIVE" : "IDLE");
    printf("  Sample Rate   : %u Hz (the mixers' only rate)\n", s.sample_rate);
    printf("  Channels      : %u in, %u out\n", s.nch_in ? s.nch_in : m->nch_in, s.nch_out ? s.nch_out : m->nch_out);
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
}

/* The model's channels, inputs then outputs, numbered as CoreAudio numbers them (from 1). */
static void print_channels(const SixtyModel *m) {
    printf("%s: %u in, %u out\n", model_title(m), m->nch_in, m->nch_out);
    for (unsigned c = 0; c < m->nch_in; c++)  printf("  in  %2u: %s\n", c + 1, m->in_names[c]);
    for (unsigned c = 0; c < m->nch_out; c++) printf("  out %2u: %s\n", c + 1, m->out_names[c]);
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
        "       sixtypanel --version | --help\n"
        "\n"
        "The mixers run at 48 kHz only and have no thru; their volume is set on the mixer.\n", SIXTY_VERSION,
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

/* "midi ...": show the model's MIDI settings, or change one. */
static int midi_command(AudioObjectID dev, const SixtyModel *m, int argc, const char *argv[]) {
    bool channels = m->offers & SIXTY_OFFERS_MIDI_CHANNELS, clock = m->offers & SIXTY_OFFERS_BEAT_CLOCK;
    SixtyMidiSettings ms;
    /* No setting named: show them. */
    if (argc == 2) {
        if (!channels && !clock) { printf("The %s has no MIDI settings.\n", model_title(m)); return 0; }
        if (!read_midi(dev, m, &ms)) { printf("The driver has no MIDI settings for the %s.\n", model_title(m)); return 1; }
        print_midi(dev, m);
        return 0;
    }
    if (argc != 4) return usage();
    /* Which field, and its new value. */
    const char *what = argv[2], *val = argv[3];
    uint32_t field;
    int32_t value;
    if (strcmp(what, "in") == 0 || strcmp(what, "out") == 0) {
        /* Refused where the model table doesn't offer the channels: on the Sixty-Two, for one, the MIDI
           keeps the channels the mixer sends on, whatever the setting (SixtyModels.h). */
        if (!channels) {
            printf("Refused: the %s has no MIDI channel setting%s.\n", model_title(m),
                   m->midi_settings & SIXTY_MIDI_CHANNELS ? "" : ": its MIDI keeps the channels the mixer sends on");
            return 1;
        }
        field = what[0] == 'i' ? SIXTY_MIDI_FIELD_IN_CHANNEL : SIXTY_MIDI_FIELD_OUT_CHANNEL;
        value = channel_arg(val);
        if (value < 0) return usage();
    } else if (strcmp(what, "clock-send") == 0 || strcmp(what, "clock-receive") == 0) {
        if (!clock) { printf("The %s has no beat-clock setting.\n", model_title(m)); return 1; }
        field = what[6] == 's' ? SIXTY_MIDI_FIELD_CLOCK_SEND : SIXTY_MIDI_FIELD_CLOCK_RECEIVE;
        if (strcmp(val, "on") == 0) value = 1;
        else if (strcmp(val, "off") == 0) value = 0;
        else return usage();
    } else {
        return usage();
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
            printf("sixtypanel %s\n", SIXTY_VERSION);
            return 0;
        }
        if (argc >= 2 && (strcmp(argv[1], "--help") == 0 || strcmp(argv[1], "-h") == 0)) {
            help(stdout);
            return 0;
        }
        /* An unknown command is refused before anything is looked up. */
        const char *cmd = argc >= 2 ? argv[1] : "status";
        if (strcmp(cmd, "status") && strcmp(cmd, "channels") && strcmp(cmd, "midi") && strcmp(cmd, "safety"))
            return usage();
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
        /* The model the driver's status names; the one its device is for if the status hasn't one. */
        SixtyStatusPacket s;
        if (read_status(dev, &s) && sixty_model_for_pid((int)s.model_pid)) model = sixty_model_for_pid((int)s.model_pid);
        if (strcmp(cmd, "status") == 0) {
            if (argc > 2) return usage();
            print_status(dev, model);
        } else if (strcmp(cmd, "channels") == 0) {
            if (argc > 2) return usage();
            print_channels(model);
        } else if (strcmp(cmd, "midi") == 0) {
            return midi_command(dev, model, argc, argv);
        } else {
            /* "safety [ms]": the input safety offset setting. The driver takes it only with nothing
               streaming, and sets the device up again with it (about half a second). */
            AudioObjectPropertyAddress a = { kSixtyPropInSafety, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
            if (argc > 3) return usage();
            if (argc == 3) {
                int us = (int)lround(atof(argv[2]) * 1000.0);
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
