// SPDX-License-Identifier: GPL-3.0-or-later
/* SixtyPassthrough.m — see SixtyPassthrough.h. */
#import "SixtyPassthrough.h"
#import <Foundation/Foundation.h>
#include <string.h>

#define kSixtyPropHIDCommand  'sixh'

AudioObjectID sixh_find_device(const SixtyModel **model) {
    AudioObjectPropertyAddress a = {
        kAudioHardwarePropertyTranslateUIDToDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    /* Each model's device UID in turn, as the driver forms it (plugin/SixtyDevice.m, device_uid_copy). */
    for (size_t i = 0; i < SIXTY_NMODELS; i++) {
        CFStringRef uid = CFStringCreateWithFormat(NULL, NULL, CFSTR("com.rane.sixty.hal.device.%s"), kSixtyModels[i].uid);
        AudioObjectID dev = kAudioObjectUnknown;
        UInt32 sz = sizeof(dev);
        OSStatus st = AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, sizeof(uid), &uid, &sz, &dev);
        CFRelease(uid);
        if (st == noErr && dev != kAudioObjectUnknown) {
            if (model) *model = &kSixtyModels[i];
            return dev;
        }
    }
    return kAudioObjectUnknown;
}

bool sixh_command(AudioObjectID dev, uint8_t req[SIXTY_REPORT], uint8_t reply[SIXTY_REPORT]) {
    /* A non-zero tag: the driver matches the box's reply to it (with 0 it uses its own). */
    static uint32_t tag = 0;
    if (++tag == 0) tag = 1;
    memcpy(req + 1, &tag, 4);

    AudioObjectPropertyAddress a = { kSixtyPropHIDCommand, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef in = CFDataCreate(kCFAllocatorDefault, req, SIXTY_REPORT);
    OSStatus st = AudioObjectSetPropertyData(dev, &a, 0, NULL, sizeof(CFDataRef), &in);
    CFRelease(in);
    if (st != noErr) return false;

    CFDataRef out = NULL;
    UInt32 sz = sizeof(out);
    if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &out) != noErr || !out) return false;
    memset(reply, 0, SIXTY_REPORT);
    CFIndex n = CFDataGetLength(out);
    memcpy(reply, CFDataGetBytePtr(out), (size_t)(n < SIXTY_REPORT ? n : SIXTY_REPORT));
    CFRelease(out);
    return reply[0] == req[0] && memcmp(reply + 1, req + 1, 4) == 0;
}

bool sixh_version(AudioObjectID dev, uint8_t *major, uint8_t *minor) {
    uint8_t req[SIXTY_REPORT] = { SIXTY_CMD_VERSION }, reply[SIXTY_REPORT];
    if (!sixh_command(dev, req, reply)) return false;
    *major = reply[5];
    *minor = reply[6];
    return true;
}

bool sixh_is_streaming(AudioObjectID dev) {
    AudioObjectPropertyAddress a = {
        kAudioDevicePropertyDeviceIsRunningSomewhere,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain
    };
    UInt32 running = 0, sz = sizeof(running);
    return AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &running) == noErr && running;
}
