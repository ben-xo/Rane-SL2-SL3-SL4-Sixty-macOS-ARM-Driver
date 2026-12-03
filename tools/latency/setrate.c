// setrate <device> [rate | try <rate>]  — show a CoreAudio device's sample rate (device: "mixer" for the
// attached Sixty-series mixer, or a name)
//
// The Sixty-series mixers run at 48 kHz only: their clock is fixed, they have no rate command, and the
// driver lists 48 kHz alone. So this tool only shows the rate (and the rates the device lists). Given a
// rate, it says whether the device is already at it and, if not, refuses.
//   setrate mixer               prints "<name>: 48000 Hz (available: 48000)"
//   setrate mixer 48000         exit 0 if the device is at 48000 Hz, otherwise explains and exits 1
//   setrate mixer try 44100     asks the device to switch anyway, to check that it refuses: exit 0 if
//                               the rate stayed as it was (or the device is already at that rate)
#include <CoreAudio/CoreAudio.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "common.h"

static int usage(void) {
    fprintf(stderr, "usage: setrate <device> [rate | try <rate>]\n");
    return 2;
}

int main(int argc, char **argv) {
    if (argc < 2 || argc > 4) return usage();
    bool try = argc == 4 && !strcmp(argv[2], "try");
    if (argc == 4 && !try) return usage();
    const char *want_s = argc >= 3 ? argv[argc - 1] : NULL;
    char *end = NULL;
    Float64 want = want_s ? strtod(want_s, &end) : 0;
    if (want_s && (end == want_s || *end || want <= 0)) { fprintf(stderr, "not a sample rate: '%s'\n", want_s); return 2; }

    AudioObjectID d = find(argv[1]);
    if (!d) { fprintf(stderr, "no device matching '%s'\n", argv[1]); return 1; }
    char name[256] = "?";
    CFStringRef nm = NULL; UInt32 s = sizeof nm;
    AudioObjectPropertyAddress na = { kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    if (!AudioObjectGetPropertyData(d, &na, 0, NULL, &s, &nm) && nm) { CFStringGetCString(nm, name, sizeof name, kCFStringEncodingUTF8); CFRelease(nm); }

    // The device's rate now.
    AudioObjectPropertyAddress ra = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    Float64 r = 0; s = sizeof r;
    if (AudioObjectGetPropertyData(d, &ra, 0, NULL, &s, &r)) { fprintf(stderr, "%s: cannot read the sample rate\n", name); return 1; }

    // No rate given: print it and the rates the device lists.
    if (!want_s) {
        printf("%s: %.0f Hz (available:", name, r);
        AudioObjectPropertyAddress aa = { kAudioDevicePropertyAvailableNominalSampleRates, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        AudioValueRange av[16]; UInt32 sz = sizeof av;
        if (!AudioObjectGetPropertyData(d, &aa, 0, NULL, &sz, av))
            for (UInt32 i = 0; i < sz / sizeof av[0]; i++) printf(" %.0f", av[i].mMinimum);
        printf(")\n");
        return 0;
    }

    // Already at the rate asked for.
    if (want == r) { printf("%s: %.0f Hz already\n", name, r); return 0; }

    // try: ask the driver anyway; it must refuse, since the mixer has one rate. The HAL may refuse the
    // request itself (the device lists only that rate), so what counts is the rate after.
    if (try) {
        Float64 before = r;
        OSStatus e = AudioObjectSetPropertyData(d, &ra, 0, NULL, sizeof want, &want);
        usleep(500000);
        s = sizeof r; AudioObjectGetPropertyData(d, &ra, 0, NULL, &s, &r);
        if (r == before) { printf("%s: switching to %.0f Hz refused (error %d), still %.0f Hz\n", name, want, (int)e, r); return 0; }
        printf("%s: switched to %.0f Hz (error %d), now %.0f Hz: it should have been refused\n", name, want, (int)e, r);
        return 1;
    }

    // Any other rate: refuse, and say why.
    printf("%s: %.0f Hz, not %.0f Hz. The Sixty-series mixers run at 48 kHz only: no computer can change\n"
           "their rate.\n", name, r, want);
    return 1;
}
