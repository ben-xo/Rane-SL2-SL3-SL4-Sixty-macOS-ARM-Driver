// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * SixtySim.m — the simulated mixer (docs/SIMULATOR.md): in a debug build, a stand-in for a Sixty-series mixer
 * with no USB device, so the driver and every client of it can be run on a Mac with no mixer. It is a
 * development harness: never in a release build, never shown to a tester as a mixer.
 *
 * SixtyDevice.m includes this file in a SIXTY_DEBUG build only (it isn't compiled on its own). Everything in
 * it is named sim_ or g_sim_, and it carries a marker string, so tools/check-sim.sh (which check-package.sh
 * runs) can tell that a shipped driver has none of it.
 *
 * sixtysim (tools/sim/sixtysim.m) switches it on and drives it through the plug-in object's 'sixS' property.
 * While it is on, the driver publishes one device of the chosen model, named with " (SIMULATED)", and its
 * status says simulated. It doesn't persist: a coreaudiod restart starts the driver with it off.
 *
 * What it replaces, and nothing else:
 *   - The HID pipe under hid_cmd: sim_hid_cmd answers each command from the facts (tools/sim/simdata.json,
 *     generated into SixtySimData.h): the version, port speed, boot device and port status, the reports'
 *     enable (0x36), a dummy 0x37 answer that is obviously fake, and the Hidi messages, with the state dump
 *     for F0 17 04 F7 and, on the Sixty-Four, a fixed fake handshake answer. The ⚠ commands (0x14, 0x16,
 *     0x17, 0x1a, 0x1b) are refused, with a log line.
 *   - The mixer's reports: what sixtysim injects, the state dump and the handshake answer go through
 *     hid_report as a report read from the HID pipe does, and so to 'sixq', its listeners, the MIDI driver and
 *     CoreMIDI. Like the mixer [inferred], it sends them only while 0x36 has them on.
 *   - The isochronous streams: a stream of its own on a timer (sim_io_start), on the driver's clock line at
 *     the nominal 48 kHz. Capture is a quiet test tone on each input pair at its own frequency, and on Record
 *     In the playback looped back through the faders' settings; playback is taken from the HAL's WriteMix.
 *     The HAL's IO calls come here (sim_do_io) instead of the USB engine's, which stays untouched.
 * Everything above those — the connect queries, the status, 'sixh', 'sixq' and its notifications, the MIDI
 * settings, the device's properties, the clock line GetZeroTimeStamp reads — is the driver's own code, run
 * as it is with a mixer.
 */
#include "simdata.h"

/* The ⚠ commands, which the simulator refuses (docs/SIXTY-COMMANDS.md; AGENTS.md, "Safety first"): flash
   write, end of update, enter the updater, and the alternate product ID and back. */
enum {
    SIM_CMD_FLASH_WRITE = SIXTY_CMD_FLASH_WRITE,   /* 0x14 */
    SIM_CMD_END_UPDATE  = 0x16,
    SIM_CMD_UPDATER     = SIXTY_CMD_ENTER_UPDATER,   /* 0x17 */
    SIM_CMD_ALT_PID     = 0x1a,
    SIM_CMD_ALT_PID_OFF = 0x1b,
    SIM_CMD_BRIDGE      = 0x42,   /* [5..63] a packet for the computer on the other port */
    SIM_HIDI_MAX        = 58,     /* MIDI bytes a Hidi report holds */
    SIM_PID_SIXTY_FOUR  = 0x0017,
};
/* What 'sixS' marks in a binary: check-package looks for it. */
static const char g_sim_marker[] __attribute__((used)) = "SIXTY-SIMULATOR 'sixS'";

/* The simulated mixer's state. g_sim_on (declared with the hooks in SixtyDevice.m) says it stands in for a
   mixer; g_sim_session counts every on and off, so that work queued for an old session does nothing. */
static _Atomic uint32_t g_sim_session;
static _Atomic bool     g_sim_z;            /* switched on as a Sixty-Two Z: the driver sees a Sixty-Two [inferred] */
static _Atomic int      g_sim_port;         /* this Mac's port: 0 = A, 1 = B */
static _Atomic bool     g_sim_other;        /* a computer on the other port */
static _Atomic bool     g_sim_reports;      /* the mixer's reports are on (0x36) */
static _Atomic uint8_t  g_sim_cc[16][128];  /* every CC's value, by MIDI channel: the state dump's values, and
                                               the faders the loopback goes through */
static _Atomic uint32_t g_sim_injected, g_sim_dropped, g_sim_refused;
static dispatch_queue_t g_sim_q;            /* the mixer's own sends, in order, and what sixtysim injects */

static bool sim_on(void) { return atomic_load_explicit(&g_sim_on, memory_order_acquire); }

/* ============================================================================
 * The mixer's reports
 * ============================================================================ */

/* A Hidi report (0x40) of the attached model, holding n bytes of MIDI. */
static void sim_hidi_report(const uint8_t *b, size_t n, uint8_t r[HID_REPORT_LEN]) {
    memset(r, 0, HID_REPORT_LEN);
    r[0] = SIXTY_REPORT_HIDI;
    memcpy(r + 1, kSimdataReportHeader, 3);
    r[4] = (uint8_t)(sixty_model()->pid & 0xFF);
    r[5] = (uint8_t)n;
    memcpy(r + 6, b, n);
}

/* Note the CCs in MIDI the mixer sends: the state dump and the loopback's faders follow them. */
static void sim_note_midi(const uint8_t *b, size_t n) {
    uint8_t status = 0;
    for (size_t i = 0; i < n; i++) {
        /* A sysex is skipped whole; a status byte starts a message; a CC's two data bytes set its value. */
        if (b[i] == 0xF0) { while (i < n && b[i] != 0xF7) i++; status = 0; continue; }
        if (b[i] & 0x80) { status = b[i] < 0xF0 ? b[i] : 0; continue; }
        if ((status & 0xF0) == 0xB0 && i + 1 < n && !(b[i + 1] & 0x80)) {
            atomic_store_explicit(&g_sim_cc[status & 0x0F][b[i]], b[i + 1], memory_order_relaxed);
            i++;
        } else if (status && (status & 0xE0) != 0xC0 && i + 1 < n) {
            i++;   /* a two-byte message's second byte */
        }
    }
}

/* The mixer sends a report: only while its reports are on, as the mixer drops those raised while they are off
   [inferred]; then as a report read from the HID pipe. On g_sim_q. */
static void sim_send(const uint8_t r[HID_REPORT_LEN]) {
    if (!atomic_load(&g_sim_reports)) {
        if (atomic_fetch_add(&g_sim_dropped, 1) == 0)
            LOG("SIMULATOR: a report was dropped: the mixer's reports are off (0x36). The driver turns them on at "
                "connect and again 2 s later; later drops aren't logged");
        return;
    }
    if (r[0] == SIXTY_REPORT_HIDI) sim_note_midi(r + 6, r[5] <= SIM_HIDI_MAX ? r[5] : SIM_HIDI_MAX);
    atomic_fetch_add(&g_sim_injected, 1);
    hid_report(r);
}

/* Send a report after ms, unless the session has ended by then. */
static void sim_send_later(const uint8_t r[HID_REPORT_LEN], double ms, uint32_t session) {
    NSData *d = [NSData dataWithBytes:r length:HID_REPORT_LEN];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(ms * NSEC_PER_MSEC)), g_sim_q, ^{
        if (sim_on() && atomic_load(&g_sim_session) == session) sim_send(d.bytes);
    });
}

