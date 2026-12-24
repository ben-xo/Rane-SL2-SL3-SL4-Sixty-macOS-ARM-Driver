/*
 * test-model-uids.c — the Sixty-series' UIDs against its last release's (tools/test-model-uids.inc.c says what it checks).
 */
#include "SixtyModels.h"
#define DRIVER_ID SIXTY_DRIVER_ID
/* As the driver 0.2.0 gives them (plugin/SixtyDevice.m, device_uid_copy and kAudioDevicePropertyModelUID), in
   kRaneModels' order. */
static const char *const kReleased[][2] = {
    { "com.rane.sixty.hal.device.sixty-one",   "com.rane.sixty.hal.model.sixty-one" },
    { "com.rane.sixty.hal.device.sixty-two",   "com.rane.sixty.hal.model.sixty-two" },
    { "com.rane.sixty.hal.device.sixty-four",  "com.rane.sixty.hal.model.sixty-four" },
    { "com.rane.sixty.hal.device.sixty-eight", "com.rane.sixty.hal.model.sixty-eight" },
};
#include "test-model-uids.inc.c"
