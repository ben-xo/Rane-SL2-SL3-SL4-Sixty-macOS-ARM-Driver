// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * transport_hal.c — the MIDI driver's way to the mixer: through the SixtyDevice HAL plug-in, which owns
 * the mixer's HID interface, as a CoreAudio client of its custom properties (see transport.h):
 *   'sixh'  write a 64-byte HID command: here a 0x41 Hidi message; the plug-in sends it and waits for
 *           the mixer's answer (its reply is kept for a read this transport never makes)
 *   'sixs'  read the plug-in's status: whether the mixer is running its firmware, and its model
 *   'sixq'  read this process's queued unsolicited reports: here the 0x40 Hidi reports; the plug-in
 *           tells listeners when reports arrive
 *   'sixc'  read the attached model's MIDI settings
 * Finding the device follows tools/SixtyApi.m: the per-model device UID the plug-in publishes,
 * com.rane.sixty.hal.device.<uid> (plugin/SixtyModels.h), looked up while the HAL's device list says
 * one is there. The plug-in drives one mixer at a time, so at most one model is present.
 *
 * MIDIServer runs its driver plug-ins in its sandbox. A probe plug-in in MIDIServer read the HAL's
 * device list, device names and plug-in list, with no sandbox denial [measured: a probe plug-in in
 * MIDIServer, macOS 27.0.1, Apple silicon, no mixer]. Reading and writing a device's custom properties,
 * and receiving property-change notifications there, go over the same channel to coreaudiod and are
 * expected to work too [inferred]: with no mixer, no Sixty device is published to try them on. If they
 * don't, another transport can replace this file (transport.h).
 *
 * The mixer's MIDI reaches the driver by push, not by polling: the plug-in calls PropertiesChanged for
 * 'sixq' when a report arrives, and this file reads the queue in its listener at once. A read every
 * TP_BACKSTOP_MS also takes anything a lost notification left queued, and says so in the log once if no
 * notification follows; it isn't the path the MIDI takes.
 */
#include "transport.h"
#include "SixtyModels.h"
#include <CoreAudio/CoreAudio.h>
#include <dispatch/dispatch.h>
#include <mach/mach_time.h>
#include <os/log.h>
#include <stdatomic.h>
#include <string.h>

/* The mixer's HID reports (docs/SIXTY-MIDI.md): [0] opcode, [1..4] tag, [5] length, [6..] bytes. */
enum {
    TP_REPORT_LEN  = 64,
    TP_CMD_HIDI    = 0x41,   /* Hidi message to the mixer */
    TP_REPORT_HIDI = 0x40,   /* Hidi message from the mixer, unsolicited */
    TP_HIDI_MAX    = 58,     /* bytes of MIDI a report holds */
};

#define TP_BACKSTOP_MS 250   /* the safety-net read of 'sixq' and 'sixc' while a mixer is present */
#define TP_RETRY_MS    200   /* look again while the device is listed but the mixer isn't open yet */
#define TP_BOOT_MS     1000  /* ... or is in its firmware updater, which leaves it without a list change */

static TpCallbacks       g_tp_cb;
static dispatch_queue_t  g_tp_q;            /* everything below runs on it, except tp_send_hidi */
static dispatch_source_t g_tp_timer;
static bool              g_tp_running;
static bool              g_tp_retry_pending;
static _Atomic AudioObjectID g_tp_dev = kAudioObjectUnknown;   /* the present mixer's device */
static _Atomic int       g_tp_pid;                              /* ... and its product ID; 0 = none */
static uint32_t          g_tp_sim;                              /* ... and its status's simulated (0: a mixer) */
static SixtyMidiSettings g_tp_settings;     /* its settings, as last passed on */
static bool              g_tp_found;         /* a safety-net read found reports, and no notification has come since */
static bool              g_tp_missed_logged;
static _Atomic uint32_t  g_tp_tag = 1;
static AudioObjectPropertyListenerBlock g_tp_on_devices, g_tp_on_queue, g_tp_on_settings;

static os_log_t tp_log(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = os_log_create("com.rane.sixty", "MIDI"); });
    return log;
}

