// SPDX-License-Identifier: GPL-3.0-or-later
// usbfaulttest.m: the driver against a stand-in mixer whose USB calls throw (make faulttest), and on a macOS without
// currentMicroframeWithTime:. The driver's own source; the stand-in is put where the opened device and interfaces go, and
// no mixer is looked for (IOServiceMatching gives nothing), so it needs none and opens none.
//   1. Each USB call the driver makes under g_mutex throws in turn, from each way in: the mutex is free afterwards, the
//      caller is told, nothing of the mixer is still held, and the next stream starts.
//   2. GetZeroTimeStamp: a boundary has one host time, whenever it is asked for, while the clock's rate is being corrected.
//   3. Playback after a long stall: the schedule restarts in the middle of a gap in capture, and what was missed before it
//      isn't counted as sent too little. Input lost in mid-stream (a gap in capture) is counted once, with its time, in
//      the status.
//   4. The input safety offset on a USB 2 (EHCI) controller: the driver's choice, somebody's own, and no early read.
//   5. The USB clock from frame numbers: against the stand-in's own frames, whose start is known.
//   6. The test hooks (sixtydbg's capture and playback depth and playback reserve): a release build refuses them; a debug
//      build (make faulttest builds both) applies them from the next stream.
#import <Foundation/Foundation.h>
#import <IOKit/IOKitLib.h>
#import <IOUSBHost/IOUSBHost.h>
#include <stdio.h>
#define IOServiceMatching(name) NULL
static int services;   // how many the next iterator has
static io_service_t next_service(io_iterator_t i) { return services > 0 ? services--, (io_service_t)1 : IO_OBJECT_NULL; }
#define IOIteratorNext next_service
static uint64_t services_regid;   // the registry entry ID the iterator's services have (0: none to read)
static kern_return_t service_regid(io_registry_entry_t e, uint64_t *id) {
    if (!services_regid) return KERN_INVALID_ARGUMENT;
    *id = services_regid;
    return KERN_SUCCESS;
}
#define IORegistryEntryGetRegistryEntryID service_regid
static CFTypeRef service_property(io_registry_entry_t e, CFStringRef key, CFAllocatorRef a, IOOptionBits o);   // below
#define IORegistryEntryCreateCFProperty service_property
#define IOObjectRelease(o) ((void)(o))
#include <os/log.h>
static int unknown_lines;   // "neither its firmware nor its loader" lines logged
static void keep(const char *fmt, ...) { if (strstr(fmt, "neither its firmware nor its loader")) unknown_lines++; }
#undef os_log
#define os_log(log, fmt, ...) keep(fmt, ##__VA_ARGS__)
#include "../../plugin/SixtyDevice.m"
#undef IOServiceMatching
// The iterator's services' vendor ID (Rane's), product ID and bcdDevice: a Sixty-Four running its firmware, unless a test
// says otherwise (-1: none to read).
static int services_pid = 0x0017, services_bcd = 0x0100;
static CFTypeRef service_property(io_registry_entry_t e, CFStringRef key, CFAllocatorRef a, IOOptionBits o) {
    int v = CFEqual(key, CFSTR(kUSBVendorID)) ? VID : CFEqual(key, CFSTR(kUSBProductID)) ? services_pid :
            CFEqual(key, CFSTR("bcdDevice")) ? services_bcd : -1;
    return v >= 0 ? CFNumberCreate(NULL, kCFNumberIntType, &v) : NULL;
}

typedef void (^Done)(IOReturn, NSUInteger);
static const char *throw_at = "";   // the method that throws
static int thrown;                  // how often it did
static bool frames_stuck;           // the frame number never changes
static int frame_asks;              // calls of frameNumberWithTime:
static uint64_t frame_zero;         // host time at which the stand-in's frame 1000 starts
static Done hid_read_done;          // the HID read last queued: its completion, for the test to run
static uint64_t refuse_ahead;       // the capture pipe refuses a request further ahead than this many frames (0: none)
static int cap_ok, cap_refused;     // capture requests the stand-in took, and refused
static uint64_t refuse_play_ahead;  // the playback pipe refuses a request further ahead than this many frames (0: none)
static int play_ok, play_refused;   // playback requests the stand-in took (their frames in play_f), and refused
static uint64_t play_f[512];
static int cmds_sent;               // commands sent to the mixer
static int buffers_fail;            // the next this many buffer allocations fail (nil, no exception)

static void maybe_throw(SEL s) {
    if (strcmp(sel_getName(s), throw_at)) return;
    thrown++;
    @throw [NSException exceptionWithName:NSInvalidArgumentException reason:@"unrecognized selector (the test's)" userInfo:nil];
}