/* The state dump (F0 17 04 F7): every control's value, one message a report, and on the Sixty-Eight its
   active port (the facts: MIDI-05, PORT-06). */
static void sim_state_dump(void) {
    const SixtyModel *m = sixty_model();
    uint32_t session = atomic_load(&g_sim_session);
    SimdataCtl ctl[64];
    int n = simdata_controls(m, ctl, 64), k = 0;
    uint8_t r[HID_REPORT_LEN];
    for (int i = 0; i < n; i++) {
        if (ctl[i].c->cls == SIMDATA_BUTTON) continue;
        uint8_t v = atomic_load_explicit(&g_sim_cc[ctl[i].status & 0x0F][ctl[i].number], memory_order_relaxed);
        uint8_t msg[3] = { ctl[i].status, ctl[i].number, v };
        sim_hidi_report(msg, 3, r);
        sim_send_later(r, SIMDATA_DUMP_SPACING_MS * ++k, session);
    }
    if (!strcmp(m->uid, "sixty-eight")) {
        uint8_t msg[5] = { 0xF0, 0x17, SIMDATA_PORT_SYSEX, (uint8_t)atomic_load(&g_sim_port), 0xF7 };
        sim_hidi_report(msg, 5, r);
        sim_send_later(r, SIMDATA_DUMP_SPACING_MS * ++k, session);
    }
}

/* MIDI from the host (a Hidi message, 0x41): the state dump for F0 17 04 F7; on the Sixty-Four, the fixed fake
   handshake answer for Serato's request; anything else is taken and does nothing. */
