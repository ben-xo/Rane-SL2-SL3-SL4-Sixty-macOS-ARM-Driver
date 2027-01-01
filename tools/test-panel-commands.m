// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * test-panel-commands.m — each of sixtypanel's commands but "stream", which tools/test-panel-peaks.m streams: what it
 * prints, its exit status and what it writes to the driver, for every model in plugin/SixtyModels.h (make paneltest).
 * It builds the panel's own source, with the driver's device lookup (tools/SixtyPassthrough.m), and replaces
 * CoreAudio's and IOKit's calls with a stand-in driver and mixer: no mixer, no CoreAudio, nothing opened. The running
 * and counting of cases is shared (tools/test-panel-commands.inc.m). Each model's lines are worked out here from the
 * model table, apart from the panel's code; the model's name as the panel titles it and its channel counts are this
 * file's own (kNames).
 */
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/IOUSBLib.h>
#include <stdarg.h>
#include "RaneStatus.h"
#include "SixtyMidiSettings.h"
#include "SixtyModels.h"

#define T_DEV       7         /* the stand-in driver's device */
#define T_VENDOR    0x1cc5    /* Rane's USB vendor ID */

/* The stand-in driver and its mixer. */
static size_t b_model;                  /* the model the driver's device is for: its row in kRaneModels */
static bool b_driver;                   /* the driver lists its device */
static int b_usb_pid, b_bcd;            /* the mixer in the USB registry: its product ID (0: none), its bcdDevice */
static RaneStatusPacket b_st;           /* the driver's status ('sixs') */
static bool b_no_status, b_no_midi, b_no_safety, b_refuse_midi;   /* the driver fails that read, or refuses 'sixc' writes */
static SixtyMidiSettingsBlock b_midi;   /* its MIDI settings ('sixc'), of the model it drives (model_pid) */
static SixtyMidiSettingsWrite b_wrote;  /* the last 'sixc' write */
static int b_writes, b_safety;          /* 'sixc' writes made, refused or not; the input safety offset setting, in us */