@interface Standin : NSObject
@end
@implementation Standin
- (BOOL)enqueueIORequestWithData:(NSMutableData *)b completionTimeout:(NSTimeInterval)t error:(NSError **)e completionHandler:(Done)h {
    maybe_throw(_cmd);
    if ((id)self == (id)g_hpipe_in) hid_read_done = h;
    return YES;
}
- (BOOL)enqueueIORequestWithData:(NSMutableData *)b transactionList:(void *)l transactionListCount:(NSUInteger)n firstFrameNumber:(uint64_t)f
                         options:(NSUInteger)o error:(NSError **)e completionHandler:(id)h {
    maybe_throw(_cmd);
    if ((id)self == (id)g_ppipe) {
        if (refuse_play_ahead && f > [self frameNumberWithTime:NULL] + refuse_play_ahead) {
            play_refused++;
            if (e) *e = [NSError errorWithDomain:NSOSStatusErrorDomain code:kIOReturnBadArgument userInfo:nil];
            return NO;
        }
        if (play_ok < 512) play_f[play_ok] = f;
        play_ok++;
        return YES;
    }
    if ((id)self != (id)g_cpipe) return YES;
    if (refuse_ahead && f > [self frameNumberWithTime:NULL] + refuse_ahead) {
        cap_refused++;
        if (e) *e = [NSError errorWithDomain:NSOSStatusErrorDomain code:kIOReturnBadArgument userInfo:nil];
        return NO;
    }
    cap_ok++;
    return YES;
}
- (BOOL)sendIORequestWithData:(NSMutableData *)b bytesTransferred:(NSUInteger *)n completionTimeout:(NSTimeInterval)t error:(NSError **)e {
    maybe_throw(_cmd);
    cmds_sent++;
    return NO;
}
- (BOOL)clearStallWithError:(NSError **)e { maybe_throw(_cmd); return YES; }
- (BOOL)abortWithError:(NSError **)e { maybe_throw(_cmd); return YES; }
- (BOOL)selectAlternateSetting:(NSUInteger)a error:(NSError **)e { maybe_throw(_cmd); return YES; }
- (void)destroy { maybe_throw(_cmd); }
- (id)copyPipeWithAddress:(NSUInteger)a error:(NSError **)e { maybe_throw(_cmd); return [Standin new]; }
- (NSMutableData *)ioDataWithCapacity:(NSUInteger)n error:(NSError **)e {
    maybe_throw(_cmd);
    if (buffers_fail) { buffers_fail--; return nil; }
    return [NSMutableData dataWithLength:n];
}
- (uint64_t)frameNumberWithTime:(uint64_t *)t {
    maybe_throw(_cmd);
    frame_asks++;
    uint64_t now = mach_absolute_time();
    if (t) *t = now;
    return 1000 + (frames_stuck ? 0 : (uint64_t)((double)(now - frame_zero) / ticks_per_ms()));
}
- (io_service_t)ioService { return IO_OBJECT_NULL; }
- (const void *)interfaceDescriptor { return NULL; }
- (const void *)configurationDescriptor { return NULL; }
- (BOOL)configureWithValue:(NSUInteger)v matchInterfaces:(BOOL)m error:(NSError **)e { maybe_throw(_cmd); return YES; }
- (id)forwardingTargetForSelector:(SEL)s { printf("FAIL: the stand-in has no %s\n", sel_getName(s)); exit(1); }
@end

// The HAL, as far as these tests need it: told of changes, and counting the device list's and the reports queue's (the MIDI
// push), with nothing kept.
static _Atomic int list_changes, sixq_changes;
static OSStatus host_changed(AudioServerPlugInHostRef h, AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a) {
    for (UInt32 i = 0; i < n; i++) {
        if (a[i].mSelector == kAudioPlugInPropertyDeviceList) atomic_fetch_add(&list_changes, 1);
        if (o == kObjDevice && a[i].mSelector == kSixtyPropUnsolQueue) atomic_fetch_add(&sixq_changes, 1);
    }
    return 0;
}
static OSStatus host_copy(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef *v) { *v = NULL; return kAudioHardwareUnknownPropertyError; }
static OSStatus host_write(AudioServerPlugInHostRef h, CFStringRef k, CFPropertyListRef v) { return 0; }
static OSStatus host_delete(AudioServerPlugInHostRef h, CFStringRef k) { return 0; }
static OSStatus host_config(AudioServerPlugInHostRef h, AudioObjectID o, UInt64 a, void *i) { return 0; }
static AudioServerPlugInHostInterface host = { host_changed, host_copy, host_write, host_delete, host_config };

