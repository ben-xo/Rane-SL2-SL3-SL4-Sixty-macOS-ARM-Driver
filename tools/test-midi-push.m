// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * midipushtest: the mixer's MIDI from the engine to CoreMIDI by push, and how long it takes, with no
 * mixer, no coreaudiod and no MIDIServer (make midipushtest).
 *
 * It builds the HAL plug-in's source (plugin/SixtyDevice.m) and the MIDI driver's (midi/), and joins them
 * in one process:
 *   - the engine: a Hidi report is queued with unsol_push, as hid_read queues one from the USB queue; the
 *     engine's notification queue then calls the host's PropertiesChanged for 'sixq' (prop_notify);
 *   - the host: a stub whose PropertiesChanged calls the listeners the transport added, on the queues it
 *     gave, as the HAL does for a client;
 *   - the transport (midi/transport_hal.c) as built, with its CoreAudio calls going straight to the
 *     plug-in's SIXTY_GetPropertyData, in place of the HAL's calls to coreaudiod;
 *   - the driver's input path (on_hidi: policy, parser, packets, event list) as built, with
 *     MIDIReceivedEventList replaced by a stub that notes when each message arrives.
 * First, the transport takes the device only once the engine has the mixer open (its status's connected), so
 * the status's port_a has been read by then. Then, with the Sixty-Four's beat clock running (an F8 every 27 ms) and
 * each notification 2 ms on its way, as it is between processes, the safety-net read must log no lost notification in
 * 10 s, though it finds reports whose notification is still coming; and with the notifications lost, it must log it,
 * and still bring the MIDI. Then the safety-net read is stopped, so every report has to come by push: first after a
 * restart of coreaudiod or the driver that gives the device the same ID and none of its listeners (restarted).
 *
 * What it measures: from unsol_push to MIDIReceivedEventList, through the engine's notification queue,
 * the listener's queue, the 'sixq' read, the parser and the event list: everything of this project's on
 * the path. What it can't: the HAL's own delivery of the notification from coreaudiod to MIDIServer, and
 * the 'sixq' read's round trip to coreaudiod, which are a cross-process message each way and need the
 * driver installed to measure.
 *
 * Three patterns: single reports 5 ms apart (a fader moved now and then), one report every 1 ms (a jog
 * wheel at the HID interface's 1 ms interval), and bursts of 8 back to back every 10 ms. Every report
 * must arrive, in order; the latencies are printed. Prints PASS or FAIL and exits 0 or 1.
 */
#include "../plugin/SixtyDevice.m"
#include <CoreAudio/CoreAudio.h>
#include <CoreMIDI/CoreMIDI.h>
#include <stdio.h>

/* The transport's CoreAudio calls and the driver's MIDIReceivedEventList, redirected to the stubs below. */
static OSStatus stub_get(AudioObjectID, const AudioObjectPropertyAddress *, UInt32, const void *, UInt32 *, void *);
static OSStatus stub_set(AudioObjectID, const AudioObjectPropertyAddress *, UInt32, const void *, UInt32, const void *);
static OSStatus stub_listen(AudioObjectID, const AudioObjectPropertyAddress *, dispatch_queue_t, AudioObjectPropertyListenerBlock);
static OSStatus stub_unlisten(AudioObjectID, const AudioObjectPropertyAddress *, dispatch_queue_t, AudioObjectPropertyListenerBlock);
static OSStatus stub_received(MIDIEndpointRef, const MIDIEventList *);
#define AudioObjectGetPropertyData stub_get
#define AudioObjectSetPropertyData stub_set
#define AudioObjectAddPropertyListenerBlock stub_listen
#define AudioObjectRemovePropertyListenerBlock stub_unlisten
#define MIDIReceivedEventList stub_received
#include "../midi/hidi.c"
#include "../midi/ump.c"
#include "../midi/transport_hal.c"
#include "../midi/SixtyMidiDriver.c"
#undef AudioObjectGetPropertyData
#undef MIDIReceivedEventList

static int g_fails;
#define CHECK(cond, ...) do { if (!(cond)) { if (g_fails++ < 20) { printf("FAIL: " __VA_ARGS__); printf("\n"); } } } while (0)

/* ---- The stub HAL ---- */

/* The listeners the transport added */
typedef struct { bool used; AudioObjectID obj; AudioObjectPropertySelector sel; dispatch_queue_t q; AudioObjectPropertyListenerBlock b; } Listener;
static Listener g_listeners[8];
static os_unfair_lock g_listeners_lock = OS_UNFAIR_LOCK_INIT;

static OSStatus stub_listen(AudioObjectID o, const AudioObjectPropertyAddress *a, dispatch_queue_t q, AudioObjectPropertyListenerBlock b) {
    os_unfair_lock_lock(&g_listeners_lock);
    for (int i = 0; i < 8; i++)
        if (!g_listeners[i].used) { g_listeners[i] = (Listener){ true, o, a->mSelector, q, b }; break; }
    os_unfair_lock_unlock(&g_listeners_lock);
    return noErr;
}
static OSStatus stub_unlisten(AudioObjectID o, const AudioObjectPropertyAddress *a, dispatch_queue_t q, AudioObjectPropertyListenerBlock b) {
    (void)q; (void)b;
    os_unfair_lock_lock(&g_listeners_lock);
    for (int i = 0; i < 8; i++)
        if (g_listeners[i].used && g_listeners[i].obj == o && g_listeners[i].sel == a->mSelector) { g_listeners[i].used = false; g_listeners[i].b = nil; }
    os_unfair_lock_unlock(&g_listeners_lock);
    return noErr;
}

/* The host's PropertiesChanged: each listener on that object and property is called on its queue, g_notify_us later
   (0: at once), or never while g_notify_lost. The plug-in's device is object kObjDevice to the plug-in and to its
   clients alike here. */
static _Atomic int g_notify_us;
static _Atomic bool g_notify_lost;
static OSStatus stub_changed(AudioServerPlugInHostRef h, AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a) {
    (void)h;
    os_unfair_lock_lock(&g_listeners_lock);
    for (UInt32 k = 0; k < n; k++) {
        AudioObjectPropertyAddress addr = a[k];
        for (int i = 0; i < 8; i++) {
            if (!g_listeners[i].used || g_listeners[i].obj != o || g_listeners[i].sel != addr.mSelector) continue;
            AudioObjectPropertyListenerBlock b = g_listeners[i].b;
            if (atomic_load(&g_notify_lost)) continue;
            int late = atomic_load(&g_notify_us);
            if (late) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)late * NSEC_PER_USEC), g_listeners[i].q, ^{ b(1, &addr); });
            else dispatch_async(g_listeners[i].q, ^{ b(1, &addr); });
        }
    }
    os_unfair_lock_unlock(&g_listeners_lock);
    return noErr;
}
static AudioServerPlugInHostInterface g_stub_host = { .PropertiesChanged = stub_changed };

