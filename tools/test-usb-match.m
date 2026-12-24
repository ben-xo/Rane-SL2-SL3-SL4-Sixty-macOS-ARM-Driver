// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * usbmatchtest: host-side checks of how the driver finds a mixer in the USB registry (make usbmatchtest), with
 * the driver's own source and whatever USB devices this Mac has attached; nothing is opened.
 *
 * It checks:
 *   - the driver's USB search (usb_matching) returns every USB device the registry lists, so a mixer can't be
 *     left out by the search itself. A search keyed on the vendor ID alone matches no device, as USB matching
 *     takes the vendor ID only with the product ID (bug catalogue entry 4, docs/SIXTY-AUDIO-ENGINE.md);
 *   - the search asks for IOUSBHostDevice, not the older IOUSBDevice, which on an Intel Mac is another entry, one
 *     the driver can't open (entry 13);
 *   - svc_model names a model only for a device with Rane's vendor ID and a Sixty-series product ID, and for
 *     every other device gives none, whatever its product ID;
 *   - the platform rule itself: a dictionary with an attached device's vendor ID alone finds none of its
 *     devices, and with its product ID added finds it. If a macOS ever matches the vendor ID alone, this says
 *     so without failing: the driver's search doesn't depend on it.
 * With no USB device attached it has nothing to check, and says so (SKIP, exit 0).
 * Prints PASS or FAIL and exits 0 or 1.
 */
#include "../plugin/SixtyDevice.m"
#include <stdio.h>

static int g_failures;

static void check(bool ok, const char *what) {
    printf("%s: %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) g_failures++;
}

/* How many services a matching dictionary finds (it is consumed: CF_CONSUMED says so to the static analyzer). */
static int count_matching(CF_CONSUMED CFMutableDictionaryRef m) {
    io_iterator_t it = 0;
    if (!m || IOServiceGetMatchingServices(kIOMainPortDefault, m, &it) != KERN_SUCCESS) return -1;
    int n = 0;
    io_service_t s;
    while ((s = IOIteratorNext(it))) { n++; IOObjectRelease(s); }
    IOObjectRelease(it);
    return n;
}

/* A USB device dictionary with the vendor ID, and the product ID unless it is negative: the caller's to release
   (CF_RETURNS_RETAINED, for the static analyzer: the name has no Create or Copy). */
static CF_RETURNS_RETAINED CFMutableDictionaryRef usb_ids(int vid, int pid) {
    CFMutableDictionaryRef m = IOServiceMatching(kIOUSBHostDeviceClassName);
    CFNumberRef vn = CFNumberCreate(NULL, kCFNumberIntType, &vid);
    CFDictionarySetValue(m, CFSTR(kUSBVendorID), vn);
    CFRelease(vn);
    if (pid >= 0) {
        CFNumberRef pn = CFNumberCreate(NULL, kCFNumberIntType, &pid);
        CFDictionarySetValue(m, CFSTR(kUSBProductID), pn);
        CFRelease(pn);
    }
    return m;
}

int main(void) {
    @autoreleasepool {
        g_log = os_log_create("com.rane.sixty.usbmatchtest", "HAL");
        /* The class it asks for is the one IOUSBHost opens. Only an Intel Mac has the older class as a separate entry,
           so the name is checked, not what comes back. */
        NSDictionary *md = (__bridge_transfer NSDictionary *)usb_matching();
        check([md[@(kIOProviderClassKey)] isEqual:@"IOUSBHostDevice"], "the driver's USB search asks for IOUSBHostDevice, the entry it can open on an Intel Mac too");
        /* What the registry lists, by the device class alone. */
        int all = count_matching(IOServiceMatching("IOUSBHostDevice"));
        if (all <= 0) {
            printf("SKIP: no USB device is attached to this Mac, so there is nothing to match\nusbmatchtest: PASS (nothing checked)\n");
            return 0;
        }
        /* The driver's search returns all of them. */
        int found = count_matching(usb_matching());
        char what[256];
        snprintf(what, sizeof what, "the driver's USB search returns every USB device the registry lists (%d of %d)", found, all);
        check(found == all, what);

        /* svc_model, device by device; and the platform rule, on the first device seen. */
        io_iterator_t it = 0;
        IOServiceGetMatchingServices(kIOMainPortDefault, usb_matching(), &it);
        io_service_t s;
        int named = 0, wrong = 0, vid0 = -1, pid0 = -1;
        while ((s = IOIteratorNext(it))) {
            int vid = svc_int(s, CFSTR(kUSBVendorID)), pid = svc_int(s, CFSTR(kUSBProductID));
            const BoxModel *row = svc_model(s);
            const SixtyModel *m = row ? row->sixty : NULL;
            const SixtyModel *want = vid == VID ? sixty_model_for_pid(pid) : NULL;
            if (m != want) wrong++;
            if (m) named++;
            if (vid0 < 0 && vid > 0 && pid >= 0) { vid0 = vid; pid0 = pid; }
            IOObjectRelease(s);
        }
        IOObjectRelease(it);
        snprintf(what, sizeof what, "svc_model names a model only for Rane's vendor ID with a Sixty-series product ID (%d named, %d wrong)", named, wrong);
        check(wrong == 0, what);

        if (vid0 >= 0) {
            int alone = count_matching(usb_ids(vid0, -1)), both = count_matching(usb_ids(vid0, pid0));
            snprintf(what, sizeof what, "the vendor ID with the product ID finds the device (%04x:%04x: %d)", vid0 & 0xffff, pid0 & 0xffff, both);
            check(both >= 1, what);
            if (alone == 0)
                printf("PASS: the vendor ID alone finds none of its devices (%04x), as USB matching rules have it\n", vid0 & 0xffff);
            else
                printf("NOTE: on this macOS the vendor ID alone finds %d device(s) (%04x); the driver's search doesn't depend on it\n", alone, vid0 & 0xffff);
        }
    }
    printf("usbmatchtest: %s (%d failures)\n", g_failures ? "FAIL" : "PASS", g_failures);
    return g_failures ? 1 : 0;
}
