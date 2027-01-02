// SPDX-License-Identifier: GPL-3.0-or-later
// test-usb-faults.m: the Sixty-series driver against the shared fault test (tools/test-faults.inc.m, which says what it
// covers), and the Sixty's own cases (make faulttest, which builds it twice, release and debug). Needs no mixer, and opens
// none. Its own cases:
//   - the settle step for an earlier connection sends nothing;
//   - the settle step asks who is on the mixer's USB ports, so the status follows a computer on the other port that came
//     or went unreported;
//   - what a device is: another model is another, an SL 2 beside the mixer is nothing (left alone, not logged), and a
//     mixer in a state the driver doesn't know is logged once;
//   - the box table: plugin/SixtyModels.h's rows, each mixer named by its product, no loader version, every USB device
//     matched;
//   - input missed in mid-stream, in the status;
//   - the HAL's offset with a stream running: set up again once nothing has streamed for a second (IDLE_RELIST_MS);
//   - on a USB 2 controller, the packets the kernel has finished are read before their completion, by its count;
//   - a stream's start at 48 kHz (the shared cases), and a mixer that sends a NaN in every transfer: it starts all the same;
//   - the MIDI push tells the HAL of reports only while the device is listed;
//   - the test hooks (sixtydbg's capture and playback depth and playback reserve): a release build refuses them; a debug
//     build applies them from the next stream.
#define DRIVER_SOURCE  "SixtyDevice.m"
#define DRIVER(fn)     SIXTY_##fn
#define FRAME_BYTES    (sixty_model()->frame_in)
#define PROP_IN_SAFETY kSixtyPropInSafety   // no PROP_APP_DECKS: the mixers have no decks
static void box_cases(void);
static void finished_cases(void);
#include "test-faults.inc.m"

// The HAL as the shared host, counting the reports queue's changes (the MIDI push) as well.
static _Atomic int sixq_changes;
static OSStatus sixq_changed(AudioServerPlugInHostRef h, AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a) {
    for (UInt32 i = 0; i < n; i++)
        if (o == kObjDevice && a[i].mSelector == kSixtyPropUnsolQueue) atomic_fetch_add(&sixq_changes, 1);
    return host_changed(h, o, n, a);
}
static const AudioServerPlugInHostInterface sixq_host = { .PropertiesChanged = sixq_changed, .CopyFromStorage = host_copy,
    .WriteToStorage = host_write, .DeleteFromStorage = host_delete, .RequestDeviceConfigurationChange = host_request };