/* The HAL's lookups: the Sixty-One's device UID gives the plug-in's device; the device's properties are
   the plug-in's own, read as this process. */
static OSStatus stub_get(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qsz, const void *qd, UInt32 *sz, void *out) {
    if (o == kAudioObjectSystemObject && a->mSelector == kAudioHardwarePropertyTranslateUIDToDevice) {
        CFStringRef uid = *(const CFStringRef *)qd;
        *(AudioObjectID *)out = CFEqual(uid, CFSTR("com.rane.sixty.hal.device.sixty-one")) ? kObjDevice : kAudioObjectUnknown;
        *sz = sizeof(AudioObjectID);
        return noErr;
    }
    if (o == kObjDevice) return SIXTY_GetPropertyData(NULL, o, getpid(), a, qsz, qd, *sz, sz, out);
    return kAudioHardwareUnknownPropertyError;
}
static OSStatus stub_set(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qsz, const void *qd, UInt32 sz, const void *in) {
    (void)o; (void)a; (void)qsz; (void)qd; (void)sz; (void)in;
    return kAudioHardwareUnsupportedOperationError;   /* nothing goes to a mixer here */
}

/* ---- Timing ---- */

#define NREPORTS 4000
static uint64_t g_pushed[NREPORTS];     /* host time each report was queued */
static uint64_t g_got[NREPORTS];        /* ... and its message reached MIDIReceivedEventList */
static _Atomic int g_ngot;
static int g_next;                      /* the report expected next (stub_received's thread only) */
static bool g_out_of_order;
static mach_timebase_info_data_t g_timebase;

/* Each report carries its number as a CC: B0 <high 7 bits> <low 7 bits>. */
static OSStatus stub_received(MIDIEndpointRef src, const MIDIEventList *l) {
    (void)src;
    uint64_t now = mach_absolute_time();
    const MIDIEventPacket *p = &l->packet[0];
    for (UInt32 k = 0; k < l->numPackets; k++, p = MIDIEventPacketNext(p)) {
        for (UInt32 w = 0; w < p->wordCount; w++) {
            uint32_t x = p->words[w];
            if ((x >> 28) != 2 || ((x >> 16) & 0xF0) != 0xB0) continue;
            int seq = (int)(((x >> 8) & 0x7F) << 7 | (x & 0x7F));
            if (seq != g_next) g_out_of_order = true;
            g_next = seq + 1;
            if (seq < NREPORTS) g_got[seq] = now;
            atomic_fetch_add(&g_ngot, 1);
        }
    }
    return noErr;
}

