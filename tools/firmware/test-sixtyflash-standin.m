// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * The Sixty-series part of the flasher's stand-in test (tools/firmware/test-sixtyflash-standin.sh): its stand-in model,
 * a Sixty-Two (1CC5:0009, and 1CC5:000A after 0x1a), with a Sixty-Four as the other model the driver's device can be
 * for, and its passthrough (tools/SixtyPassthrough.h, in place of SixtyPassthrough.m) over the shared stand-in box,
 * test-armflash-standin.inc.m, which says what the environment sets.
 */
#import "SixtyPassthrough.h"

#define STANDIN_REPORT SIXTY_REPORT
#define PID_MAIN       0x0009     /* the Sixty-Two */
#define PID_ALT        0x000A
#define PID_OTHER      0x0017     /* the Sixty-Four */

#include "test-armflash-standin.inc.m"

AudioObjectID sixh_find_device(const SixtyModel **model) {
    int pid = PID_MAIN;
    AudioObjectID dev = standin_find_device(&pid);
    if (dev != kAudioObjectUnknown && model) *model = sixty_model_for_pid(pid);
    return dev;
}
bool sixh_version(AudioObjectID dev, uint8_t *maj, uint8_t *min) { return standin_version(maj, min); }
bool sixh_is_streaming(AudioObjectID dev) { return standin_streaming(); }
bool sixh_command(AudioObjectID dev, uint8_t req[SIXTY_REPORT], uint8_t reply[SIXTY_REPORT]) { return standin_command(req, reply); }