static int failed;
static void check(bool ok, const char *what, const char *where) {
    printf("%s: %s%s%s\n", ok ? "PASS" : "FAIL", what, *where ? ": " : "", where);
    failed += !ok;
}
static bool unlocked(pthread_mutex_t *m) {
    if (pthread_mutex_trylock(m)) return false;
    pthread_mutex_unlock(m);
    return true;
}
static bool all_unlocked(void) { return unlocked(&g_mutex) && unlocked(&g_hid_mtx) && unlocked(&g_hout_mtx) && unlocked(&g_reply_mtx); }
static bool nothing_held(void) {
    return !g_dev && !g_hid && !g_play && !g_cap && !g_hpipe_in && !g_hpipe_out && !g_cpipe && !g_ppipe && !g_dp_data[0] &&
           !g_cap_xf[0].buf && !atomic_load(&g_io_running) && !atomic_load(&g_hw_connected);
}
// A mixer to open: the device and its interfaces, as find_box_service and usb_open_interface would leave them.
static void plug_in(void) {
    g_dev = (id)[Standin new]; g_hid = (id)[Standin new]; g_play = (id)[Standin new]; g_cap = (id)[Standin new];
    g_hpipe_in = g_hpipe_out = nil;
    atomic_store(&g_hw_connected, false);
    usb_set_model(sixty_model_for_pid(0x0017));
    g_has_microframes = false;
    atomic_store(&g_box_present, true);
    atomic_store(&g_box_settled, true);
}
// The driver's status ('sixs'), as a client reads it.
static SixtyStatusPacket status_now(void) {
    SixtyStatusPacket st = { 0 };
    AudioObjectPropertyAddress a = { kSixtyPropStatus, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef d = NULL;
    UInt32 sz = sizeof d;
    if (SIXTY_GetPropertyData(NULL, kObjDevice, 0, &a, 0, NULL, sz, &sz, &d) == 0 && d) {
        memcpy(&st, CFDataGetBytePtr(d), MIN((size_t)CFDataGetLength(d), sizeof st));
        CFRelease(d);
    }
    return st;
}
static bool stream_runs(void) {
    throw_at = "";
    plug_in();
    bool ok = SIXTY_StartIO(NULL, kObjDevice, 7) == 0 && atomic_load(&g_io_running);
    return SIXTY_StopIO(NULL, kObjDevice, 7) == 0 && ok && !atomic_load(&g_io_running);
}
// The mixer unplugged: one device terminated (on_usb_removed), and none left attached (IOServiceMatching gives nothing).
static void unplug(void) {
    services = 1;
    on_usb_removed(NULL, 0);
    atomic_store(&g_box_present, true);
}

int main(void) { @autoreleasepool {
    setvbuf(stdout, NULL, _IOLBF, 0);
    mach_timebase_info(&g_tb);   /* as SIXTY_Initialize does */
    frame_zero = mach_absolute_time();
    g_hotplug_q = dispatch_queue_create("test.hotplug", DISPATCH_QUEUE_SERIAL);
    check(stream_runs(), "a stream starts and stops on the stand-in", "");

    // Starting a stream.
    const char *start[] = { "clearStallWithError:", "copyPipeWithAddress:error:", "ioDataWithCapacity:error:", "selectAlternateSetting:error:",
        "frameNumberWithTime:", "enqueueIORequestWithData:completionTimeout:error:completionHandler:",
        "enqueueIORequestWithData:transactionList:transactionListCount:firstFrameNumber:options:error:completionHandler:" };
    for (size_t i = 0; i < sizeof start / sizeof *start; i++) {
        plug_in();
        throw_at = start[i]; thrown = 0;
        OSStatus st = SIXTY_StartIO(NULL, kObjDevice, 7);
        check(thrown && st != 0 && g_io_clients == 0 && all_unlocked() && nothing_held(), "StartIO fails and lets go of everything", start[i]);
        check(stream_runs(), "  and the next stream starts", "");
    }

    // Stopping one, and the mixer going.
    const char *stop[] = { "abortWithError:", "selectAlternateSetting:error:", "destroy" };
    for (size_t i = 0; i < sizeof stop / sizeof *stop; i++) {
        throw_at = "";
        plug_in();
        bool ran = SIXTY_StartIO(NULL, kObjDevice, 7) == 0;
        throw_at = stop[i]; thrown = 0;
        SIXTY_StopIO(NULL, kObjDevice, 7);
        check(ran && thrown && g_io_clients == 0 && all_unlocked() && nothing_held(), "StopIO ends and lets go of everything", stop[i]);
        throw_at = "";
        plug_in();
        ran = SIXTY_StartIO(NULL, kObjDevice, 7) == 0;
        throw_at = stop[i]; thrown = 0;
        pthread_mutex_lock(&g_mutex); usb_close_all(); g_io_clients = 0; pthread_mutex_unlock(&g_mutex);
        check(ran && thrown && all_unlocked() && nothing_held(), "an unplug ends and lets go of everything", stop[i]);
        check(stream_runs(), "  and the next stream starts", "");
    }

    // The mixer going with nothing streaming: only its HID side is open.
    const char *idle[] = { "abortWithError:", "destroy" };
    for (size_t i = 0; i < sizeof idle / sizeof *idle; i++) {
        throw_at = "";
        plug_in();
        g_play = nil; g_cap = nil;
        pthread_mutex_lock(&g_mutex);
        bool open = usb_ensure_hid();
        throw_at = idle[i]; thrown = 0;
        usb_close_all();
        pthread_mutex_unlock(&g_mutex);
        check(open && thrown && all_unlocked() && nothing_held(), "an unplug with nothing streaming lets go of everything", idle[i]);
        // The HID read queued before it completes after (with a report, as the mixer can send one): nothing of the closed
        // connection is read (its buffer is gone).
        Done done = hid_read_done; hid_read_done = nil;
        if (done) dispatch_sync(g_q, ^{ done(kIOReturnSuccess, HID_REPORT_LEN); });
        check(done && all_unlocked() && nothing_held(), "  and the HID read it had queued completes after it, harmlessly", idle[i]);
        check(stream_runs(), "  and the next stream starts", "");
    }

    // A command to the mixer: that call alone fails.
    plug_in();
    throw_at = "sendIORequestWithData:bytesTransferred:completionTimeout:error:"; thrown = 0;
    pthread_mutex_lock(&g_mutex);
    uint8_t reply[HID_REPORT_LEN];
    bool answered = usb_ensure_hid() && hid_cmd(SIXTY_CMD_VERSION, NULL, 0, reply, NULL);
    pthread_mutex_unlock(&g_mutex);
    check(thrown && !answered && all_unlocked() && g_dev, "a command that throws fails by itself", throw_at);
    check(stream_runs(), "  and the next stream starts", "");

    // Connecting.
    plug_in();
    throw_at = "copyPipeWithAddress:error:"; thrown = 0;
    connect_box(CONNECT_TRIES - 1, atomic_load(&g_conn_gen));
    check(thrown && all_unlocked() && nothing_held(), "connecting fails and lets go of everything", throw_at);
    check(stream_runs(), "  and the next stream starts", "");

    // An open that fails part way (a buffer not allocated, after the pipes) is finished by the next, not taken for open.
    throw_at = "";
    plug_in();
    buffers_fail = 1;
    pthread_mutex_lock(&g_mutex);
    bool first_open = usb_ensure_hid();
    bool half_open = g_hpipe_out && !g_hbuf_in;
    hid_read_done = nil;
    bool next_open = usb_ensure_hid();
    pthread_mutex_unlock(&g_mutex);
    check(!first_open && half_open && next_open && g_hbuf_in && g_hbuf_out && atomic_load(&g_hw_connected) && hid_read_done,
          "an open that failed after its pipes is finished by the next one", "");
    unplug();

    // Work queued for a connection does nothing once another has started (g_conn_gen), and the settle check opens no mixer.
    plug_in();
    pthread_mutex_lock(&g_mutex);
    usb_ensure_hid();
    pthread_mutex_unlock(&g_mutex);
    uint32_t old_gen = atomic_fetch_add(&g_conn_gen, 1);   // a mixer arrived since
    cmds_sent = 0;
    settle_check("test", old_gen);
    bool old_check_quiet = cmds_sent == 0;
    settle_check("test", atomic_load(&g_conn_gen));
    bool new_check_runs = cmds_sent > 0;
    cmds_sent = 0;
    settle_box("test", old_gen);   // as when a connection starts between settle_check's test and the hook
    bool old_hook_quiet = cmds_sent == 0;
    unplug();
    plug_in();   // attached, not open
    settle_check("test", atomic_load(&g_conn_gen));
    bool not_opened = !atomic_load(&g_hw_connected) && !g_hpipe_out;
    connect_box(1, old_gen);
    bool old_retry_quiet = !atomic_load(&g_hw_connected) && !g_hpipe_out;
    check(old_check_quiet && new_check_runs && not_opened && old_retry_quiet,
          "a settle check or a retry for an earlier connection does nothing, and the settle check opens no mixer", "");
    check(old_hook_quiet, "  and the mixer's settle step for an earlier connection sends nothing", "");
    unplug();

    // StartIO with no mixer attached (unplugged, or only one in its firmware updater): refused, nothing opened.
    plug_in();
    atomic_store(&g_box_present, false);
    OSStatus no_mixer = SIXTY_StartIO(NULL, kObjDevice, 7);
    check(no_mixer == kAudioHardwareNotRunningError && g_io_clients == 0 && !atomic_load(&g_io_running) && !atomic_load(&g_hw_connected),
          "StartIO with no mixer attached is refused and opens nothing", "");
    atomic_store(&g_box_present, true);
    check(stream_runs(), "  and with the mixer back, a stream starts", "");

    // A mixer with firmware arriving leaves boot mode as it is: another, in its firmware updater, may still be attached.
    unplug();
    plug_in();
    atomic_store(&g_box_present, false);
    atomic_store(&g_boot_mode, true);       // a mixer in its firmware updater arrived earlier
    services = 1;
    on_usb_added(NULL, 0);                  // a Sixty-Four running its firmware (the stand-in's services)
    check(atomic_load(&g_boot_mode) && atomic_load(&g_box_present), "a mixer with firmware arriving leaves boot mode on", "");
    atomic_store(&g_boot_mode, false);
    unplug();

    // What a device is goes by its model and bcdDevice: the model in use running its firmware (0x0100) or in its updater
    // (0x9900); any other bcdDevice, or none, is the mixer in a state the driver doesn't know, and an arrival of one is
    // logged and left alone; another model is another model; and a device that isn't a mixer (an SL 2, 1cc5:0013) is
    // nothing to the driver: left alone, and not logged.
    services_bcd = 0x0100; bool fw = svc_kind((io_service_t)1) == SVC_AUDIO;
    services_bcd = 0x9900; bool updater = svc_kind((io_service_t)1) == SVC_LOADER;
    services_bcd = 0x1234; bool odd = svc_kind((io_service_t)1) == SVC_UNKNOWN;
    services_bcd = -1;     bool no_bcd = svc_kind((io_service_t)1) == SVC_UNKNOWN;
    services_bcd = 0x0100; services_pid = 0x0004; bool other_model = svc_kind((io_service_t)1) == SVC_OTHER;
    services_pid = 0x0013; bool not_mixer = svc_kind((io_service_t)1) == SVC_NONE;
    services_pid = 0x0017;
    unplug();
    atomic_store(&g_box_present, false);
    services_bcd = 0x1234; services = 1; unknown_lines = 0;
    on_usb_added(NULL, 0);
    bool left_alone = !atomic_load(&g_box_present) && !atomic_load(&g_boot_mode) && unknown_lines == 1;
    atomic_store(&g_box_present, false); atomic_store(&g_boot_mode, false);
    services_bcd = 0x0100; services_pid = 0x0013; services = 1; unknown_lines = 0;
    on_usb_added(NULL, 0);
    bool sl2_silent = !atomic_load(&g_box_present) && !atomic_load(&g_boot_mode) && unknown_lines == 0;
    services_pid = 0x0017;
    check(fw && updater && odd && no_bcd && other_model && not_mixer,
          "a mixer with another bcdDevice, or none, is in a state the driver doesn't know; another model is another; an SL 2 is nothing", "");
    check(left_alone, "  an arrival of a mixer in a state the driver doesn't know is logged once and left alone", "");
    check(sl2_silent, "  an arrival of an SL 2 beside it is left alone, and not logged", "");

    // The box table (engine/models.inc.m): a row for each model in plugin/SixtyModels.h, in its order, with that row's
    // product ID and name, the updater's bcdDevice (0x9900) and the firmware's (0x0100), no bootstrap, and the row
    // itself; the log's name for a mixer is its product, for anything else the shared phrase; no version of a mixer is
    // a loader's (1.02 is the SL 2's bootstrap, a running firmware here); and the USB matching takes every device.
    bool rows = NMODELS == SIXTY_NMODELS;
    for (size_t i = 0; i < NMODELS; i++)
        rows = rows && kModels[i].sixty == &kSixtyModels[i] && kModels[i].pid == kSixtyModels[i].pid &&
               !strcmp(kModels[i].product, kSixtyModels[i].product) && kModels[i].loader_bcd == 0x9900 &&
               kModels[i].audio_bcd == 0x0100 && !kModels[i].loader_if_no_strings && kModels[i].bootstrap_version == 0;
    services_pid = 0x0004; bool named = !strcmp(svc_name((io_service_t)1), "Rane SIXTY-EIGHT");
    services_pid = 0x0013; bool other = !strcmp(svc_name((io_service_t)1), "a Rane USB device this driver doesn't drive");
    services_pid = 0x0017;
    bool no_loader = !version_is_loader(1, 2) && !version_is_loader(1, 11) && !version_is_loader(2, 53);
    check(rows && named && other && no_loader && usb_match_pid() == -1,
          "the box table: SixtyModels.h's rows, each mixer named by its product, no loader version, every USB device matched", "");
    atomic_store(&g_box_present, true);

    // The offset the HAL read is forgotten when the device leaves its list: after a replug, nothing is compared with it.
    g_host = &host;
    plug_in();
    pthread_mutex_lock(&g_mutex);
    usb_ensure_hid();
    pthread_mutex_unlock(&g_mutex);
    hal_sync();
    atomic_store(&g_hal_safety_us, 1500);   // as the HAL read it for this setup
    unplug();
    bool forgotten = atomic_load(&g_hal_safety_us) == -1;
    atomic_store(&list_changes, 0);
    relist_if_hal_stale();
    usleep(100 * 1000);
    check(forgotten && atomic_load(&list_changes) == 0, "the offset the HAL read is forgotten when the device leaves its list", "");
    g_host = NULL;

    // A mixer that restarts: its new device arriving while the old one is open gets nothing, nor does the old one; the old
    // one's removal opens the new one (that half needs a mixer: the stand-in can't report a device still attached).
    plug_in();
    pthread_mutex_lock(&g_mutex);
    usb_ensure_hid();
    pthread_mutex_unlock(&g_mutex);
    atomic_store(&g_dev_regid, 7);
    uint32_t gen_before = atomic_load(&g_conn_gen);
    cmds_sent = 0;
    services = 1; services_regid = 9;
    on_usb_added(NULL, 0);
    check(cmds_sent == 0 && atomic_load(&g_conn_gen) == gen_before && atomic_load(&g_box_present),
          "a mixer's new device arriving while the old one is open: nothing sent, no new connection yet", "");
    services_regid = 0;
    unplug();

    // An unplug knows the device the driver has open by its registry entry ID (open_device_removed), and the close forgets it.
    throw_at = "";
    bool gone[3] = { false, false, false };
    atomic_store(&g_dev_regid, 7);
    services_regid = 7; services = 1;
    bool ours_went = open_device_removed(0, &gone[0]);
    services_regid = 8; services = 1;
    bool other_went = open_device_removed(0, &gone[1]);
    atomic_store(&g_dev_regid, 0);
    services_regid = 7; services = 1;
    bool none_open = open_device_removed(0, &gone[2]);
    check(ours_went && !other_went && !none_open && gone[0] && gone[1] && gone[2],
          "an unplug knows the open device by its registry entry ID, and no other", "");
    plug_in();
    atomic_store(&g_dev_regid, 7);
    services_regid = 0;
    unplug();
    check(atomic_load(&g_dev_regid) == 0 && !g_dev, "  and the close forgets it", "");

    // The timeline as the HAL reads it, over 1.5 s: the rate corrected every 10 ms, by as much as clk_track may (0.5%).
    clk_reset();
    Float64 zs = -1, ns; UInt64 zh = 0, nh, seed; int moved = 0, back = 0, bounds = 0, asked = 0; double gap = 0;
    for (uint64_t t0 = mach_absolute_time(), fixed = t0; (double)(mach_absolute_time() - t0) < 1500 * ticks_per_ms(); asked++) {
        if ((double)(mach_absolute_time() - fixed) > 10 * ticks_per_ms()) {
            fixed = mach_absolute_time();
            uint64_t ts = fixed - (uint64_t)(5 * ticks_per_ms());   // a capture handler's bus time is some ms ago
            clk_set(ts, clk_sample_at(ts), nominal_tpf() * (1 + 0.005 * ((asked % 3) - 1)), false);
        }
        SIXTY_GetZeroTimeStamp(NULL, kObjDevice, 0, &ns, &nh, &seed);
        if (ns < zs || nh > mach_absolute_time()) back++;
        if (ns == zs && nh != zh) moved++;
        if (ns > zs && zs >= 0) { bounds++; double e = fabs((double)(nh - zh) / (ZTS_PERIOD_FRAMES * nominal_tpf()) - 1); if (e > gap) gap = e; }
        zs = ns; zh = nh;
    }
    printf("      asked %d times over %d boundaries\n", asked, bounds);
    check(bounds >= 3 && !moved && !back && gap <= 0.0051, "a boundary of the timeline keeps its host time while the rate changes", "");

    // A stall: capture stops at frame 880, the schedule restarts at 1000, capture is back at 1004. The driver sends what the box
    // takes, so the sent count and the captured one have to agree from there on.
    g_dp_started = true;
    dp_anchor(1000);
    long sent = 0;
    double off = 0;
    for (uint64_t f = 1000; f < 1040; f++) {
        for (int k = 0; k < PLAY_PKTS; k++) sent += dp_packet_frames();
        DPEntry *e = &g_dp_sched[f & (DP_SCHED_N - 1)];
        e->sent_cum = (uint64_t)sent;
        atomic_store(&e->frame, f);
        int ms = (int)(g_sr / 1000);
        if (f == 1004) dp_track_capture(f, ms, 124, 124 * (uint64_t)ms);
        if (f > 1004) dp_track_capture(f, ms, 0, 0);
        if (f >= 1004 && fabs(g_dp_err) > off) off = fabs(g_dp_err);
    }
    printf("      sent and captured at most %.0f samples apart\n", off);
    check(off < 60, "after a stall, what was missed before playback restarted isn't made up for", "");
    g_dp_started = false;
    dp_release();

    // Input dropouts: a read capture can't fill counts only once capture has caught up with ReadInput in this stream. Before, the
    // stream is still starting (on a USB 2 controller, where nothing is read early, one cycle in every stream: 20 of 20 on an SL 2
    // with macOS 12.7.6). Capture has reached 1000 on the timeline; the HAL reads 128 frames at a time.
    throw_at = "";
    plug_in();
    atomic_store(&g_late_input, true);   // no early read: only completed captures count
    bool reading = SIXTY_StartIO(NULL, kObjDevice, 7) == 0;
    atomic_store(&g_in_dropouts, 0);
    atomic_store(&g_cap_head, 1000);
    static float in[128 * 16];
    AudioServerPlugInIOCycleInfo cycle = {0};
    #define READ_AT(p) (cycle.mInputTime.mSampleTime = (p), \
        SIXTY_DoIOOperation(NULL, kObjDevice, kObjStreamIn, 7, kAudioServerPlugInIOOperationReadInput, 128, &cycle, in, NULL))
    READ_AT(950);
    check(reading && atomic_load(&g_in_dropouts) == 0, "a stream's first read, before capture has caught up: no dropout", "");
    READ_AT(800);
    READ_AT(950);
    check(atomic_load(&g_in_dropouts) == 1, "once a read has been filled, one capture can't fill is a dropout", "");
    SIXTY_StopIO(NULL, kObjDevice, 7);
    atomic_store(&g_late_input, false);

    // Input lost in mid-stream: 50 USB frames with no capture request before a completion. The gap is filled, counted once, and
    // its time kept, for the status.
    throw_at = "";
    plug_in();
    bool streaming = SIXTY_StartIO(NULL, kObjDevice, 7) == 0;
    atomic_store(&g_in_lost, 0);
    atomic_store(&g_total_cap_frames, 1000);
    g_cap_next_fc = 100;
    IOUSBHostIsochronousTransaction none[CAP_PKTS] = {0};
    int64_t lost_t0 = (int64_t)time(NULL);
    cap_complete(0, 150, none, atomic_load(&g_stream_gen));
    SixtyStatusPacket lost_st = status_now();
    check(streaming && atomic_load(&g_in_lost) == 1 && atomic_load(&g_in_lost_at) >= lost_t0 &&
          lost_st.in_lost == 1 && (int64_t)lost_st.in_lost_at >= lost_t0, "input lost in mid-stream is counted once, with its time, in the status", "");
    SIXTY_StopIO(NULL, kObjDevice, 7);

    // The input safety offset the HAL reads, when coreaudiod starts with the mixer attached: it can set the device up before the
    // mixer is open, so at 1.5 ms. Once the mixer is open on a USB 2 controller, the device is set up again, and the HAL reads 6 ms.
    g_host = &host;
    atomic_store(&g_late_input, false);
    in_safety_apply();
    AudioObjectPropertyAddress sa = { kAudioDevicePropertySafetyOffset, kAudioObjectPropertyScopeInput, kAudioObjectPropertyElementMain };
    UInt32 frames = 0, fsize = sizeof frames;
    SIXTY_GetPropertyData(NULL, kObjDevice, 0, &sa, 0, NULL, fsize, &fsize, &frames);
    bool early = atomic_load(&g_hal_safety_us) == 1500;
    plug_in();
    atomic_store(&g_late_input, true);   // as the open finds the controller
    connect_box(0, atomic_load(&g_conn_gen));
    usleep(900 * 1000);
    SIXTY_GetPropertyData(NULL, kObjDevice, 0, &sa, 0, NULL, fsize, &fsize, &frames);
    check(early && atomic_load(&g_in_safety_us) == 6000 && atomic_load(&g_hal_safety_us) == 6000,
          "the HAL read 1.5 ms before the mixer opened on USB 2: set up again, it reads 6 ms", "");
    // The same with a stream running when the mixer opens: the device can't be set up again then. A second after the stream stops
    // it is.
    atomic_store(&g_late_input, false);
    in_safety_apply();
    SIXTY_GetPropertyData(NULL, kObjDevice, 0, &sa, 0, NULL, fsize, &fsize, &frames);
    throw_at = "";
    plug_in();
    bool through = SIXTY_StartIO(NULL, kObjDevice, 7) == 0;
    atomic_store(&g_late_input, true);
    relist_if_hal_stale();   // as connect_box calls it after the open
    usleep(900 * 1000);
    bool held = atomic_load(&g_hal_safety_us) == 1500;
    SIXTY_StopIO(NULL, kObjDevice, 7);
    usleep((IDLE_RELIST_MS + 900) * 1000);
    SIXTY_GetPropertyData(NULL, kObjDevice, 0, &sa, 0, NULL, fsize, &fsize, &frames);
    check(through && held && atomic_load(&g_hal_safety_us) == 6000, "  and with a stream running then: set up again a second after it stops", "");
    // A mixer that has just arrived is listed once its first open has settled: after the try that opened it, once; or after
    // the last try, if none did. Not before.
    usleep(700 * 1000);   // the relists above are over
    unplug();
    plug_in();
    atomic_store(&g_box_settled, false);
    hal_sync();           // the HAL told it has gone
    atomic_store(&g_hal_safety_us, -1);   // nor has it read an offset for the next setup
    atomic_store(&list_changes, 0);
    throw_at = "copyPipeWithAddress:error:";
    connect_box(CONNECT_TRIES - 2, atomic_load(&g_conn_gen));   // fails, with one try left (in 100 ms)
    bool not_yet = atomic_load(&list_changes) == 0 && !device_published();
    throw_at = "";
    g_dev = (id)[Standin new]; g_hid = (id)[Standin new];      // the mixer, as the next try finds it
    usleep(300 * 1000);
    check(not_yet && atomic_load(&list_changes) == 1 && device_published() && atomic_load(&g_hal_listed) && atomic_load(&g_hw_connected),
          "a mixer is listed once its first open has settled: after the try that opened it, once", "");
    unplug();
    plug_in();
    atomic_store(&g_box_settled, false);
    hal_sync();
    atomic_store(&g_hal_safety_us, -1);
    atomic_store(&list_changes, 0);
    throw_at = "copyPipeWithAddress:error:";
    connect_box(CONNECT_TRIES - 1, atomic_load(&g_conn_gen));   // the last try, and it fails
    throw_at = "";
    check(atomic_load(&list_changes) == 1 && device_published() && !atomic_load(&g_hw_connected),
          "  or after the last try, if none opened it", "");
    unplug();
    // The MIDI push tells the HAL of new reports only while it has been told the device is listed: not before the device is
    // added, not while it is out of the list to be set up again (relist_device), and once it is back.
    g_unsol_notify_q = dispatch_queue_create("test.notify", DISPATCH_QUEUE_SERIAL);
    static const uint8_t report[HID_REPORT_LEN] = { 0x40 };
    #define PUSHED() ({ atomic_store(&sixq_changes, 0); unsol_push(report); dispatch_sync(g_unsol_notify_q, ^{}); \
                        atomic_load(&sixq_changes); })
    int before_add = PUSHED();
    plug_in();
    hal_sync();           // listed, and the HAL told
    int once_listed = PUSHED();
    relist_device();
    int relisting = PUSHED();
    usleep(700 * 1000);   // back in the list
    int once_back = PUSHED();
    #undef PUSHED
    printf("      notifications: %d before the device is added, %d once listed, %d while set up again, %d once back\n",
           before_add, once_listed, relisting, once_back);
    check(before_add == 0 && once_listed == 1 && relisting == 0 && once_back == 1,
          "a report tells the HAL only while the device is listed: not before it is added, nor while it is set up again", "");
    unplug();
    g_unsol_notify_q = NULL;
    atomic_store(&g_late_input, false);
    in_safety_apply();
    g_host = NULL;

    // The capture queue on a USB 3 controller: 256 requests, so a completion stall up to about 250 ms loses no input. One the
    // controller refuses as too far ahead (here, more than 150 frames) waits until it is 64 ahead and is asked for once more,
    // not every 2 ms; all 256 are queued in the end (the stand-in completes none). The same on a USB 2 (EHCI) controller.
    throw_at = ""; plug_in(); atomic_store(&g_late_input, false);
    refuse_ahead = 150; cap_ok = cap_refused = 0;
    bool deep = SIXTY_StartIO(NULL, kObjDevice, 7) == 0;
    int took = cap_ok, refused = cap_refused;
    usleep(400 * 1000);
    check(deep && took + refused == 256 && refused > 0 && cap_refused == refused && cap_ok == 256,
          "capture on a USB 3 controller: 256 requests, those refused as too far ahead asked for once more, later", "");
    printf("      %d taken at once, %d refused as too far ahead and taken later\n", took, refused);
    SIXTY_StopIO(NULL, kObjDevice, 7);
    refuse_ahead = 0; cap_ok = 0;
    plug_in(); atomic_store(&g_late_input, true);
    bool shallow = SIXTY_StartIO(NULL, kObjDevice, 7) == 0;
    check(shallow && cap_ok == CAP_NXF, "  and on a USB 2 (EHCI) controller: 256", "");
    SIXTY_StopIO(NULL, kObjDevice, 7);
    atomic_store(&g_late_input, false);

    // Playback on a USB 3 controller: 256 ms queued, so a stall up to about 250 ms doesn't empty it. A slot the controller
    // refuses as too far ahead (here, more than 150 frames) gives its frame back and stays out, once: the frames queued follow
    // on with none left without a transfer, and so do their positions. The same on a USB 2 (EHCI) controller.
    throw_at = ""; plug_in(); atomic_store(&g_late_input, false);
    refuse_play_ahead = 150; play_ok = play_refused = 0;
    bool streams = SIXTY_StartIO(NULL, kObjDevice, 7) == 0;
    dp_start(atomic_load(&g_stream_gen));
    bool in_a_row = play_ok > 0 && play_ok <= 512;
    for (int i = 1; in_a_row && i < play_ok; i++) in_a_row = play_f[i] == play_f[0] + (uint64_t)i;
    bool follow_on = in_a_row;
    for (int i = 1; follow_on && i < play_ok; i++) {
        uint64_t a, b; uint16_t oa[PLAY_PKTS + 1], ob[PLAY_PKTS + 1]; uint8_t *ba, *bb;
        follow_on = dp_entry_get(play_f[i - 1], &a, oa, &ba) && dp_entry_get(play_f[i], &b, ob, &bb) && b == a + oa[PLAY_PKTS];
    }
    printf("      %d playback requests taken, %d refused as too far ahead\n", play_ok, play_refused);
    check(streams && play_ok + play_refused == DP_SLOTS && play_refused > 0 && in_a_row && follow_on,
          "playback on a USB 3 controller: 256 slots, those too far ahead left out once, the frames and positions in a row", "");
    SIXTY_StopIO(NULL, kObjDevice, 7);
    refuse_play_ahead = 0; play_ok = 0;
    plug_in(); atomic_store(&g_late_input, true);
    bool shallow_play = SIXTY_StartIO(NULL, kObjDevice, 7) == 0;
    dp_start(atomic_load(&g_stream_gen));
    check(shallow_play && play_ok == DP_SLOTS, "  and on a USB 2 (EHCI) controller: 256", "");
    SIXTY_StopIO(NULL, kObjDevice, 7);
    atomic_store(&g_late_input, false);

    // The mixer's playback reserve: at 48 kHz, 6 samples a packet. A stream's first two packets carry one more each, the
    // steering then holds sent - captured at the reserve, and the latency reported has it.
    clk_reset();
    dp_anchor(1000);
    int first[6], sum = 0;
    for (int i = 0; i < 6; i++) sum += first[i] = dp_packet_frames();
    printf("      the first packets: %d %d %d %d %d %d samples\n", first[0], first[1], first[2], first[3], first[4], first[5]);
    check(DP_RESERVE == 2 && first[0] == 7 && first[1] == 7 && sum == 6 * 6 + DP_RESERVE && g_dp_reserve_left == 0,
          "a stream's first packets carry the reserve, two samples, one each", "");
    check(out_latency_frames() == 72 + DP_RESERVE, "and the output latency reported has it", "");

    // The test hooks, sent as sixtydbg sends them: a 'sixh' command from SIXTY_CMD_DEBUG_FIRST up, its arguments from byte 5.
    // A release build refuses them, and the next stream is the driver's own. A debug build's capture depth (0xF0), playback
    // depth (0xFC) and playback reserve (0xF8) take effect from the next stream, and 0 gives the driver's own back.
    #define HOOK(...) ({ uint8_t c_[] = { __VA_ARGS__ }; CFDataRef d_ = CFDataCreate(NULL, c_, sizeof c_); \
        AudioObjectPropertyAddress ha_ = { kSixtyPropHIDCommand, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain }; \
        OSStatus s_ = SIXTY_SetPropertyData(NULL, kObjDevice, 1, &ha_, 0, NULL, sizeof d_, &d_); CFRelease(d_); s_; })
    #define CAP_REQUESTS() ({ throw_at = ""; plug_in(); atomic_store(&g_late_input, false); cap_ok = 0; \
        bool r_ = SIXTY_StartIO(NULL, kObjDevice, 7) == 0; int n_ = cap_ok; SIXTY_StopIO(NULL, kObjDevice, 7); r_ ? n_ : -1; })
    #define PLAY_SLOTS() ({ throw_at = ""; plug_in(); atomic_store(&g_late_input, false); play_ok = 0; \
        bool r_ = SIXTY_StartIO(NULL, kObjDevice, 7) == 0; if (r_) dp_start(atomic_load(&g_stream_gen)); int n_ = play_ok; \
        SIXTY_StopIO(NULL, kObjDevice, 7); r_ ? n_ : -1; })