static void sim_take_midi(const uint8_t *b, size_t n) {
    for (size_t i = 0; i < n; i++) {
        if (b[i] != 0xF0) continue;
        size_t e = i;
        while (e < n && b[e] != 0xF7) e++;
        if (e == n) break;
        size_t len = e - i + 1;
        const uint8_t *s = b + i;
        if (len == 4 && s[1] == 0x17 && s[2] == 0x04)
            dispatch_async(g_sim_q, ^{ sim_state_dump(); });
        /* Serato's request: F0 00 20 7F, 22 more bytes, F7. The answer: its 9-byte header, the facts' 16
           nibbles (no key: never a real answer), F7. */
        if (sixty_model()->pid == SIM_PID_SIXTY_FOUR && len == 26 && s[1] == 0x00 && s[2] == 0x20 && s[3] == 0x7F) {
            uint8_t a[26], r[HID_REPORT_LEN];
            memcpy(a, s, 9);
            memcpy(a + 9, kSimdataHandshakeNibbles, 16);
            a[25] = 0xF7;
            sim_hidi_report(a, 26, r);
            sim_send_later(r, SIMDATA_HANDSHAKE_REPLY_MS, atomic_load(&g_sim_session));
        }
        i = e;
    }
}

/* ============================================================================
 * Commands: the simulator in place of the HID pipe
 * ============================================================================ */

/* The mixer's answer to a command, from the facts. False if it sends none. */
static bool sim_answer(const uint8_t q[HID_REPORT_LEN], uint8_t r[HID_REPORT_LEN]) {
    const SixtyModel *m = sixty_model();
    memset(r, 0, HID_REPORT_LEN);
    r[0] = q[0];
    memcpy(r + 1, q + 1, 4);
    switch (q[0]) {
        case SIXTY_CMD_NO_REPLY:
            return false;
        case SIXTY_CMD_VERSION:
            /* Rane's last firmware for the model, and an obviously fake build stamp. */
            r[5] = m->fw_maj; r[6] = m->fw_min;
            memcpy(r + 7, kSimdataBuildStamp, 4);
            return true;
        case SIXTY_CMD_PORT_SPEED:   r[5] = SIMDATA_PORT_SPEED; return true;
        case SIXTY_CMD_BOOT_DEVICE:  r[5] = SIMDATA_BOOT_DEVICE; return true;
        case SIXTY_CMD_REPORTS:
            /* Exactly 1 turns the reports on; anything else, off. */
            atomic_store(&g_sim_reports, q[5] == 1);
            return true;
        case SIXTY_CMD_CHALLENGE:
            /* The same fake 8 bytes for every challenge: Serato rejects them, as it should. */
            memcpy(r + 5, kSimdataChallengeReply, 8);
            return true;
        case SIXTY_CMD_HIDI: {
            size_t n = q[5] <= SIM_HIDI_MAX ? q[5] : SIM_HIDI_MAX;
            r[0] = SIMDATA_HIDI_REPLY;
            sim_take_midi(q + 6, n);
            return true;
        }
        case SIM_CMD_BRIDGE:
            /* Refused with nobody on the other port; with someone, taken (the other computer isn't simulated). */
            if (!atomic_load(&g_sim_other)) r[0] = SIMDATA_BRIDGE_ALONE_REPLY;
            return true;
        case SIXTY_CMD_PORT_STATUS:
            r[5] = m->usb_ports == 1 ? SIMDATA_ONE_PORT_INDEX : (uint8_t)atomic_load(&g_sim_port);
            r[6] = atomic_load(&g_sim_other) ? 1 : 0;
            return true;
        case SIM_CMD_FLASH_WRITE: case SIM_CMD_END_UPDATE: case SIM_CMD_UPDATER: case SIM_CMD_ALT_PID: case SIM_CMD_ALT_PID_OFF:
            /* The ⚠ commands: never simulated. */
            atomic_fetch_add(&g_sim_refused, 1);
            LOG("SIMULATOR refused command 0x%02x: it writes the mixer's flash or changes how it enumerates, and is "
                "never simulated (docs/SIXTY-COMMANDS.md)", q[0]);
            r[0] = SIXTY_REFUSED;
            return true;
    }
    /* A command the mixer doesn't have. */
    r[0] = SIMDATA_UNKNOWN_REPLY;
    return true;
}

/* hid_cmd with the simulator in place of the HID pipe: the request built as hid_cmd builds it, one at a
   time, answered after the mixer's time to answer, the reply returned as hid_cmd returns one. */
static bool sim_hid_cmd(uint8_t cmd, const uint8_t *pl, size_t plen, uint8_t *reply_out, const uint8_t *client_tag) {
    pthread_mutex_lock(&g_hid_mtx);
    /* The request. */
    uint8_t q[HID_REPORT_LEN] = {0}, r[HID_REPORT_LEN];
    q[0] = cmd;
    uint32_t seq = g_seq++;
    memcpy(q + 1, &seq, 4);
    if (pl && plen > 0) memcpy(q + 5, pl, plen > HID_MAX_ARGS ? HID_MAX_ARGS : plen);
    /* The answer; a command the mixer never answers gets a reply of its own opcode and tag, as from hid_cmd. */
    bool accepted = true;
    if (sim_answer(q, r)) {
        usleep(SIMDATA_REPLY_MS * 1000);
        accepted = !reply_refused(r[0]);
    }
    if (reply_out) {
        memcpy(reply_out, r, HID_REPORT_LEN);
        if (client_tag) memcpy(reply_out + 1, client_tag, 4);
    }
    pthread_mutex_unlock(&g_hid_mtx);
    return accepted;
}

