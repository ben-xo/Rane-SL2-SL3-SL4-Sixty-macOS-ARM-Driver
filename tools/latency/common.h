// common.h — shared by the latency tools.
#pragma once
#include <CoreAudio/CoreAudio.h>
#include <stdlib.h>
#include <string.h>
#include "SixtyModels.h"   // the models, for the driver's device UIDs (plugin/; the Makefile passes -Iplugin)

// The attached Sixty-series mixer's device, whichever model it is: the driver lists one, with the UID
// com.rane.sixty.hal.device.<the model's uid>. kAudioObjectUnknown if there is none.
static inline AudioObjectID find_mixer(void) {
    AudioObjectPropertyAddress a = { kAudioHardwarePropertyTranslateUIDToDevice, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    for (size_t i = 0; i < SIXTY_NMODELS; i++) {
        CFStringRef uid = CFStringCreateWithFormat(NULL, NULL, CFSTR("com.rane.sixty.hal.device.%s"), kSixtyModels[i].uid);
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

// The channels of the device's first stream in one direction (kAudioObjectPropertyScopeInput or
// ...Output): the buffer the tools' IO procs read or write, and on the Sixty-series driver's device all
// of the model's channels that way. 0 if the device can't say.
static inline UInt32 device_channels(AudioObjectID d, AudioObjectPropertyScope scope) {
    AudioObjectPropertyAddress a = { kAudioDevicePropertyStreamConfiguration, scope, kAudioObjectPropertyElementMain };
    UInt32 sz = 0;
    if (AudioObjectGetPropertyDataSize(d, &a, 0, NULL, &sz) || sz < sizeof(AudioBufferList)) return 0;
    AudioBufferList *bl = malloc(sz);
    UInt32 n = 0;
    if (bl && !AudioObjectGetPropertyData(d, &a, 0, NULL, &sz, bl) && bl->mNumberBuffers) n = bl->mBuffers[0].mNumberChannels;
    free(bl);
    return n;
}