static OSStatus t_get(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *sz, void *d) {
    (void)sz;
    /* The device, under the UID the driver gives the model's (com.rane.sixty.hal.device.<uid>). */
    if (a->mSelector == kAudioHardwarePropertyTranslateUIDToDevice) {
        char want[96], got[96] = "";
        snprintf(want, sizeof want, "com.rane.sixty.hal.device.%s", kRaneModels[b_model].uid);
        if (o == kAudioObjectSystemObject && qs == sizeof(CFStringRef))
            CFStringGetCString(*(const CFStringRef *)q, got, sizeof got, kCFStringEncodingUTF8);
        *(AudioObjectID *)d = b_driver && !strcmp(got, want) ? T_DEV : kAudioObjectUnknown;
        return noErr;
    }
    if (o != T_DEV) return kAudioHardwareBadObjectError;
    switch (a->mSelector) {
        case 'sixs':
            if (b_no_status) return kAudioHardwareUnknownPropertyError;
            *(CFDataRef *)d = CFDataCreate(NULL, (const UInt8 *)&b_st, sizeof b_st);
            return noErr;
        case 'sixc':
            if (b_no_midi) return kAudioHardwareUnknownPropertyError;
            *(CFDataRef *)d = CFDataCreate(NULL, (const UInt8 *)&b_midi, sizeof b_midi);
            return noErr;
        case 'sixi':
            if (b_no_safety) return kAudioHardwareUnknownPropertyError;
            *(CFNumberRef *)d = CFNumberCreate(NULL, kCFNumberIntType, &b_safety);
            return noErr;
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus t_set(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 sz, const void *d) {
    (void)qs; (void)q;
    /* 'sixi', as the driver takes it: 0.5 to 20 ms, and only with nothing streaming. */
    if (o == T_DEV && a->mSelector == 'sixi' && sz == sizeof(CFNumberRef)) {
        int us = 0;
        CFNumberGetValue(*(const CFNumberRef *)d, kCFNumberIntType, &us);
        if (us < 500 || us > 20000 || b_st.streaming) return kAudioHardwareIllegalOperationError;
        b_safety = us;
        return noErr;
    }
    /* 'sixc', as the driver takes it: a write for the model it drives, naming at least one field, changes only the
       fields it names. */
    if (o == T_DEV && a->mSelector == 'sixc' && sz == sizeof(CFDataRef)) {
        CFDataRef cd = *(const CFDataRef *)d;
        b_writes++;
        if (CFDataGetLength(cd) != (CFIndex)sizeof b_wrote) return kAudioHardwareBadPropertySizeError;
        memcpy(&b_wrote, CFDataGetBytePtr(cd), sizeof b_wrote);
        uint32_t f = b_wrote.fields;
        if (b_refuse_midi || b_wrote.model_pid != b_midi.model_pid || !f || (f & ~(uint32_t)SIXTY_MIDI_FIELDS_ALL))
            return kAudioHardwareIllegalOperationError;
        if (f & (SIXTY_MIDI_FIELD_IN_CHANNEL | SIXTY_MIDI_FIELD_OUT_CHANNEL))   b_midi.channel_sets++;
        if (f & (SIXTY_MIDI_FIELD_CLOCK_SEND | SIXTY_MIDI_FIELD_CLOCK_RECEIVE)) b_midi.clock_sets++;
        if (f & SIXTY_MIDI_FIELD_IN_CHANNEL)    b_midi.s.in_channel = b_wrote.s.in_channel;
        if (f & SIXTY_MIDI_FIELD_OUT_CHANNEL)   b_midi.s.out_channel = b_wrote.s.out_channel;
        if (f & SIXTY_MIDI_FIELD_CLOCK_SEND)    b_midi.s.clock_send = b_wrote.s.clock_send;
        if (f & SIXTY_MIDI_FIELD_CLOCK_RECEIVE) b_midi.s.clock_receive = b_wrote.s.clock_receive;
        return noErr;
    }
    /* Nothing else is written: not the mixer's commands ('sixh'), not the rate. */
    uint32_t s = a->mSelector;
    printf("FAIL  sixtypanel wrote the property '%c%c%c%c'\n", (char)(s >> 24), (char)(s >> 16), (char)(s >> 8), (char)s);
    exit(1);
}

/* The USB registry: the mixer, if the matching dictionary has its vendor and product ID; its bcdDevice. */
static io_service_t t_match(mach_port_t p, CFDictionaryRef m) {
    (void)p;
    int v = 0, pid = 0;
    CFNumberRef vn = CFDictionaryGetValue(m, CFSTR(kUSBVendorID)), pn = CFDictionaryGetValue(m, CFSTR(kUSBProductID));
    if (vn) CFNumberGetValue(vn, kCFNumberIntType, &v);
    if (pn) CFNumberGetValue(pn, kCFNumberIntType, &pid);
    CFRelease(m);   /* as IOServiceGetMatchingService does: it takes the dictionary */
    return b_usb_pid && v == T_VENDOR && pid == b_usb_pid ? 1 : 0;
}
static CFTypeRef t_property(io_registry_entry_t e, CFStringRef key, CFAllocatorRef al, IOOptionBits op) {
    (void)e; (void)al; (void)op;
    return CFEqual(key, CFSTR(kUSBDeviceReleaseNumber)) ? CFNumberCreate(NULL, kCFNumberIntType, &b_bcd) : NULL;
}
static kern_return_t t_release(io_object_t o) { (void)o; return 0; }

#define AudioObjectGetPropertyData t_get
#define AudioObjectSetPropertyData t_set
#define IOServiceGetMatchingService t_match
#define IORegistryEntryCreateCFProperty t_property
#define IOObjectRelease t_release
#include "SixtyPassthrough.m"
#define main panel_main
#include "sixtypanel.m"
#undef main

#define PANEL_NAME "sixtypanel"
#include "test-panel-commands.inc.m"

/* Each model as the panel names it, and its channel counts (12 in on every model). */
static const struct { int pid; const char *title; int nout; } kNames[] = {
    { 0x0011, "Sixty-One", 8 }, { 0x0009, "Sixty-Two", 8 }, { 0x0017, "Sixty-Four", 10 }, { 0x0004, "Sixty-Eight", 10 },
};
static const char *title(const RaneModel *m) {
    for (size_t i = 0; i < sizeof kNames / sizeof *kNames; i++) if (kNames[i].pid == m->pid) return kNames[i].title;
    printf("FAIL  the model with product ID 0x%04x has no name in this test (kNames)\n", m->pid);
    exit(1);
}
static int nout(const RaneModel *m) {
    for (size_t i = 0; i < sizeof kNames / sizeof *kNames; i++) if (kNames[i].pid == m->pid) return kNames[i].nout;
    return 0;
}

/* A formatted string, good until four more have been made. */
static const char *f(const char *fmt, ...) {
    static char buf[4][2048];
    static int n;
    char *b = buf[n++ & 3];
    va_list a;
    va_start(a, fmt);
    vsnprintf(b, sizeof buf[0], fmt, a);
    va_end(a);
    return b;
}

/* Model i's mixer, attached, idle and as Rane last left its firmware, on its port A by a direct high-speed link; its
   MIDI settings not Rane's defaults, so a line read from them is told from one the panel made up. */
static void mixer(size_t i) {
    const RaneModel *m = &kRaneModels[i];
    b_model = i;
    b_driver = true;
    b_usb_pid = m->pid;
    b_bcd = 0x0100;
    b_no_status = b_no_midi = b_no_safety = b_refuse_midi = false;
    b_st = (RaneStatusPacket){ .connected = 1, .sample_rate = 48000, .version_maj = m->fw_maj, .version_min = m->fw_min,
                               .serial = "RH.01.00", .port_a = 1, .usb_link = 2, .in_safety_us = 1500,
                               .in_safety_auto_us = 1500, .early_read = 1, .status_layout = RANE_STATUS_LAYOUT,
                               .box_rate = 48000, .model_pid = m->pid };
    b_midi = (SixtyMidiSettingsBlock){ .model_pid = m->pid, .s = { .in_channel = 5, .out_channel = 7, .clock_send = 1, .clock_receive = 0 } };
    memset(&b_wrote, 0, sizeof b_wrote);
    b_writes = 0;
    b_safety = 1500;
}

/* The status lines of the MIDI settings the model offers, from the stand-in's settings. */
static const char *midi_lines(const RaneModel *m) {
    static char t[256];
    t[0] = 0;
    if (m->offers & SIXTY_OFFERS_MIDI_CHANNELS) {
        const SixtyMidiSettings *s = &b_midi.s;
        char o[8], in[8];
        snprintf(o, sizeof o, "%d", s->out_channel);
        snprintf(in, sizeof in, "%d", s->in_channel);
        strlcat(t, f("  MIDI Out Ch   : %s\n  MIDI In Ch    : %s\n", s->out_channel ? o : "off", s->in_channel ? in : "off"), sizeof t);
    }
    if (m->offers & SIXTY_OFFERS_BEAT_CLOCK)
        strlcat(t, f("  Clock Send    : %s\n  Clock Receive : %s\n", b_midi.s.clock_send ? "on" : "off", b_midi.s.clock_receive ? "on" : "off"), sizeof t);
    return t;
}

/* The last 'sixc' write: one, for the model, naming only `field`, with its value. */
static void wrote(const char *what, uint32_t field, int32_t value) {
    const SixtyMidiSettings *s = &b_wrote.s;
    int32_t got = field == SIXTY_MIDI_FIELD_IN_CHANNEL ? s->in_channel : field == SIXTY_MIDI_FIELD_OUT_CHANNEL ? s->out_channel :
                  field == SIXTY_MIDI_FIELD_CLOCK_SEND ? s->clock_send : s->clock_receive;
    expect(b_writes == 1 && b_wrote.model_pid == b_midi.model_pid && b_wrote.fields == field && got == value,
           "%s on the %s: %d writes, the last for product ID 0x%04x naming fields 0x%x with %d; wanted 1, 0x%04x, 0x%x, %d",
           what, title(&kRaneModels[b_model]), b_writes, b_wrote.model_pid, b_wrote.fields, got, b_midi.model_pid, field, value);
    b_writes = 0;
}

/* The command line wrote no MIDI setting. */
static void wrote_none(const char *what) {
    expect(b_writes == 0, "%s on the %s: %d MIDI settings written, wanted none", what, title(&kRaneModels[b_model]), b_writes);
    b_writes = 0;
}

int main(void) {
    /* Wrong usage, with no mixer and no driver: 2, the usage, and nothing looked for. */
    b_driver = false; b_usb_pid = 0;
    const char *wrongs[] = { "bogus", "status now", "channels 1", "midi in", "midi in 17", "midi in 0", "midi out x", "midi clock-send yes",
                             "midi bogus 1", "midi in 1 2", "safety 0.2", "safety 21", "safety x", "safety 1 2", "stream 0", "stream x",
                             "stream 5 6", "stream 5 1.5", "stream 5 1 2", "--version x" };
    for (size_t i = 0; i < sizeof wrongs / sizeof *wrongs; i++) check(wrongs[i], 2, "Usage: sixtypanel [status]");
    check("--help", 0, "Usage: sixtypanel [status]"); check("-h", 0, "Usage: sixtypanel [status]");
    check("--version", 0, "sixtypanel " SIXTY_VERSION "\n"); check("-v", 0, "sixtypanel " SIXTY_VERSION "\n");
    /* The help names the models that offer each MIDI setting. */
    char channels[128] = "", clock[128] = "";
    for (size_t i = 0; i < RANE_NMODELS; i++) {
        const RaneModel *m = &kRaneModels[i];
        if (m->offers & SIXTY_OFFERS_MIDI_CHANNELS) strlcat(channels, f("%s%s", channels[0] ? ", " : "", title(m)), sizeof channels);
        if (m->offers & SIXTY_OFFERS_BEAT_CLOCK) strlcat(clock, f("%s%s", clock[0] ? ", " : "", title(m)), sizeof clock);
    }
    check("--help", 0, f("(in) or from it (out):\n%46s%s\n", "", channels));
    check("--help", 0, f("from the computer to the mixer (receive):\n%46s%s\n", "", clock));
    /* No mixer: 1, and nothing written. */
    const char *every[] = { "", "status", "channels", "midi", "midi in 3", "midi clock-send on", "safety", "safety 2", "stream", "stream 1 1" };
    for (size_t i = 0; i < sizeof every / sizeof *every; i++) check(every[i], 1, "No Sixty-series mixer connected.\n");
    wrote_none("no mixer");

    for (size_t i = 0; i < RANE_NMODELS; i++) {
        const RaneModel *m = &kRaneModels[i];
        const char *t = title(m);
        bool two = m->usb_ports == 2, ch = m->offers & SIXTY_OFFERS_MIDI_CHANNELS, bc = m->offers & SIXTY_OFFERS_BEAT_CLOCK;
        printf("model %zu, the %s: %d USB port%s, MIDI settings:%s%s\n", i, t, m->usb_ports, two ? "s" : "", ch ? " channels" : "", bc ? " beat clock" : "");

        /* On USB with no driver's device, under either product ID; in its firmware updater. */
        mixer(i); b_driver = false;
        check("status", 1, f("Error: a %s is connected, but the Sixty-series CoreAudio driver has no device for it", t));
        if (m->alt_pid) { b_usb_pid = m->alt_pid; check("channels", 1, f("Error: a %s is connected, but", t)); }
        mixer(i); b_driver = false; b_bcd = 0x9900;
        check("", 1, f("The %s is in its firmware updater: it passes no audio until its firmware is written again.\n", t));

        /* The status: each line, from the stand-in's status. */
        mixer(i);
        check("", 0, f("  Rane %s — Hardware & CoreAudio Status\n", t));
        check("status", 0, f("  Model         : %s (product ID 0x%04x)\n  Audio Device  : %s\n  USB Connected : YES\n  Driver Build  : release\n"
                             "  Streaming I/O : IDLE\n  Sample Rate   : 48000 Hz (the mixers' only rate)\n  Channels      : 12 in, %d out\n", t, m->pid, m->name, nout(m)));
        check("status", 0, f("  Firmware Ver  : %u.%02u\n  Serial Number : RH.01.00\n  USB Link      : high speed\n", m->fw_maj, m->fw_min));
        /* The ports, and the MIDI settings the model offers, line after line: no other port on a one-port model, no
           setting it doesn't offer. */
        check("status", 0, f("  USB Port      : A\n%s%s  Captured Frms : 0\n", two ? "  Other Port    : no computer\n" : "", midi_lines(m)));
        b_st.port_a = 2; b_st.port_b = 1;
        check("status", 0, f("  USB Port      : B\n%s  %s", two ? "  Other Port    : a computer is connected on A\n" : "", ch ? "MIDI Out Ch" : "Clock Send"));
        b_st.port_a = 0;
        check("status", 0, "  USB Port      : ?\n");
        mixer(i); b_st.streaming = 1; b_st.debug_build = 1; b_st.serial[0] = 0;
        check("status", 0, "  Driver Build  : DEBUG\n  Streaming I/O : ACTIVE\n");
        check("status", 0, "  Serial Number : N/A\n");
        /* The firmware: older than Rane's last for the model, newer, not known. */
        mixer(i); b_st.version_min = m->fw_min - 1u;
        check("status", 0, f("  Firmware Ver  : %u.%02u (older than %u.%02u, Rane's last for the %s)\n", m->fw_maj, m->fw_min - 1u, m->fw_maj, m->fw_min, t));
        b_st.version_maj = m->fw_maj + 1u;
        check("status", 0, f("  Firmware Ver  : %u.%02u\n", m->fw_maj + 1u, m->fw_min - 1u));
        b_st.version_maj = b_st.version_min = 0;
        check("status", 0, "  Firmware Ver  : not known\n");
        /* The USB link. */
        mixer(i); b_st.usb_link = 1;
        check("status", 0, "  USB Link      : FULL SPEED (no audio: use a USB 2.0 port)\n");
        b_st.usb_link = 0;
        check("status", 0, "  USB Link      : not known\n");
        /* MIDI settings the driver hasn't got, or has for another model. */
        mixer(i); b_no_midi = true;
        check("status", 0, "  MIDI Settings : not known\n  Captured Frms");
        mixer(i); b_midi.model_pid = kRaneModels[(i + 1) % RANE_NMODELS].pid;
        check("status", 0, "  MIDI Settings : not known\n  Captured Frms");
        /* The simulated mixer and a replay, each with its banner. */
        mixer(i); b_st.simulated = RANE_SIMULATED;
        check("status", 0, "  SIMULATED MIXER: no mixer is attached. A debug\n  driver's simulator stands in for one (sixtysim):\n  nothing below was measured.\n");
        b_st.simulated = RANE_SIMULATED_REPLAY;
        check("status", 0, "  a REPLAY of a tester's results (sixtysim replay\n  status says what is theirs).\n  nothing below was measured.\n");
        /* The mixer in its firmware updater, as the driver has it: nothing after the firmware line. */
        mixer(i); b_st.boot_mode = 1;
        check("status", 0, "  Driver Build  : release\n  Firmware      : NOT RUNNING — the mixer is in its firmware updater\n"
                           "                  it passes no audio until its firmware is written again\n==================================================\n");
        /* The model the status names, over the one the device is for; the device's where the status names none it knows. */
        mixer(i); b_st.model_pid = kRaneModels[(i + 1) % RANE_NMODELS].pid;
        check("status", 0, f("  Model         : %s (product ID 0x%04x)\n", title(&kRaneModels[(i + 1) % RANE_NMODELS]), b_st.model_pid));
        b_st.model_pid = 0;
        check("status", 0, f("  Model         : %s (product ID 0x%04x)\n", t, m->pid));
        b_st.model_pid = 0xFFFF;
        check("channels", 0, f("%s: 12 in, %d out\n", t, nout(m)));
        /* A status the driver doesn't give: 1. */
        mixer(i); b_no_status = true;
        check("status", 1, "Error: Could not read the mixer's status from the CoreAudio HAL.\n");

        /* The channels: the model's counts, then each channel's name, inputs then outputs. */
        mixer(i);
        check("channels", 0, f("%s: 12 in, %d out\n  in   1: %s\n", t, nout(m), m->in_names[0]));
        for (unsigned c = 0; c < m->nch_in; c++)  check("channels", 0, f("  in  %2u: %s\n", c + 1, m->in_names[c]));
        check("channels", 0, f("  in  12: %s\n  out  1: %s\n", m->in_names[11], m->out_names[0]));
        for (unsigned c = 0; c < m->nch_out; c++) check("channels", 0, f("  out %2u: %s\n", c + 1, m->out_names[c]));

        /* MIDI: the settings the model offers, read from 'sixc'; none the driver has, or another model's: 1. */
        mixer(i);
        check("midi", 0, midi_lines(m));
        b_no_midi = true;
        check("midi", 1, f("The driver has no MIDI settings for the %s.\n", t));
        mixer(i); b_midi.model_pid = kRaneModels[(i + 1) % RANE_NMODELS].pid;
        check("midi", 1, f("The driver has no MIDI settings for the %s.\n", t));
        /* A set writes only the field named, with the model's product ID, then shows the driver's settings; a setting the
           model doesn't offer is refused, with nothing written. */
        mixer(i);
        if (ch) {
            check("midi in 3", 0, "  MIDI Out Ch   : 7\n  MIDI In Ch    : 3\n"); wrote("midi in 3", SIXTY_MIDI_FIELD_IN_CHANNEL, 3);
            check("midi out off", 0, "  MIDI Out Ch   : off\n  MIDI In Ch    : 3\n"); wrote("midi out off", SIXTY_MIDI_FIELD_OUT_CHANNEL, 0);
            check("midi out 16", 0, "  MIDI Out Ch   : 16\n"); wrote("midi out 16", SIXTY_MIDI_FIELD_OUT_CHANNEL, 16);
        } else {
            check("midi in 3", 1, f("Refused: the %s has no MIDI channel setting%s.\n", t,
                                    m->midi_settings & SIXTY_MIDI_CHANNELS ? "" : ": its MIDI keeps the channels the mixer sends on"));
            wrote_none("midi in 3");
        }
        if (bc) {
            check("midi clock-send off", 0, "  Clock Send    : off\n  Clock Receive : off\n"); wrote("midi clock-send off", SIXTY_MIDI_FIELD_CLOCK_SEND, 0);
            check("midi clock-receive on", 0, "  Clock Send    : off\n  Clock Receive : on\n"); wrote("midi clock-receive on", SIXTY_MIDI_FIELD_CLOCK_RECEIVE, 1);
        } else {
            check("midi clock-send off", 1, f("The %s has no beat-clock setting.\n", t));
            wrote_none("midi clock-send off");
        }
        /* A write the driver refuses: 1, and it says so. */
        mixer(i); b_refuse_midi = true;
        check(ch ? "midi in 2" : "midi clock-receive off", 1, f("Refused: the driver didn't take the setting (is the %s still the mixer attached?).\n", t));

        /* A playback pair past the model's: 2, once the model is known. */
        mixer(i);
        if (m->nch_out / 2 < STREAM_MAX_PAIRS)
            check(f("stream 1 %d", m->nch_out / 2 + 1), 2, f("sixtypanel: the %s has USB playback pairs 1 to %d, not %d.\n", t, m->nch_out / 2, m->nch_out / 2 + 1));
    }

    /* The input safety offset in the status: a setting beside the driver's own, the early read, late input, hubs; none
       at all from a driver without it. */
    mixer(0); b_st.in_safety_us = 6000; b_st.early_read = 2; b_st.in_late = 3; b_st.hub_depth = 2;
    check("status", 0, "  Input Safety  : 6 ms (a setting; the driver's own here: 1.5 ms)\n  Early Read    : NOT WORKING (use an input safety offset of 8 ms)\n"
                       "  Input Late    : 3\n  Input Missed  : none\n  Input Damaged : none\n  USB Hubs      : 2\n");
    mixer(0); b_st.in_safety_auto_us = 6000; b_st.early_read = 3;
    check("status", 0, "  Input Safety  : 1.5 ms (a setting; the driver's own here: 6 ms)\n"
                       "  Early Read    : finished packets only, on this Mac's USB (use an input safety offset of 6 ms)\n");
    b_st.in_safety_us = 6000;
    check("status", 0, "  Input Safety  : 6 ms\n  Early Read    : finished packets only, on this Mac's USB (the input safety offset allows for it)\n");
    /* Input that went wrong, each cause on a line of its own. */
    mixer(0); b_st.in_late = 7; b_st.in_lost = 1; b_st.in_lost_at = 1797500000; b_st.in_damaged = 3; b_st.in_damaged_at = 1797503600;
    char at[2][16];
    for (int i = 0; i < 2; i++) { time_t t = 1797500000 + i * 3600; strftime(at[i], sizeof at[i], "%H:%M:%S", localtime(&t)); }
    check("status", 0, f("  Input Late    : 7\n  Input Missed  : 1 time, last at %s\n  Input Damaged : 3 times, last at %s\n", at[0], at[1]));
    mixer(0); b_st.in_safety_us = 0;
    check("status", 0, "  Playback Frms : 0\n==================================================\n");

    /* The input safety offset setting: read; set with nothing streaming; refused while streaming, and kept. */
    mixer(0);
    check("safety", 0, "Input safety offset setting: 1.5 ms.\n");
    check("safety 2", 0, "Input safety offset setting: 2 ms.\n"); expect(b_safety == 2000, "safety 2: the setting %d us, wanted 2000", b_safety);
    check("safety 0.5", 0, "Input safety offset setting: 0.5 ms.\n"); expect(b_safety == 500, "safety 0.5: the setting %d us, wanted 500", b_safety);
    check("safety 20", 0, "Input safety offset setting: 20 ms.\n"); expect(b_safety == 20000, "safety 20: the setting %d us, wanted 20000", b_safety);
    b_st.streaming = 1;
    check("safety 3", 1, f("Refused (error %d): the setting must be 0.5 to 20 ms, with nothing streaming.\n", (int)kAudioHardwareIllegalOperationError));
    expect(b_safety == 20000, "safety 3 while streaming: the setting %d us, wanted it kept at 20000", b_safety);
    mixer(0); b_no_safety = true;
    check("safety", 1, "This driver has no input safety offset setting.\n");
    return finish();
}
