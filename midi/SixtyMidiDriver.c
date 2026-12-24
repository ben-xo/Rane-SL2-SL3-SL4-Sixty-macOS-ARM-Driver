// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * SixtyMidiDriver.c — the CoreMIDI driver plug-in for the Rane Sixty-series mixers
 * (SixtyMidiDriver.plugin, installed in /Library/Audio/MIDI Drivers; docs/SIXTY-MIDI.md).
 *
 * Every Sixty-series mixer sends its controls as MIDI, and Serato DJ Pro reads them as MIDI, even on
 * the mixers it also reaches through an Api framework (PLAN.md, section 6). Rane shipped a MIDI driver
 * plug-in per mixer, x86_64 only, which MIDIServer on Apple silicon can't load. This one plug-in serves
 * all four models, arm64 and x86_64. For each mixer it presents what Rane's did [read: Rane's
 * <model>MidiDriver 2.0.0b3, CreateDevice, e.g. SixtyTwoMidiDriver 0x5090]:
 *   - one driver-owned MIDI device, named as Rane's plug-in names it (SixtyOne, SixtyTwo, Rane Sixty-Four,
 *     SIXTY-EIGHT: plugin/SixtyModels.h, midi_name), with model the same, manufacturer "Rane";
 *   - one entity of that name, not embedded, with one source and one destination, which take the
 *     entity's name.
 * Serato finds the ports by that name and pairs the source with the destination by the device that owns
 * them [read: Serato DJ Pro 2.5.5, RtMidi's EndpointName 0x100b9c00b and the group key 0x100b9ac57]. While a
 * debug driver's simulator stands in for the mixer (docs/SIMULATOR.md), the device and entity are named with
 * " (SIMULATED)" after Rane's name, or " (SIMULATED REPLAY)" while it replays a tester's results, which no app
 * takes for the mixer.
 *
 * The device is made the first time its mixer appears, saved in the MIDI setup (MIDISetupAddDevice),
 * and kept: when the mixer goes it is marked offline, and when it comes back the same device (and so
 * the same unique ID, which Serato pairs by) goes online again, as Apple's drivers and Rane's do [read:
 * MIDISetup.h, MIDISetupRemoveDevice; Rane's plug-ins' kMIDIPropertyOffline at SixtyTwoMidiDriver
 * 0x3fbe-0x3ff1]. A device added that way appears to clients, and one added only to Start's device list
 * doesn't [measured: a probe plug-in in MIDIServer, macOS 27.0.1, Apple silicon, no mixer]. The devices
 * carry USBVendorProduct (vendor << 16 | product), as Rane's do, and that is how Start recognises them.
 * Rane's also set USBLocationID and the constant serial string, which nothing reads [read: Serato DJ Pro
 * 2.5.5 doesn't]; they aren't set here, so a mixer on another USB port is the same MIDI device.
 *
 * The interface is version 3 (kMIDIDriverInterface3ID, macOS 12), whose MIDI is Universal MIDI Packets
 * (midi/ump.c); version 2 is accepted too, with its byte packets, in case a MIDIServer asks for it. The
 * bytes go to and from the mixer as Hidi messages (midi/hidi.c) through the SixtyDevice HAL plug-in
 * (midi/transport_hal.c, behind midi/transport.h).
 *
 * Threads, as MIDIDriver.h requires: CoreMIDI calls other than MIDIReceivedEventList are made on
 * MIDIServer's main thread (the run loop Start runs on), where device changes are posted. The
 * mixer's MIDI is passed on from the transport's queue as it arrives. MIDI for the mixer is queued by
 * Send on MIDIServer's real-time thread and sent from a queue of its own (g_out_q), because a write to
 * the HAL plug-in waits for the mixer's answer.
 */
#include <CoreFoundation/CoreFoundation.h>
#include <CoreFoundation/CFPlugInCOM.h>
#include <CoreMIDI/CoreMIDI.h>
#include <CoreMIDI/MIDIDriver.h>
#include <dispatch/dispatch.h>
#include <os/lock.h>
#include <os/log.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>
#include "SixtyModels.h"
#include "RaneStatus.h"
#include "SixtyMidiSettings.h"
#include "hidi.h"
#include "ump.h"
#include "transport.h"

#ifndef SIXTY_VERSION
#error "SIXTY_VERSION is set by the Makefile, from VERSION"
#endif

#define SIXTY_MIDI_VID   0x1cc5   /* Rane's USB vendor ID; the product IDs are the models' (SixtyModels.h) */

/* This plug-in's factory (midi/Info.plist, CFPlugInFactories): 94691F7B-7D54-4012-A9C0-F1A116FAB470 */
#define kSixtyMidiFactoryID CFUUIDGetConstantUUIDWithBytes(NULL, 0x94, 0x69, 0x1F, 0x7B, 0x7D, 0x54, 0x40, 0x12, \
                                                           0xA9, 0xC0, 0xF1, 0xA1, 0x16, 0xFA, 0xB4, 0x70)