/* ============================================================================
 * On and off, as a mixer arriving and leaving (on the hot-plug queue)
 * ============================================================================ */

/* Log the facts that are still guesses ([inferred]) and the simulator's own stand-ins ([sim]). */
static void sim_log_guesses(void) {
    for (int i = 0; i < SIMDATA_NFACTS; i++) {
        const SimdataFact *f = &kSimdataFacts[i];
        if (strcmp(f->tag, "inferred") && strcmp(f->tag, "sim")) continue;
        LOG("SIMULATOR %{public}s [%{public}s] %{public}s = %{public}s", !strcmp(f->tag, "sim") ? "stand-in" : "guess",
            f->ids, f->key, f->value);
    }
    SimdataCtl ctl[64];
    int n = simdata_controls(sixty_model(), ctl, 64), read = 0, inferred = 0, sim = 0;
    for (int i = 0; i < n; i++) {
        if (!strcmp(ctl[i].c->tag, "read")) read++;
        else if (!strcmp(ctl[i].c->tag, "inferred")) inferred++;
        else if (!strcmp(ctl[i].c->tag, "sim")) sim++;
    }
    LOG("SIMULATOR control map: %d controls, %d [read] from Serato's mappings, %d guesses [inferred], %d stand-ins [sim] "
        "(sixtysim facts lists them)", n, read, inferred, sim);
}

static void sim_turn_off(bool rescan);

/* A simulated mixer of model m arrives on port `port` (0 = A): the driver connects to it as to a mixer. */
static void sim_turn_on(const SixtyModel *m, bool z, int port) {
    /* Never beside a real mixer. */
    if (atomic_load(&g_box_present) || atomic_load(&g_boot_mode)) {
        LOG("SIMULATOR not switched on: a mixer is attached");
        return;
    }
    /* Already on as another model or on another port: that one leaves first, as a cable is moved. */
    if (sim_on()) {
        if (sixty_model() == m && atomic_load(&g_sim_z) == z && atomic_load(&g_sim_port) == port) return;
        sim_turn_off(false);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), g_hotplug_q, ^{ sim_turn_on(m, z, port); });
        return;
    }
    /* A new session: the model, and the mixer as it starts (its reports off, its controls at their defaults). */
    uint32_t session = atomic_fetch_add(&g_sim_session, 1) + 1;
    usb_set_model(m);
    atomic_store(&g_sim_z, z);
    atomic_store(&g_sim_port, m->usb_ports == 1 ? 0 : port);
    atomic_store(&g_sim_other, false);
    atomic_store(&g_sim_reports, false);
    atomic_store(&g_sim_injected, 0);
    atomic_store(&g_sim_dropped, 0);
    atomic_store(&g_sim_refused, 0);
    for (int c = 0; c < 16; c++)
        for (int k = 0; k < 128; k++) atomic_store_explicit(&g_sim_cc[c][k], 0, memory_order_relaxed);
    SimdataCtl ctl[64];
    int n = simdata_controls(m, ctl, 64);
    for (int i = 0; i < n; i++)
        if (ctl[i].c->cls != SIMDATA_BUTTON) atomic_store(&g_sim_cc[ctl[i].status & 0x0F][ctl[i].number], ctl[i].c->def);
    atomic_store(&g_early_state, EARLY_UNKNOWN);
    atomic_store(&g_in_dropouts, 0);
    atomic_store(&g_hub_depth, 0);
    ST_LOCK();
    memset(g_st.serial, 0, sizeof g_st.serial);
    memcpy(g_st.serial, SIMDATA_SERIAL, strlen(SIMDATA_SERIAL));
    ST_UNLOCK();
    atomic_store(&g_sim_on, true);
    LOG("SIMULATOR on: a simulated %{public}s%{public}s on port %{public}s, no USB device (facts %{public}s)", m->name,
        z ? " (as a Sixty-Two Z)" : "", atomic_load(&g_sim_port) ? "B" : "A", SIMDATA_SHA);
    sim_log_guesses();
    /* The driver's own connect: its queries and the reports' enable, answered by the simulator. */
    pthread_mutex_lock(&g_mutex);
    refresh_hw_status();
    atomic_store(&g_hw_connected, true);
    pthread_mutex_unlock(&g_mutex);
    /* The mixer turns its reports off again as it finishes starting up [inferred]; the driver's settle check
       turns them on again, as settle_check does for a mixer. */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)SIMDATA_REPORTS_OFF_AFTER_MS * NSEC_PER_MSEC), g_sim_q, ^{
        if (atomic_load(&g_sim_session) == session) atomic_store(&g_sim_reports, false);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, SETTLE_CHECK_MS * NSEC_PER_MSEC), g_hotplug_q, ^{
        if (!sim_on() || atomic_load(&g_sim_session) != session) return;
        pthread_mutex_lock(&g_mutex);
        request_state();
        pthread_mutex_unlock(&g_mutex);
    });
    /* Listed, as a mixer is when it arrives. */
    in_safety_apply();
    notify_device_list_changed();
}