static void push(int seq) {
    uint8_t r[HID_REPORT_LEN] = { SIXTY_REPORT_HIDI, 0x1C, 0xC5, 0x00, 0x11, 3, 0xB0, (uint8_t)(seq >> 7), (uint8_t)(seq & 0x7F) };
    g_pushed[seq] = mach_absolute_time();
    unsol_push(r);
}

static uint64_t us(uint64_t ticks) { return ticks * g_timebase.numer / g_timebase.denom / 1000; }
static int cmp_u64(const void *a, const void *b) {
    uint64_t x = *(const uint64_t *)a, y = *(const uint64_t *)b;
    return x < y ? -1 : x > y;
}

/* Push reports first..last-1 with the given spacing (in us) after every `group` of them, wait for them,
   and print their latencies. */
static void run(const char *what, int first, int last, int group, int gap_us) {
    uint64_t t = mach_absolute_time(), step = (uint64_t)gap_us * 1000 * g_timebase.denom / g_timebase.numer;
    for (int s = first; s < last; s++) {
        push(s);
        if ((s - first + 1) % group == 0) { t += step; mach_wait_until(t); }
    }
    /* Wait up to 2 s for them all. */
    for (int i = 0; i < 2000 && atomic_load(&g_ngot) < last; i++) usleep(1000);
    CHECK(atomic_load(&g_ngot) == last, "%s: %d reports have arrived in all, of %d sent", what, atomic_load(&g_ngot), last);
    uint64_t lat[NREPORTS];
    int n = 0;
    for (int s = first; s < last; s++) if (g_got[s]) lat[n++] = us(g_got[s] - g_pushed[s]);
    if (!n) return;
    qsort(lat, (size_t)n, sizeof lat[0], cmp_u64);
    printf("%-34s %4d reports: median %4llu us, 90%% %4llu us, 99%% %4llu us, max %5llu us\n", what, n,
           lat[n / 2], lat[n * 9 / 10], lat[n * 99 / 100], lat[n - 1]);
}

/* The safety net's log line, with the mixer's beat clock running: only when notifications are lost. */
static bool missed_logged(void) {
    __block bool l;
    dispatch_sync(g_tp_q, ^{ l = g_tp_missed_logged; });
    return l;
}
static void safety_net(void) {
    /* The clock, on a strict timer: a loose one would fire together with the safety net's. */
    dispatch_queue_t q = dispatch_queue_create("midipushtest.clock", DISPATCH_QUEUE_SERIAL);
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, q);
    dispatch_source_set_event_handler(t, ^{
        uint8_t r[HID_REPORT_LEN] = { SIXTY_REPORT_HIDI, 0x1C, 0xC5, 0x00, 0x11, 1, 0xF8 };
        unsol_push(r);
    });
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, 0), 27 * NSEC_PER_MSEC, 0);
    atomic_store(&g_notify_us, 2000);
    dispatch_resume(t);
    /* Every notification arriving: no line in 10 s, about 40 reads. */
    for (int i = 0; i < 1000 && !missed_logged(); i++) usleep(10000);
    CHECK(!missed_logged(), "with a beat clock running and every notification arriving, the safety net logged them as lost");
    /* None arriving: the line, within a few reads, and the mixer's MIDI still comes. */
    dispatch_sync(g_tp_q, ^{ g_tp_missed_logged = false; });
    atomic_store(&g_notify_lost, true);
    for (int i = 0; i < 200 && !missed_logged(); i++) usleep(10000);
    CHECK(missed_logged(), "with the notifications lost, the safety net logged nothing in 2 s");
    push(0);
    for (int i = 0; i < 100 && atomic_load(&g_ngot) < 1; i++) usleep(10000);
    CHECK(atomic_load(&g_ngot) == 1, "with the notifications lost, the safety net didn't bring the mixer's MIDI");
    /* As before: the clock stopped, its last reports read, notifications at once, and nothing received. */
    dispatch_source_cancel(t);
    dispatch_sync(q, ^{});
    usleep(300000);
    atomic_store(&g_notify_lost, false);
    atomic_store(&g_notify_us, 0);
    atomic_store(&g_ngot, 0);
    g_next = 0;
    g_got[0] = 0;
    if (!g_fails) printf("the safety net, a beat clock running: quiet while notifications arrive, logged when they are lost\n");
}

/* coreaudiod or the driver restarted with the mixer attached, and the device back with the same ID by the time the
   transport looks: the new device has none of its listeners. A report then still comes by push, with the safety net
   stopped, and the mixer doesn't go offline and come back. */