/* The device property Rane's plug-ins set from the USB device: vendor ID << 16 | product ID */
#define kPropUSBVendorProduct CFSTR("USBVendorProduct")

#define OUT_FIFO_BYTES 8192   /* MIDI for one mixer waiting for g_out_q: over 2 s of a full MIDI cable's
                                 worth, so only a mixer that stops answering fills it */
#define EVLIST_BYTES   4096   /* an event list for one Hidi message's events: 58 bytes make at most 58
                                 one-word packets or 10 two-word sysex packets */

/* One CFPlugIn instance: the interface table first, as MIDIDriverRef expects. */
typedef struct {
    MIDIDriverInterface *vt;
    CFUUIDRef factory;
    UInt32 refs;
} Driver;

static MIDIDriverRef g_self;      /* the instance MIDIServer made */
static CFRunLoopRef  g_main_rl;   /* MIDIServer's main thread's run loop, from Start */
static int           g_iface;     /* the newest interface version MIDIServer asked for (2 or 3) */
static os_log_t      g_drv_log;

/* One model's MIDI device, and the MIDI on its way to and from it */
typedef struct {
    MIDIDeviceRef   dev;                    /* main thread */
    MIDIEndpointRef src, dst;               /* main thread */
    _Atomic MIDIEndpointRef live_src;       /* src while the mixer is online, else 0 (main thread sets it) */
    HidiIn          in;                     /* the parser for its MIDI (transport queue) */
    os_unfair_lock  out_lock;               /* out and out_len (zero is OS_UNFAIR_LOCK_INIT) */
    uint8_t         out[OUT_FIFO_BYTES];    /* MIDI for it, waiting for g_out_q */
    size_t          out_len;
    _Atomic uint32_t out_dropped;           /* bytes that didn't fit in out */
} Port;
static Port g_ports[SIXTY_NMODELS];

/* Each model's MIDI settings ('sixc'), as the transport last read them: Rane's defaults until then. */
static os_unfair_lock    g_set_lock = OS_UNFAIR_LOCK_INIT;
static SixtyMidiSettings g_set[SIXTY_NMODELS];

static dispatch_queue_t  g_out_q;
static dispatch_source_t g_out_src;         /* data: a bit per model with MIDI waiting */
static bool              g_out_failing;     /* the last send failed (g_out_q; for the log) */

#define DRV_LOG(fmt, ...) os_log(g_drv_log, fmt, ##__VA_ARGS__)

static int port_index(int pid) {
    for (size_t i = 0; i < SIXTY_NMODELS; i++) if (kSixtyModels[i].pid == pid) return (int)i;
    return -1;
}

static SixtyMidiSettings settings_of(int i) {
    os_unfair_lock_lock(&g_set_lock);
    SixtyMidiSettings s = g_set[i];
    os_unfair_lock_unlock(&g_set_lock);
    return s;
}

/* ============================================================================
 * Devices (MIDIServer's main thread)
 * ============================================================================ */

/* Take dev as model i's device: its entity and endpoints, adding any that are missing, and the
   destination's refCon, which tells Send which mixer the MIDI is for. */
