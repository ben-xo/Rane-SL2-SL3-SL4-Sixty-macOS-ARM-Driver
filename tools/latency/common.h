// common.h — shared by the latency tools: what is particular to these mixers, and run.h.
#pragma once
#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include "run.h"           // device_channels, channel_arg, and what every tool does while it streams
#include "SixtyModels.h"   // the models and the driver's device UIDs and properties (plugin/; the Makefile passes -Iplugin)

// The attached Sixty-series mixer's device, whichever model it is: the driver lists one, with the UID
// SIXTY_DEVICE_UID_PREFIX and the model's uid. kAudioObjectUnknown if there is none.
static inline AudioObjectID find_mixer(void) {
    AudioObjectPropertyAddress a = { kAudioHardwarePropertyTranslateUIDToDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    for (size_t i = 0; i < RANE_NMODELS; i++) {
        CFStringRef uid = CFStringCreateWithFormat(NULL, NULL, CFSTR(SIXTY_DEVICE_UID_PREFIX "%s"), kRaneModels[i].uid);
        AudioObjectID dev = kAudioObjectUnknown;
        UInt32 sz = sizeof dev;
        OSStatus e = AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, sizeof uid, &uid, &sz, &dev);
        CFRelease(uid);
        if (!e && dev != kAudioObjectUnknown) return dev;
    }
    return kAudioObjectUnknown;
}

// The device a tool is given: "mixer" is the attached Sixty-series mixer (find_mixer); anything else is
// the first CoreAudio device whose name contains it. kAudioObjectUnknown if there is none.
static inline AudioObjectID find(const char *sub) {
    if (!strcmp(sub, "mixer")) return find_mixer();
    // List the devices (up to 64).
    AudioObjectPropertyAddress a = { kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    UInt32 sz = 0; AudioObjectGetPropertyDataSize(kAudioObjectSystemObject, &a, 0, NULL, &sz);
    AudioObjectID ids[64]; if (sz > sizeof ids) sz = sizeof ids;
    AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &sz, ids);
    // Return the first whose name contains `sub`.
    for (UInt32 i = 0; i < sz / sizeof(AudioObjectID); i++) {
        CFStringRef nm = NULL; UInt32 s = sizeof(CFStringRef);
        AudioObjectPropertyAddress na = { kAudioObjectPropertyName, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        if (AudioObjectGetPropertyData(ids[i], &na, 0, NULL, &s, &nm) || !nm) continue;
        char buf[256]; CFStringGetCString(nm, buf, sizeof buf, kCFStringEncodingUTF8); CFRelease(nm);
        if (strstr(buf, sub)) return ids[i];
    }
    return kAudioObjectUnknown;
}

// Two samples equal but for the lowest bit of the mantissa. Capture from a Sixty-series mixer isn't
// bit-exact: on every other frame its DSP copies bit 0 of channel 2k into channel 2k+1
// (docs/SIXTY-AUDIO-ENGINE.md, "Capture samples"), so a sample can differ from what was sent in that
// bit alone, and a silent channel can arrive as the smallest denormal instead of 0. Compare captured
// samples with this, never with ==.
static inline bool same_but_lsb(float a, float b) {
    uint32_t x, y;
    memcpy(&x, &a, sizeof x);
    memcpy(&y, &b, sizeof y);
    return (x ^ y) <= 1;
}

// A captured sample that is silence (+0 or -0), allowing the lowest mantissa bit (same_but_lsb).
static inline bool is_silence(float v) {
    return same_but_lsb(v, 0.0f) || same_but_lsb(v, -0.0f);
}