static AudioObjectPropertyAddress tp_addr(AudioObjectPropertySelector s) {
    return (AudioObjectPropertyAddress){ s, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
}

/* A device property that the plug-in returns as a CFData, copied into buf (zero-filled past the
   data); the data's length, or -1 if it couldn't be read. */
static CFIndex tp_read_data(AudioObjectID dev, AudioObjectPropertySelector sel, void *buf, size_t cap) {
    AudioObjectPropertyAddress a = tp_addr(sel);
    CFDataRef d = NULL;
    UInt32 sz = sizeof d;
    if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &d) != noErr || !d) return -1;
    CFIndex n = CFDataGetLength(d);
    if (buf) {
        memset(buf, 0, cap);
        memcpy(buf, CFDataGetBytePtr(d), (size_t)n < cap ? (size_t)n : cap);
    }
    CFRelease(d);
    return n;
}

/* The plug-in's device for a model, by its UID, or kAudioObjectUnknown. */
static AudioObjectID tp_device_for(const RaneModel *m) {
    CFStringRef uid = CFStringCreateWithFormat(NULL, NULL, CFSTR(SIXTY_DEVICE_UID_PREFIX "%s"), m->uid);
    if (!uid) return kAudioObjectUnknown;
    AudioObjectPropertyAddress a = tp_addr(kAudioHardwarePropertyTranslateUIDToDevice);
    AudioObjectID dev = kAudioObjectUnknown;
    UInt32 sz = sizeof dev;
    OSStatus st = AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, sizeof uid, &uid, &sz, &dev);
    CFRelease(uid);
    return st == noErr ? dev : kAudioObjectUnknown;
}

/* Pass on the Hidi reports queued for this process since the last read. Returns how many. */
static int tp_read_queue(void) {
    AudioObjectID dev = atomic_load(&g_tp_dev);
    int pid = atomic_load(&g_tp_pid);
    if (!pid) return 0;
    AudioObjectPropertyAddress a = tp_addr(kSixtyPropUnsolQueue);
    CFDataRef d = NULL;
    UInt32 sz = sizeof d;
    if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &d) != noErr || !d) return 0;
    /* One timestamp for the batch: they were all queued by the time of the read. */
    uint64_t now = mach_absolute_time();
    const uint8_t *r = CFDataGetBytePtr(d);
    CFIndex len = CFDataGetLength(d);
    int n = 0;
    for (CFIndex off = 0; off + TP_REPORT_LEN <= len; off += TP_REPORT_LEN) {
        /* A Hidi report (the queue also holds the bridge and port reports, for the Api frameworks); one
           longer than a report can hold is dropped, as Rane's Api drops it. */
        if (r[off] != TP_REPORT_HIDI || r[off + 5] > TP_HIDI_MAX) continue;
        g_tp_cb.hidi(pid, r + off + 6, r[off + 5], now);
        n++;
    }
    CFRelease(d);
    return n;
}

/* Read the present model's settings; pass them on if they changed (or always, at attach). */
static void tp_read_settings(bool always) {
    AudioObjectID dev = atomic_load(&g_tp_dev);
    int pid = atomic_load(&g_tp_pid);
    if (!pid) return;
    SixtyMidiSettingsBlock b;
    if (tp_read_data(dev, kSixtyPropMidiSettings, &b, sizeof b) != (CFIndex)sizeof b || (int)b.model_pid != pid) return;
    if (!always && memcmp(&b.s, &g_tp_settings, sizeof b.s) == 0) return;
    g_tp_settings = b.s;
    g_tp_cb.settings(pid, &b.s);
}

/* The listeners on the present mixer's device: its queue and its settings. */
static void tp_listen(AudioObjectID dev) {
    AudioObjectPropertyAddress q = tp_addr(kSixtyPropUnsolQueue), c = tp_addr(kSixtyPropMidiSettings);
    OSStatus e1 = AudioObjectAddPropertyListenerBlock(dev, &q, g_tp_q, g_tp_on_queue);
    OSStatus e2 = AudioObjectAddPropertyListenerBlock(dev, &c, g_tp_q, g_tp_on_settings);
    if (e1 || e2) os_log_error(tp_log(), "listening to the HAL device failed (%d, %d): the mixer's MIDI comes only every %d ms",
                               (int)e1, (int)e2, TP_BACKSTOP_MS);
}
static void tp_unlisten(AudioObjectID dev) {
    AudioObjectPropertyAddress q = tp_addr(kSixtyPropUnsolQueue), c = tp_addr(kSixtyPropMidiSettings);
    AudioObjectRemovePropertyListenerBlock(dev, &q, g_tp_q, g_tp_on_queue);
    AudioObjectRemovePropertyListenerBlock(dev, &c, g_tp_q, g_tp_on_settings);
}