static void port_adopt(int i, MIDIDeviceRef dev) {
    Port *p = &g_ports[i];
    CFStringRef name = CFStringCreateWithCString(NULL, kSixtyModels[i].midi_name, kCFStringEncodingUTF8);
    /* The entity, or a new one. */
    MIDIEntityRef ent = 0;
    if (MIDIDeviceGetNumberOfEntities(dev) > 0) ent = MIDIDeviceGetEntity(dev, 0);
    else MIDIDeviceNewEntity(dev, name, kMIDIProtocol_1_0, false, 1, 1, &ent);
    /* One source and one destination. */
    if (ent && (MIDIEntityGetNumberOfSources(ent) != 1 || MIDIEntityGetNumberOfDestinations(ent) != 1))
        MIDIEntityAddOrRemoveEndpoints(ent, 1, 1);
    p->dev = dev;
    p->src = ent ? MIDIEntityGetSource(ent, 0) : 0;
    p->dst = ent ? MIDIEntityGetDestination(ent, 0) : 0;
    if (p->dst) MIDIEndpointSetRefCons(p->dst, (void *)(uintptr_t)(i + 1), NULL);
    if (name) CFRelease(name);
}

/* The name model i's device and entity show (the endpoints take the entity's): Rane's, with " (SIMULATED)"
   while a debug driver's simulator stands in for the mixer, or " (SIMULATED REPLAY)" while it replays a
   tester's results (docs/SIMULATOR.md), so no app takes it for a mixer. The caller releases it. */
static CFStringRef port_name(int i, uint32_t simulated) {
    return CFStringCreateWithFormat(NULL, NULL, CFSTR("%s%s"), kSixtyModels[i].midi_name,
                                    simulated == RANE_SIMULATED_REPLAY ? " (SIMULATED REPLAY)" : simulated ? " (SIMULATED)" : "");
}

/* Make model i's device, as Rane's plug-in makes it, and save it in the MIDI setup. */
static void port_create(int i, uint32_t simulated) {
    const SixtyModel *m = &kSixtyModels[i];
    CFStringRef name = port_name(i, simulated);
    MIDIDeviceRef dev = 0;
    MIDIEntityRef ent = 0;
    OSStatus e = MIDIDeviceCreate(g_self, name, CFSTR("Rane"), name, &dev);
    if (!e) e = MIDIDeviceNewEntity(dev, name, kMIDIProtocol_1_0, false, 1, 1, &ent);
    if (!e) e = MIDIObjectSetIntegerProperty(dev, kPropUSBVendorProduct, (SInt32)(SIXTY_MIDI_VID << 16 | m->pid));
    if (!e) e = MIDISetupAddDevice(dev);
    if (name) CFRelease(name);
    if (e) { DRV_LOG("%{public}s: the MIDI device could not be made (%d)", m->midi_name, (int)e); return; }
    port_adopt(i, dev);
}

/* Model i's mixer came or went: its device online (made first if it has none), named for a mixer or the
   simulator, or offline. */
static void port_set_online(int i, bool online, uint32_t simulated) {
    Port *p = &g_ports[i];
    if (online && !p->dev) port_create(i, simulated);
    if (!p->dev) return;
    if (online) {
        CFStringRef name = port_name(i, simulated);
        MIDIObjectSetStringProperty(p->dev, kMIDIPropertyName, name);
        if (MIDIDeviceGetNumberOfEntities(p->dev) > 0) MIDIObjectSetStringProperty(MIDIDeviceGetEntity(p->dev, 0), kMIDIPropertyName, name);
        if (name) CFRelease(name);
    }
    MIDIObjectSetIntegerProperty(p->dev, kMIDIPropertyOffline, online ? 0 : 1);
    atomic_store(&p->live_src, online ? p->src : 0);
}

/* ============================================================================
 * The transport's callbacks (its queue)
 * ============================================================================ */

static void on_present(int pid, bool present, uint32_t simulated) {
    int i = port_index(pid);
    if (i < 0) return;
    /* Coming: start the parser afresh and drop MIDI left for the mixer from before. Going: stop
       passing its MIDI on at once. */
    if (present) {
        hidi_in_reset(&g_ports[i].in);
        os_unfair_lock_lock(&g_ports[i].out_lock);
        g_ports[i].out_len = 0;
        os_unfair_lock_unlock(&g_ports[i].out_lock);
    } else {
        atomic_store(&g_ports[i].live_src, 0);
    }
    /* The device itself changes on the main thread. */
    CFRunLoopPerformBlock(g_main_rl, kCFRunLoopCommonModes, ^{ port_set_online(i, present, simulated); });
    CFRunLoopWakeUp(g_main_rl);
}

