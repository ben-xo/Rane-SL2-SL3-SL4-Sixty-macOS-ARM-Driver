// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * simtest: the simulator's scripts (each .sim file in tools/sim/scripts), run end to end with no mixer, no
 * install and no coreaudiod (make simtest). Each script goes through sixtysim's own command code (tools/sim/sixtysim.m, built
 * with SIXTYSIM_EMBED) to the debug driver's own source (plugin/SixtyDevice.m with SIXTY_DEBUG) in this process,
 * through a transport that reads and writes the plug-in object's 'sixS' and the device's 'sixq' as CoreAudio
 * would, with a stand-in for the HAL's host interface. The same scripts run against an installed debug driver
 * with sixtysim script.
 *
 * Before the scripts, it checks that the runner can fail: a script with a wrong expect, one with a command
 * expected to fail that succeeds, and one with a malformed line each fail, and a script can't run another.
 * Prints each script's lines and result, then PASS or FAIL, and exits 0 or 1.
 */
#include "../../plugin/SixtyDevice.m"
#include "sixtysim.h"
#include <stdio.h>

/* ---- The stand-in host: no storage, nothing to tell ---- */
static OSStatus h_changed(AudioServerPlugInHostRef h, AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a) { return 0; }
static OSStatus h_copy(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef *v) { *v = NULL; return kAudioHardwareUnknownPropertyError; }
static OSStatus h_write(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef v) { return 0; }
static OSStatus h_delete(AudioServerPlugInHostRef h, CFStringRef k) { return 0; }
static OSStatus h_config(AudioServerPlugInHostRef h, AudioObjectID o, UInt64 a, void *i) { return 0; }
static AudioServerPlugInHostInterface g_stub = { h_changed, h_copy, h_write, h_delete, h_config };

static AudioObjectPropertyAddress addr(AudioObjectPropertySelector s) {
    return (AudioObjectPropertyAddress){ s, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
}

/* ---- The transport: the driver's own property calls, as CoreAudio makes them for a client ---- */
static SixtysimFound t_find(void) { return SIXTYSIM_FOUND; }
static NSDictionary *t_get(void) {
    AudioObjectPropertyAddress a = addr(kSixtyPropSim);
    CFPropertyListRef p = NULL;
    UInt32 sz = sizeof p;
    if (SIXTY_GetPropertyData(NULL, kObjPlugIn, getpid(), &a, 0, NULL, sz, &sz, &p) || !p) return nil;
    return (__bridge_transfer NSDictionary *)p;
}
static OSStatus t_set(NSDictionary *d) {
    AudioObjectPropertyAddress a = addr(kSixtyPropSim);
    CFPropertyListRef p = (__bridge CFPropertyListRef)d;
    return SIXTY_SetPropertyData(NULL, kObjPlugIn, getpid(), &a, 0, NULL, sizeof p, &p);
}
static NSData *t_sixq(void) {
    AudioObjectPropertyAddress l = addr(kAudioPlugInPropertyDeviceList), a = addr(kSixtyPropUnsolQueue);
    AudioObjectID dev = 0;
    UInt32 sz = sizeof dev;
    if (SIXTY_GetPropertyData(NULL, kObjPlugIn, getpid(), &l, 0, NULL, sz, &sz, &dev) || sz != sizeof dev) return nil;
    CFDataRef d = NULL;
    sz = sizeof d;
    if (SIXTY_GetPropertyData(NULL, dev, getpid(), &a, 0, NULL, sz, &sz, &d) || !d) return nil;
    return (__bridge_transfer NSData *)d;
}
static const SixtysimTransport kInProcess = { t_find, t_get, t_set, t_sixq };

/* ---- Running scripts ---- */
static int run(const char *path) {
    const char *argv[] = { "script", path };
    return sixtysim_command(2, argv);
}
/* A script of these lines, in a temporary file, run: its exit status. */
static int run_lines(NSString *name, NSString *lines) {
    NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"simtest-%d-%@.sim", getpid(), name]];
    [lines writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    int rc = run(path.fileSystemRepresentation);
    [[NSFileManager defaultManager] removeItemAtPath:path error:nil];
    return rc;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) { fprintf(stderr, "usage: simtest <scripts folder>\n"); return 2; }
        /* The plug-in as Initialize sets it up, without its USB hot-plug and power monitors (as sixstest). */
        g_log = os_log_create("com.rane.sixty", "HAL");
        g_host = &g_stub;
        mach_timebase_info(&g_tb);
        clk_reset();
        g_unsol_notify_q = dispatch_queue_create("com.rane.sixty.notify", DISPATCH_QUEUE_SERIAL);
        g_hotplug_q = dispatch_queue_create("com.rane.sixty.hotplug", DISPATCH_QUEUE_SERIAL);
        midi_settings_load();
        sixtysim_set_transport(&kInProcess);
        setvbuf(stdout, NULL, _IOLBF, 0);

        int fails = 0;
        /* The runner can fail. */
        struct { NSString *name, *lines; int want; } bad[] = {
            { @"wrong-expect", @"off\nexpect on true\n", 1 },
            { @"refusal-that-isnt", @"! status\n", 1 },
            { @"wrong-sixq", @"on 61\nwait 2500\nforget-sixq\nfader 1 10\nexpect-sixq 2 40\noff\n", 1 },
            { @"malformed", @"expect on\n", 2 },
            { @"nested", @"script /dev/null\n", 2 },
        };
        printf("== The runner fails a script that should fail (each FAIL line in this part is expected)\n");
        for (size_t i = 0; i < sizeof bad / sizeof bad[0]; i++) {
            int rc = run_lines(bad[i].name, bad[i].lines);
            if (rc != bad[i].want) { printf("FAIL: the %s script exited %d, not %d\n", bad[i].name.UTF8String, rc, bad[i].want); fails++; }
        }
        const char *off[] = { "off" };
        sixtysim_command(1, off);

        /* The scripts, in order of their names, each from the simulator off. */
        NSString *dir = @(argv[1]);
        NSArray *names = [[[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil]
                          filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"self ENDSWITH '.sim'"]];
        names = [names sortedArrayUsingSelector:@selector(compare:)];
        if (!names.count) { printf("FAIL: no scripts in %s\n", dir.UTF8String); fails++; }
        for (NSString *n in names) {
            printf("== %s\n", n.UTF8String);
            if (run([dir stringByAppendingPathComponent:n].fileSystemRepresentation)) fails++;
            sixtysim_command(1, off);
        }
        printf("simtest: %s (%lu scripts, %d failed)\n", fails ? "FAIL" : "PASS", (unsigned long)names.count, fails);
        return fails ? 1 : 0;
    }
}
