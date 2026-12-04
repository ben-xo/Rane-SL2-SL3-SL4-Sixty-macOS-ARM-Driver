// meters <device> [seconds]   (device: "mixer" for the attached Sixty-series mixer, or a name)
// Reads the Sixty-series driver's level meters ('sixm') ten times a second for the given time (default
// 1 s) and prints the highest peak of each input and output channel, in dB (or "-inf" for silence). The
// meters move only while an app is streaming through the mixer.
#include <CoreAudio/CoreAudio.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include "common.h"

int main(int argc, char **argv) {
    if (argc < 2) { fprintf(stderr, "usage: meters <device> [seconds]\n"); return 2; }
    AudioObjectID d = find(argv[1]);
    if (!d) { fprintf(stderr, "no device matching \"%s\"\n", argv[1]); return 1; }
    stop_if_device_changes(d, "meters");   // a replug or a rate change stops it (common.h)
    double secs = argc > 2 ? atof(argv[2]) : 1.0;
    // 'sixm' holds the inputs' peaks, then the outputs': as many as the device has channels each way.
    UInt32 nin = device_channels(d, kAudioObjectPropertyScopeInput), nout = device_channels(d, kAudioObjectPropertyScopeOutput);
    UInt32 n = nin + nout;
    if (!n) { fprintf(stderr, "the device has no channels\n"); return 1; }

    // Read the meters every 100 ms, keeping each channel's highest peak.
    AudioObjectPropertyAddress a = { 'sixm', kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    float *peak = calloc(n, sizeof(float));
    for (int i = 0; i <= (int)(secs * 10); i++) {
        CFDataRef cf = NULL;
        UInt32 sz = sizeof(CFDataRef);   // the property's value is the CFDataRef itself
        if (AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, &cf) || !cf) {
            fprintf(stderr, "the driver has no level meters ('sixm')\n");
            return 1;
        }
        if (CFDataGetLength(cf) == (CFIndex)(n * sizeof(float))) {
            const float *v = (const float *)CFDataGetBytePtr(cf);
            for (UInt32 c = 0; c < n; c++) if (v[c] > peak[c]) peak[c] = v[c];
        }
        CFRelease(cf);
        usleep(100000);
    }

    // Print them in dB: the inputs, then the outputs.
    printf("in");
    for (UInt32 c = 0; c < n; c++) {
        if (c == nin) printf(", out");
        if (peak[c] > 0) printf(" %.1f", 20 * log10f(peak[c]));
        else             printf(" -inf");
    }
    printf(" dB\n");
    free(peak);
    return 0;
}