/* The simulated mixer leaves, as when a mixer is unplugged; then, if `rescan`, a real one attached meanwhile
   is taken, as if it had just arrived. */
static void sim_turn_off(bool rescan) {
    if (!sim_on()) return;
    atomic_fetch_add(&g_sim_session, 1);
    pthread_mutex_lock(&g_mutex);
    usb_stop_streaming(false);
    if (g_io_clients) LOG("%u client(s) were streaming when the simulator went off", g_io_clients);
    g_io_clients = 0;
    atomic_store(&g_sim_on, false);
    atomic_store(&g_hw_connected, false);
    pthread_mutex_unlock(&g_mutex);
    notify_device_list_changed();
    LOG("SIMULATOR off");
    if (!rescan) return;
    CFMutableDictionaryRef md = usb_matching();
    io_iterator_t it = 0;
    if (md && IOServiceGetMatchingServices(kIOMainPortDefault, md, &it) == KERN_SUCCESS) {
        on_usb_added(NULL, it);
        IOObjectRelease(it);
    }
}

/* While the simulator is on, a real mixer arriving is left alone (it is taken when the simulator goes off).
   True if so; the iterator is drained, which re-arms it. */
static bool sim_holds_usb(io_iterator_t iter) {
    if (!sim_on()) return false;
    io_service_t s;
    while ((s = IOIteratorNext(iter))) {
        const SixtyModel *m = svc_model(s);
        if (m) LOG("%{public}s connected while the simulator is on: left alone until sixtysim off", m->product);
        IOObjectRelease(s);
    }
    return true;
}

/* ============================================================================
 * Audio: a stream on a timer, in place of the isochronous streams
 *
 * The timeline is the driver's own line (clk_reset at the start, then never moved: the simulator's clock is
 * the Mac's, at exactly 48 kHz), which GetZeroTimeStamp reads as it does with a mixer. Every SIM_TICK_US the
 * timer makes the capture frames the line has reached, into a ring ReadInput copies from (silence, and an
 * input dropout counted, for a frame not made yet). WriteMix puts the program mix of the Deck output pairs,
 * each through its channel's fader, into a loop ring by output position; the capture's Record In pair takes
 * it back loop_delay frames later: the latency the driver reports, plus the facts' loop_extra_frames.
 * ============================================================================ */
#define SIM_RING_FRAMES 16384               /* a power of two: 0.34 s */
#define SIM_RING_MASK   (SIM_RING_FRAMES - 1)
#define SIM_TICK_US     500
static float            g_sim_cap[SIM_RING_FRAMES * SIXTY_NCH_IN_MAX];
static _Atomic uint64_t g_sim_cap_head;     /* timeline position just past the last frame made */
static float            g_sim_loop[SIM_RING_FRAMES][2];
static _Atomic uint64_t g_sim_loop_at[SIM_RING_FRAMES];   /* the output position held there, + 1; 0 = none */
static dispatch_queue_t  g_sim_clock_q;
static dispatch_source_t g_sim_timer;
/* The stream's layout, from the model when it starts: Record In, each channel's Deck Out pair and fader. */
static int      g_sim_rec_in;
static int      g_sim_nch;                  /* the model's channels */
static int      g_sim_deck_out[4];
static uint8_t  g_sim_fader_ch[4], g_sim_fader_cc[4];
static uint64_t g_sim_loop_delay;
static double   g_sim_tone_amp;

/* Capture frame p: each input pair's tone, Record In's loopback, then the DSP's copy of bit 0 (FMT-04). */
static void sim_make_frame(uint64_t p, float *x, int nch) {
    for (int c = 0; c + 1 < nch; c += 2) {
        float l = 0, r = 0;
        if (c == g_sim_rec_in) {
            uint64_t q = p >= g_sim_loop_delay ? p - g_sim_loop_delay : UINT64_MAX;
            if (q != UINT64_MAX && atomic_load_explicit(&g_sim_loop_at[q & SIM_RING_MASK], memory_order_acquire) == q + 1) {
                l = g_sim_loop[q & SIM_RING_MASK][0];
                r = g_sim_loop[q & SIM_RING_MASK][1];
            }
        } else {
            double cycles = fmod((double)kSimdataToneHz[(c / 2) % 6] * (double)p / g_sr, 1.0);
            l = r = (float)(g_sim_tone_amp * sin(2.0 * M_PI * cycles));
        }
        x[c] = l; x[c + 1] = r;
    }
    if (SIMDATA_BIT0_COPY && (p & 1))
        for (int c = 0; c + 1 < nch; c += 2) {
            uint32_t a, b;
            memcpy(&a, &x[c], 4); memcpy(&b, &x[c + 1], 4);
            b = (b & ~1u) | (a & 1u);
            memcpy(&x[c + 1], &b, 4);
        }
}

