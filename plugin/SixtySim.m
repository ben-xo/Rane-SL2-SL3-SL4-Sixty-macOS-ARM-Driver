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
 *
 * A replay (sixtysim replay, docs/SIMULATOR.md, "Replay") switches it on as a tester's mixer instead: the
 * facts the tester's results give lie over the facts file's, their reports are sent again at their times, and
 * their audio clips stand in for the tones. sixtysim reads, checks and scrubs the results zip in user space and
 * hands over only numbers, reports and samples ('sixS' replay-begin, replay-events, replay-audio,
 * replay-start): nothing here reads a file or parses JSON. The device is then named " (SIMULATED REPLAY)",
 * and the status's simulated is RANE_SIMULATED_REPLAY.
 */
#include "simdata.h"
#include "simreplay.h"

/* The ⚠ commands, which the simulator refuses (docs/SIXTY-COMMANDS.md; AGENTS.md, "Safety first"): flash
   write, end of update, enter the updater, and the alternate product ID and back. */
enum {
    SIM_CMD_FLASH_WRITE = SIXTY_CMD_FLASH_WRITE,   /* 0x14 */
    SIM_CMD_END_UPDATE  = 0x16,
    SIM_CMD_UPDATER     = SIXTY_CMD_ENTER_UPDATER,   /* 0x17 */
    SIM_CMD_ALT_PID     = 0x1a,
    SIM_CMD_ALT_PID_OFF = 0x1b,
    SIM_CMD_BRIDGE      = 0x42,   /* [5..63] a packet for the computer on the other port */
    SIM_BRIDGE_LEN      = 59,     /* a bridge packet's bytes */
    SIM_HIDI_MAX        = 58,     /* MIDI bytes a Hidi report holds */
    SIM_PID_SIXTY_TWO   = 0x0009,
    SIM_PID_SIXTY_FOUR  = 0x0017,
    SIM_PID_SIXTY_EIGHT = 0x0004,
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
/* The bridge packets this Mac's clients sent to the computer on the other port: how many it got, and the last. */
static pthread_mutex_t  g_sim_bridge_mtx = PTHREAD_MUTEX_INITIALIZER;
static uint32_t         g_sim_bridge_n;
static uint8_t          g_sim_bridge[SIM_BRIDGE_LEN];
/* The models whose firmware carries them (docs/SIXTY-COMMANDS.md, "Two computers on one mixer"). */
static bool sim_bridges(const RaneModel *m) { return m->pid == SIM_PID_SIXTY_TWO || m->pid == SIM_PID_SIXTY_EIGHT; }
static dispatch_queue_t g_sim_q;            /* the mixer's own sends, in order, and what sixtysim injects */

static bool sim_on(void) { return atomic_load_explicit(&g_sim_on, memory_order_acquire); }

/* ============================================================================
 * A replay's facts (sixtysim replay): a tester's mixer, from their results
 *
 * Each fact a replay takes from the results sets its bit in g_sim_rpf.have and lies over the facts file's; the
 * ones it lacks stay the facts file's (sixtysim replay status says which are which). They are written on the
 * hot-plug queue while the simulator is off (sim_rp_install), under g_hid_mtx for what the commands answer
 * and on g_sim_q for the state dump and the player, so no reader meets half of them.
 * ============================================================================ */
enum {   /* the limits sixtysim keeps too (tools/sim/simreplay.h) */
    SIM_RP_EVENTS_MAX   = SIMREPLAY_EVENTS_MAX,
    SIM_RP_AUDIO_MAX    = SIMREPLAY_AUDIO_MAX,
    SIM_RP_DUMP_MAX     = SIMREPLAY_DUMP_MAX,
    SIM_RP_REPLY_MAX_MS = SIMREPLAY_REPLY_MAX_MS,
    SIM_RP_EVENT_BYTES  = SIMREPLAY_EVENT_BYTES,
    SIM_RP_LOOP_GAP_MS  = SIMREPLAY_LOOP_GAP_MS,
};
_Static_assert(SIM_RP_EVENT_BYTES == 8 + HID_REPORT_LEN, "a replayed report is its time and the 64 bytes");
enum {
    SIM_RP_FIRMWARE = 1u << 0,    /* 0x01's version */
    SIM_RP_STAMP    = 1u << 1,    /* 0x01's build stamp */
    SIM_RP_PORT     = 1u << 2,    /* this Mac's USB port, 0x45 */
    SIM_RP_OTHER    = 1u << 3,    /* a computer on the other port at the start, 0x45 */
    SIM_RP_SPEED    = 1u << 4,    /* 0x0a */
    SIM_RP_BOOT     = 1u << 5,    /* 0x13 */
    SIM_RP_HUB      = 1u << 6,    /* the hub depth, in the status */
    SIM_RP_REPLY    = 1u << 7,    /* the time to answer a command */
    SIM_RP_DUMP     = 1u << 8,    /* the state dump's messages and spacing */
    SIM_RP_REPORTS  = 1u << 9,    /* the reports, sent again at their times */
    SIM_RP_AUDIO    = 1u << 10,   /* the capture, from the tester's clips */
    SIM_RP_ON       = 1u << 31,   /* a replay is on, whichever of the above it has */
};
static const struct { uint32_t bit; const char *key; } kSimRpFacts[] = {
    { SIM_RP_FIRMWARE, "firmware" }, { SIM_RP_STAMP, "build_stamp" }, { SIM_RP_PORT, "usb_port" },
    { SIM_RP_OTHER, "other_port" }, { SIM_RP_SPEED, "port_speed" }, { SIM_RP_BOOT, "boot_device" },
    { SIM_RP_HUB, "hub_depth" }, { SIM_RP_REPLY, "reply_ms" }, { SIM_RP_DUMP, "state_dump" },
    { SIM_RP_REPORTS, "reports" }, { SIM_RP_AUDIO, "audio" },
};
typedef struct { uint32_t t_us; uint8_t n, b[SIM_HIDI_MAX]; } SimRpDump;   /* a message of the dump, t_us after the request */
typedef struct {
    uint32_t have;
    uint8_t  fw_maj, fw_min, stamp[4], port_speed, boot_device, hub_depth;
    bool     other;
    double   reply_ms;
    int      ndump;
    SimRpDump dump[SIM_RP_DUMP_MAX];
    char     label[64];                 /* the results' model and date, for the log */
} SimRpFacts;
typedef struct { float *x; uint32_t frames, nch; bool loop; } SimRpAudio;
/* A replay as sixtysim hands it over, until replay-start takes it (g_sim_rp_mtx): its facts, model and port,
   and its reports and audio, each filled in by chunks. */
typedef struct {
    SimRpFacts f;
    const RaneModel *m;
    bool     z;
    int      port;
    uint8_t *ev;
    uint32_t nev, ev_got;
    SimRpAudio audio;
    uint32_t audio_got;
    double   speed;
    bool     loop;
} SimRpLoad;
static pthread_mutex_t g_sim_rp_mtx = PTHREAD_MUTEX_INITIALIZER;
static SimRpLoad *g_sim_rp_load;
static SimRpFacts g_sim_rpf;                   /* in force; have is 0 for the plain simulator */
static _Atomic uint32_t g_sim_rp_have;         /* g_sim_rpf.have, for readers on any thread */
/* The player, on g_sim_q: the reports, and its clock. */
static uint8_t *g_sim_rp_ev;
static uint32_t g_sim_rp_nev;
static double   g_sim_rp_speed = 1;
static bool     g_sim_rp_loop;
static uint64_t g_sim_rp_t0;                   /* mach time of this pass's first report */
static dispatch_source_t g_sim_rp_timer;       /* the next report's time: strict, so a long wait isn't coalesced late */
static _Atomic uint32_t g_sim_rp_next, g_sim_rp_sent, g_sim_rp_dropped, g_sim_rp_loops;
static _Atomic bool g_sim_rp_playing, g_sim_rp_done;
static _Atomic(SimRpAudio *) g_sim_rp_audio;   /* the tester's capture, read on the clock's queue */

static bool sim_rp(uint32_t bit) { return (atomic_load_explicit(&g_sim_rp_have, memory_order_acquire) & bit) != 0; }

/* The marking the driver shows: the device's name after the model's, and the status's simulated. */
static const char *sim_name_mark(void) { return sim_rp(SIM_RP_ON) ? " (SIMULATED REPLAY)" : " (SIMULATED)"; }
static uint32_t sim_status_mark(void) { return sim_rp(SIM_RP_ON) ? RANE_SIMULATED_REPLAY : RANE_SIMULATED; }
/* The status's dev_regid while it stands in: there is no USB device, so the session's number, with the top bit set, far
   above the registry entry IDs macOS gives. The Api frameworks connect once to each device they are told is open, so
   they connect to each session as to a new mixer; with no USB device to go, they hear "gone" ({0, 0}) only as the next
   session's device opens. */
static uint64_t sim_dev_regid(void) { return (UINT64_C(1) << 63) | atomic_load(&g_sim_session); }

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
   [inferred]; then as a report read from the HID pipe. On g_sim_q. False if it was dropped. */
static bool sim_send(const uint8_t r[HID_REPORT_LEN]) {
    if (!atomic_load(&g_sim_reports)) {
        if (atomic_fetch_add(&g_sim_dropped, 1) == 0)
            LOG("SIMULATOR: a report was dropped: the mixer's reports are off (0x36). The driver turns them on at "
                "connect and again 2 s later; later drops aren't logged");
        return false;
    }
    if (r[0] == SIXTY_REPORT_HIDI) sim_note_midi(r + 6, r[5] <= SIM_HIDI_MAX ? r[5] : SIM_HIDI_MAX);
    atomic_fetch_add(&g_sim_injected, 1);
    hid_report(r);
    return true;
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
    const RaneModel *m = sixty_model();
    uint32_t session = atomic_load(&g_sim_session);
    uint8_t r[HID_REPORT_LEN];
    /* A replay's: the tester's dump as it came, its messages at their times. */
    if (sim_rp(SIM_RP_DUMP)) {
        for (int i = 0; i < g_sim_rpf.ndump; i++) {
            sim_hidi_report(g_sim_rpf.dump[i].b, g_sim_rpf.dump[i].n, r);
            sim_send_later(r, g_sim_rpf.dump[i].t_us / 1000.0, session);
        }
        return;
    }
    SimdataCtl ctl[64];
    int n = simdata_controls(m, ctl, 64), k = 0;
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

/* The Sixty-Four's beat clock (the facts' beat_clock_ms): an F8 in a report of its own, while the session lasts and the
   mixer's reports are on. Not counted as sent or dropped: those counts are of what sixtysim and the host asked for. A
   replay of a tester's reports has their own clock. Its timer is strict, as a mixer's clock keeps its own time: macOS
   would fire a loose one together with the Mac's other timers. */
static void sim_beat_clock_start(uint32_t session) {
    if (sim_rp(SIM_RP_REPORTS)) return;
    dispatch_source_t t = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, g_sim_q);
    dispatch_source_set_event_handler(t, ^{
        if (!sim_on() || atomic_load(&g_sim_session) != session) { dispatch_source_cancel(t); return; }
        if (!atomic_load(&g_sim_reports)) return;
        uint8_t r[HID_REPORT_LEN];
        sim_hidi_report((const uint8_t[]){ 0xF8 }, 1, r);
        hid_report(r);
    });
    dispatch_source_set_timer(t, dispatch_time(DISPATCH_TIME_NOW, 0), (uint64_t)(SIMDATA_BEAT_CLOCK_MS * NSEC_PER_MSEC), 0);
    dispatch_resume(t);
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
        /* Serato's request: F0 00 20 7F, 21 more bytes, F7. The answer: its first 9 bytes, with the answer's own last
           header byte, the facts' 16 nibbles (no key: never a real answer), F7. */
        if (sixty_model()->pid == SIM_PID_SIXTY_FOUR && len == 26 && s[1] == 0x00 && s[2] == 0x20 && s[3] == 0x7F) {
            uint8_t a[26], r[HID_REPORT_LEN];
            memcpy(a, s, 9);
            a[7] = SIMDATA_HANDSHAKE_REPLY_TYPE;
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
    const RaneModel *m = sixty_model();
    memset(r, 0, HID_REPORT_LEN);
    r[0] = q[0];
    memcpy(r + 1, q + 1, 4);
    switch (q[0]) {
        case SIXTY_CMD_NO_REPLY:
            return false;
        case SIXTY_CMD_VERSION:
            /* Rane's last firmware for the model, and an obviously fake build stamp; or a replay's. */
            r[5] = sim_rp(SIM_RP_FIRMWARE) ? g_sim_rpf.fw_maj : m->fw_maj;
            r[6] = sim_rp(SIM_RP_FIRMWARE) ? g_sim_rpf.fw_min : m->fw_min;
            memcpy(r + 7, sim_rp(SIM_RP_STAMP) ? g_sim_rpf.stamp : kSimdataBuildStamp, 4);
            return true;
        case SIXTY_CMD_PORT_SPEED:   r[5] = sim_rp(SIM_RP_SPEED) ? g_sim_rpf.port_speed : SIMDATA_PORT_SPEED; return true;
        case SIXTY_CMD_BOOT_DEVICE:  r[5] = sim_rp(SIM_RP_BOOT) ? g_sim_rpf.boot_device : SIMDATA_BOOT_DEVICE; return true;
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
            /* A model without it answers as to any command it hasn't. With nobody on the other port, the Sixty-Two refuses
               it and the Sixty-Eight takes it and drops it; with someone, it is kept, for sixtysim to show. */
            if (!sim_bridges(m)) { r[0] = SIMDATA_UNKNOWN_REPLY; return true; }
            if (!atomic_load(&g_sim_other)) {
                if (m->pid == SIM_PID_SIXTY_TWO) r[0] = SIMDATA_BRIDGE_ALONE_REPLY;
                return true;
            }
            pthread_mutex_lock(&g_sim_bridge_mtx);
            g_sim_bridge_n++;
            memcpy(g_sim_bridge, q + 5, SIM_BRIDGE_LEN);
            pthread_mutex_unlock(&g_sim_bridge_mtx);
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
        usleep((useconds_t)((sim_rp(SIM_RP_REPLY) ? g_sim_rpf.reply_ms : SIMDATA_REPLY_MS) * 1000));
        accepted = !reply_refused(r);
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
static void sim_rp_audio_free(SimRpAudio *a);

/* ---- A replay: its facts in force, and the player ---- */

static void sim_rp_load_free(SimRpLoad *l) {
    if (!l) return;
    free(l->ev);
    free(l->audio.x);
    free(l);
}

/* Put a replay's facts, reports and audio in force (l), or take them away (NULL): on the hot-plug queue, with
   the simulator off. l's reports and audio pass to the player and the clock; l itself is freed. */
static void sim_rp_install(SimRpLoad *l) {
    /* The facts and the reports, under the commands' lock and on the dump's and the player's queue. */
    pthread_mutex_lock(&g_hid_mtx);
    dispatch_sync(g_sim_q, ^{
        if (g_sim_rp_timer) { dispatch_source_cancel(g_sim_rp_timer); g_sim_rp_timer = NULL; }
        free(g_sim_rp_ev);
        g_sim_rp_ev = l ? l->ev : NULL;
        g_sim_rp_nev = l ? l->nev : 0;
        g_sim_rp_speed = l ? l->speed : 1;
        g_sim_rp_loop = l && l->loop;
        if (l) g_sim_rpf = l->f; else memset(&g_sim_rpf, 0, sizeof g_sim_rpf);
        atomic_store(&g_sim_rp_next, 0);
        atomic_store(&g_sim_rp_sent, 0);
        atomic_store(&g_sim_rp_dropped, 0);
        atomic_store(&g_sim_rp_loops, 0);
        atomic_store(&g_sim_rp_playing, false);
        atomic_store(&g_sim_rp_done, false);
        atomic_store_explicit(&g_sim_rp_have, g_sim_rpf.have, memory_order_release);
    });
    pthread_mutex_unlock(&g_hid_mtx);
    /* The audio, for the clock (the old one freed once no tick can be reading it). */
    SimRpAudio *a = NULL;
    if (l && l->audio.x) {
        a = malloc(sizeof *a);
        if (a) { *a = l->audio; a->loop = l->loop; }
        else free(l->audio.x);
    }
    sim_rp_audio_free(atomic_exchange(&g_sim_rp_audio, a));
    free(l);
}

static uint64_t sim_rp_t(uint32_t i) {
    const uint8_t *e = g_sim_rp_ev + (size_t)i * SIM_RP_EVENT_BYTES;
    uint64_t t = 0;
    for (int k = 7; k >= 0; k--) t = t << 8 | e[k];
    return t;
}

/* Send every report due by now, then come back when the next one is due (on g_sim_q). The times are the
   tester's, from the first report, divided by the speed; the clock is the pass's start, so lateness doesn't
   add up. With --loop the reports start again SIM_RP_LOOP_GAP_MS after the last. */
static void sim_rp_step(uint32_t session) {
    if (!sim_on() || atomic_load(&g_sim_session) != session || !g_sim_rp_ev) return;
    const double speed = g_sim_rp_speed;
    double el = (double)(int64_t)(mach_absolute_time() - g_sim_rp_t0) / ticks_per_ms() * 1000.0 * speed;   /* the tester's µs */
    uint32_t i = atomic_load(&g_sim_rp_next);
    /* Every report due, in order. A computer on the other port comes and goes as its reports say, so 0x45 agrees. */
    for (; i < g_sim_rp_nev && (double)sim_rp_t(i) <= el; i++) {
        const uint8_t *r = g_sim_rp_ev + (size_t)i * SIM_RP_EVENT_BYTES + 8;
        if (r[0] == SIXTY_REPORT_OTHER_CAME || r[0] == SIXTY_REPORT_OTHER_GONE)
            atomic_store(&g_sim_other, r[0] == SIXTY_REPORT_OTHER_CAME);
        atomic_fetch_add(sim_send(r) ? &g_sim_rp_sent : &g_sim_rp_dropped, 1);
    }
    atomic_store(&g_sim_rp_next, i);
    /* The last one sent: done, or the next pass. */
    if (i == g_sim_rp_nev) {
        if (!g_sim_rp_loop) {
            atomic_store(&g_sim_rp_playing, false);
            atomic_store(&g_sim_rp_done, true);
            LOG("SIMULATOR REPLAY: every report sent (%u sent, %u dropped while the mixer's reports were off)",
                atomic_load(&g_sim_rp_sent), atomic_load(&g_sim_rp_dropped));
            return;
        }
        double pass_us = (double)sim_rp_t(g_sim_rp_nev - 1) + SIM_RP_LOOP_GAP_MS * 1000.0;
        g_sim_rp_t0 += (uint64_t)(pass_us / speed / 1000.0 * ticks_per_ms());
        el -= pass_us;
        i = 0;
        atomic_store(&g_sim_rp_next, 0);
        atomic_fetch_add(&g_sim_rp_loops, 1);
    }
    /* Again when the next one is due. */
    double wait_us = ((double)sim_rp_t(i) - el) / speed;
    dispatch_source_set_timer(g_sim_rp_timer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait_us > 0 ? wait_us * NSEC_PER_USEC : 0)),
                              DISPATCH_TIME_FOREVER, 50 * NSEC_PER_USEC);
}

/* Start the player (on g_sim_q), once the driver has finished connecting: its clock starts at the first report. */
static void sim_rp_start(uint32_t session) {
    if (!sim_on() || atomic_load(&g_sim_session) != session || !g_sim_rp_ev || !g_sim_rp_nev) return;
    if (g_sim_rp_timer) dispatch_source_cancel(g_sim_rp_timer);
    g_sim_rp_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, DISPATCH_TIMER_STRICT, g_sim_q);
    dispatch_source_set_event_handler(g_sim_rp_timer, ^{ sim_rp_step(session); });
    dispatch_source_set_timer(g_sim_rp_timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
    dispatch_resume(g_sim_rp_timer);
    g_sim_rp_t0 = mach_absolute_time();
    atomic_store(&g_sim_rp_playing, true);
    LOG("SIMULATOR REPLAY: playing %u reports over %.1f s at %gx%{public}s", g_sim_rp_nev,
        sim_rp_t(g_sim_rp_nev - 1) / 1e6, g_sim_rp_speed, g_sim_rp_loop ? ", looped" : "");
    sim_rp_step(session);
}

/* Log which facts are the tester's and which the facts file's. */
static void sim_rp_log(void) {
    char from[256] = "", rest[256] = "";
    for (size_t i = 0; i < sizeof kSimRpFacts / sizeof kSimRpFacts[0]; i++) {
        char *to = sim_rp(kSimRpFacts[i].bit) ? from : rest;
        strlcat(to, *to ? ", " : "", 256);
        strlcat(to, kSimRpFacts[i].key, 256);
    }
    LOG("SIMULATOR REPLAY of %{public}s: from the results: %{public}s; from the facts file: %{public}s", g_sim_rpf.label,
        *from ? from : "none", *rest ? rest : "none");
}

/* ---- On and off ---- */

/* A simulated mixer of model m arrives on port `port` (0 = A): the driver connects to it as to a mixer. With
   rp, it is a replay of a tester's mixer (rp passes to it; freed if it can't come on). */
static void sim_turn_on(const RaneModel *m, bool z, int port, SimRpLoad *rp) {
    /* Never beside a real mixer. */
    if (atomic_load(&g_box_present) || atomic_load(&g_boot_mode)) {
        LOG("SIMULATOR not switched on: a mixer is attached");
        sim_rp_load_free(rp);
        return;
    }
    /* Already on as another model, on another port, or as a replay or not: that one leaves first, as a cable
       is moved. */
    if (sim_on()) {
        if (!rp && !sim_rp(SIM_RP_ON) && sixty_model() == m && atomic_load(&g_sim_z) == z && atomic_load(&g_sim_port) == port) return;
        sim_turn_off(false);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), g_hotplug_q, ^{ sim_turn_on(m, z, port, rp); });
        return;
    }
    /* A new session: the model, and the mixer as it starts (its reports off, its controls at their defaults);
       a replay's facts over the facts file's. */
    uint32_t session = atomic_fetch_add(&g_sim_session, 1) + 1;
    usb_set_model(m);
    bool other = rp && (rp->f.have & SIM_RP_OTHER) && rp->f.other;
    uint32_t hub = rp && (rp->f.have & SIM_RP_HUB) ? rp->f.hub_depth : 0;
    sim_rp_install(rp);
    atomic_store(&g_sim_z, z);
    atomic_store(&g_sim_port, m->usb_ports == 1 ? 0 : port);
    atomic_store(&g_sim_other, m->usb_ports > 1 && other);
    atomic_store(&g_sim_reports, false);
    atomic_store(&g_sim_injected, 0);
    atomic_store(&g_sim_dropped, 0);
    atomic_store(&g_sim_refused, 0);
    pthread_mutex_lock(&g_sim_bridge_mtx);
    g_sim_bridge_n = 0;
    memset(g_sim_bridge, 0, sizeof g_sim_bridge);
    pthread_mutex_unlock(&g_sim_bridge_mtx);
    for (int c = 0; c < 16; c++)
        for (int k = 0; k < 128; k++) atomic_store_explicit(&g_sim_cc[c][k], 0, memory_order_relaxed);
    SimdataCtl ctl[64];
    int n = simdata_controls(m, ctl, 64);
    for (int i = 0; i < n; i++)
        if (ctl[i].c->cls != SIMDATA_BUTTON) atomic_store(&g_sim_cc[ctl[i].status & 0x0F][ctl[i].number], ctl[i].c->def);
    atomic_store(&g_early_state, EARLY_UNKNOWN);
    atomic_store(&g_late_input, false);   /* no USB controller */
    cap_count_reset(&g_in_late);
    cap_count_reset(&g_in_missed);
    cap_count_reset(&g_in_damaged);
    atomic_store(&g_hub_depth, hub);
    ST_LOCK();
    memset(g_st.serial, 0, sizeof g_st.serial);
    memcpy(g_st.serial, SIMDATA_SERIAL, strlen(SIMDATA_SERIAL));
    ST_UNLOCK();
    atomic_store(&g_sim_on, true);
    LOG("SIMULATOR on: a simulated %{public}s%{public}s%{public}s on port %{public}s, no USB device (facts %{public}s)", m->name,
        z ? " (as a Sixty-Two Z)" : "", sim_rp(SIM_RP_ON) ? ", a REPLAY of a tester's results" : "",
        atomic_load(&g_sim_port) ? "B" : "A", SIMDATA_SHA);
    sim_log_guesses();
    if (sim_rp(SIM_RP_ON)) sim_rp_log();
    /* The driver's own connect: its queries and the reports' enable, answered by the simulator. */
    pthread_mutex_lock(&g_mutex);
    hw_read_version();
    refresh_hw_status();
    atomic_store(&g_hw_connected, true);
    prop_notify(PROP_NOTIFY_STATUS);
    pthread_mutex_unlock(&g_mutex);
    /* The mixer turns its reports off again as it finishes starting up [inferred]; the driver's settle check
       turns them on again, as settle_check does for a mixer. A replay's reports start then. */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)SIMDATA_REPORTS_OFF_AFTER_MS * NSEC_PER_MSEC), g_sim_q, ^{
        if (atomic_load(&g_sim_session) == session) atomic_store(&g_sim_reports, false);
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, SETTLE_CHECK_MS * NSEC_PER_MSEC), g_hotplug_q, ^{
        if (!sim_on() || atomic_load(&g_sim_session) != session) return;
        pthread_mutex_lock(&g_mutex);
        reports_on();
        pthread_mutex_unlock(&g_mutex);
        if (sim_rp(SIM_RP_REPORTS)) dispatch_async(g_sim_q, ^{ sim_rp_start(session); });
    });
    if (m->pid == SIM_PID_SIXTY_FOUR) sim_beat_clock_start(session);
    /* Listed, as a mixer is once its first open has settled (the connect above is the simulator's open). */
    in_safety_apply();
    notify_device_list_changed();
}

