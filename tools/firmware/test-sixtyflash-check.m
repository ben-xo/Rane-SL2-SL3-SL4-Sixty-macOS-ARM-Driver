// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * Stand-ins for what `sixtyflash --check` reads a mixer through, for tools/firmware/test-sixtyflash-check.sh: the USB
 * registry (the calls sixtyflash.m makes are renamed to fake_* when it is built for the test) and the driver's
 * passthrough (tools/SixtyPassthrough.h, in place of SixtyPassthrough.m). Nothing here opens a device, so the test
 * can't reach one. The mixer is a Sixty-Two running firmware 2.40, or, with MIXER=updater, one in its updater.
 * Any command but --check's four queries ends the test (exit 99).
 */
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#include <stdlib.h>
#include <string.h>
#import "SixtyPassthrough.h"

#define PID_SIXTY_TWO 0x0009
#define SERVICE       11          /* the one mixer's registry entry */

/* ---- the USB registry: one product ID is asked for at a time ---- */
static int g_left;
kern_return_t fake_match(mach_port_t port, CFDictionaryRef m, io_iterator_t *it) {
    g_left = [((__bridge NSDictionary *)m)[@"idProduct"] intValue] == PID_SIXTY_TWO;
    CFRelease(m);
    *it = 1;
    return KERN_SUCCESS;
}
io_object_t fake_next(io_iterator_t it) { return g_left-- > 0 ? SERVICE : IO_OBJECT_NULL; }
kern_return_t fake_release(io_object_t o) { return KERN_SUCCESS; }
kern_return_t fake_retain(io_object_t o) { return KERN_SUCCESS; }
kern_return_t fake_id(io_registry_entry_t e, uint64_t *id) { *id = e; return KERN_SUCCESS; }
CFTypeRef fake_prop(io_registry_entry_t e, CFStringRef key, CFAllocatorRef a, IOOptionBits o) {
    const char *mixer = getenv("MIXER");
    int bcd = mixer && !strcmp(mixer, "updater") ? 0x9900 : 0x0100;
    return CFNumberCreate(NULL, kCFNumberIntType, &bcd);
}

/* ---- the driver's passthrough ---- */
AudioObjectID sixh_find_device(const SixtyModel **model) {
    if (model) *model = sixty_model_for_pid(PID_SIXTY_TWO);
    return 42;
}
bool sixh_version(AudioObjectID dev, uint8_t *maj, uint8_t *min) { *maj = 2; *min = 40; return true; }
bool sixh_is_streaming(AudioObjectID dev) { return false; }
bool sixh_command(AudioObjectID dev, uint8_t req[SIXTY_REPORT], uint8_t reply[SIXTY_REPORT]) {
    if (req[0] != SIXTY_CMD_VERSION && req[0] != SIXTY_CMD_BOOT_DEV && req[0] != SIXTY_CMD_PORTS && req[0] != SIXTY_CMD_USB_STATE) {
        printf("stand-in: --check sent 0x%02x\n", req[0]);
        exit(99);
    }
    memset(reply, 0, SIXTY_REPORT);
    reply[0] = req[0];
    if (req[0] == SIXTY_CMD_USB_STATE) reply[5] = 2;
    return true;
}