static _Atomic int g_presents;
static void restarted(void) {
    os_unfair_lock_lock(&g_listeners_lock);
    AudioObjectPropertyListenerBlock devices = nil;
    dispatch_queue_t q = NULL;
    for (int i = 0; i < 8; i++) {
        if (!g_listeners[i].used) continue;
        if (g_listeners[i].obj == kObjDevice) { g_listeners[i].used = false; g_listeners[i].b = nil; }
        else if (g_listeners[i].sel == kAudioHardwarePropertyDevices) { devices = g_listeners[i].b; q = g_listeners[i].q; }
    }
    os_unfair_lock_unlock(&g_listeners_lock);
    CHECK(devices != nil, "the transport doesn't listen to the device list");
    if (!devices) return;
    int presents = atomic_load(&g_presents);
    static const AudioObjectPropertyAddress a = { kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    dispatch_sync(q, ^{ devices(1, &a); });
    push(0);
    for (int i = 0; i < 100 && atomic_load(&g_ngot) < 1; i++) usleep(1000);
    CHECK(atomic_load(&g_ngot) == 1, "after a restart that gives the device the same ID, no report came by push in 100 ms");
    CHECK(atomic_load(&g_presents) == presents, "after such a restart the mixer's MIDI went offline and came back");
    int device_listeners = 0;
    for (int i = 0; i < 8; i++) device_listeners += g_listeners[i].used && g_listeners[i].obj == kObjDevice;
    CHECK(device_listeners == 2, "after such a restart the device has %d listeners, not 2", device_listeners);
    /* A report queued while the device had no listeners brought no notification: read as they go back. */
    if (atomic_load(&g_ngot) == 1) {
        atomic_store(&g_notify_lost, true);
        push(1);
        usleep(50 * 1000);
        atomic_store(&g_notify_lost, false);
        dispatch_sync(q, ^{ devices(1, &a); });
        CHECK(atomic_load(&g_ngot) == 2, "a report queued with no listener on the device wasn't read when the listeners went back");
    }
    atomic_store(&g_ngot, 0);
    g_next = 0;
    g_got[0] = g_got[1] = 0;
}

/* The mixer present or not: here its source is live at once (the driver makes its device on MIDIServer's
   main thread, which this test has no use for). */
static void present_now(int pid, bool present, uint32_t simulated) {
    (void)simulated;
    atomic_fetch_add(&g_presents, 1);
    int i = port_index(pid);
    if (i < 0) return;
    if (present) hidi_in_reset(&g_ports[i].in);
    atomic_store(&g_ports[i].live_src, present ? (MIDIEndpointRef)1 : 0);
}

int main(void) {
    mach_timebase_info(&g_timebase);
    /* The engine, with its default MIDI settings (no storage), the stub host and a Sixty-One attached. */
    midi_settings_load();
    g_host = &g_stub_host;
    usb_set_model(&kRaneModels[0]);
    atomic_store(&g_hal_listed, true);   /* the HAL told the device is listed: the push tells it of reports only then */
    /* The driver's input path behind the transport, with Rane's default settings. */
    g_drv_log = os_log_create("com.rane.sixty", "MIDI");
    for (size_t i = 0; i < RANE_NMODELS; i++) g_set[i] = SIXTY_MIDI_SETTINGS_DEFAULT;
    static const TpCallbacks cb = { .present = present_now, .hidi = on_hidi, .settings = on_settings };
    tp_start(&cb);
    /* Listed but not yet open (its connect queries unanswered, so its port not known): not taken. Once the
       engine has opened it, the transport's next look, within TP_RETRY_MS, takes it. */
    __block bool found = false;
    dispatch_sync(g_tp_q, ^{ found = atomic_load(&g_tp_pid) != 0; });
    CHECK(!found, "the transport took the Sixty-One's device before the mixer was open");
    atomic_store(&g_hw_connected, true);
    for (int i = 0; i < 100 && !found; i++) {
        usleep(10000);
        dispatch_sync(g_tp_q, ^{ found = atomic_load(&g_tp_pid) == 0x0011; });
    }
    CHECK(found, "the transport didn't find the Sixty-One's device once the mixer was open");
    if (found) safety_net();
    /* Now nothing but the push may bring its MIDI: stop the safety net. */
    dispatch_sync(g_tp_q, ^{ dispatch_source_cancel(g_tp_timer); });
    if (found) restarted();

    run("single reports, 5 ms apart", 0, 400, 1, 5000);
    run("one report every 1 ms", 400, 2400, 1, 1000);
    run("bursts of 8, every 10 ms", 2400, 4000, 8, 10000);
    CHECK(!g_out_of_order, "reports arrived out of order");

    tp_stop();
    printf(g_fails ? "midipushtest: FAIL (%d)\n" : "midipushtest: PASS (%d failures)\n", g_fails);
    return g_fails ? 1 : 0;
}