static void on_settings(int pid, const SixtyMidiSettings *s) {
    int i = port_index(pid);
    if (i < 0) return;
    os_unfair_lock_lock(&g_set_lock);
    g_set[i] = *s;
    os_unfair_lock_unlock(&g_set_lock);
    DRV_LOG("%{public}s: MIDI channel in %d, out %d; beat clock send %d, receive %d", kSixtyModels[i].midi_name,
        s->in_channel, s->out_channel, s->clock_send, s->clock_receive);
}

/* An event list being built for the source, sent when full and at the end. */
typedef struct {
    MIDIEventList   *list;
    MIDIEventPacket *pkt;
    MIDIEndpointRef  src;
    MIDITimeStamp    time;
} EventsOut;

static void events_add(const uint32_t *w, int n, void *ctx) {
    EventsOut *o = ctx;
    o->pkt = MIDIEventListAdd(o->list, EVLIST_BYTES, o->pkt, o->time, (ByteCount)n, w);
    if (o->pkt) return;
    /* Full: send what it holds, and start again. */
    MIDIReceivedEventList(o->src, o->list);
    o->pkt = MIDIEventListInit(o->list, kMIDIProtocol_1_0);
    o->pkt = MIDIEventListAdd(o->list, EVLIST_BYTES, o->pkt, o->time, (ByteCount)n, w);
}

static void events_from_hidi(const HidiEvent *ev, void *ctx) { ump_from_event(ev, events_add, ctx); }

/* A Hidi message from the mixer: through the model's policy and the parser, into an event list for its
   source, passed to CoreMIDI at once. */
static void on_hidi(int pid, const uint8_t *data, uint8_t len, uint64_t host_time) {
    int i = port_index(pid);
    if (i < 0) return;
    MIDIEndpointRef src = atomic_load(&g_ports[i].live_src);
    if (!src) return;
    SixtyMidiSettings s = settings_of(i);
    HidiPolicy pol = hidi_policy_in(pid, &s);
    static _Alignas(8) uint8_t buf[EVLIST_BYTES];   /* the transport's queue is serial */
    EventsOut o = { .list = (MIDIEventList *)buf, .src = src, .time = host_time };
    o.pkt = MIDIEventListInit(o.list, kMIDIProtocol_1_0);
    hidi_in_feed(&g_ports[i].in, &pol, data, len, events_from_hidi, &o);
    if (o.list->numPackets) MIDIReceivedEventList(src, o.list);
}

/* ============================================================================
 * MIDI to the mixer
 * ============================================================================ */

/* Queue bytes for model i's mixer (any thread, the real-time one included: no allocation, no waiting
   beyond a short lock) and wake g_out_q. Bytes that don't fit are dropped and counted. */
static void out_append(int i, const uint8_t *b, size_t n) {
    Port *p = &g_ports[i];
    os_unfair_lock_lock(&p->out_lock);
    size_t room = OUT_FIFO_BYTES - p->out_len, take = n < room ? n : room;
    memcpy(p->out + p->out_len, b, take);
    p->out_len += take;
    os_unfair_lock_unlock(&p->out_lock);
    if (take < n) atomic_fetch_add(&p->out_dropped, (uint32_t)(n - take));
}

static void out_wake(int i) { dispatch_source_merge_data(g_out_src, 1ul << i); }

typedef struct { int pid; } OutCtx;
static void out_send(const uint8_t *msg, uint8_t len, void *ctx) {
    const OutCtx *c = ctx;
    bool ok = tp_send_hidi(c->pid, msg, len);
    if (!ok && !g_out_failing) DRV_LOG("%{public}s: MIDI could not be sent to the mixer", sixty_model_for_pid(c->pid)->midi_name);
    g_out_failing = !ok;
}

/* On g_out_q: everything queued for each mixer with MIDI waiting, through its policy and packed into
   Hidi messages, sent in order. */
static void out_drain(unsigned long mask) {
    static uint8_t buf[OUT_FIFO_BYTES];   /* g_out_q is serial */
    for (int i = 0; i < (int)SIXTY_NMODELS; i++) {
        if (!(mask & (1ul << i))) continue;
        Port *p = &g_ports[i];
        /* Take what is waiting. */
        os_unfair_lock_lock(&p->out_lock);
        size_t n = p->out_len;
        memcpy(buf, p->out, n);
        p->out_len = 0;
        os_unfair_lock_unlock(&p->out_lock);
        uint32_t dropped = atomic_exchange(&p->out_dropped, 0);
        if (dropped) DRV_LOG("%{public}s: %u bytes of MIDI for the mixer were dropped: it isn't keeping up",
                         kSixtyModels[i].midi_name, dropped);
        /* Send it. */
        SixtyMidiSettings s = settings_of(i);
        HidiPolicy pol = hidi_policy_out(kSixtyModels[i].pid, &s);
        OutCtx c = { kSixtyModels[i].pid };
        hidi_pack(&pol, buf, n, out_send, &c);
    }
}