/* The simulated mixer leaves, as when a mixer is unplugged, and a replay with it; then, if `rescan`, a real
   one attached meanwhile is taken, as if it had just arrived. */
static void sim_turn_off(bool rescan) {
    if (!sim_on()) return;
    atomic_fetch_add(&g_sim_session, 1);
    pthread_mutex_lock(&g_mutex);
    usb_stop_streaming(false);
    if (g_io_clients) LOG("%u client(s) were streaming when the simulator went off", g_io_clients);
    g_io_clients = 0;
    atomic_store(&g_sim_on, false);
    atomic_store(&g_hw_connected, false);
    prop_notify(PROP_NOTIFY_STATUS);
    pthread_mutex_unlock(&g_mutex);
    bool replay = sim_rp(SIM_RP_ON);
    if (replay) sim_rp_install(NULL);
    notify_device_list_changed();
    LOG("SIMULATOR off%{public}s", replay ? ", and its replay" : "");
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
        const BoxModel *m = svc_model(s);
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
 * A replay with audio makes every channel from the tester's clips instead (sim_make_frame).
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

/* Capture frame p: each input pair's tone, Record In's loopback, then the DSP's copy of bit 0 (FMT-04). With a
   replay's audio, its frame p instead, on every channel (looped, or silence once played): the tester's own
   samples, bit 0 as their mixer made it. */
static void sim_make_frame(uint64_t p, float *x, int nch, const SimRpAudio *a) {
    if (a && a->nch == (uint32_t)nch && a->frames) {
        uint64_t i = a->loop ? p % a->frames : p;
        if (i < a->frames) memcpy(x, a->x + i * (uint64_t)nch, (size_t)nch * sizeof(float));
        else memset(x, 0, (size_t)nch * sizeof(float));
        return;
    }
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
    const SimRpAudio *a = atomic_load_explicit(&g_sim_rp_audio, memory_order_acquire);
    for (uint64_t p = from; p < due; p++) sim_make_frame(p, &g_sim_cap[(p & SIM_RING_MASK) * nch], nch, a);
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
    const RaneModel *m = sixty_model();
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

/* Free a replay's audio once no tick can still be reading it: after any tick already on the clock's queue. */
static void sim_rp_audio_free(SimRpAudio *a) {
    if (!a) return;
    if (g_sim_clock_q) {
        dispatch_async(g_sim_clock_q, ^{ free(a->x); free(a); });
    } else {
        free(a->x);
        free(a);
    }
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
        /* From the capture ring; silence, counted as late input, where the clock hasn't made a frame yet. */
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
        if (short_read && head) cap_count(&g_in_late, (uint64_t)((double)mach_absolute_time() * 8.0 / ticks_per_ms()));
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
 * A replay (sixtysim replay), handed over in parts, all numbers, reports and samples:
 *   replay-begin   "pid", "z", "port" as for on; "label"; "events": how many reports; "audio_frames" and
 *                  "audio_channels" (the model's capture channels); "facts": the results' facts, each one
 *                  given lying over the facts file's ("fw_maj" and "fw_min", "stamp" 4 bytes, "port_speed",
 *                  "boot_device", "hub_depth", "reply_ms", "other", "usb_port" true if the port is the
 *                  results', "dump": [{"t_us", "bytes"}]). Replaces a replay begun and not started
 *   replay-events  "offset", "bytes": the next reports, SIM_RP_EVENT_BYTES each, in time order
 *   replay-audio   "offset", "bytes": the next capture frames, 32-bit float, interleaved
 *   replay-start   "speed" (0.01-1000), "loop": the replay, all of it handed over, comes on as the mixer
 *   replay-off     the replay goes, and the plain simulator comes back as the same model on port A
 * on, off, replay-start and replay-off happen on the hot-plug queue, as a mixer arriving and leaving: read the
 * property to see them done. Read, it is a dictionary of the simulator's state (sim_status_copy).
 * ============================================================================ */

static CFDictionaryRef sim_status_copy(void) {
    const RaneModel *m = sixty_model();
    bool on = sim_on();
    NSMutableString *packet = [NSMutableString string];
    pthread_mutex_lock(&g_sim_bridge_mtx);
    uint32_t packets = g_sim_bridge_n;
    for (int i = 0; packets && i < SIM_BRIDGE_LEN; i++) [packet appendFormat:@"%02x", g_sim_bridge[i]];
    pthread_mutex_unlock(&g_sim_bridge_mtx);
    NSDictionary *d = @{
        @"packets": @(packets), @"packet": packet,
        @"available": @YES, @"on": @(on), @"facts": @SIMDATA_SHA,
        @"pid": @(on ? m->pid : 0), @"model": on ? @(m->name) : @"", @"z": @(on && atomic_load(&g_sim_z)),
        @"port": @(atomic_load(&g_sim_port)), @"other": @(on && atomic_load(&g_sim_other)),
        @"reports": @(on && atomic_load(&g_sim_reports)), @"streaming": @(atomic_load(&g_sim_io)),
        @"injected": @(atomic_load(&g_sim_injected)), @"dropped": @(atomic_load(&g_sim_dropped)),
        @"refused": @(atomic_load(&g_sim_refused)),
    };
    /* A replay: which facts are the results', and how far it has played. */
    if (on && sim_rp(SIM_RP_ON)) {
        NSMutableDictionary *md = [d mutableCopy];
        NSMutableArray *from = [NSMutableArray array];
        for (size_t i = 0; i < sizeof kSimRpFacts / sizeof kSimRpFacts[0]; i++)
            if (sim_rp(kSimRpFacts[i].bit)) [from addObject:@(kSimRpFacts[i].key)];
        __block uint32_t nev = 0;
        __block double len = 0, pos = 0, speed = 1;
        __block bool loop = false;
        __block NSString *label = @"";
        dispatch_sync(g_sim_q, ^{
            nev = g_sim_rp_nev;
            uint32_t next = atomic_load(&g_sim_rp_next);
            len = nev ? sim_rp_t(nev - 1) / 1e6 : 0;
            pos = next ? sim_rp_t(next - 1) / 1e6 : 0;
            speed = g_sim_rp_speed;
            loop = g_sim_rp_loop;
            label = @(g_sim_rpf.label);
        });
        SimRpAudio *a = atomic_load(&g_sim_rp_audio);
        [md addEntriesFromDictionary:@{
            @"replay": @YES, @"replay_label": label, @"replay_facts": from,
            @"replay_events": @(nev), @"replay_next": @(atomic_load(&g_sim_rp_next)),
            @"replay_sent": @(atomic_load(&g_sim_rp_sent)), @"replay_dropped": @(atomic_load(&g_sim_rp_dropped)),
            @"replay_loops": @(atomic_load(&g_sim_rp_loops)), @"replay_playing": @(atomic_load(&g_sim_rp_playing)),
            @"replay_done": @(atomic_load(&g_sim_rp_done)), @"replay_pos_s": @(pos), @"replay_len_s": @(len),
            @"replay_speed": @(speed), @"replay_loop": @(loop), @"replay_audio_frames": @(a ? a->frames : 0),
        }];
        d = md;
    }
    return (__bridge_retained CFDictionaryRef)d;
}

/* A number in d under k, within [lo, hi]. */
static bool sim_num(NSDictionary *d, NSString *k, double lo, double hi, double *out) {
    NSNumber *n = [d isKindOfClass:[NSDictionary class]] ? d[k] : nil;
    if (![n isKindOfClass:[NSNumber class]] || !(n.doubleValue >= lo && n.doubleValue <= hi)) return false;
    *out = n.doubleValue;
    return true;
}

/* replay-begin: a new replay to fill in, its facts from the results; any earlier one not started is dropped. */
static OSStatus sim_rp_begin(NSDictionary *d) {
    double pid, port, nev, frames, nch, v, v2;
    if (!sim_num(d, @"pid", 1, 0xFFFF, &pid) || !sim_num(d, @"port", 0, 1, &port) || !sim_num(d, @"events", 0, SIM_RP_EVENTS_MAX, &nev) ||
        !sim_num(d, @"audio_frames", 0, SIM_RP_AUDIO_MAX, &frames) || !sim_num(d, @"audio_channels", 0, SIXTY_NCH_IN_MAX, &nch))
        return kAudioHardwareIllegalOperationError;
    const RaneModel *m = sixty_model_for_pid((int)pid);
    if (!m || (port == 1 && m->usb_ports == 1) || (frames > 0 && nch != m->nch_in)) return kAudioHardwareIllegalOperationError;
    NSDictionary *f = d[@"facts"];
    if (f && ![f isKindOfClass:[NSDictionary class]]) return kAudioHardwareIllegalOperationError;
    /* The replay, its reports and audio to come. */
    SimRpLoad *l = calloc(1, sizeof *l);
    if (!l) return kAudioHardwareUnspecifiedError;
    l->m = m;
    l->z = [d[@"z"] isKindOfClass:[NSNumber class]] && [d[@"z"] boolValue];
    l->port = (int)port;
    l->nev = (uint32_t)nev;
    l->ev = l->nev ? calloc(l->nev, SIM_RP_EVENT_BYTES) : NULL;
    l->audio.frames = (uint32_t)frames;
    l->audio.nch = l->audio.frames ? (uint32_t)nch : 0;
    l->audio.x = l->audio.frames ? calloc((size_t)l->audio.frames * l->audio.nch, sizeof(float)) : NULL;
    l->speed = 1;
    if ((l->nev && !l->ev) || (l->audio.frames && !l->audio.x)) { sim_rp_load_free(l); return kAudioHardwareUnspecifiedError; }
    /* Its facts: each one the results give. */
    SimRpFacts *x = &l->f;
    if (sim_num(f, @"fw_maj", 0, 255, &v) && sim_num(f, @"fw_min", 0, 255, &v2)) { x->fw_maj = (uint8_t)v; x->fw_min = (uint8_t)v2; x->have |= SIM_RP_FIRMWARE; }
    NSData *stamp = f[@"stamp"];
    if ([stamp isKindOfClass:[NSData class]] && stamp.length == 4) { memcpy(x->stamp, stamp.bytes, 4); x->have |= SIM_RP_STAMP; }
    if (sim_num(f, @"port_speed", 0, 255, &v)) { x->port_speed = (uint8_t)v; x->have |= SIM_RP_SPEED; }
    if (sim_num(f, @"boot_device", 0, 255, &v)) { x->boot_device = (uint8_t)v; x->have |= SIM_RP_BOOT; }
    if (sim_num(f, @"hub_depth", 0, 15, &v)) { x->hub_depth = (uint8_t)v; x->have |= SIM_RP_HUB; }
    if (sim_num(f, @"reply_ms", 0, SIM_RP_REPLY_MAX_MS, &v)) { x->reply_ms = v; x->have |= SIM_RP_REPLY; }
    if ([f[@"other"] isKindOfClass:[NSNumber class]]) { x->other = [f[@"other"] boolValue]; x->have |= SIM_RP_OTHER; }
    if ([f[@"usb_port"] isKindOfClass:[NSNumber class]] && [f[@"usb_port"] boolValue]) x->have |= SIM_RP_PORT;
    NSArray *dump = f[@"dump"];
    if ([dump isKindOfClass:[NSArray class]])
        for (NSDictionary *e in dump) {
            NSData *b = [e isKindOfClass:[NSDictionary class]] ? e[@"bytes"] : nil;
            if (x->ndump == SIM_RP_DUMP_MAX || !sim_num(e, @"t_us", 0, 10e6, &v) || ![b isKindOfClass:[NSData class]] ||
                b.length < 1 || b.length > SIM_HIDI_MAX) { sim_rp_load_free(l); return kAudioHardwareIllegalOperationError; }
            x->dump[x->ndump] = (SimRpDump){ .t_us = (uint32_t)v, .n = (uint8_t)b.length };
            memcpy(x->dump[x->ndump++].b, b.bytes, b.length);
        }
    if (x->ndump) x->have |= SIM_RP_DUMP;
    if (l->nev) x->have |= SIM_RP_REPORTS;
    if (l->audio.frames) x->have |= SIM_RP_AUDIO;
    x->have |= SIM_RP_ON;
    NSString *label = d[@"label"];
    snprintf(x->label, sizeof x->label, "%s", [label isKindOfClass:[NSString class]] ? label.UTF8String : "");
    /* In place of any earlier one. */
    pthread_mutex_lock(&g_sim_rp_mtx);
    SimRpLoad *old = g_sim_rp_load;
    g_sim_rp_load = l;
    pthread_mutex_unlock(&g_sim_rp_mtx);
    sim_rp_load_free(old);
    return 0;
}

/* replay-events and replay-audio: the next part, in order. A report must be one the mixer sends (as 'report'
   takes), and in time order. */
static OSStatus sim_rp_part(NSDictionary *d, bool events) {
    NSData *b = d[@"bytes"];
    double off;
    if (![b isKindOfClass:[NSData class]]) return kAudioHardwareIllegalOperationError;
    OSStatus e = kAudioHardwareIllegalOperationError;
    pthread_mutex_lock(&g_sim_rp_mtx);
    SimRpLoad *l = g_sim_rp_load;
    if (l && events && sim_num(d, @"offset", l->ev_got, l->ev_got, &off) && b.length % SIM_RP_EVENT_BYTES == 0 &&
        b.length / SIM_RP_EVENT_BYTES <= l->nev - l->ev_got) {
        uint32_t n = (uint32_t)(b.length / SIM_RP_EVENT_BYTES);
        uint8_t *to = l->ev + (size_t)l->ev_got * SIM_RP_EVENT_BYTES;
        memcpy(to, b.bytes, b.length);
        uint64_t last = 0;
        if (l->ev_got) for (int k = 7; k >= 0; k--) last = last << 8 | to[k - SIM_RP_EVENT_BYTES];
        bool ok = true;
        for (uint32_t i = 0; i < n && ok; i++) {
            const uint8_t *ev = to + (size_t)i * SIM_RP_EVENT_BYTES, *r = ev + 8;
            uint64_t t = 0;
            for (int k = 7; k >= 0; k--) t = t << 8 | ev[k];
            ok = t >= last && (r[0] == SIXTY_REPORT_HIDI ? r[5] >= 1 && r[5] <= SIM_HIDI_MAX :
                               r[0] == SIXTY_REPORT_BRIDGE || r[0] == SIXTY_REPORT_OTHER_GONE || r[0] == SIXTY_REPORT_OTHER_CAME);
            last = t;
        }
        if (ok) { l->ev_got += n; e = 0; }
    } else if (l && !events && l->audio.frames && sim_num(d, @"offset", l->audio_got, l->audio_got, &off) &&
               b.length % (l->audio.nch * sizeof(float)) == 0 && b.length / (l->audio.nch * sizeof(float)) <= l->audio.frames - l->audio_got) {
        memcpy(l->audio.x + (size_t)l->audio_got * l->audio.nch, b.bytes, b.length);
        l->audio_got += (uint32_t)(b.length / (l->audio.nch * sizeof(float)));
        e = 0;
    }
    pthread_mutex_unlock(&g_sim_rp_mtx);
    return e;
}

/* replay-start: the replay, every part handed over, comes on as the mixer. */
static OSStatus sim_rp_go(NSDictionary *d) {
    double speed = 1;
    if (d[@"speed"] && !sim_num(d, @"speed", 0.01, 1000, &speed)) return kAudioHardwareIllegalOperationError;
    pthread_mutex_lock(&g_sim_rp_mtx);
    SimRpLoad *l = g_sim_rp_load;
    bool whole = l && l->ev_got == l->nev && l->audio_got == l->audio.frames;
    if (whole) g_sim_rp_load = NULL;
    pthread_mutex_unlock(&g_sim_rp_mtx);
    if (!whole) return kAudioHardwareIllegalOperationError;
    if (atomic_load(&g_box_present) || atomic_load(&g_boot_mode)) { sim_rp_load_free(l); return kAudioHardwareIllegalOperationError; }
    l->speed = speed;
    l->loop = [d[@"loop"] isKindOfClass:[NSNumber class]] && [d[@"loop"] boolValue];
    dispatch_async(g_hotplug_q, ^{ sim_turn_on(l->m, l->z, l->port, l); });
    return 0;
}

/* Drop a replay handed over and not started. */
static void sim_rp_drop_load(void) {
    pthread_mutex_lock(&g_sim_rp_mtx);
    SimRpLoad *l = g_sim_rp_load;
    g_sim_rp_load = NULL;
    pthread_mutex_unlock(&g_sim_rp_mtx);
    sim_rp_load_free(l);
}

/* replay-off: the replay goes, and the plain simulator comes back as the same model on port A. */
static void sim_rp_off(void) {
    sim_rp_drop_load();
    dispatch_async(g_hotplug_q, ^{
        if (!sim_on() || !sim_rp(SIM_RP_ON)) return;
        sim_turn_on(sixty_model(), atomic_load(&g_sim_z), 0, NULL);
    });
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
        const RaneModel *m = [pid isKindOfClass:[NSNumber class]] ? sixty_model_for_pid(pid.intValue) : NULL;
        int p = [port isKindOfClass:[NSNumber class]] ? port.intValue : 0;
        if (!m || p < 0 || p > 1 || (p == 1 && m->usb_ports == 1)) return kAudioHardwareIllegalOperationError;
        if (atomic_load(&g_box_present) || atomic_load(&g_boot_mode)) return kAudioHardwareIllegalOperationError;
        bool isz = [z isKindOfClass:[NSNumber class]] && z.boolValue;
        dispatch_async(g_hotplug_q, ^{ sim_turn_on(m, isz, p, NULL); });
        return 0;
    }
    if ([cmd isEqual:@"off"]) {
        sim_rp_drop_load();
        dispatch_async(g_hotplug_q, ^{ sim_turn_off(true); });
        return 0;
    }
    /* A replay, handed over in parts, then started; or stopped. */
    if ([cmd isEqual:@"replay-begin"]) return sim_rp_begin(d);
    if ([cmd isEqual:@"replay-events"]) return sim_rp_part(d, true);
    if ([cmd isEqual:@"replay-audio"]) return sim_rp_part(d, false);
    if ([cmd isEqual:@"replay-start"]) return sim_rp_go(d);
    if ([cmd isEqual:@"replay-off"]) {
        sim_rp_off();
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