/* The timer: make every capture frame up to now, and meter them. */
static void sim_tick(uint32_t gen) {
    if (!atomic_load(&g_sim_io) || atomic_load(&g_stream_gen) != gen) return;
    uint64_t due = (uint64_t)floor(clk_sample_at(mach_absolute_time()));
    uint64_t from = atomic_load_explicit(&g_sim_cap_head, memory_order_relaxed);
    if (due <= from) return;
    if (due - from > SIM_RING_FRAMES / 2) from = due - SIM_RING_FRAMES / 2;   /* a late timer: what's left in reach */
    int nch = atomic_load_explicit(&g_io_nch_in, memory_order_relaxed);
    for (uint64_t p = from; p < due; p++) sim_make_frame(p, &g_sim_cap[(p & SIM_RING_MASK) * nch], nch);
    /* The input meters, in up to two runs of the ring. */
    if (meter_active())
        for (uint64_t p = from; p < due;) {
            uint64_t run = SIM_RING_FRAMES - (p & SIM_RING_MASK);
            if (run > due - p) run = due - p;
            meter_frames(0, &g_sim_cap[(p & SIM_RING_MASK) * nch], (UInt32)run, nch);
            p += run;
        }
    atomic_fetch_add_explicit(&g_total_cap_frames, due - from, memory_order_relaxed);
    atomic_store_explicit(&g_sim_cap_head, due, memory_order_release);
}

/* Start the simulator's stream (from usb_open_all, under g_mutex): the layout, empty rings, a new timeline
   and stream generation, the timer. */
static bool sim_io_start(void) {
    if (!sim_on()) return false;
    const SixtyModel *m = sixty_model();
    /* Record In, and each channel's Deck Out pair and fader. */
    g_sim_rec_in = -1;
    for (int c = 0; c < m->nch_in; c++) if (!strcmp(m->in_names[c], "Record In L")) g_sim_rec_in = c;
    g_sim_nch = simdata_channels(m);
    if (g_sim_nch > 4) g_sim_nch = 4;
    for (int n = 1; n <= g_sim_nch; n++) {
        char want[32], fader[16];
        snprintf(want, sizeof want, "Deck %d Out L", n);
        g_sim_deck_out[n - 1] = -1;
        for (int c = 0; c < m->nch_out; c++) if (!strcmp(m->out_names[c], want)) g_sim_deck_out[n - 1] = c;
        snprintf(fader, sizeof fader, "fader%d", n);
        SimdataCtl f;
        bool has = simdata_find(m, fader, &f);
        g_sim_fader_ch[n - 1] = has ? f.status & 0x0F : 0;
        g_sim_fader_cc[n - 1] = has ? f.number : 0;
    }
    g_sim_loop_delay = out_latency_frames() + out_stream_latency_frames() + IN_DEVICE_LATENCY_FRAMES + SIMDATA_LOOP_EXTRA_FRAMES;
    g_sim_tone_amp = pow(10.0, SIMDATA_TONE_LEVEL_DBFS / 20.0);
    /* Empty rings, a new timeline, a new stream. */
    memset(g_sim_cap, 0, sizeof g_sim_cap);
    for (int i = 0; i < SIM_RING_FRAMES; i++) atomic_store_explicit(&g_sim_loop_at[i], 0, memory_order_relaxed);
    atomic_store(&g_sim_cap_head, 0);
    atomic_store(&g_total_cap_frames, 0);
    atomic_store(&g_total_play_frames, 0);
    clk_reset();
    uint32_t gen = atomic_fetch_add(&g_stream_gen, 1) + 1;
    atomic_store(&g_io_running, true);
    atomic_store(&g_sim_io, true);
    /* The timer, on a queue of its own. */
    if (!g_sim_clock_q)
        g_sim_clock_q = dispatch_queue_create("com.rane.sixty.sim.clock",
                                              dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0));
    g_sim_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, g_sim_clock_q);
    dispatch_source_set_timer(g_sim_timer, dispatch_time(DISPATCH_TIME_NOW, 0), SIM_TICK_US * NSEC_PER_USEC, 50 * NSEC_PER_USEC);
    dispatch_source_set_event_handler(g_sim_timer, ^{ sim_tick(gen); });
    dispatch_resume(g_sim_timer);
    LOG("Streaming started on %{public}s (SIMULATED: the simulator's clock, %.0f Hz; loopback %llu frames)", m->product, g_sr,
        g_sim_loop_delay);
    return true;
}