/* ============================================================================
 * The MIDIDriverInterface
 * ============================================================================ */

/* The mixer a destination's refCon names, or -1. */
static int dest_index(void *ref1) {
    uintptr_t r = (uintptr_t)ref1;
    return r >= 1 && r <= SIXTY_NMODELS ? (int)r - 1 : -1;
}

/* Version 3: an event list of Universal MIDI Packets (MIDI 1.0 protocol, the endpoint's) */
static OSStatus drv_send_packets(MIDIDriverRef self, const MIDIEventList *list, void *ref1, void *ref2) {
    (void)self; (void)ref2;
    int i = dest_index(ref1);
    if (i < 0 || list->protocol != kMIDIProtocol_1_0) return noErr;
    const MIDIEventPacket *pkt = &list->packet[0];
    for (UInt32 k = 0; k < list->numPackets; k++) {
        uint8_t b[4 * 64];
        size_t n = ump_to_bytes(pkt->words, pkt->wordCount <= 64 ? pkt->wordCount : 64, b);
        out_append(i, b, n);
        pkt = MIDIEventPacketNext(pkt);
    }
    out_wake(i);
    return noErr;
}

/* Version 2: a packet list of MIDI 1.0 bytes */
static OSStatus drv_send(MIDIDriverRef self, const MIDIPacketList *list, void *ref1, void *ref2) {
    (void)self; (void)ref2;
    int i = dest_index(ref1);
    if (i < 0) return noErr;
    const MIDIPacket *pkt = &list->packet[0];
    for (UInt32 k = 0; k < list->numPackets; k++) {
        out_append(i, pkt->data, pkt->length);
        pkt = MIDIPacketNext(pkt);
    }
    out_wake(i);
    return noErr;
}

/* MIDI for a destination (or every one) not sent yet is dropped. */
static OSStatus drv_flush(MIDIDriverRef self, MIDIEndpointRef dest, void *ref1, void *ref2) {
    (void)self; (void)ref2;
    int one = dest ? dest_index(ref1) : -1;
    for (int i = 0; i < (int)SIXTY_NMODELS; i++) {
        if (dest && i != one) continue;
        os_unfair_lock_lock(&g_ports[i].out_lock);
        g_ports[i].out_len = 0;
        os_unfair_lock_unlock(&g_ports[i].out_lock);
    }
    return noErr;
}

static OSStatus drv_start(MIDIDriverRef self, MIDIDeviceListRef devs) {
    (void)self;
    g_main_rl = CFRunLoopGetCurrent();
    DRV_LOG("SixtyMidiDriver %{public}s started (interface version %d)", SIXTY_VERSION, g_iface);
    /* Rane's default settings, until the mixer's are read. */
    for (size_t i = 0; i < SIXTY_NMODELS; i++) g_set[i] = SIXTY_MIDI_SETTINGS_DEFAULT;
    /* This driver's devices from the MIDI setup: each model's is taken back, by its USBVendorProduct,
       and every one starts offline until its mixer is seen. */
    ItemCount n = MIDIDeviceListGetNumberOfDevices(devs);
    for (ItemCount k = 0; k < n; k++) {
        MIDIDeviceRef dev = MIDIDeviceListGetDevice(devs, k);
        SInt32 vp = 0;
        MIDIObjectGetIntegerProperty(dev, kPropUSBVendorProduct, &vp);
        int i = ((uint32_t)vp >> 16) == SIXTY_MIDI_VID ? port_index(vp & 0xFFFF) : -1;
        if (i >= 0 && !g_ports[i].dev) port_adopt(i, dev);
        MIDIObjectSetIntegerProperty(dev, kMIDIPropertyOffline, 1);
    }
    /* The queue that sends MIDI to the mixer. */
    if (!g_out_q) {
        g_out_q = dispatch_queue_create("com.rane.sixty.midi.out", DISPATCH_QUEUE_SERIAL);
        g_out_src = dispatch_source_create(DISPATCH_SOURCE_TYPE_DATA_OR, 0, 0, g_out_q);
        dispatch_source_set_event_handler(g_out_src, ^{ out_drain(dispatch_source_get_data(g_out_src)); });
        dispatch_resume(g_out_src);
    }
    /* Watch for the mixer. */
    static const TpCallbacks cb = { .present = on_present, .hidi = on_hidi, .settings = on_settings };
    tp_start(&cb);
    return noErr;
}