#if SIXTY_DEBUG
    check(HOOK(SIXTY_CMD_DBG_CAPDEPTH, 0, 0, 0, 0, 0, 64) == 0 && CAP_REQUESTS() == 64, "debug: capture depth 64 (0xF0): the next stream queues 64 capture requests", "");
    check(HOOK(SIXTY_CMD_DBG_CAPDEPTH, 0, 0, 0, 0, 0, 0) == 0 && CAP_REQUESTS() == CAP_NXF, "  and 0: the driver's own, 256", "");
    check(HOOK(SIXTY_CMD_DBG_PLAYDEPTH, 0, 0, 0, 0, 0, 64) == 0 && PLAY_SLOTS() == 64, "debug: playback depth 64 (0xFC): the next stream queues 64 playback transfers", "");
    check(HOOK(SIXTY_CMD_DBG_PLAYDEPTH, 0, 0, 0, 0, 0, 0) == 0 && PLAY_SLOTS() == DP_SLOTS, "  and 0: the driver's own, 256", "");
    bool reserved = HOOK(SIXTY_CMD_DBG_RESERVE, 0, 0, 0, 0, 2) == 0;
    clk_reset();
    dp_anchor(1000);
    sum = 0;
    for (int i = 0; i < 6; i++) sum += first[i] = dp_packet_frames();
    printf("      with 2 more: %d %d %d %d %d %d samples\n", first[0], first[1], first[2], first[3], first[4], first[5]);
    check(reserved && first[3] == 7 && first[4] == 6 && sum == 6 * 6 + DP_RESERVE + 2 && g_dp_reserve_left == 0,
          "debug: playback reserve +2 (0xF8): a stream's first four packets carry one more sample each", "");
    check(HOOK(SIXTY_CMD_DBG_RESERVE, 0, 0, 0, 0, 0) == 0, "  (the reserve given back)", "");