/* Stop it (from usb_stop_streaming). The rings are static, so an IO cycle still running finds them whole. */
static void sim_io_stop(bool box_attached) {
    atomic_store(&g_sim_io, false);
    if (!atomic_exchange(&g_io_running, false)) return;
    atomic_fetch_add(&g_stream_gen, 1);
    if (g_sim_timer) { dispatch_source_cancel(g_sim_timer); g_sim_timer = NULL; }
    LOG("Streaming stopped%{public}s (SIMULATED)", box_attached ? "" : " (box disconnected)");
}

/* The HAL's IO calls while the simulator's stream runs, on the IO thread: no locks, no allocation. */
static OSStatus sim_do_io(UInt32 op, AudioObjectID sid, UInt32 frames, const AudioServerPlugInIOCycleInfo *ci, float *buf) {
    if (op == kAudioServerPlugInIOOperationReadInput) {
        /* From the capture ring; silence, and a dropout, where the clock hasn't made a frame yet. */
        uint64_t pos = (uint64_t)ci->mInputTime.mSampleTime;
        uint64_t head = atomic_load_explicit(&g_sim_cap_head, memory_order_acquire);
        const int nch = atomic_load_explicit(&g_io_nch_in, memory_order_relaxed);
        bool short_read = false;
        for (UInt32 f = 0; f < frames; f++) {
            uint64_t p = pos + f;
            if (p >= head || head - p > SIM_RING_FRAMES / 2) {
                memset(buf + f * nch, 0, nch * sizeof(float));
                short_read = true;
                continue;
            }
            memcpy(buf + f * nch, &g_sim_cap[(p & SIM_RING_MASK) * nch], nch * sizeof(float));
        }
        if (short_read && head) atomic_fetch_add_explicit(&g_in_dropouts, 1, memory_order_relaxed);
    } else if (op == kAudioServerPlugInIOOperationProcessMix) {
        /* The output meters, as with a mixer. */
        if (sid == kObjStreamOut && buf && meter_active())
            meter_frames(atomic_load_explicit(&g_io_nch_in, memory_order_relaxed), buf, frames,
                         atomic_load_explicit(&g_io_nch_out, memory_order_relaxed));
    } else if (op == kAudioServerPlugInIOOperationWriteMix) {
        /* The program mix into the loop ring: each Deck pair, clipped as the driver sends it, through its fader. */
        uint64_t pos = (uint64_t)ci->mOutputTime.mSampleTime;
        const int stride = atomic_load_explicit(&g_io_nch_out, memory_order_relaxed);
        float gain[4];
        for (int n = 0; n < g_sim_nch; n++)
            gain[n] = atomic_load_explicit(&g_sim_cc[g_sim_fader_ch[n]][g_sim_fader_cc[n]], memory_order_relaxed) / 127.0f;
        for (UInt32 f = 0; f < frames; f++) {
            uint64_t q = pos + f;
            float mix[2] = { 0, 0 };
            for (int n = 0; n < g_sim_nch; n++) {
                int c = g_sim_deck_out[n];
                if (c < 0 || c + 1 >= stride) continue;
                for (int k = 0; k < 2; k++) {
                    float v = buf[(size_t)f * stride + c + k];
                    if (v > 1.0f) v = 1.0f;
                    else if (v < -1.0f) v = -1.0f;
                    else if (v != v) v = 0.0f;
                    mix[k] += v * gain[n];
                }
            }
            g_sim_loop[q & SIM_RING_MASK][0] = mix[0];
            g_sim_loop[q & SIM_RING_MASK][1] = mix[1];
            atomic_store_explicit(&g_sim_loop_at[q & SIM_RING_MASK], q + 1, memory_order_release);
        }
        atomic_fetch_add_explicit(&g_total_play_frames, frames, memory_order_relaxed);
    }
    return 0;
}

/* ============================================================================
 * 'sixS': the simulator's switch and its events (the plug-in object's property, debug build only)
 *
 * Written as a dictionary, its "cmd" says what to do:
 *   on      "pid": the model's product ID; "z": true for a Sixty-Two Z; "port": 0 (A) or 1 (B)
 *   off
 *   hidi    "bytes": 1-58 bytes of MIDI the mixer sends, as one Hidi report (0x40)
 *   report  "bytes": one 64-byte report the mixer sends: 0x40, 0x43, 0x46 or 0x49
 *   other   "on": a computer connects to the other USB port, or leaves it (0x49 or 0x46)
 * on and off happen on the hot-plug queue, as a mixer arriving and leaving: read the property to see them
 * done. Read, it is a dictionary of the simulator's state (sim_status_copy).
 * ============================================================================ */