/* Stop listening to the present mixer's device and say it went. */
static void tp_detach(void) {
    int pid = atomic_load(&g_tp_pid);
    if (!pid) return;
    tp_unlisten(atomic_load(&g_tp_dev));
    atomic_store(&g_tp_pid, 0);
    atomic_store(&g_tp_dev, kAudioObjectUnknown);
    os_log(tp_log(), "%{public}s: MIDI offline", sixty_model_for_pid(pid)->midi_name);
    g_tp_cb.present(pid, false, g_tp_sim);
}

/* Start using a mixer's device: listen to its queue and settings, drop what was queued before (the
   first read also gives this process its place in the queue), and say it came, and whether the driver's
   simulator stands in for it. */
static void tp_attach(AudioObjectID dev, int pid, uint32_t sim) {
    tp_listen(dev);
    tp_read_data(dev, kSixtyPropUnsolQueue, NULL, 0);
    atomic_store(&g_tp_dev, dev);
    atomic_store(&g_tp_pid, pid);
    g_tp_sim = sim;
    g_tp_found = g_tp_missed_logged = false;
    os_log(tp_log(), "%{public}s: MIDI online%{public}s", sixty_model_for_pid(pid)->midi_name,
           sim == RANE_SIMULATED_REPLAY ? " (SIMULATED REPLAY)" : sim ? " (SIMULATED)" : "");
    g_tp_cb.present(pid, true, sim);
    tp_read_settings(true);
}

static void tp_rescan(void);
static void tp_rescan_later(int ms) {
    if (g_tp_retry_pending) return;
    g_tp_retry_pending = true;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC), g_tp_q, ^{
        g_tp_retry_pending = false;
        if (g_tp_running) tp_rescan();
    });
}

/* Which mixer is reachable now: the device the plug-in lists for a model, with the mixer open and
   running its firmware. Follow any change. */
static void tp_rescan(void) {
    /* The listed device, if any. */
    AudioObjectID dev = kAudioObjectUnknown;
    int pid = 0;
    for (size_t i = 0; i < RANE_NMODELS && dev == kAudioObjectUnknown; i++) {
        dev = tp_device_for(&kRaneModels[i]);
        if (dev != kAudioObjectUnknown) pid = kRaneModels[i].pid;
    }
    /* Usable: its status says this model, running firmware, and the mixer open (connected, which the
       plug-in sets once its connect queries have been answered, so the status's port_a is this Mac's port
       by then). A device listed but not yet usable (the plug-in lists it once it has opened the mixer, or
       after a second of refused opens, when the mixer isn't open; or the mixer is in its firmware updater,
       and may leave it without the list changing) is looked at again shortly. */
    bool usable = false;
    uint32_t sim = 0;
    if (dev != kAudioObjectUnknown) {
        RaneStatusPacket st;
        CFIndex n = tp_read_data(dev, kSixtyPropStatus, &st, sizeof st);
        /* The model and simulated are read only from a status in the shared layout (plugin/RaneStatus.h: its
           whole length, with its mark); a driver whose status predates it has other fields there. */
        bool shared = n >= (CFIndex)sizeof st && st.status_layout == RANE_STATUS_LAYOUT;
        usable = shared && !st.boot_mode && st.connected && (int)st.model_pid == pid;
        sim = usable ? st.simulated : 0;
        if (!usable) tp_rescan_later(n >= 0 && st.boot_mode ? TP_BOOT_MS : TP_RETRY_MS);
    }
    if (!usable) { dev = kAudioObjectUnknown; pid = 0; }
    /* The same one: its listeners are put on again, as a restart of coreaudiod or the driver can give the same ID to a
       new device, with none of the old listeners; then the queue and the settings are read, as a report or a change
       while there was no listener brought no notification. */
    if (dev == atomic_load(&g_tp_dev) && pid == atomic_load(&g_tp_pid) && (!pid || sim == g_tp_sim)) {
        if (!pid) return;
        tp_unlisten(dev);
        tp_listen(dev);
        tp_read_queue();
        tp_read_settings(false);
        return;
    }
    /* Follow a change: the old one goes, the new one comes. */
    tp_detach();
    if (pid) tp_attach(dev, pid, sim);
}