static OSStatus drv_stop(MIDIDriverRef self) {
    (void)self;
    /* No more MIDI either way; the devices go offline. */
    tp_stop();
    for (size_t i = 0; i < SIXTY_NMODELS; i++) {
        atomic_store(&g_ports[i].live_src, 0);
        if (g_ports[i].dev) MIDIObjectSetIntegerProperty(g_ports[i].dev, kMIDIPropertyOffline, 1);
    }
    DRV_LOG("SixtyMidiDriver stopped");
    return noErr;
}

/* Called only for version 1 drivers, which this isn't. */
static OSStatus drv_find_devices(MIDIDriverRef self, MIDIDeviceListRef devs) { (void)self; (void)devs; return noErr; }
/* "Not currently used" (MIDIDriver.h). */
static OSStatus drv_configure(MIDIDriverRef self, MIDIDeviceRef dev) { (void)self; (void)dev; return noErr; }
/* The mixer's MIDI goes on whether or not anyone listens, as Rane's does. */
static OSStatus drv_enable_source(MIDIDriverRef self, MIDIEndpointRef src, Boolean on) { (void)self; (void)src; (void)on; return noErr; }
/* Called only for a driver that asks to monitor all MIDI, which this one doesn't. */
static OSStatus drv_monitor(MIDIDriverRef self, MIDIEndpointRef dest, const MIDIPacketList *l) { (void)self; (void)dest; (void)l; return noErr; }
static OSStatus drv_monitor_events(MIDIDriverRef self, MIDIEndpointRef dest, const MIDIEventList *l) { (void)self; (void)dest; (void)l; return noErr; }

/* IUnknown: the instance answers for IUnknown and the version 3 and 2 interfaces, which share one table. */
static HRESULT drv_query(void *self, REFIID iid, LPVOID *out) {
    CFUUIDRef req = CFUUIDCreateFromUUIDBytes(NULL, iid);
    int v = CFEqual(req, kMIDIDriverInterface3ID) ? 3 : CFEqual(req, kMIDIDriverInterface2ID) ? 2 : CFEqual(req, IUnknownUUID) ? 1 : 0;
    CFRelease(req);
    if (!v) { *out = NULL; return E_NOINTERFACE; }
    if (v > g_iface) g_iface = v;
    ((Driver *)self)->refs++;
    *out = self;
    return S_OK;
}
static ULONG drv_addref(void *self) { return ++((Driver *)self)->refs; }
static ULONG drv_release(void *self) {
    Driver *d = self;
    if (d->refs == 0 || --d->refs > 0) return d->refs;
    CFPlugInRemoveInstanceForFactory(d->factory);
    CFRelease(d->factory);
    if ((MIDIDriverRef)d == g_self) g_self = NULL;
    free(d);
    return 0;
}

static MIDIDriverInterface g_vtable = {
    NULL, drv_query, drv_addref, drv_release,
    drv_find_devices, drv_start, drv_stop, drv_configure, drv_send, drv_enable_source, drv_flush, drv_monitor,
    drv_send_packets, drv_monitor_events,
};

/* The factory (midi/Info.plist): one driver instance, for CoreMIDI's MIDI-driver type. */
__attribute__((visibility("default")))
void *SixtyMidiDriver_Create(CFAllocatorRef alloc, CFUUIDRef type) {
    (void)alloc;
    if (!CFEqual(type, kMIDIDriverTypeID)) return NULL;
    if (!g_drv_log) g_drv_log = os_log_create("com.rane.sixty", "MIDI");
    Driver *d = calloc(1, sizeof *d);
    if (!d) return NULL;
    d->vt = &g_vtable;
    d->factory = CFRetain(kSixtyMidiFactoryID);
    d->refs = 1;
    CFPlugInAddInstanceForFactory(d->factory);
    g_self = (MIDIDriverRef)d;
    return d;
}