// The driver's status ('sixs'), as a client reads it.
static RaneStatusPacket status_now(void) {
    RaneStatusPacket st = { 0 };
    AudioObjectPropertyAddress a = { kSixtyPropStatus, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef d = NULL;
    UInt32 sz = sizeof d;
    if (SIXTY_GetPropertyData(NULL, kObjDevice, 0, &a, 0, NULL, sz, &sz, &d) == 0 && d) {
        memcpy(&st, CFDataGetBytePtr(d), MIN((size_t)CFDataGetLength(d), sizeof st));
        CFRelease(d);
    }
    return st;
}

// A capture packet's slot as the early reader finds it on a USB 2 controller: the fill template, then `frames` frames of
// audio, and the rest of the last 64-byte block as another packet's audio. Every sample is its own, in full scale.
static void slot_with(uint8_t *slot, int k, int frames) {
    const RaneModel *m = sixty_model();
    memcpy(slot, g_cap_fill + k * m->pkt_in, m->pkt_in);
    int bytes = MIN((frames * m->frame_in + 63) / 64 * 64, m->pkt_in);
    for (int i = 0; i < bytes / 4; i++) {
        float v = (float)(k * 100 + i + 1) / 1000.0f * (i & 1 ? -1 : 1);
        memcpy(slot + 4 * i, &v, 4);
    }
}

// Packet k of a transfer's buffer with `frames` frames in it, or, with -1, never written but given as full (start_cases): the
// bytes the kernel says came.
static int box_slot(uint8_t *slots, int k, int frames) {
    const RaneModel *m = sixty_model();
    if (frames < 0) { memcpy(slots + k * m->pkt_in, g_cap_fill + k * m->pkt_in, m->pkt_in); return m->pkt_in; }
    slot_with(slots + k * m->pkt_in, k, frames);
    return frames * m->frame_in;
}

// On a USB 2 controller the early reader reads the packets the kernel has finished, each with the frames the kernel counts,
// though the bytes past them read as more audio; and nothing of a packet it hasn't finished.
static void finished_cases(void) {
    enum { FRAMES = 5, DONE = 6 };   // a packet's frames; packets the kernel has finished, of CAP_PKTS
    static uint8_t bytes[CAP_PKTS * SIXTY_PKT_IN_MAX];
    const RaneModel *m = sixty_model();
    const int nch = m->nch_in, fb = m->frame_in, pkt = m->pkt_in;
    uint8_t *had_bytes = g_cap_bytes[0];
    IOUSBHostIsochronousTransaction *tx = g_cap_xf[0].tx, had_tx[CAP_PKTS];
    memcpy(had_tx, tx, sizeof had_tx);
    bool had_running = atomic_load(&g_io_running), had_ehci = atomic_load(&g_late_input);
    uint64_t had_early = atomic_load(&g_cap_early_head), had_tag = atomic_load(&g_cap_tag[0]);
    const uint64_t fc = 5000, pos = 20000;
    int had_idx = atomic_load(&g_cap_idx_of[fc & (CAP_MAP_N - 1)]);
    cap_fill_init();
    for (int k = 0; k < CAP_PKTS; k++) {
        slot_with(bytes + k * pkt, k, FRAMES);
        tx[k] = (IOUSBHostIsochronousTransaction){ .requestCount = pkt, .offset = k * pkt,
                                                   .completeCount = k < DONE ? FRAMES * fb : 0 };
    }
    g_cap_bytes[0] = bytes;
    atomic_store(&g_cap_idx_of[fc & (CAP_MAP_N - 1)], 0);
    atomic_store(&g_cap_tag[0], fc);
    atomic_store(&g_io_running, true);
    atomic_store(&g_late_input, true);
    dp_ref_publish(8 * (fc + 10), mach_absolute_time());   // the whole frame is over on the bus
    cap_prog_publish(fc, pos);
    // What the early reader places, reading again from the completions' position.
    #define READ() ({ g_er_gen = 0; cap_read_early(); (long long)(atomic_load(&g_cap_early_head) - pos); })
    for (int f = 0; f < CAP_PKTS * FRAMES; f++) memset(&g_in_ring[((pos + f) & RING_MASK) * nch], 0, nch * sizeof(float));
    long long read = READ();
    int wrong = 0;
    for (int f = 0; f < DONE * FRAMES; f++)
        wrong += memcmp(bytes + f / FRAMES * pkt + f % FRAMES * fb, &g_in_ring[((pos + (uint64_t)f) & RING_MASK) * nch], fb) != 0;
    char where[96];
    snprintf(where, sizeof where, "%lld frames read, %d not the packets'", read, wrong);
    check(read == DONE * FRAMES && !wrong, "on a USB 2 controller, the packets the kernel has finished are read before their completion, by its count", where);
    // One that failed, though it has a count: it and those after it are left to the completion, which fills and counts it.
    tx[2].status = kIOReturnUnderrun;
    read = READ();
    snprintf(where, sizeof where, "%lld frames read", read);
    check(read == 2 * FRAMES, "  nothing from a packet that failed on, which is the completion's to fill and count", where);
    // One of an odd length: not whole frames, so not live audio, which the completion fills with silence. On a USB 3
    // controller too, where the template gives the length: there the bytes past a packet still match it.
    tx[2].status = kIOReturnSuccess; tx[2].completeCount = FRAMES * fb + 5;
    for (int usb3 = 0; usb3 < 2; usb3++) {
        if (usb3) for (int k = 0; k < CAP_PKTS; k++) memcpy(bytes + k * pkt + FRAMES * fb, g_cap_fill, pkt - FRAMES * fb);
        atomic_store(&g_late_input, !usb3);
        read = READ();
        snprintf(where, sizeof where, "%lld frames read", read);
        check(read == 2 * FRAMES, usb3 ? "  nor on a USB 3 controller" : "  nothing from a packet of an odd length on", where);
    }
    atomic_store(&g_late_input, true);
    // The early read found wrong there: nothing is read early.
    atomic_store(&g_er_off, true);
    atomic_store(&g_cap_early_head, pos);
    check(READ() == 0, "  nothing once it has been judged wrong on this connection", "");
    atomic_store(&g_er_off, false);
    // A Mac whose kernel fills no count in before the completion.
    for (int k = 0; k < CAP_PKTS; k++) { tx[k].status = kIOReturnSuccess; tx[k].completeCount = 0; }
    read = READ();
    snprintf(where, sizeof where, "%lld frames read", read);
    check(read == 0, "  nothing where the kernel has given no count yet", where);
    // One whose audio isn't all there, whatever the kernel says: each sample counts, one with only its top byte to come too.
    int early = 0;
    for (int i = 0; i < FRAMES * nch; i++) {
        uint8_t was[4];
        memcpy(was, bytes + 4 * i, 4);
        bytes[4 * i + 3] = (uint8_t)(CAP_FILL_MARK >> 24);
        early += cap_frames_finished(bytes, FRAMES * fb, fb) != 0;
        memcpy(bytes + 4 * i, g_cap_fill, 4);
        early += cap_frames_finished(bytes, FRAMES * fb, fb) != 0;
        memcpy(bytes + 4 * i, was, 4);
    }
    check(!early && cap_frames_finished(bytes, FRAMES * fb, fb) == FRAMES, "  nor one the kernel counts while any of its samples hasn't come", "");
    #undef READ
    g_cap_bytes[0] = had_bytes;
    memcpy(tx, had_tx, sizeof had_tx);
    atomic_store(&g_cap_idx_of[fc & (CAP_MAP_N - 1)], had_idx);
    atomic_store(&g_cap_tag[0], had_tag);
    atomic_store(&g_io_running, had_running);
    atomic_store(&g_late_input, had_ehci);
    atomic_store(&g_cap_early_head, had_early);
    cap_prog_publish(0, 0);
    g_er_gen = 0;
}

// A mixer that sends a NaN in every transfer, its top byte 0xFF as the fill template's: no transfer looks written, so the
// stream starts at the limit (CAP_START_MAX), with the NaN made silence and the samples after it as they came.
static void nan_start_case(void) {
    const RaneModel *m = sixty_model();
    throw_at = ""; plug_in();
    bool ran = SIXTY_StartIO(NULL, kObjDevice, 7) == 0;
    uint32_t gen = atomic_load(&g_stream_gen);
    uint64_t fc = (uint64_t)dp_frame_at(mach_absolute_time());
    int dropped = 0;
    bool right = false;
    for (; ran && dropped <= CAP_START_MAX && !atomic_load(&g_total_cap_frames); dropped++) {
        IOUSBHostIsochronousTransaction t[CAP_PKTS] = {0};
        uint8_t *slots = g_cap_xf[0].buf.mutableBytes;
        for (int k = 0; k < CAP_PKTS; k++) t[k].completeCount = (uint32_t)box_slot(slots, k, 6);
        static const uint32_t nan_bits = 0xFFC00000;
        memcpy(slots, &nan_bits, 4);
        float next;
        memcpy(&next, slots + 4, 4);
        cap_complete(0, fc + (uint64_t)dropped, t, gen);
        const float *in = &g_in_ring[(g_cap_base & RING_MASK) * m->nch_in];
        right = atomic_load(&g_total_cap_frames) == 6 * CAP_PKTS && in[0] == 0 && in[1] == next;
    }
    SIXTY_StopIO(NULL, kObjDevice, 7);
    char where[96];
    snprintf(where, sizeof where, "%d transfers dropped", dropped - 1);
    check(ran && right && dropped - 1 == CAP_START_MAX, "  a NaN in every transfer: it starts at the limit, the NaN made silence", where);
}

// The HAL as the shared host, noting when it is told of a device list with no device and of one with a device again, and
// how many channels out the device has then. As the first is told, the mixer of another model that stays attached is
// there for the driver to find and open.
static _Atomic uint64_t swap_out_at, swap_back_at;
static _Atomic int swap_back_nch;
static OSStatus swap_changed(AudioServerPlugInHostRef h, AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a) {
    for (UInt32 i = 0; i < n; i++) {
        if (a[i].mSelector != kAudioPlugInPropertyDeviceList) continue;
        if (!device_published()) {
            g_dev = (id)[Standin new]; g_hid = (id)[Standin new];
            attached = 1;
            atomic_store(&swap_out_at, clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
        } else if (!atomic_load(&swap_back_at)) {
            atomic_store(&swap_back_nch, sixty_model()->nch_out);
            atomic_store(&swap_back_at, clock_gettime_nsec_np(CLOCK_UPTIME_RAW));
        }
    }
    return host_changed(h, o, n, a);
}
static const AudioServerPlugInHostInterface swap_host = { .PropertiesChanged = swap_changed, .CopyFromStorage = host_copy,
    .WriteToStorage = host_write, .DeleteFromStorage = host_delete, .RequestDeviceConfigurationChange = host_request };

// Two mixers attached, a Sixty-Two in use (8 channels out) and a Sixty-Eight (10): the Sixty-Two is unplugged, and the
// driver takes the Sixty-Eight. The device is out of the list for half a second first, so that the HAL can't miss it and
// keep the Sixty-Two's buffers for the Sixty-Eight's channels.
static void swap_case(void) {
    throw_at = "";
    const BoxModel *was = box_model();
    int pid = services_pid, bcd = services_bcd;
    usb_set_model(sixty_model_for_pid(0x0009));
    g_host = &host;
    // The case before can have left the device out of the list for its own half second (relist_device): listed first.
    for (int i = 0; i < 200 && atomic_load(&g_unlisted); i++) usleep(10 * 1000);
    dispatch_sync(g_hotplug_q, ^{});
    box_again();
    hal_sync();
    bool listed = atomic_load(&g_hal_listed);
    g_host = &swap_host;
    atomic_store(&swap_out_at, 0); atomic_store(&swap_back_at, 0); atomic_store(&swap_back_nch, 0);
    services_pid = 0x0004; services_bcd = kModels[0].audio_bcd;
    services = 1; attached = 1;
    on_usb_removed(NULL, 0);
    for (int i = 0; i < 200 && !atomic_load(&swap_back_at); i++) usleep(10 * 1000);
    dispatch_sync(g_hotplug_q, ^{});
    long long out = atomic_load(&swap_out_at), back = atomic_load(&swap_back_at), ms = back ? (back - out) / 1000000 : -1;
    char where[96];
    snprintf(where, sizeof where, "%sback after %lld ms, with %d channels out", listed ? "" : "not listed before; ", ms, atomic_load(&swap_back_nch));
    check(listed && out && back && ms >= 450 && atomic_load(&swap_back_nch) == 10 && device_published(),
          "one mixer unplugged with another model's attached: the device is out of the list for half a second, then the other's", where);
    g_host = NULL;
    attached = 0;
    unplug();
    services_pid = pid; services_bcd = bcd;
    atomic_store_explicit(&g_model, was, memory_order_relaxed);
}

static void box_cases(void) {
    finished_cases();
    swap_case();
    start_cases(48000);
    nan_start_case();

    // The mixer's settle step (settle_box) for an earlier connection, as when a connection starts between settle_check's
    // test and the hook: nothing sent.
    throw_at = "";
    box_again();
    uint32_t old_gen = atomic_fetch_add(&g_conn_gen, 1);   // a mixer arrived since
    cmds_sent = 0;
    settle_box("test", old_gen);
    check(cmds_sent == 0, "the mixer's settle step for an earlier connection sends nothing", "");
    unplug();

    // A computer that comes to or goes from the mixer's other USB port with no report reaching this Mac (its 0x49 or 0x46
    // dropped while the reports were off): the settle step asks who is on the ports (0x45), and the status follows.
    throw_at = "";
    box_again();
    other_port = true;
    settle_box("test", atomic_load(&g_conn_gen));
    bool came_seen = status_now().port_b != 0;
    other_port = false;
    settle_box("test", atomic_load(&g_conn_gen));
    bool went_seen = status_now().port_b == 0;
    check(came_seen && went_seen, "a computer coming to and going from the other port unreported: the settle step sees both", "");
    unplug();

    // What a device is goes by its model as well as its bcdDevice: another model is another model; a device that isn't a
    // mixer (an SL 2, 1cc5:0013) is nothing to the driver: left alone, and not logged; and an arrival of the mixer in a
    // state the driver doesn't know (another bcdDevice) is logged once and left alone.
    int pid = services_pid;
    services_pid = kModels[1].pid; bool other_model = svc_kind((io_service_t)1) == SVC_OTHER;
    services_pid = 0x0013; bool not_mixer = svc_kind((io_service_t)1) == SVC_NONE;
    services_pid = pid;
    atomic_store(&g_box_present, false);
    services_bcd = 0x1234; services = 1; unknown_lines = 0;
    on_usb_added(NULL, 0);
    bool logged_once = !atomic_load(&g_box_present) && !atomic_load(&g_boot_mode) && unknown_lines == 1;
    atomic_store(&g_box_present, false); atomic_store(&g_boot_mode, false);
    services_bcd = kModels[0].audio_bcd; services_pid = 0x0013; services = 1; unknown_lines = 0;
    on_usb_added(NULL, 0);
    bool sl2_silent = !atomic_load(&g_box_present) && !atomic_load(&g_boot_mode) && unknown_lines == 0;
    services_pid = pid;
    check(other_model && not_mixer, "another model is another model; an SL 2 is nothing", "");
    check(logged_once, "  an arrival of a mixer in a state the driver doesn't know is logged once and left alone", "");
    check(sl2_silent, "  an arrival of an SL 2 beside it is left alone, and not logged", "");
    atomic_store(&g_box_present, true);

    // The box table (engine/models.inc.m): a row for each model in plugin/SixtyModels.h, in its order, with that row's
    // product ID and name, the updater's bcdDevice (0x9900) and the firmware's (0x0100), no bootstrap, and the row itself;
    // the log's name for a mixer is its product, for anything else the shared phrase; no version of a mixer is a loader's,
    // whatever build stamp it answers (1.02 with 0x4D252003 is the SL 2's bootstrap, a running firmware here); and the USB
    // matching takes every device.
    bool rows = NMODELS == RANE_NMODELS;
    for (size_t i = 0; i < NMODELS; i++)
        rows = rows && kModels[i].rane == &kRaneModels[i] && kModels[i].pid == kRaneModels[i].pid &&
               !strcmp(kModels[i].product, kRaneModels[i].product) && kModels[i].loader_bcd == 0x9900 &&
               kModels[i].audio_bcd == 0x0100 && !kModels[i].loader_if_no_strings && kModels[i].bootstrap_version == 0 &&
               kModels[i].bootstrap_stamp == 0;
    services_pid = 0x0004; bool named = !strcmp(svc_name((io_service_t)1), "Rane SIXTY-EIGHT");
    services_pid = 0x0013; bool other = !strcmp(svc_name((io_service_t)1), "a Rane USB device this driver doesn't drive");
    services_pid = pid;
    bool no_loader = !version_is_loader(1, 2, 0x4D252003) && !version_is_loader(1, 2, 0) && !version_is_loader(1, 11, 0) &&
                     !version_is_loader(2, 53, 0);
    check(rows && named && other && no_loader && usb_match_pid() == -1,
          "the box table: SixtyModels.h's rows, each mixer named by its product, no loader version, every USB device matched", "");

    // Input missed in mid-stream (the shared case counts it): its count and time are in the status.
    plug_in();
    bool streaming = SIXTY_StartIO(NULL, kObjDevice, 7) == 0;
    cap_count_reset(&g_in_missed);
    atomic_store(&g_total_cap_frames, 1000);
    g_cap_next_fc = 100;
    IOUSBHostIsochronousTransaction none[CAP_PKTS] = {0};
    int64_t lost_t0 = (int64_t)time(NULL);
    cap_complete(0, 150, none, atomic_load(&g_stream_gen));
    RaneStatusPacket lost_st = status_now();
    check(streaming && lost_st.in_lost == 1 && (int64_t)lost_st.in_lost_at >= lost_t0,
          "input missed in mid-stream is counted once, with its time, in the status", "");
    SIXTY_StopIO(NULL, kObjDevice, 7);

    // The HAL read 1.5 ms, and a stream runs when the mixer opens on USB 2: the device can't be set up again then. Once
    // nothing has streamed for a second (IDLE_RELIST_MS) it is, and the HAL reads 6 ms.
    g_host = &host;
    AudioObjectPropertyAddress sa = { kAudioDevicePropertySafetyOffset, kAudioObjectPropertyScopeInput, kAudioObjectPropertyElementMain };
    UInt32 frames = 0, fsize = sizeof frames;
    atomic_store(&g_late_input, false);
    in_safety_apply();
    SIXTY_GetPropertyData(NULL, kObjDevice, 0, &sa, 0, NULL, fsize, &fsize, &frames);
    box_again();
    hal_sync();
    bool through = SIXTY_StartIO(NULL, kObjDevice, 7) == 0;
    atomic_store(&g_late_input, true);
    relist_if_hal_stale();   // as connect_box calls it after the open
    usleep(900 * 1000);
    bool held = atomic_load(&g_hal_safety_us) == 1500;
    SIXTY_StopIO(NULL, kObjDevice, 7);
    usleep((IDLE_RELIST_MS + 900) * 1000);
    SIXTY_GetPropertyData(NULL, kObjDevice, 0, &sa, 0, NULL, fsize, &fsize, &frames);
    check(through && held && atomic_load(&g_hal_safety_us) == 6000,
          "the HAL read 1.5 ms with a stream running when the mixer opened on USB 2: set up again a second after it stops", "");
    usleep(700 * 1000);   // the relist is over
    unplug();

    // The MIDI push tells the HAL of new reports only while it has been told the device is listed: not before the device is
    // added, not while it is out of the list to be set up again (relist_device), and once it is back.
    // A report's calls are made from prop_notify's own queue: each count waits up to a second for the first, then 50 ms
    // more for a second that must not come.
    g_host = &sixq_host;
    static const uint8_t report[HID_REPORT_LEN] = { 0x40 };
    #define PUSHED() ({ atomic_store(&sixq_changes, 0); unsol_push(report); \
                        for (int w_ = 0; w_ < 100 && !atomic_load(&sixq_changes); w_++) usleep(10 * 1000); \
                        usleep(50 * 1000); atomic_load(&sixq_changes); })
    hal_sync();           // the HAL told it has gone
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
    atomic_store(&g_late_input, false);
    in_safety_apply();
    g_host = NULL;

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
    int first[6], sum = 0;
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
}