static CFDictionaryRef sim_status_copy(void) {
    const SixtyModel *m = sixty_model();
    bool on = sim_on();
    NSDictionary *d = @{
        @"available": @YES, @"on": @(on), @"facts": @SIMDATA_SHA,
        @"pid": @(on ? m->pid : 0), @"model": on ? @(m->name) : @"", @"z": @(on && atomic_load(&g_sim_z)),
        @"port": @(atomic_load(&g_sim_port)), @"other": @(on && atomic_load(&g_sim_other)),
        @"reports": @(on && atomic_load(&g_sim_reports)), @"streaming": @(atomic_load(&g_sim_io)),
        @"injected": @(atomic_load(&g_sim_injected)), @"dropped": @(atomic_load(&g_sim_dropped)),
        @"refused": @(atomic_load(&g_sim_refused)),
    };
    return (__bridge_retained CFDictionaryRef)d;
}

static OSStatus sim_command(CFPropertyListRef plist) {
    if (!plist || CFGetTypeID(plist) != CFDictionaryGetTypeID()) return kAudioHardwareIllegalOperationError;
    NSDictionary *d = (__bridge NSDictionary *)plist;
    NSString *cmd = d[@"cmd"];
    if (![cmd isKindOfClass:[NSString class]]) return kAudioHardwareIllegalOperationError;
    if (!g_sim_q) g_sim_q = dispatch_queue_create("com.rane.sixty.sim", DISPATCH_QUEUE_SERIAL);
    if (!g_hotplug_q) return kAudioHardwareNotRunningError;
    /* On, as a model; refused with a mixer attached. */
    if ([cmd isEqual:@"on"]) {
        NSNumber *pid = d[@"pid"], *z = d[@"z"], *port = d[@"port"];
        const SixtyModel *m = [pid isKindOfClass:[NSNumber class]] ? sixty_model_for_pid(pid.intValue) : NULL;
        int p = [port isKindOfClass:[NSNumber class]] ? port.intValue : 0;
        if (!m || p < 0 || p > 1 || (p == 1 && m->usb_ports == 1)) return kAudioHardwareIllegalOperationError;
        if (atomic_load(&g_box_present) || atomic_load(&g_boot_mode)) return kAudioHardwareIllegalOperationError;
        bool isz = [z isKindOfClass:[NSNumber class]] && z.boolValue;
        dispatch_async(g_hotplug_q, ^{ sim_turn_on(m, isz, p); });
        return 0;
    }
    if ([cmd isEqual:@"off"]) {
        dispatch_async(g_hotplug_q, ^{ sim_turn_off(true); });
        return 0;
    }
    /* The events need the simulated mixer. */
    if (!sim_on()) return kAudioHardwareNotRunningError;
    if ([cmd isEqual:@"hidi"] || [cmd isEqual:@"report"]) {
        NSData *b = d[@"bytes"];
        if (![b isKindOfClass:[NSData class]]) return kAudioHardwareIllegalOperationError;
        uint8_t r[HID_REPORT_LEN];
        if ([cmd isEqual:@"hidi"]) {
            if (b.length < 1 || b.length > SIM_HIDI_MAX) return kAudioHardwareIllegalOperationError;
            sim_hidi_report(b.bytes, b.length, r);
        } else {
            const uint8_t *x = b.bytes;
            if (b.length != HID_REPORT_LEN || (x[0] != SIXTY_REPORT_HIDI && x[0] != SIXTY_REPORT_BRIDGE &&
                                               x[0] != SIXTY_REPORT_OTHER_GONE && x[0] != SIXTY_REPORT_OTHER_CAME))
                return kAudioHardwareIllegalOperationError;
            memcpy(r, x, HID_REPORT_LEN);
        }
        NSData *rd = [NSData dataWithBytes:r length:HID_REPORT_LEN];
        dispatch_sync(g_sim_q, ^{ sim_send(rd.bytes); });
        return 0;
    }
    if ([cmd isEqual:@"other"]) {
        NSNumber *on = d[@"on"];
        if (![on isKindOfClass:[NSNumber class]] || sixty_model()->usb_ports == 1) return kAudioHardwareIllegalOperationError;
        /* The other port's state, and the mixer's report of the change: [5] the other port's index. */
        dispatch_sync(g_sim_q, ^{
            if (atomic_exchange(&g_sim_other, on.boolValue) == on.boolValue) return;
            uint8_t r[HID_REPORT_LEN] = { on.boolValue ? SIXTY_REPORT_OTHER_CAME : SIXTY_REPORT_OTHER_GONE };
            memcpy(r + 1, kSimdataReportHeader, 3);
            r[4] = (uint8_t)(sixty_model()->pid & 0xFF);
            r[5] = (uint8_t)(1 - atomic_load(&g_sim_port));
            sim_send(r);
        });
        return 0;
    }
    return kAudioHardwareIllegalOperationError;
}