#else
    check(HOOK(SIXTY_CMD_DBG_CAPDEPTH, 0, 0, 0, 0, 0, 64) == kAudioHardwareIllegalOperationError &&
          HOOK(SIXTY_CMD_DBG_PLAYDEPTH, 0, 0, 0, 0, 0, 64) == kAudioHardwareIllegalOperationError &&
          HOOK(SIXTY_CMD_DBG_RESERVE, 0, 0, 0, 0, 2) == kAudioHardwareIllegalOperationError,
          "release: the test hooks are refused", "");
    check(CAP_REQUESTS() == CAP_NXF && PLAY_SLOTS() == DP_SLOTS, "  and the next stream is the driver's own: 256 capture requests, 256 playback transfers", "");
#endif
    #undef HOOK
    #undef CAP_REQUESTS
    #undef PLAY_SLOTS

    // The input safety offset on a USB 2 (EHCI) controller: the driver's own choice is longer there, somebody's own setting
    // comes first, and nothing is read early. Set as an app sets it.
    throw_at = "";
    AudioObjectPropertyAddress ia = { kSixtyPropInSafety, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    #define CHOOSE(us) ({ int v_ = (us); CFNumberRef n_ = CFNumberCreate(NULL, kCFNumberIntType, &v_); \
                          OSStatus s_ = SIXTY_SetPropertyData(NULL, kObjDevice, 1, &ia, 0, NULL, sizeof n_, &n_); CFRelease(n_); s_; })
    #define SETTING() ({ CFNumberRef n_ = NULL; UInt32 z_ = 0; int v_ = -1; \
                         if (SIXTY_GetPropertyData(NULL, kObjDevice, 1, &ia, 0, NULL, sizeof n_, &z_, &n_) == 0 && n_) { \
                             CFNumberGetValue(n_, kCFNumberIntType, &v_); CFRelease(n_); } v_; })
    atomic_store(&g_late_input, false);
    check(SETTING() == 1500, "on any other controller the driver chooses 1.5 ms", "");
    atomic_store(&g_late_input, true);
    in_safety_apply();
    check(SETTING() == 6000 && atomic_load(&g_in_safety_us) == 6000, "on a USB 2 controller it chooses 6 ms", "");
    check(CHOOSE(2000) == 0 && SETTING() == 2000, "a setting somebody chose comes first", "");
    atomic_store(&g_late_input, false);
    check(SETTING() == 2000, "  on any controller", "");
    atomic_store(&g_late_input, true);
    check(CHOOSE(6000) == 0 && atomic_load(&g_in_safety_set_us) == 0, "choosing the driver's own value gives the choice back to it", "");
    atomic_store(&g_late_input, false);
    check(SETTING() == 1500, "  so it is 1.5 ms again on another controller", "");
    atomic_store(&g_late_input, true);
    atomic_store(&g_early_state, EARLY_UNKNOWN);
    early_read_judge();
    check(atomic_load(&g_early_state) == EARLY_NONE, "the early read isn't judged there: it isn't possible", "");
    check(CHOOSE(8000) == 0 && atomic_load(&g_early_state) == EARLY_NONE,
          "  and a new setting leaves it so, without a stream (not \"not judged yet\")", "");
    check(CHOOSE(6000) == 0, "  (the setting given back)", "");
    atomic_store(&g_late_input, false);
    check(CHOOSE(1500) == 0 && atomic_load(&g_early_state) == EARLY_UNKNOWN, "  on another controller, judged again at the next stream", "");

    // The clock from frame numbers. The error: where the driver thinks the bus is, against where the stand-in's is, over 2 s
    // of refreshing as a stream does, at every point of a frame. Within half of the early read's wait (CAP_SETTLE_UF).
    throw_at = "";
    plug_in();
    g_fn_edge_at = 0;
    dp_ref_refresh();
    double worst = 0, limit = CAP_SETTLE_UF / 8.0 / 2;
    for (int i = 0; i < 6000; i++) {
        usleep(300);
        dp_ref_refresh();
        uint64_t now = mach_absolute_time();
        double err = fabs(dp_frame_at(now) - (1000 + (double)(now - frame_zero) / ticks_per_ms()));
        if (err > worst) worst = err;
    }
    printf("      at most %.4f ms out\n", worst);
    check(g_fn_edge_at && worst < limit, "the USB clock from frame numbers is within 0.0625 ms", "");
    // None found for over 500 ms, and the next look finds none either: the completions that follow at once don't each wait up
    // to a frame on the USB queue again; one after FN_RETRY_MS does.
    frames_stuck = true;
    g_fn_edge_at = mach_absolute_time() - (uint64_t)((FN_OVERDUE_MS + 10) * ticks_per_ms());
    g_fn_tried_at = 0;
    dp_ref_from_frames();
    frame_asks = 0;
    for (int i = 0; i < 5; i++) dp_ref_from_frames();
    int at_once = frame_asks;
    usleep((useconds_t)(FN_RETRY_MS * 1000 + 500));
    dp_ref_from_frames();
    printf("      %d frame number calls at the next 5 completions, %d after %.0f ms\n", at_once, frame_asks - at_once, FN_RETRY_MS);
    check(at_once == 0 && frame_asks > at_once, "an overdue frame start not found: looked for again only after a pause", "");
    frames_stuck = false;
    frames_stuck = true;
    plug_in();
    check(SIXTY_StartIO(NULL, kObjDevice, 7) != 0 && all_unlocked() && !atomic_load(&g_io_running), "a frame number that never changes: no stream, and an error", "");
    frames_stuck = false;
    check(stream_runs(), "  and the next stream starts", "");

    printf("usbfaulttest%s: %s\n", SIXTY_DEBUG ? " (debug build)" : "", failed ? "FAIL" : "PASS");
    fflush(stdout);
    _exit(failed != 0);   // a connect's later checks may still be waiting on the hot-plug queue
} }