/* The safety net: anything still queued after a lost notification, and a missed settings change. A report found here
   isn't a lost notification by itself: one that has just come is queued a moment before its notification, and a
   mixer's beat clock queues one every 27 ms or so. Its notification then comes within a few ms, so only reports with
   none by the next read, TP_BACKSTOP_MS later, are logged. */
static void tp_backstop(void) {
    if (!atomic_load(&g_tp_pid)) return;
    if (g_tp_found && !g_tp_missed_logged) {
        g_tp_missed_logged = true;
        os_log(tp_log(), "Reports were found by the %d ms safety-net read: 'sixq' change notifications may not be reaching MIDIServer",
               TP_BACKSTOP_MS);
    }
    if (tp_read_queue() > 0) g_tp_found = true;
    tp_read_settings(false);
}

void tp_start(const TpCallbacks *cb) {
    /* The queue, created once; the callbacks for this run. */
    if (!g_tp_q) g_tp_q = dispatch_queue_create("com.rane.sixty.midi.transport", DISPATCH_QUEUE_SERIAL);
    dispatch_sync(g_tp_q, ^{
        if (g_tp_running) return;
        g_tp_cb = *cb;
        g_tp_running = true;
        /* The listeners: the device list, and the present device's queue and settings. */
        g_tp_on_devices = ^(UInt32 n, const AudioObjectPropertyAddress *a) { (void)n; (void)a; tp_rescan(); };
        g_tp_on_queue = ^(UInt32 n, const AudioObjectPropertyAddress *a) { (void)n; (void)a; g_tp_found = false; tp_read_queue(); };
        g_tp_on_settings = ^(UInt32 n, const AudioObjectPropertyAddress *a) { (void)n; (void)a; tp_read_settings(false); };
        AudioObjectPropertyAddress d = tp_addr(kAudioHardwarePropertyDevices);
        OSStatus e = AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &d, g_tp_q, g_tp_on_devices);
        if (e) os_log_error(tp_log(), "listening to the HAL's device list failed (%d): a mixer is seen only at start", (int)e);
        /* The safety net. */
        g_tp_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, g_tp_q);
        dispatch_source_set_timer(g_tp_timer, dispatch_time(DISPATCH_TIME_NOW, TP_BACKSTOP_MS * NSEC_PER_MSEC),
                                  TP_BACKSTOP_MS * NSEC_PER_MSEC, 50 * NSEC_PER_MSEC);
        dispatch_source_set_event_handler(g_tp_timer, ^{ tp_backstop(); });
        dispatch_resume(g_tp_timer);
        /* A mixer already attached. */
        tp_rescan();
    });
}

void tp_stop(void) {
    if (!g_tp_q) return;
    dispatch_sync(g_tp_q, ^{
        if (!g_tp_running) return;
        g_tp_running = false;
        AudioObjectPropertyAddress d = tp_addr(kAudioHardwarePropertyDevices);
        AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &d, g_tp_q, g_tp_on_devices);
        dispatch_source_cancel(g_tp_timer);
        g_tp_timer = NULL;
        tp_detach();
    });
}

bool tp_send_hidi(int pid, const uint8_t *msg, uint8_t len) {
    /* Only to the mixer that is present, and only what a report can hold. */
    AudioObjectID dev = atomic_load(&g_tp_dev);
    if (!pid || atomic_load(&g_tp_pid) != pid || dev == kAudioObjectUnknown || len == 0 || len > TP_HIDI_MAX) return false;
    /* The 0x41 report, with a tag of this transport's. */
    uint8_t r[TP_REPORT_LEN] = { TP_CMD_HIDI };
    uint32_t tag = atomic_fetch_add(&g_tp_tag, 1);
    memcpy(r + 1, &tag, 4);
    r[5] = len;
    memcpy(r + 6, msg, len);
    /* Written to 'sixh', which sends it and waits for the mixer's answer. */
    CFDataRef d = CFDataCreate(NULL, r, TP_REPORT_LEN);
    if (!d) return false;
    AudioObjectPropertyAddress a = tp_addr(kSixtyPropHIDCommand);
    OSStatus st = AudioObjectSetPropertyData(dev, &a, 0, NULL, sizeof d, &d);
    CFRelease(d);
    return st == noErr;
}
