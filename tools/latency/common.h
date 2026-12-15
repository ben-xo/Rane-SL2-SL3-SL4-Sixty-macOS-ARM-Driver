// common.h — shared by the latency tools.
#pragma once
#include <CoreAudio/CoreAudio.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <stdio.h>
#include <unistd.h>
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

// The tools take the device, its channels and its rate once, at the start, and don't follow a change
// (docs/TEST-DESIGN.md, goal 11). stop_if_device_changes() makes one say so and stop, exit status 3, if
// the device goes away (the mixer unplugged, the driver reloaded) or its rate changes during the run,
// rather than report what it measured after that. Run the tool again on the device as it is then.
// stop_if_device_goes() is the first half alone, for a run held across a rate change (chrec's "-").
static inline OSStatus device_change_listener(AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a, void *tool) {
    for (UInt32 i = 0; i < n; i++) {
        UInt32 alive = 1, sz = sizeof alive;
        if (a[i].mSelector == kAudioDevicePropertyDeviceIsAlive &&
            (AudioObjectGetPropertyData(o, &a[i], 0, NULL, &sz, &alive) != noErr || !alive)) {
            fprintf(stderr, "%s: the device went away (unplugged, or the driver reloaded): this tool doesn't follow a "
                            "replug, so it stops here; run it again\n", (const char *)tool);
            _exit(3);
        }
        if (a[i].mSelector == kAudioDevicePropertyNominalSampleRate) {
            fprintf(stderr, "%s: the device's sample rate changed: this tool reads it once, at the start, so it stops "
                            "here; run it again\n", (const char *)tool);
            _exit(3);
        }
    }
    return noErr;
}
static inline void stop_if_device_goes(AudioObjectID d, const char *tool) {
    // The HAL's own thread delivers the notifications: the tools run no run loop.
    CFRunLoopRef none = NULL;
    AudioObjectPropertyAddress rl = { kAudioHardwarePropertyRunLoop, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectSetPropertyData(kAudioObjectSystemObject, &rl, 0, NULL, sizeof none, &none);
    AudioObjectPropertyAddress alive = { kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectAddPropertyListener(d, &alive, device_change_listener, (void *)tool);
}
static inline void stop_if_device_changes(AudioObjectID d, const char *tool) {
    stop_if_device_goes(d, tool);
    AudioObjectPropertyAddress rate = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectAddPropertyListener(d, &rate, device_change_listener, (void *)tool);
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

// A channel given on the command line, in one direction: its number, from 1, or its name as the device
// gives it (kAudioObjectPropertyElementName: on the Sixty-series driver's device, the model's channel
// names in plugin/SixtyModels.h, such as "Deck 1 Out L" or "Record In L"). 0 if it is neither.
static inline UInt32 channel_arg(AudioObjectID d, AudioObjectPropertyScope scope, const char *arg) {
    UInt32 n = device_channels(d, scope);
    // A number: the channel, if the device has it.
    char *end = NULL;
    long v = strtol(arg, &end, 10);
    if (end != arg && *end == 0) return v >= 1 && v <= (long)n ? (UInt32)v : 0;
    // A name: the channel that has it.
    for (UInt32 c = 1; c <= n; c++) {
        AudioObjectPropertyAddress a = { kAudioObjectPropertyElementName, scope, c };
        CFStringRef nm = NULL; UInt32 s = sizeof nm;
        if (AudioObjectGetPropertyData(d, &a, 0, NULL, &s, &nm) || !nm) continue;
        char buf[128] = "";
        CFStringGetCString(nm, buf, sizeof buf, kCFStringEncodingUTF8);
        CFRelease(nm);
        if (!strcmp(buf, arg)) return c;
    }
    return 0;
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
