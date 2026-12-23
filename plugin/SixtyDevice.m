// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * SixtyDevice.m — Complete Self-Contained CoreAudio HAL Driver for the Rane Sixty-series mixers
 *
 * Drives the USB 2.0 audio and HID interfaces of a Rane Sixty-One, Sixty-Two, Sixty-Four or Sixty-Eight
 * directly from inside the CoreAudio HAL plugin (coreaudiod) using Apple's modern IOUSBHost framework.
 * No external daemon, no kernel extension, no root helper required. One mixer is driven at a time, and
 * its model (plugin/SixtyModels.h) gives the device its name, channels and packet sizes.
 *
 * Capabilities:
 *   - The model's channels (8 or 10 out, 12 in: plugin/SixtyModels.h), 32-bit float Isochronous
 *     USB Audio at 48 kHz, the mixers' only rate (docs/SIXTY-COMMANDS.md)
 *   - Low-latency playback: transfers queued 256 ms ahead, audio written into them shortly
 *     before they play; packet sizes predicted from the box's clock and steered to match capture
 *     (docs/SIXTY-AUDIO-ENGINE.md)
 *   - Full HID Command/Response + Unsolicited Report Queue ('sixh', 'sixs', 'sixq'), with the
 *     mixer's Hidi (MIDI-style) messages both ways, for the Api frameworks Serato DJ Pro loads and the
 *     control panel
 *   - The MIDI channel and beat-clock settings ('sixc') those clients share
 *   - Automatic USB Hotplug detection (plug / unplug at any time): the device is listed only
 *     while a mixer is attached
 *   - Boot mode detection: a mixer whose firmware is being updated, or whose update did not finish,
 *     runs its firmware updater (bcdDevice 0x9900) and passes no audio. The driver detects this and
 *     reports it — in the log and via a boot_mode flag in the 'sixs' status — and leaves that mixer
 *     to the firmware tools.
 *
 * The mixers' facts come from Rane's drivers, Api frameworks and firmware and from Serato DJ Pro's
 * device descriptions, except those a mixer has shown (PLAN.md, "Measured so far"). The engine is the
 * Rane SL 4 driver's (docs/UPSTREAM.md), and a figure this file gives as measured was measured with it
 * on an SL box, not on a mixer, unless it names the mixer.
 */

#import <Foundation/Foundation.h>
#import <CoreAudio/AudioServerPlugIn.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/IOUSBLib.h>
#import <IOKit/pwr_mgt/IOPMLib.h>
#import <IOKit/IOMessage.h>
#import <IOUSBHost/IOUSBHost.h>
#include <mach/mach_time.h>
#include <pthread.h>
#include <os/log.h>
#include <os/lock.h>
#include "SixtyStatus.h"
#include "SixtyMix.h"
#include "SixtyModels.h"
#include <stdatomic.h>
#include <math.h>

#ifndef SIXTY_VERSION
#error "SIXTY_VERSION is set by the Makefile, from VERSION"
#endif
#define VID          0x1cc5  /* the product IDs are the models' (SixtyModels.h) */
#define BCD_UPDATER  0x9900  /* the box's firmware updater (ARM bootloader): HID only, no audio */
#define BCD_AUDIO    0x0100  /* running firmware: the 4-interface audio device */
#define IF_PLAY      1
#define IF_CAP       2
#define IF_HID       3
#define EP_PLAY      0x06    /* IF1 alt1: isochronous OUT, asynchronous, bInterval 1 */
#define EP_CAP       0x82    /* IF2 alt1: isochronous IN, implicit feedback, bInterval 1 */
#define EP_HID_OUT   0x01
#define EP_HID_IN    0x81

/* The channels, frame bytes and packet sizes are the attached model's (SixtyModels.h: 8 or 10 channels
   out, 12 in; 4 bytes per channel, a 32-bit float; packets of up to 7 frames).
   Storage for them is sized for the largest model (SIXTY_NCH_OUT_MAX and friends). */
#define CAP_PKTS     8       /* 1 ms per transfer */
#define CAP_NXF      256     /* capture transfers kept queued: a completion stall up to about 250 ms loses no input [inferred: the
                                SL 2's #59, gaps of 5 to 108 ms under load from stalls of about 60 to 170 ms]. On EHCI too [measured
                                on the SL 2: a 2010 MacBook Air took 256 with no refusal], where input held up by a stall still
                                reaches the HAL late, as silence, as there is no early read there */
#define PLAY_PKTS    8       /* 1 ms per transfer */
#define RING_FRAMES  131072  /* ~2.7 s */
#define RING_MASK    (RING_FRAMES - 1)

/* Custom CoreAudio Property Selectors */
#define kSixtyPropHIDCommand  'sixh'   /* CFDataRef (64B cmd in -> 64B reply out) */
#define kSixtyPropStatus      'sixs'   /* CFDataRef (SixtyStatusPacket out) */
#define kSixtyPropUnsolQueue  'sixq'   /* CFDataRef (this client's queued 64B reports, oldest first); its
                                          listeners are told when reports arrive (unsol_notify) */
#define kSixtyPropMeters      'sixm'   /* CFDataRef (Float32 peak levels: the model's inputs, then its outputs:
                                          12 + 8 or 12 + 10) */
#define kSixtyPropInSafety    'sixi'   /* CFNumberRef (int): the input safety offset setting in us; set with nothing streaming */
#define kSixtyPropMidiSettings 'sixc'  /* CFDataRef: read a SixtyMidiSettingsBlock, write a SixtyMidiSettingsWrite
                                          (SixtyStatus.h): the attached model's MIDI channels and beat clock */

/* The box's HID protocol (docs/SIXTY-COMMANDS.md). Every command and reply is one 64-byte report:
   [0] = command, [1..4] = tag (echoed in the reply), [5..] = arguments / results. The box's USB chip
   answers some commands itself and passes the rest to its main processor, which takes a few ms each.
   Commands marked (!) put the box in its firmware updater or make it leave the USB bus: the driver
   never sends them itself, and passes them on from clients as Rane's driver did. */
enum {
    HID_REPORT_LEN         = 64,
    HID_MAX_ARGS           = HID_REPORT_LEN - 5,
    SIXTY_CMD_VERSION        = 0x01,   /* reply [5] major, [6] minor, [7..10] build stamp (BE) */
    SIXTY_CMD_NO_REPLY       = 0x06,   /* the box sends no reply */
    SIXTY_CMD_PORT_SPEED     = 0x0a,   /* reply [5]: 0 unconfigured, 1 full speed, 2 high speed */
    SIXTY_CMD_BOOT_DEVICE    = 0x13,   /* reply [5]: 0 = running firmware, else the firmware updater */
    SIXTY_CMD_FLASH_WRITE    = 0x14,   /* (!) firmware updater only: [5..8] address, [9..40] 32 bytes */
    SIXTY_CMD_ENTER_UPDATER  = 0x17,   /* (!) invalidate the firmware and restart in the updater */
    SIXTY_CMD_REPORTS        = 0x36,   /* [5] = 1: send unsolicited reports (cleared at every connect) */
    SIXTY_CMD_CHALLENGE      = 0x37,   /* [5..12] challenge -> reply [5..12] response */
    SIXTY_CMD_HIDI           = 0x41,   /* [5] length, [6..] MIDI-style messages: the mixer's controls and
                                          lamps (on the Sixty-Eight, notes 0x5C-0x5F are lamps [read], c.f.
                                          the SL 4's thru switches; the mixers have no thru) */
    SIXTY_CMD_PORT_STATUS    = 0x45,   /* reply [5] this port's index (0 = A, 1 = B), [6] 1 = the other
                                        port has a computer */
    SIXTY_REPORT_HIDI        = 0x40,   /* unsolicited reports ([1..4] = 1C C5 00 and a product ID: the SL 4
                                          puts its own [read]; Rane's Sixty Api takes any of the mixers' as a
                                          report [read]): [5] length, [6..] messages */
    SIXTY_REPORT_BRIDGE      = 0x43,   /*   [5..63] a packet the computer on the other port sent (0x42) */
    SIXTY_REPORT_OTHER_GONE  = 0x46,   /*   [5] the other port's index: its computer went away */
    SIXTY_REPORT_OTHER_CAME  = 0x49,   /*   [5] the other port's index: a computer connected there */
    SIXTY_REJECTED           = 0xFF,   /* reply to a command the box doesn't have */
    SIXTY_REFUSED            = 0xFE,   /* reply to a command the box refused (bad arguments) */
    /* Debug commands (debug build only): handled by the driver, never sent to the box. */
    SIXTY_CMD_DEBUG_FIRST    = 0xF0,   /* this and above are debug commands; a release build refuses them */
    SIXTY_CMD_DBG_STALL      = 0xF3,   /* [5..6] ms, big-endian: hold the USB queue this long, once */
    SIXTY_CMD_DBG_ERRPKTS    = 0xF4,   /* [5] n: treat the next n capture packets as errored */
    SIXTY_CMD_DBG_NOEARLY    = 0xF5,   /* [5] 1: the early reader places nothing; 0: back on */
    SIXTY_CMD_DBG_RESERVE    = 0xF8,   /* [5] n, signed: keep n samples more (or fewer) in the mixer's playback reserve than DP_RESERVE */
    SIXTY_CMD_DBG_OLDCLOCK   = 0xF6,   /* [5] 1: the USB clock from frame numbers, as on macOS 12 to 15; 0: as this macOS has it */
    SIXTY_CMD_DBG_LOSE       = 0xF9,   /* [5..6] ms, big-endian: the next capture request skips this many USB frames, once */
    SIXTY_CMD_DBG_CAPDEPTH   = 0xF0,   /* [5..6] n, big-endian: the next streams' capture requests in flight (0: the driver's own) */
    SIXTY_CMD_DBG_CAPLEAD    = 0xF1,   /* [5] n: the next streams' first capture request this many frames ahead (0: the driver's 32) */
    SIXTY_CMD_DBG_PLAYDEPTH  = 0xFC,   /* [5..6] n, big-endian: the next streams' playback transfers queued (0: the driver's own) */
};
#define SIXTY_RATE_48K   48000

enum {
    kObjPlugIn    = kAudioObjectPlugInObject,
    kObjDevice    = 2,
    kObjStreamIn  = 3,
    kObjStreamOut = 4,
    /* No volume or mute controls: the mixers have their own volume controls, so the driver offers
       none (c.f. the SL 4, which has no volume knob, so its driver provides one). */
};

static os_log_t g_log;
#define LOG(fmt, ...) os_log(g_log, "[SIXTY] " fmt, ##__VA_ARGS__)
#ifndef LOG_ERR   /* (a host test may supply its own, to read what is logged) */
#define LOG_ERR(fmt, ...) os_log_error(g_log, "[SIXTY] " fmt, ##__VA_ARGS__)
#endif

/* Debug build (make plugin DEBUG=1): streaming diagnostics (counters, timing histograms, periodic
   "DBG" log lines), the 'sixh' debug commands (SIXTY_CMD_DBG_*, from 0xF0 up: test hooks,
   handled by the driver and never sent to the box; see dbg_command), and the simulated mixer
   (SixtySim.m, switched on by sixtysim). A release build compiles none of it, and refuses every 'sixh'
   command from 0xF0 up. */
#ifndef SIXTY_DEBUG
#define SIXTY_DEBUG 0
#endif
#if SIXTY_DEBUG
#define DBG_LOG(fmt, ...) LOG(fmt, ##__VA_ARGS__)
#define DBG_DO(stmt)      do { stmt; } while (0)
#else
#define DBG_LOG(fmt, ...) do { } while (0)
#define DBG_DO(stmt)      do { } while (0)
#endif

#if SIXTY_DEBUG
/* Debug-only state. The counters and histograms describe one stream: dbg_reset clears them when
   it starts. The test hooks are set by the 'sixh' debug commands (dbg_command). */
static uint32_t dbg_capdelay_hist[24];   /* capture handler time - bus start of its frame: 0.5 ms bins from -2 ms */
static double   dbg_capdelay_min, dbg_capdelay_max, dbg_capstamp_min, dbg_capstamp_max;
static uint32_t dbg_cap_pkt_err;         /* capture packets dropped: error status or impossible length */
static uint32_t dbg_cap_pkt_odd;         /* of those, ones with a success status that aren't live audio (cap_bytes_live) */
static uint32_t dbg_cap_pkt_frames[SIXTY_PKT_FRAMES_MAX + 1];   /* good capture packets by frames carried */
static uint64_t dbg_cap_fc0;             /* USB frame of the stream's first completed capture transfer */
static uint32_t dbg_cap_odd_logged;      /* odd capture packets logged this stream (dbg_cap_odd_log) */
static _Atomic uint32_t dbg_dp_written, dbg_dp_late, dbg_dp_unscheduled;   /* WriteMix samples, IO thread */
/* The HAL's WriteMix calling pattern (see SIXTY_DoIOOperation): thread switches, concurrent calls,
   and samples written to positions already written */
static _Atomic uint32_t dbg_wm_thread_switches, dbg_wm_concurrent, dbg_wm_rewritten;
static _Atomic uint64_t dbg_wm_last_thread, dbg_wm_high;
static uint32_t dbg_dp_enq_fail, dbg_dp_resync, dbg_dp_retry_later, dbg_dp_n;   /* deep schedule, g_q */
static uint32_t dbg_dp_pkts, dbg_dp_pkt_fail;   /* playback packets completed, and those USB reports as failed, g_q */
/* Isochronous transfers queued and not yet completed, capture and playback, across streams (not reset
   with the rest: one left queued by a stream shows at the next stop) */
static _Atomic int32_t dbg_xf_queued;
static double   dbg_dp_err_max;
/* Test hooks */
static _Atomic uint32_t dbg_stall_ms;      /* 0xF3: hold the USB queue (g_q) this many ms, once */
static _Atomic uint32_t dbg_err_pkts;      /* 0xF4: treat this many more capture packets as errored */
static _Atomic bool     dbg_no_early;      /* 0xF5: the early reader places nothing, as where it can't work */
static _Atomic int      dbg_reserve;       /* 0xF8: samples more (or fewer) than DP_RESERVE in the mixer's playback reserve; from the next stream */
static _Atomic uint32_t dbg_lose_ms;       /* 0xF9: the next capture request skips this many USB frames, once */
static _Atomic uint32_t dbg_cap_depth, dbg_cap_lead, dbg_play_depth;   /* 0xF0, 0xF1, 0xFC: the next streams' (0: the driver's own) */
static int      dbg_cap_inflight;          /* capture requests queued and not yet completed (g_q) */
static uint64_t dbg_cap_done_fc;           /* the USB frame of the last capture completion handled (g_q) */
static double   dbg_cap_done_late;         /* how long after that frame it was handled, in frames (g_q) */
static _Atomic bool     dbg_old_clock;     /* 0xF6: the USB clock from frame numbers, whatever this macOS has */
static uint32_t dbg_fn_edges, dbg_fn_wide, dbg_fn_missed;   /* frame starts used; thrown away (interrupted); not found when looked for */
static double   dbg_fn_width_max, dbg_fn_diff_max;          /* ms: the widest used; the furthest from currentMicroframeWithTime:, where there is one */

static void dbg_er_reset(void);
static void dbg_er_log(const char *what);
static void dbg_reset(void) {
    dbg_er_reset();
    dbg_fn_edges = dbg_fn_wide = dbg_fn_missed = 0; dbg_fn_width_max = dbg_fn_diff_max = 0;
    memset(dbg_capdelay_hist, 0, sizeof dbg_capdelay_hist);
    dbg_capdelay_min = dbg_capstamp_min = 1e9; dbg_capdelay_max = dbg_capstamp_max = -1e9;
    dbg_cap_pkt_err = 0; dbg_cap_pkt_odd = 0;
    memset(dbg_cap_pkt_frames, 0, sizeof dbg_cap_pkt_frames);
    dbg_cap_fc0 = 0; dbg_cap_odd_logged = 0;
    dbg_dp_written = dbg_dp_late = dbg_dp_unscheduled = 0;
    dbg_wm_thread_switches = dbg_wm_concurrent = dbg_wm_rewritten = 0;
    dbg_wm_last_thread = dbg_wm_high = 0;
    dbg_dp_enq_fail = dbg_dp_resync = dbg_dp_retry_later = dbg_dp_n = 0;
    dbg_dp_pkts = dbg_dp_pkt_fail = 0;
    dbg_dp_err_max = 0;
}

/* Test hook 0xF4: true if this capture packet should be treated as errored. */
static bool dbg_take_err_pkt(void) {
    uint32_t n = atomic_load(&dbg_err_pkts);
    while (n > 0 && !atomic_compare_exchange_weak(&dbg_err_pkts, &n, n - 1)) {}
    return n > 0;
}

/* The simulated mixer (plugin/SixtySim.m, docs/SIMULATOR.md), included further down in a debug build only.
   The engine meets it at a few places, each marked "the simulator": the HID pipe under hid_cmd, the USB open,
   a real mixer's arrival, the device's listing, name and status, the stream's start and stop, the HAL's IO
   calls, and its switch, the plug-in object's 'sixS'. */
#define kSixtyPropSim 'sixS'   /* the plug-in object's: a CFDictionary written and read (SixtySim.m, "'sixS'") */
static _Atomic bool g_sim_on;     /* the simulator stands in for a mixer */
static _Atomic bool g_sim_io;     /* its stream runs: the HAL's IO calls go to sim_do_io */
static bool sim_on(void);
static bool sim_hid_cmd(uint8_t cmd, const uint8_t *pl, size_t plen, uint8_t *reply_out, const uint8_t *client_tag);
static bool sim_io_start(void);
static void sim_io_stop(bool box_attached);
static bool sim_holds_usb(io_iterator_t iter);
static OSStatus sim_do_io(UInt32 op, AudioObjectID sid, UInt32 frames, const AudioServerPlugInIOCycleInfo *ci, float *buf);
static CFDictionaryRef sim_status_copy(void);
static OSStatus sim_command(CFPropertyListRef plist);
static const char *sim_name_mark(void);   /* " (SIMULATED)", or " (SIMULATED REPLAY)" for a replay */
static uint32_t sim_status_mark(void);    /* the status's simulated: SIXTY_SIMULATED or SIXTY_SIMULATED_REPLAY */
#endif

static AudioServerPlugInHostRef g_host = NULL;
static pthread_mutex_t g_mutex = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t g_hid_mtx = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t g_hout_mtx = PTHREAD_MUTEX_INITIALIZER;   /* writes to the HID OUT pipe */
static pthread_mutex_t g_unsol_mtx = PTHREAD_MUTEX_INITIALIZER;

/* The sample rate: 48 kHz, the mixers' only rate. Their clock is internal and fixed, they have no rate
   command, and Rane's driver offers 48 kHz alone [read: the clock source descriptor, the HID dispatch
   in each model's firmware, Rane's kexts]. */
static const Float64 g_sr = SIXTY_RATE_48K;
static UInt32   g_io_clients = 0;
#define IO_CLIENTS_MAX 64
static UInt32   g_io_cids[IO_CLIENTS_MAX];   /* the client IDs counted in g_io_clients (g_mutex); cleared with
                                                it at an unplug, so a StopIO for a session from before the
                                                unplug is told from one for a client started since */
static _Atomic bool g_io_running = false;
/* The channels of the HAL's IO buffers: the model's when the first client started IO (SIXTY_StartIO;
   until then, the fewest any model has). The IO thread's ReadInput and ProcessMix use these, not the
   model, so a cycle the HAL still runs for a device that has just left its list can't meet the
   channel count of a mixer of another model that has taken its place (on_usb_removed). */
static _Atomic int g_io_nch_out = 8, g_io_nch_in = 12;
/* Stream generation: bumped when a stream starts and when it stops. Every USB completion and
   retry carries the generation it was queued in and does nothing once it has moved on, so work
   left over from a stopped stream can never touch the next one. */
static _Atomic uint32_t g_stream_gen = 0;
static bool stream_live(uint32_t gen) {
    return atomic_load(&g_io_running) && atomic_load(&g_stream_gen) == gen;
}
static _Atomic bool g_hw_connected = false;
static _Atomic bool g_boot_mode = false;     /* a box in its firmware updater is attached: no audio */
static _Atomic bool g_box_present = false;   /* a box with running firmware is attached */
/* The attached mixer's model (SixtyModels.h). The first mixer to arrive with none attached sets it
   (usb_set_model), and it stays until a mixer of another model arrives with none attached: one mixer
   at a time (c.f. the SL 4's engine, which drives one box). It changes only while the device is out of the
   HAL's list and nothing streams. */
static const SixtyModel *_Atomic g_model = &kSixtyModels[0];
static const SixtyModel *sixty_model(void) { return atomic_load_explicit(&g_model, memory_order_relaxed); }
static uint32_t g_ref_count = 0;

/* Capture ring buffer (Float32 interleaved, the model's input channels), indexed by timeline position */
static float g_in_ring[RING_FRAMES * SIXTY_NCH_IN_MAX];

/* The HAL's timeline (GetZeroTimeStamp), as a line: sample g_clk_sample at host time g_clk_host,
   advancing one sample every g_clk_tpf host ticks. It starts at sample 0 when streaming starts and
   must never jump (the HAL resets its clock if its timestamps fall off the line), but it must
   follow the box's own clock, or playback, which runs at the box's rate, drifts against it.
   So every CLK_FIX_FRAMES captured frames, clk_track re-anchors the line where it is (keeping it
   continuous) and sets its rate to the box's measured rate plus a correction that pulls the line
   onto the box's actual frame count over CLK_CORR_S seconds. clk_track (g_q) writes it while
   streaming and clk_reset (HAL threads, with streaming stopped) restarts it; GetZeroTimeStamp (the
   HAL's IO thread) reads it, so it is published under a sequence lock.

   A period boundary once given keeps its host time (g_zts_*, under the same lock), though the line it
   was on has had its rate corrected since. A HAL that asks again and gets another host time for
   the same sample takes its clock for broken: macOS 12's then skips an IO cycle, at each correction.

   Capture begins some milliseconds after the timeline starts: the first captured frame sits at
   the timeline position matching its arrival (g_cap_base), and the box's rate is measured from
   that frame's time (g_rate_anchor). These and g_clk_last_fix are touched only on g_q. */
#define CLK_FIX_FRAMES 2048
/* GetZeroTimeStamp's period: AudioServerPlugIn.h requires at least 10923 frames (Apple's sample
   drivers use 16384). Unrelated to CLK_FIX_FRAMES: the timeline itself is a continuous line. */
#define ZTS_PERIOD_FRAMES 16384
#define CLK_CORR_S     2.0
static mach_timebase_info_data_t g_tb;
static _Atomic uint32_t g_clk_seq = 0;
static uint64_t g_clk_host = 0;
static double   g_clk_sample = 0;
static double   g_clk_tpf = 0;
static double   g_zts_sample = 0;    /* the latest period boundary when the line last changed ... */
static uint64_t g_zts_host = 0;      /* ... and its host time, as GetZeroTimeStamp gave it */
static uint64_t g_rate_anchor = 0;
static uint64_t g_cap_base = 0;
static uint64_t g_clk_last_fix = 0;  /* captured-frame count at the last clk_track correction */

/* Input safety offset. It covers the early read (see "Early read"), not completion delivery: at
   1.5 ms, ReadInput found every frame it was asked for at least 0.6 ms early, idle and under load
   (measured).
   - g_in_safety_set_us is the setting somebody chose: 'sixi', kept in the plug-in's storage so it survives
     restarts; 0: none, and the driver chooses (in_safety_setting).
   - The driver's choice is IN_SAFETY_DEFAULT_US, but IN_SAFETY_LATE_US on a Mac whose USB controller is an EHCI one
     (g_late_input: USB 2 only, in older Macs). The early read is off there (cap_read_early): at 48 kHz most of
     what it placed was wrong [measured on an SL 2; inferred here], and what it placed rightly was too little to
     help. So the offset covers completion delivery. That is known when the mixer is opened, before any app sees
     the device.
   - Where the early read turns out not to work on another controller (early_read_judge), the driver says so (the
     log and the status) and IN_SAFETY_SAFE_US is the setting to choose; it doesn't change it by itself then,
     as a stream is running, and setting the device up again takes it away from apps holding it.
   - The HAL reads the offset only when it sets the device up, so g_in_safety_us, the value the
     property reports, changes only just before the device is listed (in_safety_apply): it is always
     the value the HAL is using. */
#define IN_SAFETY_DEFAULT_US   1500
#define IN_SAFETY_SAFE_US      8000   /* covers completion delivery, for where the early read doesn't work */
#define IN_SAFETY_LATE_US      6000   /* the driver's choice on an EHCI controller: the smallest with no glitch, idle and busy,
                                         in 40 s tests [measured on an SL 2: a 2010 MacBook Air, macOS 12.7.6] */
#define IN_SAFETY_MIN_US       500
#define IN_SAFETY_MAX_US       20000
#define IN_SAFETY_STORAGE_KEY  CFSTR("input safety offset us")
static _Atomic int  g_in_safety_set_us = 0;
static _Atomic int  g_in_safety_us = IN_SAFETY_DEFAULT_US;
static _Atomic int  g_hal_safety_us = -1;   /* the input safety offset the HAL last read (kAudioDevicePropertySafetyOffset, input),
                                               us; -1: not yet. It reads it as it sets the device up, which can be before the mixer is
                                               open, so before a USB 2 controller is known (relist_if_hal_stale) */
static _Atomic bool g_late_input = false;   /* the mixer is on an EHCI controller (usb_ensure_hid) */
static int in_safety_auto(void) { return atomic_load(&g_late_input) ? IN_SAFETY_LATE_US : IN_SAFETY_DEFAULT_US; }
static int in_safety_setting(void) { int us = atomic_load(&g_in_safety_set_us); return us ? us : in_safety_auto(); }
/* Just before the device is listed, so the HAL reads it as it sets the device up. */
static void in_safety_apply(void) {
    atomic_store(&g_in_safety_us, in_safety_setting());
}
/* The setting, from and to the plug-in's storage (the HAL keeps it for the plug-in). */
static void in_safety_load(void) {
    CFPropertyListRef v = NULL;
    if (!g_host || g_host->CopyFromStorage(g_host, IN_SAFETY_STORAGE_KEY, &v) != 0 || !v) return;
    int us = 0;
    if (CFGetTypeID(v) == CFNumberGetTypeID() && CFNumberGetValue((CFNumberRef)v, kCFNumberIntType, &us) &&
        us >= IN_SAFETY_MIN_US && us <= IN_SAFETY_MAX_US)
        atomic_store(&g_in_safety_set_us, us);
    CFRelease(v);
}
static void in_safety_save(void) {
    if (!g_host) return;
    int us = atomic_load(&g_in_safety_set_us);
    if (!us) { g_host->DeleteFromStorage(g_host, IN_SAFETY_STORAGE_KEY); return; }
    CFNumberRef n = CFNumberCreate(NULL, kCFNumberIntType, &us);
    if (!n) return;
    g_host->WriteToStorage(g_host, IN_SAFETY_STORAGE_KEY, n);
    CFRelease(n);
}
/* The MIDI settings ('sixc', SixtyStatus.h): one set per model, as each model had its own kext, kept for
   clients, which read and set them, in the plug-in's storage (under "midi settings <model>") so they
   survive restarts. A set value is kept as given, as Rane's kexts keep it. */
static os_unfair_lock g_midi_lock = OS_UNFAIR_LOCK_INIT;
static SixtyMidiSettings g_midi_settings[SIXTY_NMODELS];
static uint32_t g_midi_channel_sets[SIXTY_NMODELS], g_midi_clock_sets[SIXTY_NMODELS];   /* SixtyMidiSettingsBlock */
static size_t model_index(const SixtyModel *m) { return (size_t)(m - kSixtyModels); }
static CFStringRef midi_settings_key(const SixtyModel *m) {
    return CFStringCreateWithFormat(NULL, NULL, CFSTR("midi settings %s"), m->uid);
}
static void midi_settings_load(void) {
    for (size_t i = 0; i < SIXTY_NMODELS; i++) {
        SixtyMidiSettings ms = SIXTY_MIDI_SETTINGS_DEFAULT;
        CFPropertyListRef v = NULL;
        CFStringRef key = midi_settings_key(&kSixtyModels[i]);
        if (g_host && key && g_host->CopyFromStorage(g_host, key, &v) == 0 && v) {
            if (CFGetTypeID(v) == CFDataGetTypeID() && CFDataGetLength((CFDataRef)v) == (CFIndex)sizeof ms)
                memcpy(&ms, CFDataGetBytePtr((CFDataRef)v), sizeof ms);
            CFRelease(v);
        }
        if (key) CFRelease(key);
        os_unfair_lock_lock(&g_midi_lock);
        g_midi_settings[i] = ms;
        os_unfair_lock_unlock(&g_midi_lock);
    }
}
static void midi_settings_save(const SixtyModel *m, SixtyMidiSettings ms) {
    if (!g_host) return;
    CFDataRef d = CFDataCreate(NULL, (const UInt8 *)&ms, sizeof ms);
    CFStringRef key = midi_settings_key(m);
    if (d && key) g_host->WriteToStorage(g_host, key, d);
    if (d) CFRelease(d);
    if (key) CFRelease(key);
}
/* The attached model's settings, with the fields `fields` names changed to those in `v`, and the write
   counted as a set of the channels or the beat clock (or both) whatever the values; returns the result.
   The change and the read are one step under the lock, so two writers of different fields keep both
   changes. */
static SixtyMidiSettings midi_settings_apply(const SixtyModel *m, uint32_t fields, SixtyMidiSettings v) {
    os_unfair_lock_lock(&g_midi_lock);
    size_t i = model_index(m);
    SixtyMidiSettings *ms = &g_midi_settings[i];
    if (fields & (SIXTY_MIDI_FIELD_IN_CHANNEL | SIXTY_MIDI_FIELD_OUT_CHANNEL))   g_midi_channel_sets[i]++;
    if (fields & (SIXTY_MIDI_FIELD_CLOCK_SEND | SIXTY_MIDI_FIELD_CLOCK_RECEIVE)) g_midi_clock_sets[i]++;
    if (fields & SIXTY_MIDI_FIELD_IN_CHANNEL)    ms->in_channel = v.in_channel;
    if (fields & SIXTY_MIDI_FIELD_OUT_CHANNEL)   ms->out_channel = v.out_channel;
    if (fields & SIXTY_MIDI_FIELD_CLOCK_SEND)    ms->clock_send = v.clock_send;
    if (fields & SIXTY_MIDI_FIELD_CLOCK_RECEIVE) ms->clock_receive = v.clock_receive;
    SixtyMidiSettings now = *ms;
    os_unfair_lock_unlock(&g_midi_lock);
    return now;
}
static UInt32 in_safety_frames(void) {
    return (UInt32)(atomic_load(&g_in_safety_us) * g_sr / 1e6 + 0.5);
}
/* Output timing, reported to the HAL (see "Deep-schedule playback" below): every sample plays
   DP_OUT_LATENCY_MS after its timeline position, and the HAL writes DP_OUT_SAFETY_MS ahead. */
#define DP_OUT_SAFETY_MS  2.0
#define DP_OUT_LATENCY_MS 1.5
static UInt32 out_safety_frames(void) {
    return (UInt32)(DP_OUT_SAFETY_MS * g_sr / 1000.0 + 0.5);
}
/* The mixer's playback reserve, in samples: what is sent is kept this far ahead of what the mixer captured
   (dp_packet_frames). On the SL 2, with none, its playback ran dry by one sample in a stream's first seconds, and played a
   sample of silence, when another box streamed on the same USB bus: its packets go first, so the SL 2's arrive later. Beside
   an SL 4 at 48 kHz that was 13 streams of 15 with none, and 0 of 30 with two [measured on the SL 2]. The mixers balance
   playback the same way, from the same code, at 48 kHz [read]. Their FX2 holds two packets of playback (EP6CFG 0x9A: iso
   OUT, double-buffered, every model's [read]), as the SL 2's is thought to [inferred there], and two samples is a third of
   one. Each sample plays this much later, so it is in the latency reported. */
#define DP_RESERVE 2
static UInt32 out_latency_frames(void) {
    return (UInt32)(DP_OUT_LATENCY_MS * g_sr / 1000.0 + 0.5) + DP_RESERVE;
}
/* The rest of the round trip, in the mixer (codecs, DSP, FX2), reported so that a client's total
   (device and stream latency, both ways) matches the round trip measured through a loopback cable
   (rtlat), slightly over rather than under: IN_DEVICE_LATENCY_FRAMES as the input's device latency and
   OUT_STREAM_LATENCY_MS as the output stream's latency. Part of it is fixed in time rather than in
   frames, so the output stream's share is in milliseconds. These are the SL 4's figures, until they are
   measured on a mixer: [measured: an SL 4 with firmware 1.02, on its USB port B, connected directly to
   an Apple Silicon Mac, rtlat through a loopback cable, debug build] the latency the HAL's timestamps
   don't account for is 130 frames at 48 kHz. The total reported here is 74 + 32 + 29 = 135 frames (2.81 ms):
   out_latency_frames() adds DP_RESERVE (2) to DP_OUT_LATENCY_MS's 72. */
#define IN_DEVICE_LATENCY_FRAMES 32
#define OUT_STREAM_LATENCY_MS    0.6
static UInt32 out_stream_latency_frames(void) {
    return (UInt32)(OUT_STREAM_LATENCY_MS * g_sr / 1000.0 + 0.5);
}
static _Atomic uint64_t g_total_cap_frames = 0;
static _Atomic uint64_t g_total_play_frames = 0;

static double nominal_tpf(void) {
    return ((1e9 / g_sr) * (double)g_tb.denom) / (double)g_tb.numer;
}

/* Read the timeline consistently. Bounded, because the HAL's IO thread reads it: if the writer is
   preempted mid-update, after 64 tries use the last copy any reader got rather than spin. (That
   copy is a plain static, not thread-local: thread-local storage in a loaded bundle can allocate
   on first use, which the real-time IO thread must not do. A torn fallback is harmless: it is
   only used in that rare case, and the line it describes moves by a fraction of a frame.) */
static _Atomic uint64_t g_clk_last_h;
static _Atomic double   g_clk_last_s, g_clk_last_tpf;
static void clk_get(uint64_t *host, double *sample, double *tpf) {
    for (int i = 0; i < 64; i++) {
        uint32_t s1 = atomic_load_explicit(&g_clk_seq, memory_order_acquire);
        uint64_t h = g_clk_host; double s = g_clk_sample, t = g_clk_tpf;
        atomic_thread_fence(memory_order_acquire);
        uint32_t s2 = atomic_load_explicit(&g_clk_seq, memory_order_relaxed);
        if (!(s1 & 1) && s1 == s2) {
            *host = h; *sample = s; *tpf = t;
            atomic_store_explicit(&g_clk_last_h, h, memory_order_relaxed);
            atomic_store_explicit(&g_clk_last_s, s, memory_order_relaxed);
            atomic_store_explicit(&g_clk_last_tpf, t, memory_order_relaxed);
            return;
        }
    }
    *host = atomic_load_explicit(&g_clk_last_h, memory_order_relaxed);
    *sample = atomic_load_explicit(&g_clk_last_s, memory_order_relaxed);
    double t = atomic_load_explicit(&g_clk_last_tpf, memory_order_relaxed);
    *tpf = t > 0 ? t : nominal_tpf();
}

/* The latest period boundary at time t on the line (host, sample, tpf), and its host time; *zs, *zh are left as they
   are if it isn't later than the one they hold. */
static void zts_advance(uint64_t t, uint64_t host, double sample, double tpf, double *zs, uint64_t *zh) {
    double p = floor((sample + ((double)t - (double)host) / tpf) / ZTS_PERIOD_FRAMES) * ZTS_PERIOD_FRAMES;
    if (p <= *zs) return;
    *zs = p;
    *zh = (uint64_t)((double)host + (p - sample) * tpf);
}
/* Change the line; restart: a new timeline, whose first boundary is its sample 0. */
static void clk_set(uint64_t host, double sample, double tpf, bool restart) {
    atomic_fetch_add_explicit(&g_clk_seq, 1, memory_order_acq_rel);   /* odd: update in progress */
    atomic_thread_fence(memory_order_release);
    if (restart) { g_zts_sample = 0; g_zts_host = host; }
    else zts_advance(mach_absolute_time(), g_clk_host, g_clk_sample, g_clk_tpf, &g_zts_sample, &g_zts_host);
    g_clk_host = host; g_clk_sample = sample; g_clk_tpf = tpf;
    atomic_fetch_add_explicit(&g_clk_seq, 1, memory_order_release);   /* even: consistent again */
}

/* The latest period boundary and its host time, for GetZeroTimeStamp. Bounded like clk_get: after 64 tries, the last
   answer, which is still a right one. */
static _Atomic double   g_zts_last_s;   /* clk_zero's last answer, for when it gives up on the lock */
static _Atomic uint64_t g_zts_last_h;
static void clk_zero(double *sample, uint64_t *host) {
    for (int i = 0; i < 64; i++) {
        uint32_t s1 = atomic_load_explicit(&g_clk_seq, memory_order_acquire);
        uint64_t h = g_clk_host, zh = g_zts_host; double s = g_clk_sample, t = g_clk_tpf, zs = g_zts_sample;
        /* The time is read inside the checked section: a clk_set that takes its own time after this one changes
           g_clk_seq first, so this try is retried, and a boundary never gets the old line's host time and then the
           new one's (entry 14). */
        uint64_t now = mach_absolute_time();
        atomic_thread_fence(memory_order_acquire);
        if ((s1 & 1) || atomic_load_explicit(&g_clk_seq, memory_order_relaxed) != s1) continue;
        zts_advance(now, h, s, t, &zs, &zh);
        atomic_store_explicit(&g_zts_last_s, zs, memory_order_relaxed);
        atomic_store_explicit(&g_zts_last_h, zh, memory_order_relaxed);
        *sample = zs; *host = zh;
        return;
    }
    *sample = atomic_load_explicit(&g_zts_last_s, memory_order_relaxed);
    *host = atomic_load_explicit(&g_zts_last_h, memory_order_relaxed);
}

/* Start a new timeline: sample 0 is now, at the nominal rate. */
static void clk_reset(void) {
    uint64_t now = mach_absolute_time();
    clk_set(now, 0, nominal_tpf(), true);
    atomic_store_explicit(&g_zts_last_s, 0, memory_order_relaxed);   /* no answer from the timeline before */
    atomic_store_explicit(&g_zts_last_h, now, memory_order_relaxed);
}

/* Timeline position (in samples) at host time t. */
static double clk_sample_at(uint64_t t) {
    uint64_t h; double s, tpf;
    clk_get(&h, &s, &tpf);
    return s + ((double)t - (double)h) / tpf;
}

/* IOUSBHost state */
static dispatch_queue_t    g_q;
static IOUSBHostDevice    *g_dev;
static IOUSBHostInterface *g_play, *g_cap, *g_hid;
static IOUSBHostPipe      *g_ppipe, *g_cpipe, *g_hpipe_in, *g_hpipe_out;

/* Each isochronous transfer's transaction list sits in its own 256-byte block, aligned to 256 bytes,
   so no list crosses a memory page (256 divides every page size). macOS's XHCI driver can panic the
   Mac writing a completion into the part of a list that is on the next page
   (AppleUSBXHCIIsochronousRequest::update, macOS 27.0.1): see the bug catalogue, entry 11.
   tools/check-txlists.sh checks the built binary.
   Apple recommends allocating isochronous transaction lists with dataWithCapacity:options: and
   IOUSBHostObjectDataOptionsKernelUserShared (IOUSBHostDefinitions.h), which exists from macOS 26.4. The
   aligned static lists, checked by the build, already keep every list within a page on every macOS
   the driver supports (12 and later), so the driver doesn't depend on it (the SL 4's issue #7). */
#define TX_LIST_BYTES 256
typedef struct {
    IOUSBHostIsochronousTransaction t[TX_LIST_BYTES / sizeof(IOUSBHostIsochronousTransaction)];
} __attribute__((aligned(TX_LIST_BYTES))) TxList;
_Static_assert(sizeof(TxList) == TX_LIST_BYTES, "a transaction list is one aligned block");
_Static_assert(PLAY_PKTS <= sizeof(((TxList *)0)->t) / sizeof(IOUSBHostIsochronousTransaction) &&
               CAP_PKTS <= sizeof(((TxList *)0)->t) / sizeof(IOUSBHostIsochronousTransaction),
               "a transfer's transactions fit in one block");

/* Isoch transfer pools */
typedef struct {
    NSMutableData *buf;                    /* from the capture interface's ioDataWithCapacity:, per stream (cap_alloc) */
    IOUSBHostIsochronousTransaction *tx;   /* g_cap_tx[i].t */
} IsoXfer;
static IsoXfer g_cap_xf[CAP_NXF];
static TxList g_cap_tx[CAP_NXF];           /* the capture transfers' transaction lists */
static uint64_t g_cap_xf_frame[CAP_NXF];   /* USB frame each capture transfer was scheduled for */
static uint64_t g_cap_frame = 0;

/* HID state. The interrupt pipes' buffers come from the HID interface's ioDataWithCapacity:, for as
   long as the mixer is open (usb_ensure_hid to usb_close_all). */
static NSMutableData *g_hbuf_in;     /* the one read kept queued (hid_read) */
static NSMutableData *g_hbuf_out;    /* each command's report (hid_cmd, under g_hout_mtx) */
static _Atomic uint32_t g_seq = 1;   /* the tag of the next HID command (hid_cmd) */
static dispatch_semaphore_t g_hid_sem;
/* The command hid_cmd is waiting for a reply to (g_hid_mtx serialises commands; hid_read on g_q
   fills the reply and signals g_hid_sem) */
static _Atomic bool g_waiting = false;
static uint8_t  g_wait_cmd = 0;
static uint32_t g_wait_seq = 0;
/* Guards the hand-off of a reply: hid_read matches, copies and signals under it, and hid_cmd sets
   up and gives up its wait under it, so a reply matched to one command can't be signalled after the
   next one has started waiting. */
static pthread_mutex_t g_reply_mtx = PTHREAD_MUTEX_INITIALIZER;
static uint8_t  g_reply_buf[HID_REPORT_LEN];
static SixtyStatusPacket g_st;
/* g_st's box-state fields are written from the USB queue (reports), the hot-plug queue and client
   threads: each write, and the copy 'sixs' returns, is made under g_st_lock, so a client never gets
   a packet mixed from two updates. Held only for the copy, never across a HID command. */
static os_unfair_lock g_st_lock = OS_UNFAIR_LOCK_INIT;
#define ST_LOCK()   os_unfair_lock_lock(&g_st_lock)
#define ST_UNLOCK() os_unfair_lock_unlock(&g_st_lock)


/* Reports for clients (see unsol_push) */
#define UNSOL_Q_MAX   256
#define UNSOL_READERS 16
typedef struct { bool used; pid_t pid; uint64_t cursor; uint64_t last; } UnsolReader;
static uint8_t  g_unsol_q[UNSOL_Q_MAX][HID_REPORT_LEN];
static uint64_t g_unsol_w = 0;
static UnsolReader g_unsol_readers[UNSOL_READERS];

/* 'sixh': the last reply for each client process, returned (once) by its next read */
#define HID_CLIENTS 16
typedef struct { bool used, pending; pid_t pid; uint8_t reply[HID_REPORT_LEN]; uint64_t last; } HidClientReply;
static HidClientReply g_hid_replies[HID_CLIENTS];

/* IOKit Hotplug watcher */
static IONotificationPortRef g_notify_port = NULL;
static io_iterator_t g_added_iter = 0;
static io_iterator_t g_removed_iter = 0;

/* Reports for clients ('sixq'): the box's unsolicited reports, kept in a ring with a running count. Every client process reading 'sixq' has its own read position,
   so each one gets every report (as Rane's driver delivers each report to every client); a client
   that falls more than UNSOL_Q_MAX behind skips to the oldest still kept. */
static void unsol_notify(void);
static void unsol_push(const uint8_t pkt[HID_REPORT_LEN]) {
    pthread_mutex_lock(&g_unsol_mtx);
    memcpy(g_unsol_q[g_unsol_w % UNSOL_Q_MAX], pkt, HID_REPORT_LEN);
    g_unsol_w++;
    pthread_mutex_unlock(&g_unsol_mtx);
    unsol_notify();
}

/* Tell the HAL that 'sixq' has new reports, so a client listening to it (the MIDI driver, which passes
   the mixer's controls on as they move) reads them at once instead of at its next poll. Reports come
   in on the USB queue (hid_read), which also runs the audio completions, so the notification is sent
   from a queue of its own, and a burst of reports shares one: a notification already on its way
   covers every report queued before it is sent, because the flag is cleared before the HAL is told. */
static dispatch_queue_t g_unsol_notify_q;   /* created in SIXTY_Initialize */
static _Atomic bool g_unsol_notify_pending;
static void unsol_notify(void) {
    if (!g_host || !g_unsol_notify_q) return;
    if (atomic_exchange(&g_unsol_notify_pending, true)) return;
    dispatch_async(g_unsol_notify_q, ^{
        atomic_store(&g_unsol_notify_pending, false);
        AudioObjectPropertyAddress a = { kSixtyPropUnsolQueue, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
        g_host->PropertiesChanged(g_host, kObjDevice, 1, &a);
    });
}

/* The read position of client process pid (registered at its first read, from now on). */
static uint64_t *unsol_cursor(pid_t pid) {
    int oldest = 0;
    for (int i = 0; i < UNSOL_READERS; i++) {
        if (g_unsol_readers[i].pid == pid && g_unsol_readers[i].used) {
            g_unsol_readers[i].last = mach_absolute_time();
            return &g_unsol_readers[i].cursor;
        }
        if (!g_unsol_readers[i].used || g_unsol_readers[i].last < g_unsol_readers[oldest].last) oldest = i;
    }
    g_unsol_readers[oldest] = (UnsolReader){ .used = true, .pid = pid, .cursor = g_unsol_w, .last = mach_absolute_time() };
    return &g_unsol_readers[oldest].cursor;
}

/* A reply that says the box did not do the command: 0xFF it doesn't have it, 0xFE its main processor
   refused the arguments, 0xFD its firmware updater is busy with the other USB port's update. */
static bool reply_refused(uint8_t op) { return op >= 0xFD; }

/* ============================================================================
 * USB & HID Engine
 * ============================================================================ */

/* The types of the mixer's own reports that the driver doesn't know, seen since the HID pipe opened. Each is logged once
   a connection, so a mixer that reports something new is found in its owner's diagnostic or test kit results. Its MIDI
   isn't checked: every control is a message, and no list of a model's is known to be whole. Set in hid_read's
   completions; cleared by usb_ensure_hid before it queues the new pipe's first read. */
static uint32_t g_unknown_reports[8];
static bool first_seen(uint32_t seen[8], uint8_t v) {
    uint32_t bit = 1u << (v & 31), was = seen[v >> 5];
    seen[v >> 5] = was | bit;
    return !(was & bit);
}

/* An unsolicited report from the box: note what it says about the box, and queue it for clients. */
static void hid_report(const uint8_t b[HID_REPORT_LEN]) {
    if (b[0] == SIXTY_REPORT_HIDI) {
        /* The mixer's MIDI-style messages, [5] bytes long: for clients only. */
        unsol_push(b);
    } else if (b[0] == SIXTY_REPORT_OTHER_GONE || b[0] == SIXTY_REPORT_OTHER_CAME) {
        /* A computer on the box's other USB port went away or connected: [5] is that port's
           index (0 = A, 1 = B). */
        ST_LOCK(); g_st.port_b = b[0] == SIXTY_REPORT_OTHER_CAME ? (b[5] ? 2 : 1) : 0; ST_UNLOCK();
        unsol_push(b);
    } else if (b[0] == SIXTY_REPORT_BRIDGE) {
        /* A packet from the computer on the other port, for this computer's clients. */
        unsol_push(b);
    } else if (b[1] == 0x1C && b[2] == 0xC5 && b[3] == 0x00) {
        /* A report of the mixer's own (1C C5 00 where a reply has its tag) of a type not known here: not for clients. */
        if (first_seen(g_unknown_reports, b[0]))
            LOG("The mixer sent a report of a type the driver doesn't know: 0x%02x (%02x %02x %02x %02x %02x %02x "
                "%02x %02x, not passed on; logged once a connection)",
                b[0], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12]);
    }
    /* Anything else is a reply that came after hid_cmd gave up: not for clients. */
}

/* Keep one read queued on the HID IN pipe (runs on g_q). Each report is either the reply hid_cmd
   is waiting for, or an unsolicited report from the box (hid_report). */
static void hid_read(void);
static IOReturn g_hid_read_err;   /* the last HID read error logged, so a repeating one logs once (logging only) */
/* Queue the next read after ms, if the pipe is still the one it was for (not closed or replaced). */
static void hid_read_later(IOUSBHostPipe *pipe, int ms) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC), g_q, ^{
        if (g_hpipe_in == pipe) hid_read();
    });
}
static void hid_read(void) {
    if (!g_hpipe_in || !g_hbuf_in) return;
    IOUSBHostPipe *pipe = g_hpipe_in;
    NSError *e = nil;
    BOOL queued = [pipe enqueueIORequestWithData:g_hbuf_in completionTimeout:0 error:&e completionHandler:^(IOReturn s, NSUInteger n) {
        /* Nothing more for a pipe that was aborted or released (the mixer is closing): g_hbuf_in is then gone, or the next
           connection's. Checked before anything is read, as a pipe whose abort threw (usb_fault) can still complete a read. */
        if (s == kIOReturnAborted || g_hpipe_in != pipe) return;
        if (s == kIOReturnSuccess && n > 0) {
            /* The report's command byte [0] and its tag [1..4]. */
            const uint8_t *b = g_hbuf_in.bytes;
            uint32_t rseq = 0;
            memcpy(&rseq, b + 1, 4);

            /* The awaited reply: its command (or a refusal) with its tag. (The mixer's own reports carry
               1C C5 00 and a product ID in place of a tag, whatever the model, and the driver's tags count
               up from 1, so a report can't look like a reply.) */
            pthread_mutex_lock(&g_reply_mtx);
            bool reply = atomic_load(&g_waiting) && rseq == g_wait_seq &&
                         (b[0] == g_wait_cmd || reply_refused(b[0]));
            if (reply) {
                /* Hand it to hid_cmd and wake it. */
                memcpy(g_reply_buf, b, HID_REPORT_LEN);
                atomic_store(&g_waiting, false);
                dispatch_semaphore_signal(g_hid_sem);
            }
            pthread_mutex_unlock(&g_reply_mtx);

            /* An unsolicited report. */
            if (!reply) hid_report(b);
        }
        /* Queue the next read. After an error, clear the endpoint's halt and wait a little first, so a pipe that keeps
           failing doesn't spin on g_q, which also runs the audio completions. */
        if (s == kIOReturnSuccess) { g_hid_read_err = kIOReturnSuccess; hid_read(); return; }
        if (s != g_hid_read_err) LOG("HID read failed (0x%x): clearing the endpoint and reading again", s);
        g_hid_read_err = s;
        [pipe clearStallWithError:nil];
        hid_read_later(pipe, 10);
    }];
    /* Not queued: try again shortly, rather than leave the box's replies and reports unread. */
    if (!queued) {
        if (g_hid_read_err != kIOReturnNotReady)
            LOG("HID read could not be queued (%{public}@): trying again", e.localizedDescription);
        g_hid_read_err = kIOReturnNotReady;   /* marks "not queued", so a lasting refusal logs once */
        hid_read_later(pipe, 100);
    }
}

/* Send a command and wait up to 150 ms for its reply (the box's main processor takes a few ms per
   command). Every command gets one except
   SIXTY_CMD_NO_REPLY. The driver always tags the request with its own sequence number (so a reply can
   never be confused with another's); client_tag, if given, is put back into
   the reply returned. True if the box answered and accepted the command; reply_out then holds the
   reply, and holds the refusal (0xFF, 0xFE, 0xFD) if it refused it. */
static bool hid_cmd(uint8_t cmd, const uint8_t *pl, size_t plen, uint8_t *reply_out, const uint8_t *client_tag) {
#if SIXTY_DEBUG
    /* The simulator answers in place of the HID pipe. */
    if (sim_on()) return sim_hid_cmd(cmd, pl, plen, reply_out, client_tag);
#endif
    if (!g_hpipe_out || !g_hid_sem) return false;
    /* One command at a time; clear any signal left by a reply to an earlier, abandoned command. */
    pthread_mutex_lock(&g_hid_mtx);
    while (dispatch_semaphore_wait(g_hid_sem, DISPATCH_TIME_NOW) == 0) {}   /* drop a late signal */

    /* Build the request. */
    uint8_t buf[HID_REPORT_LEN] = {0};
    buf[0] = cmd;
    uint32_t seq = g_seq++;
    memcpy(buf + 1, &seq, 4);
    if (pl && plen > 0) memcpy(buf + 5, pl, plen > HID_MAX_ARGS ? HID_MAX_ARGS : plen);
    bool wait = cmd != SIXTY_CMD_NO_REPLY;
    pthread_mutex_lock(&g_reply_mtx);
    g_wait_cmd = cmd;
    g_wait_seq = seq;
    atomic_store(&g_waiting, wait);
    pthread_mutex_unlock(&g_reply_mtx);

    /* Send it, through the OUT buffer (g_hout_mtx: one write at a time, and not while the pipe and its
       buffer are released). */
    NSUInteger sent = 0;
    NSError *e = nil;
    BOOL ok = NO;
    pthread_mutex_lock(&g_hout_mtx);
    if (g_hpipe_out && g_hbuf_out) {
        memcpy(g_hbuf_out.mutableBytes, buf, HID_REPORT_LEN);
        @try {   /* the locks held here, and the caller's g_mutex, must be let go whatever happens */
            ok = [g_hpipe_out sendIORequestWithData:g_hbuf_out bytesTransferred:&sent completionTimeout:0 error:&e];
        } @catch (NSException *x) {
            LOG_ERR("USB: sending command 0x%02x threw %{public}@: %{public}@", cmd, x.name, x.reason);
        }
    }
    pthread_mutex_unlock(&g_hout_mtx);
    if (!ok) {
        pthread_mutex_lock(&g_reply_mtx);
        atomic_store(&g_waiting, false);
        pthread_mutex_unlock(&g_reply_mtx);
        pthread_mutex_unlock(&g_hid_mtx);
        return false;
    }

    /* Wait for the reply. */
    bool accepted = true;
    if (wait) {
        bool got = dispatch_semaphore_wait(g_hid_sem, dispatch_time(DISPATCH_TIME_NOW, 150 * NSEC_PER_MSEC)) == 0;
        if (!got) {
            /* No reply in time: stop waiting, so hid_read doesn't take a late one as the answer,
               unless it handed one over as the wait ran out (then take it). */
            pthread_mutex_lock(&g_reply_mtx);
            if (atomic_load(&g_waiting)) atomic_store(&g_waiting, false);
            else got = dispatch_semaphore_wait(g_hid_sem, DISPATCH_TIME_NOW) == 0;
            pthread_mutex_unlock(&g_reply_mtx);
        }
        if (got) {
            if (reply_out) memcpy(reply_out, g_reply_buf, HID_REPORT_LEN);
            accepted = !reply_refused(g_reply_buf[0]);
        } else {
            accepted = false;
            if (reply_out) memset(reply_out, 0, HID_REPORT_LEN);
        }
    } else if (reply_out) {
        /* A command the box never answers: report a reply of its own command and tag. */
        memset(reply_out, 0, HID_REPORT_LEN);
        reply_out[0] = cmd;
        memcpy(reply_out + 1, &seq, 4);
    }
    /* Give a client its own tag back in place of the driver's. */
    if (reply_out && client_tag) memcpy(reply_out + 1, client_tag, 4);
    pthread_mutex_unlock(&g_hid_mtx);
    return accepted;
}

/* The mixer's reports (Hidi 0x40, port 0x46/0x49 and bridge 0x43, queued for clients by hid_read) come
   only once 0x36 has enabled them. The box clears the enable at every connect, and drops reports
   raised while it is off. Enable them, and only that: no state dump is asked for (c.f. the SL 4's
   request_state, which also asks for one, for its decks' thru, which the mixers don't have). */
static void reports_on(void) {
    uint8_t enable[1] = { 1 };   /* exactly 1: the box takes any other value as "off" */
    hid_cmd(SIXTY_CMD_REPORTS, enable, 1, NULL, NULL);
}

static void refresh_hw_status(void) {
    /* Firmware version via HID command 0x01, as Rane's SixtyApi reads it (reply[5] = major, reply[6] =
       minor, 01 02 = 1.02, a 32-bit build stamp at reply[7..10]). bcdDevice is only a mode marker
       (0x0100 = running firmware, 0x9900 = the firmware updater), not the version. */
    uint8_t r[64];
    uint8_t maj = 0, min = 0;   /* 0.00, not the previous box's, if this one doesn't answer */
    for (int attempt = 0; attempt < 2; attempt++) {   /* the box may still be starting up */
        if (hid_cmd(SIXTY_CMD_VERSION, NULL, 0, r, NULL)) {
            maj = r[5];
            min = r[6];
            break;
        }
    }
    ST_LOCK();
    g_st.version_maj = maj; g_st.version_min = min;
    g_st.port_a = g_st.port_b = 0;
    g_st.usb_link = 0;
    ST_UNLOCK();
    /* USB speed (0x0a: 1 = full speed, 2 = high speed). At full speed the box offers only its HID
       interface, so there is no audio: say so, as the only other sign is a failed stream start. */
    if (hid_cmd(SIXTY_CMD_PORT_SPEED, NULL, 0, r, NULL)) {
        ST_LOCK(); g_st.usb_link = r[5]; ST_UNLOCK();
        if (r[5] == 1)
            LOG("The mixer is on a full-speed (USB 1.1) link: no audio. Connect it to a USB 2.0 high-speed port.");
    }
    /* Serial from the USB iSerialNumber string. It is the same on every mixer, of every model
       ("RH.01.00" [read]): the mixer has no command that gives a per-unit serial. */
    CFTypeRef ser = IORegistryEntryCreateCFProperty(g_dev.ioService, CFSTR("USB Serial Number"), kCFAllocatorDefault, 0);
    if (ser) {
        char sb[sizeof g_st.serial] = {0};
        if (CFGetTypeID(ser) == CFStringGetTypeID() && CFStringGetCString((CFStringRef)ser, sb, sizeof sb, kCFStringEncodingUTF8)) {
            ST_LOCK(); memcpy(g_st.serial, sb, sizeof sb); ST_UNLOCK();
        }
        CFRelease(ser);
    }
    /* Which of the box's two USB ports this Mac is on, and whether a computer is on the other (0x45:
       [5] this port's index, 0 = A, 1 = B; [6] 1 if the other port is connected). Numbered 1 = A,
       2 = B in the status, as Rane's SixtyApi numbers them. */
    if (hid_cmd(SIXTY_CMD_PORT_STATUS, NULL, 0, r, NULL)) {
        uint8_t me = r[5] ? 2 : 1;
        ST_LOCK(); g_st.port_a = me; g_st.port_b = r[6] ? (uint8_t)(3 - me) : 0; ST_UNLOCK();
    }
    /* The reports. */
    reports_on();
}

static IOUSBHostPipe *copy_isoch_pipe(IOUSBHostInterface *intf, uint8_t dir, uint8_t fallback1, uint8_t fallback2) {
    const IOUSBConfigurationDescriptor *cfg = intf.configurationDescriptor;
    const IOUSBInterfaceDescriptor *ifd = intf.interfaceDescriptor;
    /* The first isochronous endpoint in direction dir that the interface's descriptors list. */
    if (cfg && ifd) {
        const IOUSBEndpointDescriptor *ep = NULL;
        while ((ep = IOUSBGetNextEndpointDescriptor(cfg, ifd, (const IOUSBDescriptorHeader *)ep)) != NULL) {
            if (IOUSBGetEndpointDirection(ep) == dir && IOUSBGetEndpointType(ep) == kIOUSBEndpointTypeIsochronous) {
                NSError *e = nil;
                IOUSBHostPipe *p = [intf copyPipeWithAddress:ep->bEndpointAddress error:&e];
                if (p) return p;
            }
        }
    }
    /* Otherwise the given endpoint addresses, in order. */
    NSError *e = nil;
    IOUSBHostPipe *p = [intf copyPipeWithAddress:fallback1 error:&e];
    if (p) return p;
    return [intf copyPipeWithAddress:fallback2 error:&e];
}

/* ============================================================================
 * Timeline clock: following the box's clock (clk_first_capture, clk_track)
 * ============================================================================ */

/* First capture of a stream: note when it arrived, and where on the HAL's timeline it belongs. */
static void clk_first_capture(uint64_t hw_time) {
    /* Its bus time (now, if there is none) and the timeline position at that time. */
    uint64_t now = (hw_time > 0) ? hw_time : mach_absolute_time();
    double pos = clk_sample_at(now);
    /* The box's rate is measured from here; captured frames go into the ring from pos on. */
    g_rate_anchor = now;
    g_cap_base = pos > 0 ? (uint64_t)pos : 0;
    g_clk_last_fix = 0;
}

/* A capture transfer delivered `frames` frames, the first of which (captured-frame number
   count_before) arrived at host time ts. Keep the timeline on the box's clock (see g_clk_*). */
static void clk_track(uint64_t count_before, int frames, uint64_t ts) {
    /* Count the frames; correct the line only every CLK_FIX_FRAMES of them. */
    atomic_fetch_add_explicit(&g_total_cap_frames, frames, memory_order_relaxed);
    if (!frames || !ts || count_before - g_clk_last_fix < CLK_FIX_FRAMES) return;
    g_clk_last_fix = count_before;

    /* Where the line is at ts, and how far that is from where the box's frame count puts it. */
    uint64_t h; double s, tpf;
    clk_get(&h, &s, &tpf);
    if (ts <= h) return;
    double here = s + (double)(ts - h) / tpf;                     /* timeline position at ts */
    double err  = (double)(g_cap_base + count_before) - here;     /* > 0: timeline behind the box */

    /* The box's average rate since the first capture (nominal until there are enough frames to
       measure it), plus the correction that removes err over CLK_CORR_S. */
    double nom_rate = 1.0 / nominal_tpf();                         /* frames per host tick */
    double elapsed  = (double)(ts - g_rate_anchor);
    double rate = (count_before >= 8 * CLK_FIX_FRAMES && elapsed > 0) ? (double)count_before / elapsed : nom_rate;
    double ticks_per_s = 1e9 * (double)g_tb.denom / (double)g_tb.numer;
    rate += err / (CLK_CORR_S * ticks_per_s);

    /* Keep it within 0.5% of nominal, and re-anchor the line where it is now at that rate. */
    if (rate > nom_rate * 1.005) rate = nom_rate * 1.005;
    if (rate < nom_rate * 0.995) rate = nom_rate * 0.995;
    clk_set(ts, here, 1.0 / rate, false);

#if SIXTY_DEBUG
    static uint32_t dbg_n;
    if (++dbg_n % 40 == 0)
        DBG_LOG("DBG clk: phase error %.1f frames (%.3f ms), rate %.1f ppm vs nominal",
            err, 1000.0 * err / g_sr, (rate / nom_rate - 1.0) * 1e6);
#endif
}



/* ============================================================================
 * Deep-schedule playback
 *
 * USB completions can be delivered 5-30 ms late (the delay is in the USB stack, before any
 * thread is woken, so no thread priority fixes it). So rather than filling each playback
 * transfer when an earlier one completes, DP_SLOTS 1 ms transfers are kept queued ahead,
 * zero-filled, and the HAL's IO thread (WriteMix) writes each sample straight into the queued
 * transfer that will carry it, shortly before that transfer starts. This works because the
 * controller reads a transfer's buffer when the transfer starts: audio written into a queued
 * ioDataWithCapacity: buffer before then is what gets sent. Completions only queue new transfers
 * at the far end of the schedule, so a stall in completion delivery does not interrupt the audio
 * unless it outlasts the queue: about 250 ms at small IO buffers (the 256 ms queued, less how far
 * ahead the HAL writes: about two IO buffers plus the safety offset).
 *
 * Each queued USB frame carries a contiguous run of HAL timeline positions, published in
 * g_dp_sched (indexed by frame number) for the IO thread to look up. When the schedule is
 * anchored (dp_anchor), its first frame carries the position DP_OUT_LATENCY_MS before that
 * frame's start time; because the packet sizes follow the box's clock, every sample then plays
 * DP_OUT_LATENCY_MS after its timeline position. The HAL writes each sample DP_OUT_SAFETY_MS
 * ahead of "now". Together (3.5 ms) they cover the up-to-1 ms span of positions within a frame
 * plus DP_WRITE_GUARD_FRAMES (1 ms), leaving 1.5 ms of margin for a late IO thread.
 *
 * Packet sizes are fixed when a transfer is queued, ~DP_SLOTS ms before it plays, so they cannot
 * be copied from the matching capture packets (implicit feedback). They are predicted from the
 * box's measured rate and steered (dp_track_capture) so that the frames sent through each USB
 * frame track the frames the box captured through it. A frame whose enqueue is refused is not
 * sent: its positions move to the next frame (the audio stays continuous) and it does not count
 * as sent, so the steering makes up the frames the box missed.
 * ============================================================================ */
#define DP_SLOTS       256         /* transfers kept queued: 256 ms, covering how far ahead the HAL writes (~2 IO buffers
                                      + safety) and completion stalls up to about 250 ms [measured on the SL 2: a stall
                                      that empties the schedule leaves a dropout, and Serato in REL plays late by the
                                      frames lost, for good (its #59, entry 100)]. On EHCI too [measured on the SL 2: a
                                      2010 MacBook Air took 256] */
#define DP_FAR         128         /* a playback request refused for a frame further ahead than this was too far ahead */
#define DP_SCHED_N     1024        /* schedule ring entries: power of two, >= 2 x (DP_SLOTS + HAL lead) */
#define DP_START_LEAD  8           /* (re)anchor this many frames ahead of the bus (a transfer only
                                      4 frames ahead can be refused: 0xe00002ee) */
#define DP_DRY_LEAD    4           /* the schedule counts as run dry when it reaches less than this far ahead */
#define DP_CORR_S      1.0         /* sent-vs-captured frame difference is removed over this many seconds */
#define DP_WRITE_GUARD_FRAMES 1.0  /* a frame is written only if it starts at least this many USB frames
                                      (1 ms each) from now */
#define DP_TRIES       4           /* enqueue attempts per call before retrying the slot later */

typedef struct {
    _Atomic uint64_t frame;        /* USB frame this entry describes, 0 = none (seqlock tag) */
    uint64_t first;                /* timeline position of the frame's first sample */
    uint64_t sent_cum;             /* frames queued from the anchor through this frame */
    uint16_t off[PLAY_PKTS + 1];   /* sample offset of each packet in the frame; [PLAY_PKTS] = total */
    uint8_t *buf;                  /* the frame's transfer buffer */
} DPEntry;

/* Shared with WriteMix (the HAL's IO thread): the schedule ring (a seqlock per entry), the
   transfer buffers it points into, and atomics. Allocated and released by usb_open_all /
   usb_release_audio, written by dp_submit on g_q. */
static DPEntry        g_dp_sched[DP_SCHED_N];
static NSMutableData *g_dp_data[DP_SLOTS];
static uint8_t       *g_dp_ptr[DP_SLOTS];
static _Atomic bool     g_dp_active;          /* WriteMix writes into the schedule */
static _Atomic int      g_dp_writers;         /* WriteMix calls currently inside dp_write */
static _Atomic uint64_t g_dp_x0, g_dp_F0;     /* current anchor: first position / frame */
static _Atomic uint64_t g_dp_newest;          /* newest published frame: where WriteMix starts looking */

/* The schedule's bookkeeping, used only on g_q (reset by usb_open_all before capture starts). */
static TxList   g_dp_tx[DP_SLOTS];            /* each slot's transaction list (TxList: one aligned block) */
static int      g_dp_slots = DP_SLOTS;        /* this stream's slots: DP_SLOTS, or a debug hook's (dp_alloc) */
static bool     g_dp_far_logged;              /* a slot left out as too far ahead was logged this stream (g_q) */
static bool     g_dp_started;
static uint64_t g_dp_next_frame, g_dp_next_pos, g_dp_sent_cum, g_dp_in_cum;
static double   g_dp_acc, g_dp_err;
static int      g_dp_reserve, g_dp_reserve_left;   /* this stream's reserve (DP_RESERVE), and how much of it its first packets still carry */

/* The USB frame clock: microframe g_dp_ref_uframe is associated with host time g_dp_ref_time.
   Written by dp_ref_refresh (g_q, or usb_open_all before streaming), read on any thread through
   dp_ref_get (seqlock).

   Where that pair comes from depends on the macOS:
   - macOS 26 and later: currentMicroframeWithTime:, which gives both.
   - macOS 12 to 15 don't have that call. frameNumberWithTime: gives the 1 ms frame's number, and the time of the
     call, not of the frame's start: anywhere in the frame, so up to 1 ms out. So the driver asks until the number
     changes (fn_edge): the new frame started between the last two calls. That is as exact as a call is short, and
     everything that uses the clock works the same on both. */
static _Atomic uint32_t g_dp_ref_seq;
static uint64_t g_dp_ref_uframe, g_dp_ref_time, g_dp_last_refresh;

static double ticks_per_ms(void) {
    return 1e6 * (double)g_tb.denom / (double)g_tb.numer;
}

#if SIXTY_DEBUG
/* How long the transfers still queued when a stream's buffers were released take to complete: the host time
   of that release while any were (0 = none waiting). Set by usb_release_audio, cleared by the completion that
   brings dbg_xf_queued to 0 (it logs the time) or by the next stream's start (it logs what is left). */
static _Atomic uint64_t dbg_drain_t0;
/* A transfer completed (its handler, on g_q): one fewer queued, and the time since the release if it was the
   last one. */
static void dbg_xf_done(void) {
    if (atomic_fetch_sub(&dbg_xf_queued, 1) != 1) return;
    uint64_t t0 = atomic_exchange(&dbg_drain_t0, 0);
    if (t0) LOG("DBG stop: the last queued transfer completed %.1f ms after the release",
                (double)(mach_absolute_time() - t0) / ticks_per_ms());
}
#endif

/* Publish a pair under the seqlock (odd while it is being written). */
static void dp_ref_publish(uint64_t uf, uint64_t t) {
    uint32_t s = atomic_load_explicit(&g_dp_ref_seq, memory_order_relaxed);
    atomic_store_explicit(&g_dp_ref_seq, s + 1, memory_order_relaxed);
    atomic_thread_fence(memory_order_release);
    g_dp_ref_uframe = uf; g_dp_ref_time = t;
    atomic_store_explicit(&g_dp_ref_seq, s + 2, memory_order_release);
    g_dp_last_refresh = mach_absolute_time();
}

/* Whether this macOS has currentMicroframeWithTime:. Asked of the open device, once a connection (usb_open_hid). */
static bool g_has_microframes;

#if SIXTY_DEBUG
/* A frame start used as the reference: how tight it is, and, where the newer call exists (the older one forced by 0xF6),
   how far it is from what that says. */
static void dbg_fn_note(uint64_t uf, uint64_t t, uint64_t w) {
    double tpm = ticks_per_ms();
    dbg_fn_edges++;
    if ((double)w / tpm > dbg_fn_width_max) dbg_fn_width_max = (double)w / tpm;
    if (![g_dev respondsToSelector:@selector(currentMicroframeWithTime:error:)]) return;
    IOUSBHostTime nt = 0;
    uint64_t nuf = [g_dev currentMicroframeWithTime:&nt error:nil];
    if (!nuf || !nt) return;
    double d = fabs(((double)nt - (double)t) / tpm - ((double)nuf - (double)uf) / 8.0);
    if (d > dbg_fn_diff_max) dbg_fn_diff_max = d;
}
#endif

/* Frame starts found from the older call (macOS 12 to 15). Between two, the Mac's clock and the USB controller's drift
   apart by about 0.1 us a ms at most (100 ppm), so one every FN_EVERY_MS is plenty. */
#define FN_EVERY_MS   50.0
#define FN_OVERDUE_MS 500.0     /* none found for this long: wait for the next, up to 1 ms */
#define FN_AHEAD_MS   0.15      /* look for one only this shortly before it is due: the queue is held meanwhile. Most
                                   completions run 0.05-0.1 ms before a frame starts [measured on macOS 27] */
#define FN_WIDTH_MS   0.12      /* two calls further apart than this were interrupted: not used */
#define FN_RETRY_MS   2.0       /* an overdue one not found, or interrupted: not looked for again before this */
static uint64_t g_fn_edge_at;   /* when the last one was found, 0 = none on this stream (g_q, or usb_open_all) */
static uint64_t g_fn_tried_at;  /* when an overdue one was last looked for and not used (g_q) */

/* Ask for the frame number until it changes, for at most limit_ms: true with the new frame's first microframe, the
   time it started (halfway between the two calls it changed between) and how far apart those were. */
static bool fn_edge(double limit_ms, uint64_t *uf, uint64_t *start, uint64_t *width) {
    IOUSBHostTime t0 = 0, t1 = 0;
    uint64_t n0 = [g_dev frameNumberWithTime:&t0], end = t0 + (uint64_t)(limit_ms * ticks_per_ms());
    if (!n0 || !t0) return false;
    for (;;) {
        uint64_t n1 = [g_dev frameNumberWithTime:&t1];
        if (!n1 || t1 < t0) return false;
        if (n1 == n0 + 1) {
            *uf = 8 * n1; *width = t1 - t0; *start = t0 + *width / 2;
            return true;
        }
        if (t1 > end) return false;
        n0 = n1; t0 = t1;   /* the same frame, or more than one later (interrupted): go on from here */
    }
}

static double dp_frame_at(uint64_t t);

/* The frame clock from the older call. A stream's first reference is the tightest of three frame starts, within about
   4 ms; after that, one every FN_EVERY_MS, when a frame is about to start anyway. One that isn't found, or that
   was interrupted, leaves the reference as it is. */
static void dp_ref_from_frames(void) {
    uint64_t now = mach_absolute_time(), uf = 0, t = 0, w = 0;
    double tpm = ticks_per_ms();
    if (!g_fn_edge_at) {
        uint64_t best = UINT64_MAX, buf = 0, bt = 0;
        for (int i = 0; i < 3; i++)
            if (fn_edge(1.3, &uf, &t, &w) && w < best) { best = w; buf = uf; bt = t; }
        if (best == UINT64_MAX) return;
        DBG_LOG("DBG frame clock from frame numbers: first frame start found within %.3f ms", (double)best / tpm);
        DBG_DO(dbg_fn_note(buf, bt, best));
        dp_ref_publish(buf, bt);
        g_fn_edge_at = bt;
        return;
    }
    double since = (double)(now - g_fn_edge_at) / tpm;
    if (since < FN_EVERY_MS) return;
    double f = dp_frame_at(now), ahead = 1.0 - (f - floor(f));   /* ms to the next frame's start */
    bool overdue = since > FN_OVERDUE_MS;
    if (ahead > FN_AHEAD_MS && !overdue) return;
    /* An overdue look waits up to a frame on g_q, which also runs the audio completions: after one that failed, not again
       at every completion, but after FN_RETRY_MS. */
    if (overdue && (double)(now - g_fn_tried_at) < FN_RETRY_MS * tpm) return;
    if (!fn_edge(overdue ? 1.3 : ahead + 0.1, &uf, &t, &w)) { DBG_DO(dbg_fn_missed++); if (overdue) g_fn_tried_at = now; return; }
    if ((double)w > FN_WIDTH_MS * tpm) { DBG_DO(dbg_fn_wide++); if (overdue) g_fn_tried_at = now; return; }
    DBG_DO(dbg_fn_note(uf, t, w));
    dp_ref_publish(uf, t);
    g_fn_edge_at = t;
}

static void dp_ref_refresh(void) {
    if (!g_has_microframes) { dp_ref_from_frames(); return; }
    /* Ask the controller for the current microframe and its host time. */
    IOUSBHostTime t = 0;
    NSError *e = nil;
    uint64_t uf = [g_dev currentMicroframeWithTime:&t error:&e];
    if (!uf || !t) return;
    dp_ref_publish(uf, t);
}

/* The microframe reference, consistently. Bounded so the IO thread never spins on a preempted
   writer: after 64 tries it uses the last copy any reader got (a plain static: see clk_get). */
static _Atomic uint64_t g_dp_ref_last_uf, g_dp_ref_last_ut;
static void dp_ref_get(uint64_t *uf, uint64_t *ut) {
    for (int i = 0; i < 64; i++) {
        uint32_t s1 = atomic_load_explicit(&g_dp_ref_seq, memory_order_acquire);
        uint64_t a = g_dp_ref_uframe, b = g_dp_ref_time;
        atomic_thread_fence(memory_order_acquire);
        uint32_t s2 = atomic_load_explicit(&g_dp_ref_seq, memory_order_relaxed);
        if (!(s1 & 1) && s1 == s2) {
            *uf = a; *ut = b;
            atomic_store_explicit(&g_dp_ref_last_uf, a, memory_order_relaxed);
            atomic_store_explicit(&g_dp_ref_last_ut, b, memory_order_relaxed);
            return;
        }
    }
    *uf = atomic_load_explicit(&g_dp_ref_last_uf, memory_order_relaxed);
    *ut = atomic_load_explicit(&g_dp_ref_last_ut, memory_order_relaxed);
}

/* USB frame (1 ms, fractional) at host time t. Safe on any thread. */
static double dp_frame_at(uint64_t t) {
    uint64_t uf, ut;
    dp_ref_get(&uf, &ut);
    return ((double)uf + ((double)t - (double)ut) / (ticks_per_ms() / 8.0)) / 8.0;
}

/* Host time at which (fractional) USB frame usb_frame starts on the bus; the inverse of
   dp_frame_at. A packet k of a frame starts k / 8 frames in (a microframe is 1/8 ms). */
static uint64_t usb_frame_time(double usb_frame) {
    uint64_t uf, ut;
    dp_ref_get(&uf, &ut);
    return (uint64_t)((double)ut + (8.0 * usb_frame - (double)uf) * (ticks_per_ms() / 8.0));
}

/* Frames in the next OUT packet: the box's measured rate, steered by dp_track_capture. */
static int dp_packet_frames(void) {
    uint64_t h; double s, tpf;
    clk_get(&h, &s, &tpf);
    double rate = (ticks_per_ms() / 8.0) / tpf;   /* frames per 125 us microframe */
    /* Steer: bring the sent-vs-captured difference to the reserve over DP_CORR_S (8000 microframes a second). */
    rate -= (g_dp_err - g_dp_reserve) / (8000.0 * DP_CORR_S);
    /* Whole frames this packet, carrying the fraction to the next; within what a packet can hold. */
    g_dp_acc += rate;
    int n = (int)g_dp_acc;
    g_dp_acc -= n;
    const SixtyModel *m = sixty_model();
    if (n < 4) n = 4;
    if (n > m->pkt_out / m->frame_out) n = m->pkt_out / m->frame_out;
    /* The reserve goes into the stream's first packets, a sample each. */
    if (g_dp_reserve_left > 0 && n < m->pkt_out / m->frame_out) { n++; g_dp_reserve_left--; }
    if (g_dp_reserve_left < 0 && n > 4) { n--; g_dp_reserve_left++; }
    return n;
}

/* (Re)start the schedule at frame F: it carries the timeline position DP_OUT_LATENCY_MS before
   F's start time, and the sent-vs-captured count starts again from F. */
static void dp_anchor(uint64_t F) {
    double x0 = clk_sample_at(usb_frame_time((double)F)) - DP_OUT_LATENCY_MS * g_sr / 1000.0;
    g_dp_next_frame = F;
    g_dp_next_pos = x0 > 0 ? (uint64_t)x0 : 0;
    g_dp_sent_cum = 0; g_dp_in_cum = 0; g_dp_acc = 0;
    g_dp_reserve = DP_RESERVE;
    DBG_DO(g_dp_reserve += atomic_load(&dbg_reserve));
    g_dp_err = g_dp_reserve_left = g_dp_reserve;
    atomic_store(&g_dp_x0, g_dp_next_pos);
    atomic_store(&g_dp_F0, F);
}

static bool dp_gone(IOReturn st) {
    return st == kIOReturnNoDevice || st == kIOReturnNotAttached || st == kIOReturnNotResponding ||
           st == kIOReturnOffline;
}

#if SIXTY_DEBUG
/* Count a completed playback transfer's packets (its handler, on g_q), and those whose status isn't success.
   Nothing else in the driver shows one that the controller didn't send: the transfer still completes, its slot is
   queued again as usual, and every other counter stays clean, while the mixer has no audio for that 125 us. So a
   glitch heard in a loopback test can be matched to a packet the Mac failed to send, or not. 0 doesn't clear USB
   altogether: isochronous packets aren't acknowledged, so one damaged on the way to the mixer counts as sent. The
   first 8 in a stream are logged, with the time into the stream, to match against the glitch's. */
static void dbg_dp_count(IOReturn st, const IOUSBHostIsochronousTransaction *done, uint64_t f) {
    for (int k = 0; k < PLAY_PKTS; k++) {
        dbg_dp_pkts++;
        if (done[k].status == kIOReturnSuccess) continue;
        if (++dbg_dp_pkt_fail > 8) continue;
        DBG_LOG("DBG playback packet failed: status 0x%x, %u of %u bytes, at %.3f ms into the stream (USB frame %llu "
                "microframe %d of %d), transfer status 0x%x", done[k].status, done[k].completeCount,
                done[k].requestCount, dbg_cap_fc0 ? (double)f - (double)dbg_cap_fc0 + k / 8.0 : -1.0, f, k, PLAY_PKTS, st);
    }
}
#endif

/* Queue `slot` for the next frame of the schedule, zero-filled, and publish where its samples go. */
static void dp_submit(int slot, uint32_t gen) {
    for (int attempt = 0; attempt < DP_TRIES; attempt++) {
        if (!stream_live(gen) || !g_ppipe || !g_dp_ptr[slot]) return;

        /* The current USB frame (refreshing the frame clock if its reference is over 0.5 ms old). */
        if ((double)(mach_absolute_time() - g_dp_last_refresh) > 0.5 * ticks_per_ms()) dp_ref_refresh();
        uint64_t now_f = (uint64_t)dp_frame_at(mach_absolute_time());
        if (g_dp_next_frame < now_f + DP_DRY_LEAD) {
            /* The schedule has (almost) run dry: under DP_DRY_LEAD frames ahead of the bus, after
               a completion stall of nearly DP_SLOTS ms (or repeated refusals). Re-anchor ahead. */
#if SIXTY_DEBUG   /* how far the restart moves the content: frames the mixer got nothing for, and the positions passed over */
            uint64_t was_f = g_dp_next_frame, was_pos = g_dp_next_pos;
#endif
            dp_anchor(now_f + DP_START_LEAD);
            DBG_DO(dbg_dp_resync++);
            DBG_LOG("DBG dp resync: frames %llu to %llu get nothing (%lld ms); positions %llu to %llu passed over (%+.1f ms)",
                    was_f, g_dp_next_frame - 1, (long long)(g_dp_next_frame - was_f), was_pos, g_dp_next_pos,
                    ((double)g_dp_next_pos - (double)was_pos) * 1000.0 / g_sr);
        }

        /* Take the next frame of the schedule and its ring entry. */
        uint64_t f = g_dp_next_frame++;
        DPEntry *e = &g_dp_sched[f & (DP_SCHED_N - 1)];
        /* unpublish while it is rewritten (seqlock writer) */
        atomic_store_explicit(&e->frame, 0, memory_order_relaxed);
        atomic_thread_fence(memory_order_release);

        /* Size each packet from the predicted rate, recording where each packet's samples start (and the sizing's
           state before it, to give the frame back as it was if the controller won't take it this far ahead). */
        const SixtyModel *m = sixty_model();
        double acc0 = g_dp_acc; int reserve0 = g_dp_reserve_left;
        uint16_t off = 0;
        for (int k = 0; k < PLAY_PKTS; k++) {
            int n = dp_packet_frames();
            e->off[k] = off;
            g_dp_tx[slot].t[k] = (IOUSBHostIsochronousTransaction){
                .requestCount = (uint32_t)(n * m->frame_out), .offset = (uint32_t)(k * m->pkt_out) };
            off += n;
        }
        /* The frame's first timeline position and its buffer, zeroed: silence until WriteMix writes. */
        e->off[PLAY_PKTS] = off;
        e->first = g_dp_next_pos;
        e->buf = g_dp_ptr[slot];
        memset(g_dp_ptr[slot], 0, PLAY_PKTS * m->pkt_out);

        /* Queue it for frame f; its completion queues this slot again at the far end. */
        NSError *err = nil;
        BOOL ok = [g_ppipe enqueueIORequestWithData:g_dp_data[slot] transactionList:g_dp_tx[slot].t
                               transactionListCount:PLAY_PKTS firstFrameNumber:f
                                            options:IOUSBHostIsochronousTransferOptionsNone error:&err
                                  completionHandler:^(IOReturn st, IOUSBHostIsochronousTransaction *done) {
            DBG_DO(dbg_xf_done());
            /* The packets of a running stream only: a stop or an unplug fails every transfer still queued. */
            DBG_DO(if (stream_live(gen) && st != kIOReturnAborted && !dp_gone(st)) dbg_dp_count(st, done, f));
            if (stream_live(gen) && st != kIOReturnAborted && !dp_gone(st)) dp_submit(slot, gen);
        }];
        if (ok) {
            DBG_DO(atomic_fetch_add(&dbg_xf_queued, 1));
            /* Queued: advance the positions and sent count, then publish the entry for WriteMix. */
            g_dp_next_pos += off;
            g_dp_sent_cum += off;
            e->sent_cum = g_dp_sent_cum;
            atomic_fetch_add_explicit(&g_total_play_frames, off, memory_order_relaxed);   /* status packet */
            atomic_store_explicit(&e->frame, f, memory_order_release);   /* publish */
            atomic_store_explicit(&g_dp_newest, f, memory_order_release);
            return;
        }
        /* Refused while the stream stops (as in cap_submit_for): nothing to do or say. */
        if (!stream_live(gen)) return;
        /* Refused for a frame far ahead of the bus: further ahead than this controller takes. Give the frame back as
           it was (the next slot's transfer takes it, with these positions) and leave this slot out for the rest of the
           stream, so the schedule is as deep as the controller allows. Logged once a stream. */
        if (f > now_f + DP_FAR) {
            g_dp_next_frame = f; g_dp_acc = acc0; g_dp_reserve_left = reserve0;
            if (!g_dp_far_logged) {
                g_dp_far_logged = true;
                LOG("Playback: the controller refused a request %llu frames ahead; the schedule keeps within that", f - now_f);
            }
            return;
        }
        /* Refused: nothing is published, and the next frame carries these positions instead. */
        DBG_DO(dbg_dp_enq_fail++);
        DBG_LOG("DBG dp enqueue refused for frame %llu (now ~%llu): %{public}@", f, now_f, err.localizedDescription);
    }
    /* Still refused: try this slot again shortly rather than losing it from the schedule. */
    DBG_DO(dbg_dp_retry_later++);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_MSEC), g_q, ^{ dp_submit(slot, gen); });
}

/* Allocate the transfer buffers, a packet slot of the model's wMaxPacketSize per microframe (from the
   playback interface; dp_release frees them). */
static bool dp_alloc(void) {
    NSError *e = nil;
    g_dp_slots = DP_SLOTS;
#if SIXTY_DEBUG   /* 0xFC: another depth, for an experiment */
    uint32_t pd = atomic_load(&dbg_play_depth);
    if (pd) { g_dp_slots = pd < DP_SLOTS ? (int)pd : DP_SLOTS; DBG_LOG("DBG playback depth %d (hook)", g_dp_slots); }
#endif
    for (int i = 0; i < g_dp_slots; i++) {
        g_dp_data[i] = [g_play ioDataWithCapacity:PLAY_PKTS * sixty_model()->pkt_out error:&e];
        if (!g_dp_data[i]) { LOG("Deep-schedule playback: buffer allocation failed: %{public}@", e); return false; }
        g_dp_ptr[i] = g_dp_data[i].mutableBytes;
    }
    for (int i = 0; i < DP_SCHED_N; i++) atomic_store(&g_dp_sched[i].frame, 0);
    return true;
}

/* Start playback (from the capture handler, once capture has run a few ms): fill the schedule. */
static void dp_start(uint32_t gen) {
    if (!stream_live(gen)) return;
    /* A fresh USB frame clock reference. */
    dp_ref_refresh();
#if SIXTY_DEBUG   /* check frameNumberWithTime: and the microframe reference agree */
    IOUSBHostTime t = 0;
    uint64_t fn = [g_dev frameNumberWithTime:&t];
    DBG_LOG("DBG frameNumber %llu vs microframe estimate %.2f", fn, dp_frame_at(t));
#endif
    /* Anchor the schedule a few frames ahead of the bus, let WriteMix in, and queue every slot. */
    dp_anchor((uint64_t)dp_frame_at(mach_absolute_time()) + DP_START_LEAD);
    atomic_store_explicit(&g_dp_active, true, memory_order_release);
    g_dp_far_logged = false;
    for (int i = 0; i < g_dp_slots; i++) dp_submit(i, gen);
    g_dp_started = true;
    LOG("Deep-schedule playback started at frame %llu, %d x 1 ms queued, output latency %.1f + safety %.1f ms",
        atomic_load(&g_dp_F0), g_dp_slots, DP_OUT_LATENCY_MS, DP_OUT_SAFETY_MS);
}

/* A capture completion for USB frame fc placed `frames` frames, and before them `filled` frames of silence for the
   `missed` USB frames just before fc that carried no capture request. The box clocked all of them. Steer the predicted
   OUT sizes so that the frames sent through each USB frame track the frames the box captured through it. */
static void dp_track_capture(uint64_t fc, int frames, uint64_t missed, uint64_t filled) {
    /* Count what the box captured since the schedule's anchor: of the filled frames, only those from F0 on. A stall
       long enough to leave a gap also restarts the schedule (dp_submit), in the middle of that gap. */
    uint64_t F0 = atomic_load(&g_dp_F0);
    if (!g_dp_started || fc < F0) return;
    if (missed > fc - F0) filled = filled * (fc - F0) / missed;
    g_dp_in_cum += (uint64_t)frames + filled;
    /* Compare it with what was sent through the same frame; dp_packet_frames steers by the gap. */
    DPEntry *e = &g_dp_sched[fc & (DP_SCHED_N - 1)];
    if (atomic_load_explicit(&e->frame, memory_order_acquire) != fc) return;   /* not sent */
    g_dp_err = (double)e->sent_cum - (double)g_dp_in_cum;
#if SIXTY_DEBUG   /* the deep schedule's health, every ~2 s */
    if (fabs(g_dp_err) > dbg_dp_err_max) dbg_dp_err_max = fabs(g_dp_err);
    if (++dbg_dp_n % 2000 == 0)
        DBG_LOG("DBG dp: sent-captured %.1f frames (max %.1f) | written %u, late %u, unscheduled %u | "
            "enqueue refused %u, retried later %u, resyncs %u | WriteMix thread switches %u, concurrent %u, "
            "rewritten samples %u | capture packet errors %u",
            g_dp_err, dbg_dp_err_max, atomic_load(&dbg_dp_written), atomic_load(&dbg_dp_late),
            atomic_load(&dbg_dp_unscheduled), dbg_dp_enq_fail, dbg_dp_retry_later, dbg_dp_resync,
            atomic_load(&dbg_wm_thread_switches), atomic_load(&dbg_wm_concurrent), atomic_load(&dbg_wm_rewritten),
            dbg_cap_pkt_err);
    if (dbg_dp_n % 2000 == 0) dbg_er_log("so far");
#endif
}

/* Read schedule entry for frame f consistently (seqlock reader). False if f is not published. */
static bool dp_entry_get(uint64_t f, uint64_t *first, uint16_t off[PLAY_PKTS + 1], uint8_t **buf) {
    DPEntry *c = &g_dp_sched[f & (DP_SCHED_N - 1)];
    if (atomic_load_explicit(&c->frame, memory_order_acquire) != f) return false;
    *first = c->first;
    memcpy(off, c->off, sizeof c->off);
    *buf = c->buf;
    atomic_thread_fence(memory_order_acquire);
    return atomic_load_explicit(&c->frame, memory_order_relaxed) == f;
}

/* WriteMix, on the HAL's IO thread: write the mix straight into the queued transfers. Lock-free;
   no IOKit calls. Samples whose frame starts too soon, or is not queued, are dropped. */
static void dp_write(const float *buf, UInt32 frames, uint64_t pos) {
    /* Where to start looking: the newest published frame. It is at most DP_SLOTS frames from any
       frame WriteMix can still write, so a nominal-rate estimate from it is off by well under a
       frame whatever the box's clock error, on every IO thread (the HAL can run more than one, for
       example when another app plays to the device). */
    uint64_t hint_frame = atomic_load_explicit(&g_dp_newest, memory_order_acquire), hint_first = 0;
    {
        uint16_t o[PLAY_PKTS + 1]; uint8_t *b;
        if (!hint_frame || !dp_entry_get(hint_frame, &hint_first, o, &b)) {
            hint_frame = atomic_load(&g_dp_F0); hint_first = atomic_load(&g_dp_x0);
        }
    }
    double now_f = dp_frame_at(mach_absolute_time());
    double per_frame = g_sr / 1000.0;
    /* Where the channels go in a packet: the model's layout, which the schedule's buffers were made
       for (dp_alloc; the model changes only after dp_stop). The HAL's buffer has g_io_nch_out channels
       (SIXTY_StartIO), so that is its stride; a frame gets no more channels than it holds. */
    const SixtyModel *m = sixty_model();
    const int frame_bytes = m->frame_out, pkt_bytes = m->pkt_out;
    const int stride = atomic_load_explicit(&g_io_nch_out, memory_order_relaxed);
    const int nch = stride < frame_bytes / 4 ? stride : frame_bytes / 4;
    UInt32 i = 0;
    while (i < frames) {
        /* Find the queued frame carrying position p: estimate from the hint, then step to it. */
        uint64_t p = pos + i;
        int64_t fg = (int64_t)hint_frame + (int64_t)floor(((double)p - (double)hint_first) / per_frame);
        uint64_t first = 0;
        uint16_t off[PLAY_PKTS + 1];
        uint8_t *fbuf = NULL;
        bool found = false;
        for (int tries = 0; tries < 8 && fg > 0; tries++) {
            if (!dp_entry_get((uint64_t)fg, &first, off, &fbuf)) break;
            if (p < first) { fg--; continue; }
            if (p >= first + off[PLAY_PKTS]) { fg++; continue; }
            found = true;
            break;
        }
        if (!found) {
            /* Frame fg is not queued (refused, or beyond the schedule). Drop only up to the next
               queued frame's samples; if none is near, drop the rest of this buffer. */
            uint32_t skip = frames - i;
            for (int64_t g = fg + 1; g > 0 && g <= fg + 4; g++) {
                uint64_t f2; uint16_t o2[PLAY_PKTS + 1]; uint8_t *b2;
                if (dp_entry_get((uint64_t)g, &f2, o2, &b2) && f2 > p) {
                    if (f2 - p < skip) skip = (uint32_t)(f2 - p);
                    break;
                }
            }
            DBG_DO(atomic_fetch_add_explicit(&dbg_dp_unscheduled, skip, memory_order_relaxed));
            i += skip;
            continue;
        }
        /* The samples from p that this frame carries; the frame found is the next search's hint. */
        hint_frame = (uint64_t)fg; hint_first = first;
        uint32_t n = (uint32_t)(first + off[PLAY_PKTS] - p);
        if (n > frames - i) n = frames - i;
        /* Too close to its start: the controller may already be reading it, so drop them. */
        if ((double)fg - now_f < DP_WRITE_GUARD_FRAMES) {
            DBG_DO(atomic_fetch_add_explicit(&dbg_dp_late, n, memory_order_relaxed));
        } else {
            /* Otherwise write each sample into its packet: j is its offset in the frame, k its
               packet. */
            uint32_t j = (uint32_t)(p - first);
            int k = 0;
            for (uint32_t s = 0; s < n; s++, j++) {
                while (k < PLAY_PKTS - 1 && j >= off[k + 1]) k++;
                uint8_t *q = fbuf + k * pkt_bytes + (j - off[k]) * frame_bytes;
                const float *src = buf + (size_t)(i + s) * stride;
                /* Clip to [-1, 1] and store the float, little-endian (the Mac's byte order), as Rane's
                   driver does; a NaN as silence (SixtyMix.h). */
                for (int c = 0; c < nch; c++) {
                    float v = mix_to_mixer(src[c]);
                    memcpy(q + c * 4, &v, 4);
                }
            }
            DBG_DO(atomic_fetch_add_explicit(&dbg_dp_written, n, memory_order_relaxed));
        }
        i += n;
    }
}

/* ============================================================================
 * Level meters ('sixm', for the control panel)
 *
 * The peak absolute sample level (0..1) on each input and output channel since the meters were last
 * read: inputs as captured, outputs as sent to the box. Each client process has
 * its own set (up to METER_READERS), so two readers (the control panel and the meters tool, say) each
 * see every peak. Reading the property returns the caller's peaks and starts its next ones. They are
 * measured only while some client has read them in the last METER_IDLE_MS, so they cost nothing when
 * no meter is shown.
 * ============================================================================ */
#define METER_IDLE_MS 1000
#define METER_READERS 4
#define METER_MAX (SIXTY_NCH_IN_MAX + SIXTY_NCH_OUT_MAX)
typedef struct {
    pid_t            pid;               /* the reader; set under g_meter_mtx */
    _Atomic uint64_t last_read;         /* host time of its last read; 0 = slot free */
    _Atomic float    peak[METER_MAX];   /* the model's inputs from 0, then its outputs (from nch_in) */
} MeterReader;
static MeterReader g_meters[METER_READERS];
static pthread_mutex_t g_meter_mtx = PTHREAD_MUTEX_INITIALIZER;   /* reads (property threads only) */

static bool meter_slot_live(MeterReader *m, uint64_t now) {
    uint64_t t = atomic_load_explicit(&m->last_read, memory_order_relaxed);
    return t && (double)(now - t) < METER_IDLE_MS * ticks_per_ms();
}

static bool meter_active(void) {
    uint64_t now = mach_absolute_time();
    for (int r = 0; r < METER_READERS; r++) if (meter_slot_live(&g_meters[r], now)) return true;
    return false;
}

/* Raise a peak to at least v (lock-free: its reader resets it concurrently). */
static void meter_raise(_Atomic float *peak, float v) {
    float cur = atomic_load_explicit(peak, memory_order_relaxed);
    while (v > cur && !atomic_compare_exchange_weak_explicit(peak, &cur, v, memory_order_relaxed, memory_order_relaxed)) {}
}

/* The peaks of `frames` interleaved frames of nch channels, into every live reader's meters
   base..base+nch-1. */
static void meter_frames(int base, const float *buf, UInt32 frames, int nch) {
    float pk[METER_MAX] = { 0 };
    for (UInt32 f = 0; f < frames; f++)
        for (int c = 0; c < nch; c++) pk[c] = fmaxf(pk[c], fabsf(buf[f * nch + c]));
    uint64_t now = mach_absolute_time();
    for (int r = 0; r < METER_READERS; r++)
        if (meter_slot_live(&g_meters[r], now))
            for (int c = 0; c < nch; c++) meter_raise(&g_meters[r].peak[base + c], pk[c]);
}

/* A reader's peaks since its last read, reset as they are taken: the model's inputs, then its
   outputs; returns how many. A new reader takes a free slot, or the one read longest ago, and starts
   from silence. */
static UInt32 meter_take(pid_t pid, Float32 out[METER_MAX]) {
    pthread_mutex_lock(&g_meter_mtx);
    MeterReader *m = NULL;
    for (int r = 0; r < METER_READERS && !m; r++)
        if (g_meters[r].pid == pid && atomic_load(&g_meters[r].last_read)) m = &g_meters[r];
    if (!m) {
        m = &g_meters[0];
        for (int r = 1; r < METER_READERS; r++)
            if (atomic_load(&g_meters[r].last_read) < atomic_load(&m->last_read)) m = &g_meters[r];
        m->pid = pid;
        for (int i = 0; i < METER_MAX; i++) atomic_store(&m->peak[i], 0.0f);
    }
    UInt32 n = sixty_model()->nch_in + sixty_model()->nch_out;
    for (UInt32 i = 0; i < n; i++) out[i] = atomic_exchange_explicit(&m->peak[i], 0.0f, memory_order_relaxed);
    atomic_store_explicit(&m->last_read, mach_absolute_time(), memory_order_relaxed);
    pthread_mutex_unlock(&g_meter_mtx);
    return n;
}

/* ============================================================================
 * Capture
 *
 * CAP_NXF 1 ms isochronous IN transfers are kept queued, each re-queued from its own completion
 * for the next free USB frame (g_cap_frame). Every captured frame goes into g_in_ring at its
 * timeline position, contiguously from the first (g_cap_base), and g_cap_head publishes how far
 * that is, so ReadInput never hands the HAL a position capture has not written.
 *
 * The box clocks a frame of audio whether or not the host receives it. When the host doesn't (an
 * errored packet, or USB frames with no capture request queued after a completion stall long
 * enough for re-queued requests to be refused), the missing frames are filled with silence and
 * counted as captured, so the ring, the clock tracker and the playback steering all keep counting
 * what the box clocked, and the audio that follows lands at its own timeline position.
 * ============================================================================ */
static uint64_t g_cap_next_fc;          /* USB frame the next capture completion should cover (g_q) */
static int      g_cap_start_left;       /* capture transfers still to discard at stream start (g_q; see cap_complete) */
static bool cap_bytes_live(uint32_t bytes);
static double   g_cap_fill_frac;        /* fraction of a frame carried between silence fills (g_q) */
static _Atomic uint64_t g_cap_head;     /* timeline position just past the last frame written to the ring */
#define CAP_VALID_SPAN (RING_FRAMES / 2)   /* ReadInput trusts positions this far behind the head */

/* ----------------------------------------------------------------------------
 * Early read
 *
 * A capture completion can be delivered up to ~8 ms after its frame, but the controller writes
 * each packet straight into the transfer's buffer during the packet's own microframe. So ReadInput
 * (the HAL's IO thread) reads packets out of the queued buffers itself, shortly after their
 * microframe, and the input safety offset only has to cover that, not the completion delay.
 *
 * - How many frames a packet carried is only reported with its completion. So every buffer is
 *   filled from a template (g_cap_fill) before it is queued, and the early reader counts how many
 *   bytes at the end of a packet's slot still match it. The template is one value in every 32-bit
 *   sample slot, CAP_FILL_MARK (0xFFA5A5A5): a signalling NaN (exponent all ones, quiet bit clear,
 *   payload 0x25A5A5), compared byte by byte from the packet's end, never as "any NaN". It is the
 *   simplest mark a 32-bit float allows, as a byte the samples never use is for 24-bit ones (c.f. the
 *   SL 2 and, from its 1.4.1, the SL 4, which mark each 4-byte slot's low byte with 0xFF, a byte their
 *   24-bit samples always leave 0; the SL 3's packed 3-byte samples leave no such byte, so it fills with
 *   a pattern). Why
 *   no sample matches it:
 *   - The mixer's samples are finite audio at a full scale of +-1.0 [read: its DSP converts the ADCs'
 *     integers to floats, and sends finite ones unless a fault inside it makes a NaN or infinity:
 *     docs/SIXTY-AUDIO-ENGINE.md, "Capture samples"]. A float's top byte is 0xFF (or 0x7F) only at a
 *     size of 2^127 or more, infinity or NaN, so a real sample differs from the mark in the first
 *     byte compared: the written part of a packet is found to the byte.
 *   - A NaN from a DSP's or FPU's arithmetic is a quiet one (0x7FC00000 or 0xFFC00000 by default),
 *     which differs from the mark in its quiet bit (bit 22).
 *   - The mixer's own fills are zeros, and stale or bit-0-altered finite samples (the same doc).
 *   - The limit [inferred impossible]: a whole frame of samples each exactly 0xFFA5A5A5 at a packet's
 *     end would be taken for unwritten, and the packet counted a frame short. Only a frame that ends
 *     exactly so can; one matching sample leaves the count off a frame boundary, for the completion to
 *     settle. make captest checks these cases.
 * - The written part of a packet ends where the template stops matching. If that is on a frame
 *   boundary, that is the frame count. If not (a frame caught part-written), the packet is counted
 *   from the kernel's completeCount if the kernel has already filled it in, and is otherwise left to
 *   the completion.
 * - A packet is read only once its microframe has been over for CAP_SETTLE_UF microframes (one can
 *   be caught part-written during its microframe), and not if the kernel has already marked it
 *   errored in the transaction list.
 * - The early reader starts where the completions have got to (g_cap_prog_*: the next USB frame to
 *   complete, and the timeline position its first frame goes at), and walks forward packet by
 *   packet, placing each frame at the position the completion will. It stops at the first packet
 *   it can't read yet, a packet with no frames (missing or errored: the completion fills it with
 *   silence), or a USB frame with no transfer queued.
 * - The completion stays in charge. It writes every frame again (the same values), and keeps the
 *   clock tracking, the playback steering, the meters and the silence fills. If it places frames
 *   differently (an errored packet that still carried data), the early reader's position for the
 *   next USB frame doesn't match the completion's, and it starts again from the completion's.
 * - A buffer is tagged with its USB frame while queued (g_cap_tag), and 0 while it is refilled for
 *   its next frame. The early reader checks the tag before and after reading a packet, converting
 *   into a scratch buffer in between, so it never puts a refilled buffer's contents in the ring.
 * ---------------------------------------------------------------------------- */
#define CAP_SETTLE_UF  1           /* microframes after a packet's own before it is read early */
#define CAP_MAP_N      512         /* USB frame -> transfer map entries: power of two, >= 2 x CAP_NXF */
#define CAP_FAR        64          /* a request refused for a frame further ahead than this was too far ahead, not too late */
static int  g_cap_nxf = CAP_NXF;   /* this stream's capture transfers: CAP_NXF, or a debug hook's (cap_alloc) */
static bool g_cap_far_logged;      /* a request too far ahead was logged this stream (g_q) */
static uint8_t *g_cap_bytes[CAP_NXF];             /* the capture buffers' bytes, for the IO thread (cap_alloc) */
static _Atomic uint64_t g_cap_tag[CAP_NXF];       /* USB frame the buffer holds, 0 while refilled */
static _Atomic int      g_cap_idx_of[CAP_MAP_N];  /* the transfer queued for USB frame f, at [f % CAP_MAP_N] */
static uint8_t  g_cap_fill[CAP_PKTS * SIXTY_PKT_IN_MAX];   /* fills a capture buffer before it is queued: see above */
/* The completions' progress (g_q writes, the IO thread reads; seqlock): the next USB frame to
   complete and the timeline position of its first frame. fc 0 = no completion yet. */
static _Atomic uint32_t g_cap_prog_seq;
static uint64_t g_cap_prog_fc, g_cap_prog_pos;
static _Atomic uint64_t g_cap_early_head;         /* timeline position just past the early reader's last frame */
/* The early reader's own state: IO thread, one at a time (g_er_busy). */
static _Atomic bool g_er_busy;
static uint32_t g_er_gen;                         /* stream generation the state belongs to */
static uint64_t g_er_fc, g_er_pos;                /* next packet to read: USB frame, packet, position */
static int      g_er_k;
static uint64_t g_er_at_fc[CAP_MAP_N], g_er_at_pos[CAP_MAP_N];   /* position at each USB frame's start */
/* Whether the early read works on this connection. Each stream judges it once there is a second of
   capture and ReadInput has asked for half a second of it (early_read_judge): it works if it placed
   frames and the completions found few of the transfers it read from placed differently. (Counted by
   transfer, not frame: an errored packet the early reader had placed shifts every frame after it, so
   one packet can make hundreds of frames differ, but only the few transfers they lie in.) If it doesn't, the log and the
   status say so, with the input dropouts. */
enum { EARLY_UNKNOWN = 0, EARLY_WORKING = 1, EARLY_FAILED = 2, EARLY_NONE = 3 };   /* NONE: an EHCI controller (g_late_input) */
static _Atomic uint32_t g_early_state;            /* this connection's latest judgement */
static _Atomic uint64_t g_er_placed;              /* frames placed early in this stream */
static uint64_t g_er_differ;                      /* g_q: of those, frames the completion found different */
static uint64_t g_er_xfers, g_er_xfers_differ;    /* g_q: transfers holding early-placed frames, and those with any different */
static _Atomic bool g_er_judged;                  /* this stream has been judged (set on g_q, read on the IO thread too):
                                                     a release build stops counting for the judgement then */
static _Atomic uint64_t g_rd_frames;              /* frames ReadInput asked for in this stream, after the first capture */
static _Atomic bool     g_rd_served;              /* this stream's input has caught up with ReadInput once: only after that
                                                     is a read it can't fill late input (a dropout). Before, the stream is
                                                     still starting: on a USB 2 controller, one cycle in every stream */
static _Atomic uint64_t g_in_dropouts;            /* IO cycles in which some input frame wasn't captured in time
                                                     (ReadInput returned silence), since the device was set up: the
                                                     box connected, or the input safety offset changed (dropouts at
                                                     another offset say nothing about this one) */
static _Atomic uint32_t g_in_lost;                /* gaps in capture filled with silence since the mixer connected: input
                                                     that never came, which a longer input safety offset can't help */
static _Atomic int64_t  g_in_lost_at;             /* when the last one was (time()) */
#if SIXTY_DEBUG
static _Atomic uint32_t dbg_er_restarts, dbg_er_torn, dbg_er_cc_differs, dbg_er_errored;
static _Atomic uint32_t dbg_er_by_kernel_count;   /* the template matched off a frame boundary: counted by completeCount */
static _Atomic uint32_t dbg_er_left;              /* ... with no completeCount yet: left to the completion */
static _Atomic uint64_t dbg_rd_early, dbg_rd_short;   /* ReadInput, after the first capture */
static _Atomic int64_t  dbg_rd_margin_min;        /* frames between the read's end and the head, least */
static void dbg_er_reset(void) {
    dbg_er_restarts = dbg_er_torn = dbg_er_cc_differs = dbg_er_errored = 0;
    dbg_er_by_kernel_count = dbg_er_left = 0;
    dbg_rd_early = dbg_rd_short = 0;
    dbg_rd_margin_min = INT64_MAX;
}
static void dbg_er_log(const char *what) {
    int64_t m = atomic_load(&dbg_rd_margin_min);
    DBG_LOG("DBG early read %{public}s: frames placed early %llu, restarts %u, torn %u, errored %u, count "
        "differs %u, off-boundary by kernel count %u, off-boundary left %u | completion found %llu different "
        "| ReadInput frames %llu: only there early %llu, SILENCE (not captured yet) %llu | least margin %.2f ms",
        what, atomic_load(&g_er_placed), atomic_load(&dbg_er_restarts), atomic_load(&dbg_er_torn),
        atomic_load(&dbg_er_errored), atomic_load(&dbg_er_cc_differs),
        atomic_load(&dbg_er_by_kernel_count), atomic_load(&dbg_er_left), g_er_differ,
        atomic_load(&g_rd_frames), atomic_load(&dbg_rd_early), atomic_load(&dbg_rd_short),
        m == INT64_MAX ? 0.0 : 1000.0 * (double)m / g_sr);
}
#endif

/* A captured sample's bits as the float a client gets: the float itself, or silence (0) if it isn't
   finite. Every byte from the mixer reaches the input ring through here, so no NaN or infinity reaches
   a client, whose mix one NaN would poison: not one the mixer sent (its DSP's float processing doesn't
   clamp the capture side, so one would take an internal fault, but can't be ruled out:
   docs/SIXTY-AUDIO-ENGINE.md, "Capture samples"), and not the capture fill template
   (whose every sample is CAP_FILL_MARK, a NaN, see "Early read"), should the kernel ever count bytes as written that
   the controller didn't write. A float is finite unless its exponent bits are all ones. */
static inline bool cap_sample_finite(uint32_t u) { return (u & 0x7F800000u) != 0x7F800000u; }
static inline float cap_sample(uint32_t u) {
    float v;
    if (!cap_sample_finite(u)) return 0.0f;
    memcpy(&v, &u, sizeof v);
    return v;
}
/* The mixer's capture samples are finite [read: its DSP makes them from the converters' integers:
   docs/SIXTY-AUDIO-ENGINE.md, "Capture samples"]; cap_sample makes any that isn't silence. This stream's
   live capture samples, and those that weren't finite (g_q, cap_complete): usb_stop_streaming logs an
   error if any weren't (cap_log_assumptions). Counted in every build, at one compare and add per sample, in
   the conversion loop (cap_frame_to_float). */
static uint64_t g_cap_samples, g_cap_nonfinite;
/* This stream's playback: the samples the clients' mix held, and how many of them weren't audio (muted in
   ProcessMix, SixtyMix.h). Added once per IO cycle on the IO thread; read at stream stop. */
static _Atomic uint64_t g_mix_samples, g_mix_not_audio;
/* One captured frame of nch channels: each sample is a 32-bit float, little-endian (the Mac's byte
   order), full scale +-1.0, taken as it is, as Rane's driver does [read: convertInputSamples,
   SIXTY-EIGHT.10.9.kext], except that a sample that isn't finite becomes silence (cap_sample). Returns how
   many of its samples weren't finite (see g_cap_nonfinite). */
static inline int cap_frame_to_float(const uint8_t *q, float *fr, int nch) {
    int nonfinite = 0;
    for (int c = 0; c < nch; c++) {
        uint32_t u;
        memcpy(&u, q + c * 4, sizeof u);
        nonfinite += !cap_sample_finite(u);
        fr[c] = cap_sample(u);
    }
    return nonfinite;
}
/* An assumption about the mixer's data that didn't hold this stream (every build; one line at error level,
   only if broken), in the drivers' shared template; and the clients' playback data that wasn't audio (the
   SL 4's line, from its 1.4.1). Called once the stream's completions have drained, so the counts are final. */
static void cap_log_assumptions(void) {
    if (g_cap_nonfinite)
        LOG_ERR("capture: assumption broken: %llu of %llu samples were NaN or infinite (replaced with silence)",
                g_cap_nonfinite, g_cap_samples);
    /* Playback data from the clients that wasn't audio this stream (every build; one line, only if any). */
    if (atomic_load(&g_mix_not_audio))
        LOG_ERR("playback: client sent %llu of %llu samples that were not audio (muted)",
                (unsigned long long)atomic_load(&g_mix_not_audio), (unsigned long long)atomic_load(&g_mix_samples));
}
/* The same, from a buffer the controller may still be writing (the early reader). */
static inline void cap_frame_to_float_live(const volatile uint8_t *q, float *fr, int nch) {
    for (int c = 0; c < nch; c++) {
        uint32_t u = (uint32_t)q[c * 4] | (uint32_t)q[c * 4 + 1] << 8 | (uint32_t)q[c * 4 + 2] << 16 |
                     (uint32_t)q[c * 4 + 3] << 24;
        fr[c] = cap_sample(u);
    }
}

/* The capture fill mark (see "Early read"): a signalling NaN, exponent all ones, quiet bit clear,
   payload 0x25A5A5. */
#define CAP_FILL_MARK 0xFFA5A5A5u

/* Build the capture fill template (see "Early read"): CAP_FILL_MARK in every 32-bit sample slot,
   little-endian. */
static void cap_fill_init(void) {
    for (size_t s = 0; s < sizeof g_cap_fill / 4; s++) {
        uint32_t v = CAP_FILL_MARK;
        memcpy(&g_cap_fill[s * 4], &v, 4);
    }
}

/* How many bytes of a queued capture packet the controller has written: the slot's length (bytes) less
   the bytes at its end that still match the fill template (see "Early read"). */
static inline int cap_written_bytes(const volatile uint8_t *p, const uint8_t *fill, int bytes) {
    int end = bytes;
    while (end > 0 && p[end - 1] == fill[end - 1]) end--;
    return end;
}

/* The completions' progress (g_q). */
static void cap_prog_publish(uint64_t fc, uint64_t pos) {
    uint32_t s = atomic_load_explicit(&g_cap_prog_seq, memory_order_relaxed);
    atomic_store_explicit(&g_cap_prog_seq, s + 1, memory_order_relaxed);
    atomic_thread_fence(memory_order_release);
    g_cap_prog_fc = fc; g_cap_prog_pos = pos;
    atomic_store_explicit(&g_cap_prog_seq, s + 2, memory_order_release);
}
/* ... read consistently (any thread). Bounded, as dp_ref_get: after 64 tries (a writer preempted
   mid-publish) it uses the last copy any reader got, which is only a little behind. The early
   reader carries on from there; the next completion's progress puts it right. */
static _Atomic uint64_t g_cap_prog_last_fc, g_cap_prog_last_pos;
static void cap_prog_get(uint64_t *fc, uint64_t *pos) {
    for (int i = 0; i < 64; i++) {
        uint32_t s1 = atomic_load_explicit(&g_cap_prog_seq, memory_order_acquire);
        uint64_t a = g_cap_prog_fc, b = g_cap_prog_pos;
        atomic_thread_fence(memory_order_acquire);
        uint32_t s2 = atomic_load_explicit(&g_cap_prog_seq, memory_order_relaxed);
        if (!(s1 & 1) && s1 == s2) {
            *fc = a; *pos = b;
            atomic_store_explicit(&g_cap_prog_last_fc, a, memory_order_relaxed);
            atomic_store_explicit(&g_cap_prog_last_pos, b, memory_order_relaxed);
            return;
        }
    }
    *fc = atomic_load_explicit(&g_cap_prog_last_fc, memory_order_relaxed);
    *pos = atomic_load_explicit(&g_cap_prog_last_pos, memory_order_relaxed);
}

/* The completions' progress for the early reader; false before the stream's first completion. */
static bool pfc_get(uint64_t *fc, uint64_t *pos) {
    cap_prog_get(fc, pos);
    return *fc != 0;
}

/* ReadInput (IO thread): place the packets that have arrived since the last completion (see "Early
   read"). No locks, no allocation, no IOKit calls. */
static void cap_read_early(void) {
#if SIXTY_DEBUG
    if (atomic_load_explicit(&dbg_no_early, memory_order_relaxed)) return;   /* test hook 0xF5 */
#endif
    if (atomic_load_explicit(&g_late_input, memory_order_relaxed)) return;   /* an EHCI controller: nothing to rely on */
    /* Busy, then check the stream is running, both seq_cst: usb_stop_streaming clears g_io_running
       before cap_release waits for g_er_busy, so either cap_release waits for this read, or this read
       sees the stream stopped and touches no capture buffer. */
    if (atomic_exchange_explicit(&g_er_busy, true, memory_order_seq_cst)) return;   /* another IO thread is */
    uint32_t gen = atomic_load_explicit(&g_stream_gen, memory_order_acquire);
    uint64_t pfc, ppos;
    if (!atomic_load_explicit(&g_io_running, memory_order_seq_cst) || !pfc_get(&pfc, &ppos)) goto out;

    /* Carry on from where we got to, if that agrees with the completions; otherwise start again
       from them (a new stream, the completions overtook us, or they placed frames differently). */
    uint64_t at = pfc & (CAP_MAP_N - 1);
    if (g_er_gen != gen || g_er_fc < pfc || g_er_at_fc[at] != pfc || g_er_at_pos[at] != ppos) {
#if SIXTY_DEBUG
        if (g_er_gen == gen && g_er_fc > pfc) atomic_fetch_add_explicit(&dbg_er_restarts, 1, memory_order_relaxed);
#endif
        g_er_gen = gen; g_er_fc = pfc; g_er_k = 0; g_er_pos = ppos;
        g_er_at_fc[at] = pfc; g_er_at_pos[at] = ppos;
    }

    /* The USB frame clock, to tell which packets' microframes are over; and the model's frames. */
    uint64_t now = mach_absolute_time(), uf, ut;
    dp_ref_get(&uf, &ut);
    double tpu = ticks_per_ms() / 8.0;   /* host ticks per microframe */
    const SixtyModel *m = sixty_model();
    const int nch = m->nch_in, frame_bytes = m->frame_in, pkt_bytes = m->pkt_in;
    float tmp[SIXTY_PKT_FRAMES_MAX * SIXTY_NCH_IN_MAX];
    for (int budget = CAP_NXF * CAP_PKTS; budget > 0; budget--) {
        uint64_t f = g_er_fc;
        int k = g_er_k;
        /* Not until its microframe (8f + k) has been over for CAP_SETTLE_UF more. */
        double ready = (double)ut + ((double)(8 * f + k + 1 + CAP_SETTLE_UF) - (double)uf) * tpu;
        if ((double)now < ready) break;
        /* The transfer queued for frame f, if one is. */
        int idx = atomic_load_explicit(&g_cap_idx_of[f & (CAP_MAP_N - 1)], memory_order_relaxed);
        if (idx < 0 || idx >= CAP_NXF || atomic_load_explicit(&g_cap_tag[idx], memory_order_acquire) != f) break;
        /* Already reported errored by the kernel: leave it to the completion. */
        const volatile IOUSBHostIsochronousTransaction *t = &g_cap_xf[idx].tx[k];
        uint32_t cc = t->completeCount;
        if (cc && (t->status != kIOReturnSuccess || cc > (uint32_t)pkt_bytes)) {
            DBG_DO(atomic_fetch_add_explicit(&dbg_er_errored, 1, memory_order_relaxed));
            break;
        }
        /* Count the frames that arrived from where the fill template stops matching. Off a frame
           boundary, take the kernel's count if it has one that covers the written bytes, or leave
           the packet to the completion. None means missing or errored. The settle time
           (CAP_SETTLE_UF) is what keeps the early reader clear of a packet still being written. */
        const volatile uint8_t *p = g_cap_bytes[idx] + k * pkt_bytes;
        int end = cap_written_bytes(p, g_cap_fill + k * pkt_bytes, pkt_bytes);
        int n = end / frame_bytes;
        if (end % frame_bytes) {
            if (!cc || cc % frame_bytes || (int)cc < end) {
                DBG_DO(atomic_fetch_add_explicit(&dbg_er_left, 1, memory_order_relaxed));
                break;
            }
            n = (int)(cc / frame_bytes);
            DBG_DO(atomic_fetch_add_explicit(&dbg_er_by_kernel_count, 1, memory_order_relaxed));
        }
        if (n == 0) break;
        /* Not live audio: the completion fills it with silence (cap_bytes_live). */
        if (!cap_bytes_live((uint32_t)(n * frame_bytes))) break;
        if (cc && (int)(cc / frame_bytes) != n) {   /* the kernel's count disagrees: let the completion decide */
            DBG_DO(atomic_fetch_add_explicit(&dbg_er_cc_differs, 1, memory_order_relaxed));
            break;
        }
        for (int i = 0; i < n; i++) cap_frame_to_float_live(p + i * frame_bytes, &tmp[i * nch], nch);
        /* Still frame f's buffer, not refilled while we read it? */
        atomic_thread_fence(memory_order_acquire);
        if (atomic_load_explicit(&g_cap_tag[idx], memory_order_relaxed) != f) {
            DBG_DO(atomic_fetch_add_explicit(&dbg_er_torn, 1, memory_order_relaxed));
            break;
        }
        /* Into the ring, where the completion will put them too. */
        for (int i = 0; i < n; i++)
            memcpy(&g_in_ring[((g_er_pos + i) & RING_MASK) * nch], &tmp[i * nch], nch * sizeof(float));
        g_er_pos += n;
        atomic_fetch_add_explicit(&g_er_placed, n, memory_order_relaxed);
        if (++g_er_k == CAP_PKTS) {
            g_er_k = 0; g_er_fc++;
            g_er_at_fc[g_er_fc & (CAP_MAP_N - 1)] = g_er_fc;
            g_er_at_pos[g_er_fc & (CAP_MAP_N - 1)] = g_er_pos;
        }
    }
    atomic_store_explicit(&g_cap_early_head, g_er_pos, memory_order_release);
out:
    atomic_store_explicit(&g_er_busy, false, memory_order_release);
}

/* Whether a capture packet of this many bytes is live audio at the stream's rate: whole input frames
   (48 bytes each), within one frame of the rate's frames per microframe (6 at 48 kHz, so 5 to 7), where
   the mixer's packet boundaries jitter against its clock. Rane's driver takes 240 to 383 bytes as audio
   and counts len / 48 frames in them [read: DoInputCopy, SIXTY-EIGHT.10.9.kext]; this one also wants
   whole frames. Anything else is not live audio: a packet of backed-up data at a stream's start (an odd
   length, or none). (The two stale packets the mixer's FX2 sends when capture starts are whole frames
   of the nominal size, 288 bytes [read]: only the discard in cap_complete keeps them out.) */
static bool cap_bytes_live(uint32_t bytes) {
    uint32_t frame_bytes = sixty_model()->frame_in;
    if (bytes % frame_bytes) return false;
    int n = (int)(bytes / frame_bytes);
    return fabs(n - g_sr / 8000.0) <= 1.0;
}

/* Write n frames of silence into the ring from timeline position pos (at most the ring's size). */
static void cap_fill_silence(uint64_t pos, uint64_t n) {
    if (n > RING_FRAMES) { pos += n - RING_FRAMES; n = RING_FRAMES; }
    int nch = sixty_model()->nch_in;
    for (uint64_t i = 0; i < n; i++)
        memset(&g_in_ring[((pos + i) & RING_MASK) * nch], 0, nch * sizeof(float));
}

/* Audio frames the box clocks in `uframes` microframes (125 us each), at its measured rate. The
   fraction of a frame left over is carried to the next call, so successive fills add up to the
   box's real count (e.g. 6.0003 frames per packet at a nominal 48 kHz). */
static uint64_t cap_frames_in(uint64_t uframes) {
    uint64_t h; double s, tpf;
    clk_get(&h, &s, &tpf);
    double f = (double)uframes * (ticks_per_ms() / 8.0) / tpf + g_cap_fill_frac;
    uint64_t n = (uint64_t)f;
    g_cap_fill_frac = f - (double)n;
    return n;
}

/* Judge whether the early read works on this connection (g_q; see g_early_state), and if it doesn't,
   say so, once per connection. */
static void early_read_judge(void) {
    atomic_store(&g_er_judged, true);
    if (atomic_load(&g_late_input)) { atomic_store(&g_early_state, EARLY_NONE); return; }   /* nothing to judge */
    uint64_t placed = atomic_load(&g_er_placed);
    bool works = placed > 0 && g_er_xfers > 0 && g_er_xfers_differ * 20 <= g_er_xfers;   /* under 5% */
    uint32_t was = atomic_exchange(&g_early_state, works ? EARLY_WORKING : EARLY_FAILED);
    if (!works && was != EARLY_FAILED)
        LOG("Capture can't be read early on this connection (%llu frames placed early; %llu of %llu transfers "
            "placed differently from their completion): input can drop out below an input safety offset of %d ms",
            placed, g_er_xfers_differ, g_er_xfers, IN_SAFETY_SAFE_US / 1000);
}

static void cap_submit(int idx, uint32_t gen);

#if SIXTY_DEBUG
/* Log a capture packet that is errored, or not live audio (cap_bytes_live): where it came in the
   stream, its neighbours in its transfer, and how many frames had been captured before it. At most 8
   per stream. */
static void dbg_cap_odd_log(const IOUSBHostIsochronousTransaction *done, int k, uint64_t fc, uint64_t frames_before,
                            const char *what) {
    if (dbg_cap_odd_logged >= 8) return;
    dbg_cap_odd_logged++;
    int prev = k > 0 ? (int)(done[k - 1].completeCount / sixty_model()->frame_in) : -1;
    int next = k + 1 < CAP_PKTS ? (int)(done[k + 1].completeCount / sixty_model()->frame_in) : -1;
    double ms = dbg_cap_fc0 ? (double)(fc - dbg_cap_fc0) + k / 8.0 : -1;
    DBG_LOG("DBG odd capture packet (%{public}s): %u bytes, status 0x%x, at %.3f ms into the stream (USB frame %llu "
            "microframe %d of %d), neighbours %d / %d frames, %llu frames captured before it",
            what, done[k].completeCount, done[k].status, ms, fc, k, CAP_PKTS, prev, next, frames_before);
}
#endif

/* A capture transfer for USB frame fc completed: put its frames in the ring, keep the clock and the
   playback steering up to date, and queue the transfer again. */
static void cap_complete(int idx, uint64_t fc, IOUSBHostIsochronousTransaction *done, uint32_t gen) {
#if SIXTY_DEBUG
    {   /* test hook 0xF3: hold g_q, as a stall in the USB stack's completion delivery would */
        uint32_t ms = atomic_exchange(&dbg_stall_ms, 0);
        if (ms) { DBG_LOG("DBG stalling the USB queue for %u ms", ms); usleep(ms * 1000); }
    }
#endif
    /* Times below are bus times, from the USB frame clock (dp_ref_*): a completion's own
       timeStamp is when the stack processed it, which can be many ms after the bus. */
    if ((double)(mach_absolute_time() - g_dp_last_refresh) > 0.5 * ticks_per_ms()) dp_ref_refresh();
#if SIXTY_DEBUG   /* for a refusal of the request this completion queues next: which frame finished, and how late it was handled */
    dbg_cap_inflight--; dbg_cap_done_fc = fc; dbg_cap_done_late = dp_frame_at(mach_absolute_time()) - (double)fc;
#endif
#if SIXTY_DEBUG
    {   /* when this handler runs, and the stack's completion stamp, relative to the bus
           start of the transfer's frame (the transfer covers [0, 1) ms of it) */
        double start = (double)usb_frame_time((double)fc);
        double ms = ((double)mach_absolute_time() - start) / ticks_per_ms();
        double stamp = done[CAP_PKTS - 1].timeStamp ? ((double)done[CAP_PKTS - 1].timeStamp - start) / ticks_per_ms() : 0;
        int bin = (int)floor((ms + 2.0) / 0.5);
        dbg_capdelay_hist[bin < 0 ? 0 : bin > 23 ? 23 : bin]++;
        if (ms < dbg_capdelay_min) dbg_capdelay_min = ms;
        if (ms > dbg_capdelay_max) dbg_capdelay_max = ms;
        if (stamp < dbg_capstamp_min) dbg_capstamp_min = stamp;
        if (stamp > dbg_capstamp_max) dbg_capstamp_max = stamp;
    }
#endif
    uint64_t before = atomic_load_explicit(&g_total_cap_frames, memory_order_relaxed);   /* frames captured so far */

    /* The stream's first capture transfer is discarded. When capture starts (alternate setting 1),
       the box's FX2 sends two packets of its buffer's stale contents first, the end of the previous
       stream's audio (docs/SIXTY-AUDIO-ENGINE.md, "Capture samples"); sometimes a packet of
       backed-up data of an odd length, or one too long for the transfer (kIOReturnOverrun), follows
       within the same millisecond. None of it is live audio. */
    if (before == 0 && g_cap_start_left > 0) {
        g_cap_start_left--;
#if SIXTY_DEBUG
        if (!dbg_cap_fc0) dbg_cap_fc0 = fc;
        for (int k = 0; k < CAP_PKTS; k++)
            if (done[k].status != kIOReturnSuccess || !cap_bytes_live(done[k].completeCount))
                dbg_cap_odd_log(done, k, fc, 0, "discarded at stream start");
#endif
        cap_submit(idx, gen);
        return;
    }
    /* First capture of the stream after that: place this transfer's first live packet on the
       timeline (a transfer with none places nothing; the next one tries again). */
    if (before == 0) {
        int k = 0;
        while (k < CAP_PKTS && !(done[k].status == kIOReturnSuccess && cap_bytes_live(done[k].completeCount))) k++;
        if (k == CAP_PKTS) { cap_submit(idx, gen); return; }
        clk_first_capture(usb_frame_time((double)fc + k / 8.0));
        g_cap_next_fc = fc;
    }
    uint64_t ring_pos = g_cap_base + before;   /* timeline position of the next frame to write */
    uint64_t early_head = atomic_load_explicit(&g_cap_early_head, memory_order_acquire);   /* placed early below it */
    bool xfer_early = false, xfer_differs = false;   /* this transfer held early-placed frames; any different */
    bool check_early = SIXTY_DEBUG || !atomic_load(&g_er_judged);   /* the same-frame check, until judged */
    uint64_t got = 0;                          /* frames placed by this completion, fill included */
    uint64_t missed = 0, filled = 0;           /* USB frames with no capture request before it, and the fill for them */
    uint64_t ts = 0;                           /* bus time of the first of them */

    /* USB frames between the last completion and this one carried no capture request (they were
       refused after a stall): the box clocked them anyway, so fill them with silence. */
    if (before > 0 && fc > g_cap_next_fc) {
        missed = fc - g_cap_next_fc;
        uint64_t n = filled = cap_frames_in(8 * missed);
        ts = usb_frame_time((double)g_cap_next_fc);
        cap_fill_silence(ring_pos, n);
        got += n;
        LOG("Capture: %llu ms not captured (USB frames %llu-%llu), filled with silence",
            missed, g_cap_next_fc, fc - 1);
        atomic_fetch_add(&g_in_lost, 1);
        atomic_store(&g_in_lost_at, (int64_t)time(NULL));
    }
    g_cap_next_fc = fc + 1;

    /* Each packet: convert its frames into the ring, or fill an errored one with silence. */
    const uint8_t *b = g_cap_xf[idx].buf.bytes;
    const SixtyModel *m = sixty_model();
    const int nch = m->nch_in;
    for (int k = 0; k < CAP_PKTS; k++) {
        /* An errored packet, or one that isn't live audio (cap_bytes_live; this also
           keeps out an impossible completeCount such as 0xFFFFFE00, so the frame loop never runs past
           the packet's slot): the box clocked a packet's worth of frames regardless. */
        bool bad = done[k].status != kIOReturnSuccess || done[k].completeCount > m->pkt_in ||
                   !cap_bytes_live(done[k].completeCount);
#if SIXTY_DEBUG
        if (!bad && dbg_take_err_pkt()) bad = true;   /* test hook 0xF4 */
#endif
        if (!ts) ts = usb_frame_time((double)fc + k / 8.0);
        if (bad) {
            DBG_DO(dbg_cap_pkt_err++);
            DBG_DO(if (done[k].status == kIOReturnSuccess && !cap_bytes_live(done[k].completeCount)) dbg_cap_pkt_odd++);
            DBG_DO(dbg_cap_odd_log(done, k, fc, before + got, "errored or not live"));
            uint64_t n = cap_frames_in(1);
            cap_fill_silence(ring_pos + got, n);
            got += n;
            continue;
        }
        /* A good packet: into the ring. */
        int n = done[k].completeCount / m->frame_in;
        DBG_DO(dbg_cap_pkt_frames[n]++);
        const uint8_t *p = b + k * m->pkt_in;
        g_cap_samples += (uint64_t)n * nch;
        for (int s = 0; s < n; s++) {
            float *fr = &g_in_ring[((ring_pos + got) & RING_MASK) * nch];
            /* A frame the early reader placed must be the same frame (early_read_judge counts those
               that aren't). */
            float was[SIXTY_NCH_IN_MAX];
            bool early = check_early && ring_pos + got < early_head;
            if (early) memcpy(was, fr, nch * sizeof(float));
            g_cap_nonfinite += (uint64_t)cap_frame_to_float(p + s * m->frame_in, fr, nch);
            if (early) {
                xfer_early = true;
                if (memcmp(was, fr, nch * sizeof(float))) { g_er_differ++; xfer_differs = true; }
            }
            got++;
        }
    }
    if (xfer_early) { g_er_xfers++; if (xfer_differs) g_er_xfers_differ++; }

    /* The input meters, if shown: the frames just placed (the ring may wrap within them). After a
       long gap the silence fill can be many times the ring, so take at most the newest ring's worth. */
    if (meter_active()) {
        uint64_t span = got < RING_FRAMES ? got : RING_FRAMES;
        for (uint64_t left = span, at = (ring_pos + got - span) & RING_MASK; left > 0; ) {
            uint64_t run = RING_FRAMES - at < left ? RING_FRAMES - at : left;
            meter_frames(0, &g_in_ring[at * nch], (UInt32)run, nch);
            left -= run; at = 0;
        }
    }

    /* Publish the ring's new head for ReadInput, then keep the timeline on the box's clock. */
    atomic_store_explicit(&g_cap_head, ring_pos + got, memory_order_release);
    cap_prog_publish(g_cap_next_fc, ring_pos + got);   /* where the early reader starts from */
    clk_track(before, (int)got, ts);

    /* Playback: start after a few ms of capture, then steer it by what the box clocked. */
    if (!g_dp_started && before >= (uint64_t)(8 * g_sr / 1000)) dp_start(gen);
    dp_track_capture(fc, (int)(got - filled), missed, filled);

    /* After a second of capture, with ReadInput reading it: does the early read work here? (An app
       that only plays leaves ReadInput uncalled, and the early read unjudged.) */
    if (!atomic_load(&g_er_judged) && before >= (uint64_t)g_sr && atomic_load(&g_rd_frames) >= (uint64_t)(g_sr / 2))
        early_read_judge();
    cap_submit(idx, gen);
}

/* Queue capture transfer idx for the next free USB frame. If the frame has already passed (after
   a completion stall), re-anchor ahead of the bus; the frames skipped are filled with silence
   when the next completion arrives. If it is further ahead than the controller takes, wait. */
static void cap_submit_for(int idx, uint32_t gen, uint64_t want);
static void cap_submit(int idx, uint32_t gen) { cap_submit_for(idx, gen, 0); }
/* ... for USB frame want, if not 0 and still ahead of the bus: one refused as too far ahead, asked for again. */
static void cap_submit_for(int idx, uint32_t gen, uint64_t want) {
    for (int attempt = 0; attempt < DP_TRIES; attempt++) {
        if (!stream_live(gen) || !g_cpipe) return;

        /* The frame it waited for, if that is still ahead of the bus; else the next free USB frame, unless that has
           already passed. */
        if ((double)(mach_absolute_time() - g_dp_last_refresh) > 0.5 * ticks_per_ms()) dp_ref_refresh();
        uint64_t now_f = (uint64_t)dp_frame_at(mach_absolute_time());
        uint64_t f;
        if (want > now_f + DP_DRY_LEAD) f = want;
        else {
            if (g_cap_frame < now_f + DP_DRY_LEAD) g_cap_frame = now_f + DP_START_LEAD;
#if SIXTY_DEBUG   /* lose input (0xF9): skip frames, which the next completion finds missed, as after a stall */
            uint32_t lose = atomic_exchange(&dbg_lose_ms, 0);
            if (lose) { DBG_LOG("DBG capture skips %u USB frames from frame %llu", lose, g_cap_frame); g_cap_frame += lose; }
#endif
            f = g_cap_frame++;
        }
        want = 0;
        g_cap_xf_frame[idx] = f;

        /* Untag the buffer while it is refilled for frame f (see "Early read"), mark every frame
           as not arrived, and ask for one full-size packet per microframe. */
        uint32_t pkt_bytes = sixty_model()->pkt_in;
        atomic_store_explicit(&g_cap_tag[idx], 0, memory_order_relaxed);
        atomic_thread_fence(memory_order_release);
        memcpy(g_cap_bytes[idx], g_cap_fill, CAP_PKTS * pkt_bytes);
        IOUSBHostIsochronousTransaction *tx = g_cap_xf[idx].tx;
        for (int k = 0; k < CAP_PKTS; k++)
            tx[k] = (IOUSBHostIsochronousTransaction){ .requestCount = pkt_bytes, .offset = k * pkt_bytes };

        /* Queue it for frame f; its completion hands the packets to cap_complete. */
        NSError *e = nil;
        BOOL ok = [g_cpipe enqueueIORequestWithData:g_cap_xf[idx].buf transactionList:tx
                                transactionListCount:CAP_PKTS firstFrameNumber:f
                                             options:IOUSBHostIsochronousTransferOptionsNone error:&e
                                   completionHandler:^(IOReturn st, IOUSBHostIsochronousTransaction *done) {
            DBG_DO(dbg_xf_done());
            if (!stream_live(gen) || st == kIOReturnAborted || dp_gone(st)) return;
            cap_complete(idx, f, done, gen);
        }];
        if (ok) {
            DBG_DO(atomic_fetch_add(&dbg_xf_queued, 1));
            DBG_DO(dbg_cap_inflight++);
            /* Queued: let the early reader find it (its completion, on this queue, can't run first). */
            atomic_store_explicit(&g_cap_idx_of[f & (CAP_MAP_N - 1)], idx, memory_order_relaxed);
            atomic_store_explicit(&g_cap_tag[idx], f, memory_order_release);
            return;
        }
        /* Refused while the stream stops: its pipes are being aborted (usb_stop_streaming turns the stream off, then
           aborts), so the request was refused for that, not for its frame. Nothing to do or say [measured on the SL 2, on
           a 2010 MacBook Air (EHCI): every refusal logged there came in the last 0.11 s of its stream]. */
        if (!stream_live(gen)) return;
        /* Refused (debug: every refusal, with what was in flight and the completion before it, to find a controller's limits). */
        DBG_LOG("DBG capture refused: frame %llu, %lld ahead, %d in flight, %llu after the last completion (frame %llu, handled "
                "%.1f frames late); frame %% 64 = %llu, that completion's %% 64 = %llu", f, (long long)(f - now_f), dbg_cap_inflight,
                f - dbg_cap_done_fc, dbg_cap_done_fc, dbg_cap_done_late, f % 64, dbg_cap_done_fc % 64);
        /* Refused for a frame far ahead of the bus: further ahead than this controller takes. Ask again for the same frame
           once it is CAP_FAR ahead (the frames after it, on other transfers, wait the same way, so they stay in order). */
        if (f > now_f + CAP_FAR) {
            if (!g_cap_far_logged) {
                g_cap_far_logged = true;
                LOG("Capture: the controller refused a request %llu frames ahead; requests that far ahead wait until %d ahead",
                    f - now_f, CAP_FAR);
            }
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(f - now_f - CAP_FAR) * NSEC_PER_MSEC), g_q,
                           ^{ cap_submit_for(idx, gen, f); });
            return;
        }
        /* Refused (the frame passed while this ran): take the next one. */
        LOG("Capture enqueue refused for frame %llu (now ~%llu): %{public}@", f, now_f, e.localizedDescription);
        /* Never backwards: frames after f may already be queued on other transfers. */
        uint64_t next = now_f + DP_START_LEAD + attempt + 1;
        if (next > g_cap_frame) g_cap_frame = next;
    }
    /* Still refused: try again shortly rather than losing this transfer for the rest of the stream. */
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_MSEC), g_q, ^{ cap_submit(idx, gen); });
}

/* ============================================================================
 * USB Open / Close Lifecycle
 * ============================================================================ */

/* bcdDevice of a USB device service, or -1 if unreadable: BCD_AUDIO (running firmware) vs
   BCD_UPDATER (the box's firmware updater, no audio). */
static int svc_bcd(io_service_t svc) {
    CFNumberRef n = IORegistryEntryCreateCFProperty(svc, CFSTR("bcdDevice"), kCFAllocatorDefault, 0);
    if (!n) return -1;
    int v = -1;
    CFNumberGetValue(n, kCFNumberIntType, &v);
    CFRelease(n);
    return v;
}

/* An integer property of a USB device service (idVendor, idProduct), or -1 if it has none. */
static int svc_int(io_service_t svc, CFStringRef key) {
    CFNumberRef n = IORegistryEntryCreateCFProperty(svc, key, kCFAllocatorDefault, 0);
    if (!n) return -1;
    int v = -1;
    CFNumberGetValue(n, kCFNumberIntType, &v);
    CFRelease(n);
    return v;
}

/* The model of a USB device service, from its vendor and product IDs, or NULL if it isn't a Sixty-series
   mixer. */
static const SixtyModel *svc_model(io_service_t svc) {
    if (svc_int(svc, CFSTR(kUSBVendorID)) != VID) return NULL;
    return sixty_model_for_pid(svc_int(svc, CFSTR(kUSBProductID)));
}

/* A matching dictionary for every USB device; svc_model picks out the mixers. It holds no USB keys:
   IOUSBHostDevice matches a dictionary's USB keys only in the combinations the USB matching rules allow
   (the vendor ID needs the product ID with it), so a vendor ID alone matches no device at all [measured:
   macOS 27.0.1, every USB device attached], and one dictionary can't hold the four models' product IDs.
   The class is the modern entry's, which IOUSBHost opens. On an Intel Mac a device has an older one too
   (IOUSBDevice), a separate object that IOUSBHost refuses; on Apple silicon one entry answers to both names. */
static CFMutableDictionaryRef usb_matching(void) {
    return IOServiceMatching(kIOUSBHostDeviceClassName);
}

/* What the driver can see on USB as it starts, logged once, one line per device with Rane's vendor ID: its
   product ID and bcdDevice, and the model it is, or that there is none. A mixer the USB registry lists that
   this doesn't name was invisible to the driver's own process, which tells a driver that can't see the mixer
   from one that saw it and failed to open it. */
static void usb_log_visible(void) {
    /* The same search as the hot-plug notifications'. */
    CFMutableDictionaryRef m = usb_matching();
    io_iterator_t it = 0;
    kern_return_t kr = m ? IOServiceGetMatchingServices(kIOMainPortDefault, m, &it) : KERN_FAILURE;
    if (kr != KERN_SUCCESS) {
        LOG("USB at start: the USB registry couldn't be searched (0x%x)", kr);
        return;
    }
    /* Each device with Rane's vendor ID it finds, then the count. */
    int n = 0;
    io_service_t s;
    while ((s = IOIteratorNext(it))) {
        if (svc_int(s, CFSTR(kUSBVendorID)) == VID) {
            const SixtyModel *sm = svc_model(s);
            LOG("USB at start: sees %{public}s (%04x:%04x), bcdDevice 0x%04x", sm ? sm->product : "a Rane USB device that isn't a Sixty-series mixer",
                VID, svc_int(s, CFSTR(kUSBProductID)) & 0xffff, svc_bcd(s) & 0xffff);
            n++;
        }
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
    if (!n) LOG("USB at start: sees no Rane USB device (vendor 0x%04x)", VID);
}

/* A mixer of model m is the one attached now (on the hot-plug queue, with none attached): the device
   and the status follow its model. */
static void usb_set_model(const SixtyModel *m) {
    atomic_store(&g_model, m);
    ST_LOCK();
    g_st.model_pid = m->pid;
    g_st.nch_out = m->nch_out;
    g_st.nch_in = m->nch_in;
    ST_UNLOCK();
}

/* USB hubs between the box and the Mac: the USB devices among the box's ancestors (each hub is one;
   the Mac's own ports belong to its controller). Reported in the status. And whether that controller is an
   EHCI one (USB 2 only, in older Macs): see g_late_input. */
static _Atomic uint32_t g_hub_depth;
static uint32_t usb_hub_depth(io_service_t svc, bool *ehci) {
    uint32_t hubs = 0;
    *ehci = false;
    io_registry_entry_t e = svc, parent;
    IOObjectRetain(e);
    for (int i = 0; i < 32 && IORegistryEntryGetParentEntry(e, kIOServicePlane, &parent) == KERN_SUCCESS; i++) {
        IOObjectRelease(e);
        e = parent;
        if (IOObjectConformsTo(e, kIOUSBHostDeviceClassName)) hubs++;
        if (IOObjectConformsTo(e, "AppleUSBEHCI")) *ehci = true;
    }
    IOObjectRelease(e);
    return hubs;
}

/* The attached mixer of the device's model running its firmware (the caller releases it), or
   IO_OBJECT_NULL. */
static io_service_t find_sixty_service(void) {
    /* Every USB device; svc_model picks out the mixers. */
    CFMutableDictionaryRef m = usb_matching();
    if (!m) return IO_OBJECT_NULL;
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, m, &it) != KERN_SUCCESS) return IO_OBJECT_NULL;
    io_service_t s, found = IO_OBJECT_NULL;
    while ((s = IOIteratorNext(it))) {
        /* Only the device's model, and only its running firmware (bcdDevice 0x0100), which has the
           audio interfaces. A mixer in its firmware updater must stay untouched so the firmware tools
           can reach it. */
        if (!found && svc_model(s) == sixty_model() && svc_bcd(s) == BCD_AUDIO) found = s;
        else IOObjectRelease(s);
    }
    IOObjectRelease(it);
    return found;
}

/* The USB queue (g_q): completions for the HID and audio interfaces. A plain high-priority serial
   queue: its handlers can be delivered 5-30 ms late (the delay is in the USB stack, before any thread
   is woken), so the streaming design does not depend on them being prompt; see
   docs/SIXTY-AUDIO-ENGINE.md. */
static dispatch_queue_t usb_queue_create(void) {
    dispatch_queue_attr_t qa = dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INTERACTIVE, 0);
    return dispatch_queue_create("com.rane.sixty.usb", qa);
}

/* Open the box's interface ifnum (its bInterfaceNumber) if it is there and nobody else holds it. *there
   says whether it is there at all; if the open fails, *err gets why and *holder (if given) the name of
   the client holding the interface (its UsbExclusiveOwner), or nil if nobody does. */
static bool g_hid_reconfigured;   /* usb_ensure_hid has set the configuration again for this device */
static IOUSBHostInterface *usb_open_interface(int ifnum, bool *there, NSString **holder, NSError **err) {
    IOUSBHostInterface *found = nil;
    *there = false;
    if (holder) *holder = nil;
    io_iterator_t it = 0;
    IORegistryEntryGetChildIterator(g_dev.ioService, kIOServicePlane, &it);
    io_service_t ch;
    while ((ch = IOIteratorNext(it))) {
        /* Only the modern interface entries, as for the device (usb_matching). */
        if (!IOObjectConformsTo(ch, kIOUSBHostInterfaceClassName)) { IOObjectRelease(ch); continue; }
        CFNumberRef n = IORegistryEntryCreateCFProperty(ch, CFSTR("bInterfaceNumber"), kCFAllocatorDefault, 0);
        if (n) {
            int idx = -1;
            CFNumberGetValue(n, kCFNumberIntType, &idx);
            CFRelease(n);
            if (idx == ifnum && !*there) {
                *there = true;
                found = [[IOUSBHostInterface alloc] initWithIOService:ch options:IOUSBHostObjectInitOptionsNone
                                                                queue:g_q error:err interestHandler:nil];
                if (!found && holder) {
                    CFTypeRef o = IORegistryEntryCreateCFProperty(ch, CFSTR("UsbExclusiveOwner"), kCFAllocatorDefault, 0);
                    if (o && CFGetTypeID(o) == CFStringGetTypeID()) *holder = (__bridge_transfer NSString *)o;
                    else if (o) CFRelease(o);
                }
            }
        }
        IOObjectRelease(ch);
    }
    IOObjectRelease(it);
    return found;
}

/* Open the box's HID side (device, HID interface, its two pipes), if not already open. The device
   is opened once and kept: if its HID interface isn't registered yet (interfaces appear
   asynchronously after the device is configured), a later call only looks for it again. */
static bool usb_ensure_hid_do(void) {
#if SIXTY_DEBUG
    /* The simulator has no USB device to open: its commands go to sim_hid_cmd. */
    if (sim_on()) return true;
#endif
    if (g_dev && g_hid && g_hpipe_in && g_hpipe_out) return true;
    NSError *e = nil;
    /* The USB queue and hid_cmd's reply semaphore, created once and kept. */
    if (!g_q) g_q = usb_queue_create();
    if (!g_hid_sem) g_hid_sem = dispatch_semaphore_create(0);

    /* The device: open it and select configuration 1, unless already done. */
    if (!g_dev) {
        io_service_t svc = find_sixty_service();
        if (!svc) return false;
        g_dev = [[IOUSBHostDevice alloc] initWithIOService:svc options:IOUSBHostObjectInitOptionsNone queue:g_q error:&e interestHandler:nil];
        g_hid_reconfigured = false;
        bool ehci;
        uint32_t hubs = usb_hub_depth(svc, &ehci);
        atomic_store(&g_late_input, ehci);
        if (ehci) atomic_store(&g_early_state, EARLY_NONE);   /* known now: nothing to judge on this controller */
        atomic_store(&g_hub_depth, hubs);
        if (hubs) LOG("%{public}s is connected through %u USB hub%{public}s", sixty_model()->product, hubs,
                      hubs > 1 ? "s" : "");
        if (ehci) LOG("%{public}s is on a USB 2 (EHCI) controller, where input can't be read early: input safety offset %.1f ms",
                      sixty_model()->product, in_safety_setting() / 1000.0);
        IOObjectRelease(svc);
        if (!g_dev) { LOG("Failed to open IOUSBHostDevice: %{public}@", e); return false; }
        g_has_microframes = [g_dev respondsToSelector:@selector(currentMicroframeWithTime:error:)];
        DBG_DO(if (atomic_load(&dbg_old_clock)) g_has_microframes = false);
        if (!g_has_microframes) LOG("This macOS gives USB frame numbers only: the USB clock is taken from when they change");
    }
    /* Configure it, unless already done, with its interfaces not offered to other drivers: the HID
       interface is HID-class, so macOS's HID driver would take it otherwise, whenever it got there
       before the driver (after a userspace reboot with the box attached, matching runs again before
       coreaudiod is back). */
    if (!g_dev.configurationDescriptor) [g_dev configureWithValue:1 matchInterfaces:NO error:&e];

    /* The HID interface. If another driver holds it (the box was configured with its interfaces
       offered for matching, as when the box was configured by something else), set the configuration
       again, once per device opened: that terminates the interfaces and their drivers, and the new
       ones aren't offered to anyone. */
    if (!g_hid) {
        bool there = false;
        NSString *holder = nil;
        g_hid = usb_open_interface(IF_HID, &there, &holder, &e);
        if (!g_hid && holder && !g_hid_reconfigured) {
            g_hid_reconfigured = true;
            LOG("The mixer's HID interface is held by %{public}@ (%{public}@): setting the mixer's configuration again",
                holder, e.localizedFailureReason ?: e.localizedDescription);
            [g_dev configureWithValue:0 matchInterfaces:NO error:&e];
            [g_dev configureWithValue:1 matchInterfaces:NO error:&e];
            g_hid = usb_open_interface(IF_HID, &there, &holder, &e);
        }
        if (!g_hid && there)
            LOG("Could not open the mixer's HID interface: %{public}@", e.localizedFailureReason ?: e.localizedDescription);
        if (!g_hid) return false;
    }

    /* Its pipes; start reading the box's reports and replies, then read its status. */
    g_hpipe_out = [g_hid copyPipeWithAddress:EP_HID_OUT error:&e];
    g_hpipe_in  = [g_hid copyPipeWithAddress:EP_HID_IN error:&e];
    if (!g_hpipe_out || !g_hpipe_in) return false;
    /* Clear both endpoints' halt, which resets their data toggles at both ends. Another host-side
       client (macOS's HID driver, which may have held the interface) can leave the box's toggle at
       DATA1 against a new pipe's DATA0: the box then takes every command for a repeat, acknowledges
       and drops it, and never replies. */
    [g_hpipe_out clearStallWithError:nil];
    [g_hpipe_in clearStallWithError:nil];
    /* Their buffers, then the read kept queued. */
    g_hbuf_in  = [g_hid ioDataWithCapacity:HID_REPORT_LEN error:&e];
    NSMutableData *out = [g_hid ioDataWithCapacity:HID_REPORT_LEN error:&e];
    if (!g_hbuf_in || !out) { LOG("HID: buffer allocation failed: %{public}@", e); return false; }
    pthread_mutex_lock(&g_hout_mtx);
    g_hbuf_out = out;
    pthread_mutex_unlock(&g_hout_mtx);
    memset(g_unknown_reports, 0, sizeof g_unknown_reports);   /* no read is queued on the new pipe yet */
    hid_read();
    refresh_hw_status();
    /* Connected. (Only a box with bcdDevice 0x0100 is opened, find_sixty_service.) */
    atomic_store(&g_hw_connected, true);
    return true;
}

/* Exceptions. Everything the driver does with USB while it holds g_mutex goes through usb_ensure_hid, usb_open_all,
   usb_stop_streaming, usb_close_all or hid_cmd, and an Objective-C exception (a call this macOS doesn't have, a
   closed object) ends in each of them: one that went further would leave g_mutex locked, and every later call into
   the driver would wait for it for ever. In the first four the mixer is closed (usb_fault), the caller sees an
   ordinary failure, and the next use opens it from scratch. In hid_cmd only that command fails: the mixer stays
   open, as hid_cmd holds the HID locks that closing it needs. Not covered: USB calls made in blocks on g_q (the completion
   handlers' re-queues in cap_submit, dp_submit and hid_read, dp_ref_refresh's frame and microframe calls). libdispatch
   ends the process on an exception that leaves a block, so one there would stop coreaudiod's host for the driver; every
   method called there is one check-macos-calls finds on macOS 12. usb_guard: true if work finished. */
static bool usb_guard(const char *what, dispatch_block_t work) {
    @try {
        work();
        return true;
    } @catch (NSException *x) {
        LOG_ERR("USB: %{public}s threw %{public}@: %{public}@", what, x.name, x.reason);
        return false;
    }
}
static void usb_fault(void);

static bool usb_ensure_hid(void) {
    __block bool ok = false;
    if (usb_guard("opening the mixer", ^{ ok = usb_ensure_hid_do(); })) return ok;
    usb_fault();
    return false;
}

/* Switch the deep schedule off and wait for any WriteMix still writing into it, after which its
   buffers can be released. */
static void dp_stop(void) {
    atomic_store_explicit(&g_dp_active, false, memory_order_seq_cst);
    while (atomic_load_explicit(&g_dp_writers, memory_order_seq_cst) > 0) usleep(50);
}

/* Release the deep schedule's transfer buffers. They hold the playback interface open, so they
   must go before the next stream claims it. Call on g_q, after the pipes are aborted. */
static void dp_release(void) {
    for (int i = 0; i < DP_SLOTS; i++) { g_dp_data[i] = nil; g_dp_ptr[i] = NULL; }
    for (int i = 0; i < DP_SCHED_N; i++) atomic_store(&g_dp_sched[i].frame, 0);
    atomic_store(&g_dp_newest, 0);
}

/* Allocate the capture transfers' buffers from the capture interface (ioDataWithCapacity:: kernel
   memory the controller writes without bouncing; AGENTS.md, "Platform lessons"). Like the deep
   schedule's, they hold the interface open, so cap_release frees them before the interface goes. */
static bool cap_alloc(void) {
    NSError *e = nil;
    g_cap_nxf = CAP_NXF;
#if SIXTY_DEBUG   /* 0xF0: another depth, for an experiment */
    uint32_t cd = atomic_load(&dbg_cap_depth);
    if (cd) { g_cap_nxf = cd < CAP_NXF ? (int)cd : CAP_NXF; DBG_LOG("DBG capture depth %d (hook)", g_cap_nxf); }
#endif
    for (int i = 0; i < g_cap_nxf; i++) {
        g_cap_xf[i].buf = [g_cap ioDataWithCapacity:CAP_PKTS * SIXTY_PKT_IN_MAX error:&e];
        if (!g_cap_xf[i].buf) { LOG("Capture: buffer allocation failed: %{public}@", e); return false; }
        g_cap_xf[i].tx = g_cap_tx[i].t;
        g_cap_bytes[i] = g_cap_xf[i].buf.mutableBytes;
        atomic_store(&g_cap_tag[i], 0);
    }
    return true;
}

/* Release the capture buffers, once the early reader (IO thread) can no longer be in them. The stream
   is already stopped (usb_stop_streaming's seq_cst exchange of g_io_running; it is never set while
   usb_open_all is still setting up), so a read that starts now touches no buffer (cap_read_early);
   wait for one already under way. Call on g_q, after the pipes are aborted. */
static void cap_release(void) {
    while (atomic_load_explicit(&g_er_busy, memory_order_seq_cst)) usleep(50);
    for (int i = 0; i < CAP_NXF; i++) {
        atomic_store(&g_cap_tag[i], 0);
        g_cap_bytes[i] = NULL;
        g_cap_xf[i].buf = nil;
    }
}

/* Abort a pipe's queued transfers, logging the error if the abort is refused: then transfers may still be
   queued when the buffers are released (bug catalogue entry 6). */
static void usb_abort(IOUSBHostPipe *p, const char *which, const char *when) {
    NSError *e = nil;
    if (p && ![p abortWithError:&e])
        LOG("Stop: the %{public}s pipe's %{public}s abort failed: %{public}@", which, when, e);
}

/* Undo whatever usb_open_all set up for the audio interfaces: abort the pipes, wait for g_q, abort
   them again, then release the buffers and pipes on g_q, so no completion handler is still using
   them (one that runs later sees the stream generation has moved on and does nothing), then put the
   interfaces back to alternate setting 0 and destroy them so the next stream can claim them. Not
   called on g_q: a synchronous abort waits for completions, which run there. */
static void usb_release_audio(void) {
    /* Abort the pipes: their queued transfers complete with kIOReturnAborted. */
    usb_abort(g_cpipe, "capture", "first");
    usb_abort(g_ppipe, "playback", "first");
    /* Wait for g_q. A completion handler or retry that checked stream_live before the caller moved
       the stream generation on can still be running there, and queue one more transfer after the
       abort returned. Once g_q has run this block, every handler and retry sees the new generation,
       so nothing more is queued. */
    if (g_q) dispatch_sync(g_q, ^{
        DBG_LOG("DBG stop: %d transfer(s) queued and not completed after the abort",
                atomic_load(&dbg_xf_queued));
    });
    /* Abort again, for a transfer queued in that window, so none is left when the endpoints are
       removed (alternate setting 0, below). An abort of an idle pipe returns at once. */
    usb_abort(g_cpipe, "capture", "second");
    usb_abort(g_ppipe, "playback", "second");
    /* Release buffers and pipes on g_q, behind any completion handler already queued there. Switch
       the schedule off again first: a dp_start that passed its generation check before the stream
       was stopped (it runs on g_q) can have let WriteMix back in after the caller's dp_stop. */
    if (g_q) dispatch_sync(g_q, ^{
        DBG_LOG("DBG stop: %d transfer(s) queued and not completed after the second abort",
                atomic_load(&dbg_xf_queued));
        dp_stop();
        dp_release();
        cap_release();
        g_cpipe = nil; g_ppipe = nil;
    });
#if SIXTY_DEBUG
    /* Transfers still queued now: time how long they take to complete (dbg_xf_done), or say at the next
       stream's start how many are left. The time is set before the count is read again, so the completion
       that brings it to 0 either finds the time or has already brought it to 0 here. */
    if (atomic_load(&dbg_xf_queued) != 0) {
        atomic_store(&dbg_drain_t0, mach_absolute_time());
        if (atomic_load(&dbg_xf_queued) == 0 && atomic_exchange(&dbg_drain_t0, 0))
            LOG("DBG stop: the last queued transfer completed at the release");
    }
#endif
    /* Put the interfaces back to alternate setting 0 and let them go for the next stream. */
    if (g_cap)  { [g_cap selectAlternateSetting:0 error:nil];  [g_cap destroy];  g_cap = nil; }
    if (g_play) { [g_play selectAlternateSetting:0 error:nil]; [g_play destroy]; g_play = nil; }
}

/* Start streaming: claim the audio interfaces, open their isochronous pipes and queue the capture
   transfers (playback starts from the capture handler). On any failure, everything opened so far is
   released again. */
static bool usb_open_all_do(void) {
#if SIXTY_DEBUG
    /* The simulator streams on a timer of its own, with no USB. */
    if (sim_on()) return sim_io_start();
#endif
    if (!usb_ensure_hid()) return false;
    NSError *e = nil;

    /* Transfers the last stop left queued and still not completed. */
#if SIXTY_DEBUG
    uint64_t drain_t0 = atomic_exchange(&dbg_drain_t0, 0);
    if (drain_t0)
        LOG("DBG stop: still %d transfer(s) queued %.1f ms after the last release, at this stream's start",
            atomic_load(&dbg_xf_queued), (double)(mach_absolute_time() - drain_t0) / ticks_per_ms());
#endif

    /* Playback stays off until the capture handler starts it; clear the debug counters. */
    g_dp_started = false;
    atomic_store(&g_dp_active, false);
    DBG_DO(dbg_reset());

    /* Claim the playback and capture interfaces. */
    bool there = false;
    if (!g_play) g_play = usb_open_interface(IF_PLAY, &there, NULL, &e);
    if (!g_cap)  g_cap  = usb_open_interface(IF_CAP, &there, NULL, &e);
    if (!g_play || !g_cap) {
        LOG("Failed to claim Play/Cap interfaces");
        usb_release_audio();
        return false;
    }

    /* Select the streaming alternate settings and open the pipes. */
    [g_play selectAlternateSetting:1 error:&e];
    g_ppipe = copy_isoch_pipe(g_play, kIOUSBEndpointDirectionOut, EP_PLAY, 0x02);
    [g_cap selectAlternateSetting:1 error:&e];
    g_cpipe = copy_isoch_pipe(g_cap, kIOUSBEndpointDirectionIn, EP_CAP, 0x86);
    if (!g_ppipe || !g_cpipe) {
        LOG("Failed to open Isoch pipes");
        usb_release_audio();
        return false;
    }

    /* Buffers: the playback schedule's and capture's, each from its own interface, and the capture
       fill template. */
    cap_fill_init();
    g_fn_edge_at = g_fn_tried_at = 0;
    dp_ref_refresh();   /* USB frame clock, used for bus times from the first capture on */
    if (!g_has_microframes && !g_fn_edge_at) {
        LOG("Not streaming: macOS's USB frame number didn't change within 4 ms, so there is no USB clock to play by");
        usb_release_audio();
        return false;
    }
    if (!dp_alloc() || !cap_alloc()) {
        usb_release_audio();
        return false;
    }

    /* A new timeline and an empty capture ring. */
    memset(g_in_ring, 0, sizeof(g_in_ring));
    atomic_store(&g_cap_head, 0);
    atomic_store(&g_cap_early_head, 0);
    atomic_store(&g_er_placed, 0);
    atomic_store(&g_rd_frames, 0);
    atomic_store(&g_rd_served, false);
    g_er_differ = 0;
    g_er_xfers = g_er_xfers_differ = 0;
    atomic_store(&g_er_judged, false);
    cap_prog_publish(0, 0);
    atomic_store(&g_cap_prog_last_fc, 0);
    atomic_store(&g_cap_prog_last_pos, 0);
    for (int i = 0; i < CAP_MAP_N; i++) atomic_store(&g_cap_idx_of[i], -1);
    g_cap_next_fc = 0;
    g_cap_start_left = 1;   /* the first transfer: stale and backed-up data (cap_complete) */
    g_cap_samples = g_cap_nonfinite = 0;
    atomic_store(&g_mix_samples, 0);
    atomic_store(&g_mix_not_audio, 0);
    g_cap_fill_frac = 0;
    clk_reset();
    atomic_store(&g_total_cap_frames, 0);
    atomic_store(&g_total_play_frames, 0);

    /* A new stream generation, then queue the capture transfers, starting 32 frames (32 ms) ahead
       of the bus. */
    uint32_t gen = atomic_fetch_add(&g_stream_gen, 1) + 1;
    atomic_store(&g_io_running, true);
    uint64_t lead = 32;
#if SIXTY_DEBUG   /* 0xF1: another lead, for an experiment */
    if (atomic_load(&dbg_cap_lead)) { lead = atomic_load(&dbg_cap_lead); DBG_LOG("DBG capture lead %llu frames (hook)", lead); }
    dbg_cap_inflight = 0; dbg_cap_done_fc = 0;
#endif
    g_cap_frame = [g_dev frameNumberWithTime:NULL] + lead;
    g_cap_far_logged = false;
    for (int i = 0; i < g_cap_nxf; i++) cap_submit(i, gen);

    LOG("Streaming started on %{public}s (%.0f Hz)", sixty_model()->product, g_sr);
    return true;
}

static bool usb_open_all(void) {
    __block bool ok = false;
    if (usb_guard("starting the stream", ^{ ok = usb_open_all_do(); })) return ok;
    usb_fault();
    return false;
}

/* Stop streaming. box_attached false means the box is gone (for the log). */
static void usb_stop_streaming_do(bool box_attached) {
#if SIXTY_DEBUG
    /* The simulator's stream. */
    if (atomic_load(&g_sim_io)) { sim_io_stop(box_attached); return; }
#endif
    dp_stop();   /* WriteMix stops touching the schedule */
    /* Nothing more to do if no stream is running. */
    if (!atomic_exchange(&g_io_running, false)) return;
    atomic_fetch_add(&g_stream_gen, 1);   /* completions and retries of this stream now do nothing */
#if SIXTY_DEBUG   /* this stream's results */
    if (g_dp_started)
        DBG_LOG("DBG dp result: written %u, late %u, unscheduled %u | enqueue refused %u, resyncs %u | "
            "sent-captured now %.1f, max %.1f frames | playback packets failed on USB %u of %u",
            atomic_load(&dbg_dp_written), atomic_load(&dbg_dp_late), atomic_load(&dbg_dp_unscheduled),
            dbg_dp_enq_fail, dbg_dp_resync, g_dp_err, dbg_dp_err_max, dbg_dp_pkt_fail, dbg_dp_pkts);
    if (!g_has_microframes)
        DBG_LOG("DBG frame clock from frame numbers: %u frame starts used, the widest %.3f ms; %u interrupted, %u not found; at most "
                "%.3f ms from the microframe clock (0 = this macOS has none)",
                dbg_fn_edges, dbg_fn_width_max, dbg_fn_wide, dbg_fn_missed, dbg_fn_diff_max);
    {
        const uint32_t *c = dbg_capdelay_hist;
        char hb[600] = ""; int o = 0;
        for (int i = 0; i < 24; i++)
            if (c[i]) o += snprintf(hb + o, sizeof hb - o, " %+.1f:%u", -2.0 + 0.5 * i, c[i]);
        DBG_LOG("DBG capture handler vs bus start of its frame (ms, bin start:count):%{public}s | "
            "min %.2f max %.2f | stack stamp min %.2f max %.2f",
            hb, dbg_capdelay_min, dbg_capdelay_max, dbg_capstamp_min, dbg_capstamp_max);
    }
    dbg_er_log("result");
    {
        char pb[200] = ""; int o = 0;
        for (int i = 0; i <= SIXTY_PKT_FRAMES_MAX; i++)
            if (dbg_cap_pkt_frames[i]) o += snprintf(pb + o, sizeof pb - o, " %d:%u", i, dbg_cap_pkt_frames[i]);
        DBG_LOG("DBG capture packet sizes at %.0f Hz (frames:packets):%{public}s | not live: %u", g_sr, pb,
                dbg_cap_pkt_odd);
    }
#endif
    /* Release the audio interfaces. */
    usb_release_audio();
    /* An assumption about the mixer's data that didn't hold this stream: usb_release_audio drained g_q, so
       the counts are final. */
    cap_log_assumptions();
    LOG("Streaming stopped%{public}s", box_attached ? "" : " (box disconnected)");
}
static void usb_stop_streaming(bool box_attached) {
    if (!usb_guard("stopping the stream", ^{ usb_stop_streaming_do(box_attached); })) usb_fault();
}

/* Release the HID side: its pipes, its interface and the device. */
static void usb_release_hid(void) {
    /* Abort the HID pipes, so the pending read completes and is not queued again. */
    if (g_hpipe_in)  [g_hpipe_in abortWithError:nil];
    if (g_hpipe_out) [g_hpipe_out abortWithError:nil];
    /* Release them and their buffers on g_q (where the read's completion runs), and not while hid_cmd
       is sending on the OUT pipe. */
    if (g_q) dispatch_sync(g_q, ^{
        pthread_mutex_lock(&g_hout_mtx);
        g_hpipe_in = nil; g_hpipe_out = nil;
        g_hbuf_in = nil; g_hbuf_out = nil;
        pthread_mutex_unlock(&g_hout_mtx);
    });
    /* Then the HID interface and the device itself; the next box is opened from scratch. */
    if (g_hid)  { [g_hid destroy]; g_hid = nil; }
    if (g_dev)  { [g_dev destroy]; g_dev = nil; }
    atomic_store(&g_hw_connected, false);
}

/* After an exception (usb_guard): end the stream, if any, and close the mixer, each step whatever the one before it
   did; then let go of every USB object still held, so the next use opens it from scratch. */
static void usb_fault(void) {
    dp_stop();
    atomic_store(&g_io_running, false);
    atomic_fetch_add(&g_stream_gen, 1);
    usb_guard("closing the audio interfaces", ^{ usb_release_audio(); });
    usb_guard("closing the HID interface", ^{ usb_release_hid(); });
    /* What a step that threw left: on g_q, as in the two functions above. */
    if (g_q) dispatch_sync(g_q, ^{
        dp_release();
        cap_release();
        g_cpipe = nil; g_ppipe = nil;
        pthread_mutex_lock(&g_hout_mtx);
        g_hpipe_in = nil; g_hpipe_out = nil;
        g_hbuf_in = nil; g_hbuf_out = nil;
        pthread_mutex_unlock(&g_hout_mtx);
    });
    g_cap = nil; g_play = nil; g_hid = nil; g_dev = nil;
    atomic_store(&g_hw_connected, false);
}

/* The mixer is gone: stop streaming, then release the HID side (on g_q, like the audio side). */
static void usb_close_all(void) {
    usb_stop_streaming(false);
    if (!usb_guard("closing the mixer", ^{ usb_release_hid(); })) usb_fault();
}

/* The device is published (in the plug-in's device list, so it shows in the system's device
   lists) only while a box is attached. A box in its firmware updater keeps it published so clients
   can read boot_mode from the 'sixs' status. */
static _Atomic bool g_unlisted;   /* briefly out of the list, to be set up again (relist_device) */
static bool device_published(void) {
    if (atomic_load(&g_unlisted)) return false;
#if SIXTY_DEBUG
    /* The simulator's device, while it stands in for a mixer. */
    if (sim_on()) return true;
#endif
    return atomic_load(&g_box_present) || atomic_load(&g_boot_mode);
}

/* Which mixers of the device's model are attached now: running firmware and/or firmware updater; and
   whether a mixer of another model is. */
static void scan_attached(bool *audio, bool *bootloader, bool *other) {
    *audio = *bootloader = *other = false;
    /* Every USB device; svc_model picks out the mixers. */
    CFMutableDictionaryRef m = usb_matching();
    if (!m) return;
    io_iterator_t it = 0;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, m, &it) != KERN_SUCCESS) return;
    /* Tell them apart by model, then by bcdDevice. */
    io_service_t s;
    while ((s = IOIteratorNext(it))) {
        const SixtyModel *sm = svc_model(s);
        if (sm == sixty_model()) {
            if (svc_bcd(s) == BCD_UPDATER) *bootloader = true;
            else                           *audio = true;
        } else if (sm) {
            *other = true;
        }
        IOObjectRelease(s);
    }
    IOObjectRelease(it);
}

/* Tell the HAL the device list changed (the device appeared or went away), and that the device's
   IsAlive did. */
static void notify_device_list_changed(void) {
    if (!g_host) return;
    AudioObjectPropertyAddress plug[2] = {
        { kAudioPlugInPropertyDeviceList, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain },
        { kAudioObjectPropertyOwnedObjects, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain },
    };
    AudioObjectPropertyAddress alive = {
        kAudioDevicePropertyDeviceIsAlive, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain
    };
    /* The device's own change only when it goes: while it is being added the HAL doesn't know it yet, and
       logs "PropertiesChanged: the object is not valid" [measured: macOS 27.0.1]. */
    if (!device_published()) g_host->PropertiesChanged(g_host, kObjDevice, 1, &alive);
    g_host->PropertiesChanged(g_host, kObjPlugIn, 2, plug);
}

/* ----------------------------------------------------------------------------
 * Boot mode detection. The mixers keep their firmware in their main processor's flash, behind a
 * protected firmware updater, as the SL 4 does [read: the same image format, 0x17 -> 0x15 -> 0x14 ->
 * 0x16 update flow and updater at bcdDevice 0x9900]. The updater runs instead of the firmware while an
 * update is in progress (0x17 starts one) and whenever a section of the firmware fails its checksum at
 * power-up (an update that didn't finish), and the mixer then enumerates with bcdDevice 0x9900 and
 * passes no audio until the firmware is written again (tools/firmware/sixtyflash). The driver reports
 * this — in the log and via a boot_mode flag in the 'sixs' status — and leaves that mixer to the
 * firmware tools.
 * ---------------------------------------------------------------------------- */
static void note_bootloader_device(void) {
    LOG("%{public}s is in its firmware updater (bcdDevice 0x9900): no audio until its firmware is "
        "written again (tools/firmware/sixtyflash).", sixty_model()->product);
}

static dispatch_queue_t g_hotplug_q;

/* Have the HAL set the device up again, so it reads a changed input safety offset (it reads safety
   offsets only at device setup; a configuration change doesn't refresh them): take the device out of
   the device list and put it back half a second later. Only with nothing streaming; on the hot-plug
   queue. */
static void relist_device(void) {
    if (atomic_load(&g_io_running) || !device_published()) return;
    if (atomic_exchange(&g_unlisted, true)) return;   /* already being set up again */
    notify_device_list_changed();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), g_hotplug_q, ^{
        in_safety_apply();
        atomic_store(&g_in_dropouts, 0);
        atomic_store(&g_unlisted, false);
        notify_device_list_changed();
        LOG("Device set up again: input safety offset %.1f ms", atomic_load(&g_in_safety_us) / 1000.0);
    });
}
/* ... if the HAL last read another offset than the driver's choice: after every open of the mixer, as the HAL can set the device
   up before the mixer is open (when coreaudiod starts with it attached, after an install or a boot), so before g_late_input is
   known. */
static void relist_if_hal_stale(void) {
    if (!g_hotplug_q) return;
    dispatch_async(g_hotplug_q, ^{
        int read = atomic_load(&g_hal_safety_us);
        if (read < 0 || read == in_safety_setting()) return;
        /* A stream running now keeps the offset the HAL read until it stops: say so, as that stream's input has it. */
        if (atomic_load(&g_io_running))
            LOG("The HAL set the device up with an input safety offset of %.1f ms, not %.1f ms: the device is set up again once "
                "nothing has streamed for a second", read / 1000.0, in_safety_setting() / 1000.0);
        relist_device();
    });
}
/* ... once nothing has streamed for IDLE_RELIST_MS: a check put off because a stream ran (relist_device does nothing while one
   runs; an app can start IO in the moment between the mixer's open and the queued check). Not at the stop itself: an app's
   brief stop (Serato at launch, around a reconnect) would lose the device. g_idle_wait, under g_mutex: a later start or
   stop ends the wait. */
#define IDLE_RELIST_MS 1000
static uint32_t g_idle_wait;
static void relist_after_idle(void) {
    if (!g_hotplug_q) return;
    uint32_t wait = ++g_idle_wait;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)IDLE_RELIST_MS * NSEC_PER_MSEC), g_hotplug_q, ^{
        pthread_mutex_lock(&g_mutex);
        bool idle = wait == g_idle_wait && g_io_clients == 0;
        pthread_mutex_unlock(&g_mutex);
        if (idle) relist_if_hal_stale();
    });
}
/* ... if the setting differs from the offset the device was set up with. */
static void relist_if_safety_changed(void) {
    if (!g_hotplug_q) return;
    dispatch_async(g_hotplug_q, ^{
        if (atomic_load(&g_in_safety_us) != in_safety_setting()) relist_device();
    });
}

/* The reports can be off again after connect_box has enabled them [inferred]: the box finishes
   starting up after it is configured, and it is suspended and resumed when the Mac sleeps (c.f. the
   SL 4, which loses what the driver set at connect at both [measured on an SL 4]). So a while after connecting, and after the
   Mac wakes, the driver enables them again, streaming or not. */
#define SETTLE_CHECK_MS  2000
static void settle_check(void) {
    if (!atomic_load(&g_box_present)) return;   /* unplugged meanwhile */
    pthread_mutex_lock(&g_mutex);
    if (usb_ensure_hid()) reports_on();
    pthread_mutex_unlock(&g_mutex);
}

/* Open a newly attached box. The first open can be refused ("exclusive open of usb object failed")
   while macOS is still setting the box up, about 1 connect in 30: retry for about a second. */
#define CONNECT_TRIES    10
#define CONNECT_RETRY_MS 100
static void connect_box(int attempt) {
    if (!atomic_load(&g_box_present)) return;   /* unplugged meanwhile */
    /* Open it. */
    pthread_mutex_lock(&g_mutex);
    bool ok = usb_ensure_hid();
    pthread_mutex_unlock(&g_mutex);
    if (ok) {
        if (attempt > 0) LOG("%{public}s opened on attempt %d", sixty_model()->product, attempt + 1);
        relist_if_hal_stale();   /* the HAL may have set the device up before the mixer was open, so before g_late_input was known */
        /* Enable the reports again once the box has surely finished starting up (settle_check). */
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, SETTLE_CHECK_MS * NSEC_PER_MSEC), g_hotplug_q,
                       ^{ settle_check(); });
        return;
    }
    /* Refused: try again on the hot-plug queue shortly, up to CONNECT_TRIES times in all. */
    if (attempt + 1 < CONNECT_TRIES)
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, CONNECT_RETRY_MS * NSEC_PER_MSEC), g_hotplug_q,
                       ^{ connect_box(attempt + 1); });
    else
        LOG("%{public}s: could not open the mixer after %d attempts", sixty_model()->product, CONNECT_TRIES);
}

/* Hot-plug: USB devices appeared (on the hot-plug queue); svc_model picks out the mixers. */
static void on_usb_added(void *refcon, io_iterator_t iter) {
#if SIXTY_DEBUG
    /* While the simulator stands in for a mixer, a real one is left alone until it goes off. */
    if (sim_holds_usb(iter)) return;
#endif
    /* Which kinds arrived: running firmware and/or firmware updater, of the device's model (draining
       also re-arms the iterator). With no mixer attached, the first to arrive sets the model; a mixer
       of another model arriving while one is attached is left alone. */
    io_service_t s;
    bool audio = false, bootloader = false;
    while ((s = IOIteratorNext(iter))) {
        const SixtyModel *m = svc_model(s);
        if (m && !audio && !bootloader && !atomic_load(&g_box_present) && !atomic_load(&g_boot_mode))
            usb_set_model(m);
        if (m == sixty_model()) {
            if (svc_bcd(s) == BCD_UPDATER) bootloader = true;
            else                           audio = true;
        } else if (m) {
            LOG("Rane %{public}s connected while a %{public}s is attached: only one mixer is used at a time",
                m->product, sixty_model()->name);
        }
        IOObjectRelease(s);
    }
    if (!audio && !bootloader) return;
    bool was_published = device_published();

    /* A box with firmware: open it. */
    if (audio) {
        /* A new connection: its early read is judged afresh. */
        atomic_store(&g_early_state, EARLY_UNKNOWN);
        atomic_store(&g_in_dropouts, 0);
        atomic_store(&g_in_lost, 0);
        atomic_store(&g_in_lost_at, 0);
        atomic_store(&g_boot_mode, false);
        atomic_store(&g_box_present, true);
        LOG("%{public}s USB connected", sixty_model()->product);
        connect_box(0);
    }
    /* A box in its firmware updater: only note it, so clients can see it needs its firmware. */
    if (bootloader) {
        atomic_store(&g_boot_mode, true);
        note_bootloader_device();
    }
    /* The device has just appeared in the HAL's list: tell the HAL, which sets it up. */
    if (!was_published) {
        in_safety_apply();
        notify_device_list_changed();
    }
}

/* Hot-plug: USB devices went away (on the hot-plug queue). A removed device can't be asked what it was,
   so any removal looks at which mixers are still attached (scan_attached). */
static void on_usb_removed(void *refcon, io_iterator_t iter) {
    /* Drain the iterator (which re-arms it), noting whether the device the driver has open went; stop if
       nothing was actually removed. */
    pthread_mutex_lock(&g_mutex);
    io_service_t open_svc = g_dev ? g_dev.ioService : IO_OBJECT_NULL;
    if (open_svc) IOObjectRetain(open_svc);
    pthread_mutex_unlock(&g_mutex);
    io_service_t s;
    bool removed = false, ours = false;
    while ((s = IOIteratorNext(iter))) {
        if (open_svc && IOObjectIsEqualTo(s, open_svc)) ours = true;
        IOObjectRelease(s);
        removed = true;
    }
    if (open_svc) IOObjectRelease(open_svc);
    if (!removed) return;
    /* The removed service can no longer be asked what it was: see what is still attached. */
    bool audio, bootloader, other;
    scan_attached(&audio, &bootloader, &other);
    bool was_published = device_published();

    /* The box with firmware is gone, or the device the driver has open is (a box that restarted, whose
       new device arrived first): close everything that was open on it. */
    if ((!audio || ours) && atomic_load(&g_box_present)) {
        LOG("%{public}s USB disconnected", sixty_model()->product);
        if (!audio) atomic_store(&g_box_present, false);
        pthread_mutex_lock(&g_mutex);
        usb_close_all();
        /* The device leaves the HAL's list with the box, and a client using it again after a
           replug sends a new StartIO: start counting clients from zero. */
        if (g_io_clients) LOG("%u client(s) were streaming when the box was unplugged", g_io_clients);
        g_io_clients = 0;
        pthread_mutex_unlock(&g_mutex);
    }
    /* A box with firmware is still attached: open it (its arrival was handled while the old device was
       still open). */
    if (ours && audio) connect_box(0);
    /* Boot mode follows what is still attached (a box in its firmware updater); tell the HAL if the
       device left its list. */
    atomic_store(&g_boot_mode, bootloader);
    if (was_published != device_published()) notify_device_list_changed();
    /* No mixer of the device's model is left, but one of another model is (two were attached): take
       that one, as if it had just arrived. */
    if (!audio && !bootloader && other) {
        CFMutableDictionaryRef m = usb_matching();
        io_iterator_t it = 0;
        if (m && IOServiceGetMatchingServices(kIOMainPortDefault, m, &it) == KERN_SUCCESS) {
            on_usb_added(NULL, it);
            IOObjectRelease(it);
        }
    }
}

/* System sleep and wake: the box is suspended with the Mac and resumed after it (see settle_check).
   Sleep itself is always allowed. */
static io_connect_t g_pm_root;
static IONotificationPortRef g_pm_port;
static io_object_t g_pm_notifier;
static void on_power(void *refcon, io_service_t svc, natural_t msg, void *arg) {
    switch (msg) {
        case kIOMessageCanSystemSleep:
        case kIOMessageSystemWillSleep:
            IOAllowPowerChange(g_pm_root, (long)arg);
            break;
        case kIOMessageSystemHasPoweredOn:
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * SETTLE_CHECK_MS * NSEC_PER_MSEC), g_hotplug_q,
                           ^{ settle_check(); });
            break;
    }
}
static void start_power_monitor(void) {
    g_pm_root = IORegisterForSystemPower(NULL, &g_pm_port, on_power, &g_pm_notifier);
    if (!g_pm_root) { LOG("System wake notifications could not be set up: the reports aren't enabled again after a wake"); return; }
    IONotificationPortSetDispatchQueue(g_pm_port, g_hotplug_q);
}

/* Watch for the box being plugged in and unplugged, and handle one already attached. */
static void start_hotplug_monitor(void) {
    /* A serial queue for hot-plug work, and an IOKit notification port that delivers onto it. */
    dispatch_queue_t hq = g_hotplug_q = dispatch_queue_create("com.rane.sixty.hotplug", DISPATCH_QUEUE_SERIAL);
    g_notify_port = IONotificationPortCreate(kIOMainPortDefault);
    IONotificationPortSetDispatchQueue(g_notify_port, hq);

    /* Notifications for USB devices arriving and leaving (both delivered on the hot-plug queue;
       on_usb_added and on_usb_removed pick out the mixers). */
    kern_return_t k1 = IOServiceAddMatchingNotification(g_notify_port, kIOFirstMatchNotification, usb_matching(),
                                                        on_usb_added, NULL, &g_added_iter);
    kern_return_t k2 = IOServiceAddMatchingNotification(g_notify_port, kIOTerminatedNotification, usb_matching(),
                                                        on_usb_removed, NULL, &g_removed_iter);
    if (k1 != KERN_SUCCESS || k2 != KERN_SUCCESS)
        LOG("USB hot-plug notifications could not be set up (0x%x, 0x%x): plug and unplug won't be seen", k1, k2);

    /* Each iterator must be drained once to arm it. Do that on the hot-plug queue too, so a box
       already attached is handled there like any later arrival (not inside Initialize), after logging
       what the driver can see. */
    dispatch_async(hq, ^{
        usb_log_visible();
        on_usb_added(NULL, g_added_iter);
        io_service_t o;
        while ((o = IOIteratorNext(g_removed_iter))) IOObjectRelease(o);
    });
}

#if SIXTY_DEBUG
#include "SixtySim.m"
#endif

/* ============================================================================
 * CoreAudio AudioServerPlugIn Interface
 * ============================================================================ */

static HRESULT SIXTY_QueryInterface(void *inDriver, REFIID inUUID, LPVOID *outInterface) {
    CFUUIDRef req = CFUUIDCreateFromUUIDBytes(NULL, inUUID);
    CFUUIDRef iunk = IUnknownUUID;
    CFUUIDRef p2 = kAudioServerPlugInDriverInterfaceUUID;
    if (CFEqual(req, iunk) || CFEqual(req, p2)) {
        CFRelease(req);
        g_ref_count++;
        *outInterface = inDriver;
        return kAudioHardwareNoError;
    }
    CFRelease(req);
    *outInterface = NULL;
    return E_NOINTERFACE;
}

static ULONG SIXTY_AddRef(void *inDriver) { return ++g_ref_count; }
static ULONG SIXTY_Release(void *inDriver) { return g_ref_count > 0 ? --g_ref_count : 0; }

static OSStatus SIXTY_Initialize(AudioServerPlugInDriverRef inDriver, AudioServerPlugInHostRef inHost) {
    g_log = os_log_create("com.rane.sixty", "HAL");
    g_host = inHost;
    g_unsol_notify_q = dispatch_queue_create("com.rane.sixty.notify", DISPATCH_QUEUE_SERIAL);
    in_safety_load();
    midi_settings_load();
    in_safety_apply();
    mach_timebase_info(&g_tb);
    clk_reset();
    start_hotplug_monitor();
    start_power_monitor();
    LOG("SixtyDevice %{public}s (%{public}s) AudioServerPlugIn Initialized", SIXTY_VERSION, SIXTY_DEBUG ? "DEBUG" : "release");
    return kAudioHardwareNoError;
}

static OSStatus SIXTY_CreateDevice(AudioServerPlugInDriverRef d, CFDictionaryRef desc, const AudioServerPlugInClientInfo *ci, AudioObjectID *outID) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus SIXTY_DestroyDevice(AudioServerPlugInDriverRef d, AudioObjectID id) { return kAudioHardwareUnsupportedOperationError; }
static OSStatus SIXTY_AddDeviceClient(AudioServerPlugInDriverRef d, AudioObjectID id, const AudioServerPlugInClientInfo *ci) { return kAudioHardwareNoError; }
static OSStatus SIXTY_RemoveDeviceClient(AudioServerPlugInDriverRef d, AudioObjectID id, const AudioServerPlugInClientInfo *ci) { return kAudioHardwareNoError; }
/* The device never asks the HAL for a configuration change: its rate is fixed, and its formats change
   only with the model, while it is out of the HAL's list (on_usb_removed). */
static OSStatus SIXTY_PerformDeviceConfigurationChange(AudioServerPlugInDriverRef d, AudioObjectID id, UInt64 action, void *info) { return kAudioHardwareNoError; }
/* A client asks for a rate: only 48 kHz, the device's, is accepted. */
static OSStatus request_sample_rate(Float64 rate) {
    if (rate == g_sr) return kAudioHardwareNoError;
    LOG("A client asked for %.0f Hz: the mixers run at %.0f Hz only", rate, g_sr);
    return kAudioDeviceUnsupportedFormatError;
}
static OSStatus SIXTY_AbortDeviceConfigurationChange(AudioServerPlugInDriverRef d, AudioObjectID id, UInt64 action, void *info) { return kAudioHardwareNoError; }

/* The driver's own properties, declared so that the HAL passes them on to clients (the Api frameworks, sixtypanel, the
   MIDI driver): one that isn't here gives a client 'who?'. */
static const AudioServerPlugInCustomPropertyInfo kCustomProps[] = {
    { kSixtyPropHIDCommand,   kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, kAudioServerPlugInCustomPropertyDataTypeNone },
    { kSixtyPropStatus,       kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, kAudioServerPlugInCustomPropertyDataTypeNone },
    { kSixtyPropUnsolQueue,   kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, kAudioServerPlugInCustomPropertyDataTypeNone },
    { kSixtyPropMeters,       kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, kAudioServerPlugInCustomPropertyDataTypeNone },
    { kSixtyPropInSafety,     kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, kAudioServerPlugInCustomPropertyDataTypeNone },
    { kSixtyPropMidiSettings, kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, kAudioServerPlugInCustomPropertyDataTypeNone },
};
#define CUSTOM_PROPS_N (sizeof kCustomProps / sizeof *kCustomProps)

static Boolean SIXTY_HasProperty(AudioServerPlugInDriverRef d, AudioObjectID oid, pid_t pid, const AudioObjectPropertyAddress *addr) {
    if (!addr) return false;
    AudioObjectPropertySelector s = addr->mSelector;
    AudioObjectPropertyScope sc = addr->mScope;

    /* The plug-in object */
    if (oid == kObjPlugIn) {
        switch (s) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
            case kAudioObjectPropertyManufacturer:
            case kAudioObjectPropertyOwnedObjects:
            case kAudioPlugInPropertyDeviceList:
            case kAudioPlugInPropertyTranslateUIDToDevice:
            case kAudioPlugInPropertyResourceBundle:
#if SIXTY_DEBUG
            /* The simulator's switch */
            case kAudioObjectPropertyCustomPropertyInfoList:
            case kSixtyPropSim:
#endif
                return true;
        }
        return false;
    }
    /* The device, including the driver's custom properties ('sixh', 'sixs', 'sixq') */
    if (oid == kObjDevice) {
        switch (s) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
            case kAudioObjectPropertyName:
            case kAudioObjectPropertyManufacturer:
            case kAudioObjectPropertyModelName:
            case kAudioObjectPropertyOwnedObjects:
            case kAudioObjectPropertyControlList:   /* none: the mixers have their own controls (see the size) */
            case kAudioDevicePropertyDeviceUID:
            case kAudioDevicePropertyModelUID:
            case kAudioDevicePropertyTransportType:
            case kAudioDevicePropertyRelatedDevices:
            case kAudioDevicePropertyClockDomain:
            case kAudioDevicePropertyDeviceIsAlive:
            case kAudioDevicePropertyDeviceIsRunning:
            case kAudioDevicePropertyDeviceCanBeDefaultDevice:
            case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
            case kAudioDevicePropertyLatency:
            case kAudioDevicePropertyStreams:
            case kAudioDevicePropertySafetyOffset:
            case kAudioDevicePropertyNominalSampleRate:
            case kAudioDevicePropertyAvailableNominalSampleRates:
            case kAudioDevicePropertyIsHidden:
            case kAudioDevicePropertyZeroTimeStampPeriod:
            case kAudioDevicePropertyPreferredChannelsForStereo:
            case kAudioDevicePropertyPreferredChannelLayout:
            case kAudioObjectPropertyElementName:
            case kSixtyPropHIDCommand:
            case kSixtyPropStatus:
            case kSixtyPropUnsolQueue:
            case kSixtyPropMeters:
            case kSixtyPropInSafety:
            case kSixtyPropMidiSettings:
            case kAudioObjectPropertyCustomPropertyInfoList:
                return true;
        }
        return false;
    }
    /* The input and output streams */
    if (oid == kObjStreamIn || oid == kObjStreamOut) {
        switch (s) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner:
            case kAudioObjectPropertyName:
            case kAudioObjectPropertyOwnedObjects:
            case kAudioStreamPropertyIsActive:
            case kAudioStreamPropertyDirection:
            case kAudioStreamPropertyTerminalType:
            case kAudioStreamPropertyStartingChannel:
            case kAudioStreamPropertyLatency:
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat:
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats:
                return true;
        }
        return false;
    }
    (void)sc;
    return false;
}

static OSStatus SIXTY_IsPropertySettable(AudioServerPlugInDriverRef d, AudioObjectID oid, pid_t pid, const AudioObjectPropertyAddress *addr, Boolean *outSettable) {
    *outSettable = false;
#if SIXTY_DEBUG
    if (oid == kObjPlugIn && addr->mSelector == kSixtyPropSim) *outSettable = true;   /* the simulator's switch */
#endif
    if (oid == kObjDevice && (addr->mSelector == kAudioDevicePropertyNominalSampleRate || addr->mSelector == kSixtyPropHIDCommand ||
                              addr->mSelector == kSixtyPropInSafety || addr->mSelector == kSixtyPropMidiSettings)) {
        *outSettable = true;
    } else if ((oid == kObjStreamIn || oid == kObjStreamOut) &&
               (addr->mSelector == kAudioStreamPropertyVirtualFormat || addr->mSelector == kAudioStreamPropertyPhysicalFormat)) {
        *outSettable = true;
    }
    return kAudioHardwareNoError;
}

/* kAudioObjectPropertyOwnedObjects can carry a qualifier: a list of class IDs. Only objects of
   one of those classes (or of a class derived from it) are returned; no qualifier means all. */
static bool owned_class_wanted(UInt32 qsz, const void *qd, AudioClassID cls) {
    UInt32 n = qd ? qsz / sizeof(AudioClassID) : 0;
    if (n == 0) return true;
    const AudioClassID *c = (const AudioClassID *)qd;
    for (UInt32 i = 0; i < n; i++)
        if (c[i] == cls || c[i] == kAudioObjectClassID) return true;
    return false;
}

/* The device's owned objects in a scope, filtered by the class qualifier: the streams. */
#define DEVICE_NOWNED   2   /* the two streams */
static UInt32 device_owned_objects(AudioObjectPropertyScope sc, UInt32 qsz, const void *qd, AudioObjectID ids[DEVICE_NOWNED]) {
    UInt32 n = 0;
    bool in = sc != kAudioObjectPropertyScopeOutput, out = sc != kAudioObjectPropertyScopeInput;
    if (in  && owned_class_wanted(qsz, qd, kAudioStreamClassID)) ids[n++] = kObjStreamIn;
    if (out && owned_class_wanted(qsz, qd, kAudioStreamClassID)) ids[n++] = kObjStreamOut;
    return n;
}

/* The device's UID (the caller releases it). One per model, so what the HAL and apps keep for a device
   (the default device, an app's choice, its channel setup) stays with the model it was set for: the models
   have different channels. */
static CFStringRef device_uid_copy(void) {
    return CFStringCreateWithFormat(NULL, NULL, CFSTR("com.rane.sixty.hal.device.%s"), sixty_model()->uid);
}

/* The device's name or model name: the model's, with " (SIMULATED)" while the simulator stands in for the
   mixer, or " (SIMULATED REPLAY)" while it replays a tester's results, so every app shows it (the caller
   releases it). */
static CFStringRef device_name_copy(const char *name) {
#if SIXTY_DEBUG
    if (sim_on()) return CFStringCreateWithFormat(NULL, NULL, CFSTR("%s%s"), name, sim_name_mark());
#endif
    return CFStringCreateWithCString(NULL, name, kCFStringEncodingUTF8);
}

/* The model's channels in a direction: a stream's, or a scope's (the output's for the global scope). */
static UInt32 stream_nch(AudioObjectID oid) {
    return oid == kObjStreamIn ? sixty_model()->nch_in : sixty_model()->nch_out;
}
static UInt32 scope_nch(AudioObjectPropertyScope sc) {
    return sc == kAudioObjectPropertyScopeInput ? sixty_model()->nch_in : sixty_model()->nch_out;
}

/* The format of a stream of nch channels (the model's, for its direction). */
static void fill_asbd(AudioStreamBasicDescription *a, Float64 sr, UInt32 nch) {
    memset(a, 0, sizeof(*a));
    a->mSampleRate       = sr;
    a->mFormatID         = kAudioFormatLinearPCM;
    a->mFormatFlags      = kAudioFormatFlagIsFloat | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked;
    a->mBytesPerPacket   = nch * sizeof(Float32);
    a->mFramesPerPacket  = 1;
    a->mBytesPerFrame    = nch * sizeof(Float32);
    a->mChannelsPerFrame = nch;
    a->mBitsPerChannel   = 32;
}

static OSStatus SIXTY_GetPropertyDataSize(AudioServerPlugInDriverRef d, AudioObjectID oid, pid_t pid, const AudioObjectPropertyAddress *addr, UInt32 qsz, const void *qd, UInt32 *outSize) {
    AudioObjectPropertySelector s = addr->mSelector;
    AudioObjectPropertyScope sc = addr->mScope;

    /* The plug-in object */
    if (oid == kObjPlugIn) {
        switch (s) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner: *outSize = sizeof(AudioClassID); return 0;
            case kAudioObjectPropertyManufacturer:
            case kAudioPlugInPropertyResourceBundle: *outSize = sizeof(CFStringRef); return 0;
            case kAudioObjectPropertyOwnedObjects:
                *outSize = (device_published() && owned_class_wanted(qsz, qd, kAudioDeviceClassID)) ? sizeof(AudioObjectID) : 0;
                return 0;
            case kAudioPlugInPropertyDeviceList: *outSize = device_published() ? sizeof(AudioObjectID) : 0; return 0;
            case kAudioPlugInPropertyTranslateUIDToDevice: *outSize = sizeof(AudioObjectID); return 0;
#if SIXTY_DEBUG
            /* The simulator's switch */
            case kAudioObjectPropertyCustomPropertyInfoList: *outSize = sizeof(AudioServerPlugInCustomPropertyInfo); return 0;
            case kSixtyPropSim: *outSize = sizeof(CFPropertyListRef); return 0;
#endif
        }
    }
    /* The device, including the driver's custom properties */
    if (oid == kObjDevice) {
        switch (s) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner: *outSize = sizeof(AudioClassID); return 0;
            case kAudioObjectPropertyName:
            case kAudioObjectPropertyManufacturer:
            case kAudioObjectPropertyModelName:
            case kAudioDevicePropertyDeviceUID:
            case kAudioDevicePropertyModelUID:
            case kAudioObjectPropertyElementName: *outSize = sizeof(CFStringRef); return 0;
            case kAudioDevicePropertyTransportType:
            case kAudioDevicePropertyClockDomain:
            case kAudioDevicePropertyDeviceIsAlive:
            case kAudioDevicePropertyDeviceIsRunning:
            case kAudioDevicePropertyDeviceCanBeDefaultDevice:
            case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice:
            case kAudioDevicePropertyLatency:
            case kAudioDevicePropertySafetyOffset:
            case kAudioDevicePropertyIsHidden:
            case kAudioDevicePropertyZeroTimeStampPeriod: *outSize = sizeof(UInt32); return 0;
            case kAudioDevicePropertyRelatedDevices: *outSize = sizeof(AudioObjectID); return 0;
            case kAudioObjectPropertyOwnedObjects: {
                AudioObjectID ids[DEVICE_NOWNED];
                *outSize = device_owned_objects(sc, qsz, qd, ids) * sizeof(AudioObjectID);
                return 0;
            }
            /* The device's controls: none (no volume, mute or thru: the mixers have their own). The driver
               didn't answer this, and CoreAudio dropped its device as it added it [measured: macOS 27.0.1,
               the debug driver's simulated mixer: coreaudiod logged "Caught exception trying to add device"
               right after a size query that failed with 'who?', unknown property]. That the query was this
               one is [inferred]: the log hides the selector, and this is the one property the SL 4's device
               answers (and is added) that this one didn't, every other selector the SDK names agreeing
               between HasProperty and the size. */
            case kAudioObjectPropertyControlList: *outSize = 0; return 0;
            case kAudioDevicePropertyStreams:
                if (sc == kAudioObjectPropertyScopeInput || sc == kAudioObjectPropertyScopeOutput) *outSize = sizeof(AudioObjectID);
                else *outSize = 2 * sizeof(AudioObjectID);
                return 0;
            case kAudioDevicePropertyNominalSampleRate: *outSize = sizeof(Float64); return 0;
            case kAudioDevicePropertyAvailableNominalSampleRates: *outSize = sizeof(AudioValueRange); return 0;
            case kAudioDevicePropertyPreferredChannelsForStereo: *outSize = 2 * sizeof(UInt32); return 0;
            case kAudioDevicePropertyPreferredChannelLayout:
                *outSize = offsetof(AudioChannelLayout, mChannelDescriptions) + scope_nch(sc) * sizeof(AudioChannelDescription);
                return 0;
            case kSixtyPropHIDCommand:
            case kSixtyPropStatus:
            case kSixtyPropUnsolQueue:
            case kSixtyPropMeters:
            case kSixtyPropMidiSettings: *outSize = sizeof(CFDataRef); return 0;
            case kSixtyPropInSafety: *outSize = sizeof(CFNumberRef); return 0;
            case kAudioObjectPropertyCustomPropertyInfoList: *outSize = sizeof kCustomProps; return 0;
        }
    }
    /* The input and output streams */
    if (oid == kObjStreamIn || oid == kObjStreamOut) {
        switch (s) {
            case kAudioObjectPropertyBaseClass:
            case kAudioObjectPropertyClass:
            case kAudioObjectPropertyOwner: *outSize = sizeof(AudioClassID); return 0;
            case kAudioObjectPropertyName: *outSize = sizeof(CFStringRef); return 0;
            case kAudioObjectPropertyOwnedObjects: *outSize = 0; return 0;
            case kAudioStreamPropertyIsActive:
            case kAudioStreamPropertyDirection:
            case kAudioStreamPropertyTerminalType:
            case kAudioStreamPropertyStartingChannel:
            case kAudioStreamPropertyLatency: *outSize = sizeof(UInt32); return 0;
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat: *outSize = sizeof(AudioStreamBasicDescription); return 0;
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats: *outSize = sizeof(AudioStreamRangedDescription); return 0;
        }
    }
    return kAudioHardwareUnknownPropertyError;
}

static OSStatus get_property_data(AudioServerPlugInDriverRef d, AudioObjectID oid, pid_t pid, const AudioObjectPropertyAddress *addr, UInt32 qsz, const void *qd, UInt32 inSize, UInt32 *outSize, void *outData) {
    AudioObjectPropertySelector s = addr->mSelector;
    AudioObjectPropertyScope sc = addr->mScope;

    /* The plug-in object */
    if (oid == kObjPlugIn) {
        switch (s) {
            case kAudioObjectPropertyBaseClass: *(AudioClassID*)outData = kAudioObjectClassID; *outSize = sizeof(AudioClassID); return 0;
            case kAudioObjectPropertyClass: *(AudioClassID*)outData = kAudioPlugInClassID; *outSize = sizeof(AudioClassID); return 0;
            case kAudioObjectPropertyOwner: *(AudioObjectID*)outData = kAudioObjectUnknown; *outSize = sizeof(AudioObjectID); return 0;
            case kAudioObjectPropertyManufacturer: *(CFStringRef*)outData = CFSTR("Rane Corporation"); *outSize = sizeof(CFStringRef); return 0;
            case kAudioPlugInPropertyResourceBundle: *(CFStringRef*)outData = CFSTR(""); *outSize = sizeof(CFStringRef); return 0;
            case kAudioObjectPropertyOwnedObjects:
            case kAudioPlugInPropertyDeviceList:
                if (s == kAudioObjectPropertyOwnedObjects && !owned_class_wanted(qsz, qd, kAudioDeviceClassID)) {
                    *outSize = 0;
                } else if (device_published() && inSize >= sizeof(AudioObjectID)) {
                    *(AudioObjectID*)outData = kObjDevice; *outSize = sizeof(AudioObjectID);
                } else {
                    *outSize = 0;
                }
                return 0;
            case kAudioPlugInPropertyTranslateUIDToDevice: {
                CFStringRef u = (qd && qsz >= sizeof(CFStringRef)) ? *(CFStringRef*)qd : NULL;
                CFStringRef mine = device_uid_copy();
                *(AudioObjectID*)outData = (device_published() && u && mine && CFEqual(u, mine))
                                         ? kObjDevice : kAudioObjectUnknown;
                if (mine) CFRelease(mine);
                *outSize = sizeof(AudioObjectID);
                return 0;
            }
#if SIXTY_DEBUG
            /* The simulator's switch, declared so the HAL marshals it to sixtysim, and its state. */
            case kAudioObjectPropertyCustomPropertyInfoList: {
                static const AudioServerPlugInCustomPropertyInfo sim = {
                    kSixtyPropSim, kAudioServerPlugInCustomPropertyDataTypeCFPropertyList, kAudioServerPlugInCustomPropertyDataTypeNone
                };
                UInt32 n = inSize >= sizeof sim ? 1 : 0;
                memcpy(outData, &sim, n * sizeof sim);
                *outSize = n * sizeof sim;
                return 0;
            }
            case kSixtyPropSim:
                *(CFPropertyListRef*)outData = sim_status_copy();
                *outSize = sizeof(CFPropertyListRef);
                return 0;
#endif
        }
    }

    /* The device, including the driver's custom properties */
    if (oid == kObjDevice) {
        switch (s) {
            case kAudioObjectPropertyBaseClass: *(AudioClassID*)outData = kAudioObjectClassID; *outSize = sizeof(AudioClassID); return 0;
            case kAudioObjectPropertyClass: *(AudioClassID*)outData = kAudioDeviceClassID; *outSize = sizeof(AudioClassID); return 0;
            case kAudioObjectPropertyOwner: *(AudioObjectID*)outData = kObjPlugIn; *outSize = sizeof(AudioObjectID); return 0;
            case kAudioObjectPropertyName:
                *(CFStringRef*)outData = device_name_copy(sixty_model()->name);
                *outSize = sizeof(CFStringRef); return 0;
            case kAudioObjectPropertyManufacturer: *(CFStringRef*)outData = CFSTR("Rane Corporation"); *outSize = sizeof(CFStringRef); return 0;
            case kAudioObjectPropertyModelName:
                *(CFStringRef*)outData = device_name_copy(sixty_model()->product);
                *outSize = sizeof(CFStringRef); return 0;
            case kAudioDevicePropertyDeviceUID: *(CFStringRef*)outData = device_uid_copy(); *outSize = sizeof(CFStringRef); return 0;
            case kAudioDevicePropertyModelUID:
                *(CFStringRef*)outData = CFStringCreateWithFormat(NULL, NULL, CFSTR("com.rane.sixty.hal.model.%s"), sixty_model()->uid);
                *outSize = sizeof(CFStringRef); return 0;
            case kAudioDevicePropertyTransportType: *(UInt32*)outData = kAudioDeviceTransportTypeUSB; *outSize = sizeof(UInt32); return 0;
            case kAudioDevicePropertyRelatedDevices: *(AudioObjectID*)outData = kObjDevice; *outSize = sizeof(AudioObjectID); return 0;
            case kAudioDevicePropertyClockDomain:
                /* 'RAN6': the mixers' own, c.f. the SL 4's 'RAN4': a mixer and an SL box on one Mac run on
                   separate clocks */
                *(UInt32*)outData = 0x52414E36; *outSize = sizeof(UInt32); return 0;
            case kAudioDevicePropertyDeviceIsAlive: *(UInt32*)outData = device_published() ? 1 : 0; *outSize = sizeof(UInt32); return 0;
            case kAudioDevicePropertyDeviceIsRunning: *(UInt32*)outData = (g_io_clients > 0) ? 1 : 0; *outSize = sizeof(UInt32); return 0;
            case kAudioDevicePropertyDeviceCanBeDefaultDevice:
            case kAudioDevicePropertyDeviceCanBeDefaultSystemDevice: *(UInt32*)outData = 1; *outSize = sizeof(UInt32); return 0;
            case kAudioDevicePropertyLatency:
                *(UInt32*)outData = (sc == kAudioObjectPropertyScopeOutput) ? out_latency_frames() : IN_DEVICE_LATENCY_FRAMES;
                *outSize = sizeof(UInt32); return 0;
            case kAudioDevicePropertySafetyOffset:
                if (sc == kAudioObjectPropertyScopeInput) {
                    int now = atomic_load(&g_in_safety_us);
                    if (atomic_exchange(&g_hal_safety_us, now) != now) DBG_LOG("DBG the HAL read the input safety offset: %.1f ms", now / 1000.0);
                }
                *(UInt32*)outData = (sc == kAudioObjectPropertyScopeInput) ? in_safety_frames() : out_safety_frames();
                *outSize = sizeof(UInt32); return 0;
            case kAudioDevicePropertyIsHidden: *(UInt32*)outData = 0; *outSize = sizeof(UInt32); return 0;
            case kAudioDevicePropertyZeroTimeStampPeriod: *(UInt32*)outData = ZTS_PERIOD_FRAMES; *outSize = sizeof(UInt32); return 0;
            case kAudioObjectPropertyOwnedObjects: {
                AudioObjectID ids[DEVICE_NOWNED];
                UInt32 n = device_owned_objects(sc, qsz, qd, ids);
                memcpy(outData, ids, n * sizeof(AudioObjectID));
                *outSize = n * sizeof(AudioObjectID);
                return 0;
            }
            case kAudioObjectPropertyControlList: *outSize = 0; return 0;   /* none (see the size) */
            case kAudioDevicePropertyStreams: {
                AudioObjectID *ids = (AudioObjectID*)outData;
                if (sc == kAudioObjectPropertyScopeInput) { ids[0] = kObjStreamIn; *outSize = sizeof(AudioObjectID); }
                else if (sc == kAudioObjectPropertyScopeOutput) { ids[0] = kObjStreamOut; *outSize = sizeof(AudioObjectID); }
                else { ids[0] = kObjStreamIn; ids[1] = kObjStreamOut; *outSize = 2 * sizeof(AudioObjectID); }
                return 0;
            }
            case kAudioDevicePropertyNominalSampleRate: *(Float64*)outData = g_sr; *outSize = sizeof(Float64); return 0;
            case kAudioDevicePropertyAvailableNominalSampleRates: {
                /* 48 kHz only (g_sr): the mixers have no other rate. */
                AudioValueRange *r = (AudioValueRange*)outData;
                r[0].mMinimum = g_sr; r[0].mMaximum = g_sr;
                *outSize = sizeof(AudioValueRange);
                return 0;
            }
            case kAudioDevicePropertyPreferredChannelsForStereo: {
                UInt32 *c = (UInt32*)outData; c[0] = 1; c[1] = 2; *outSize = 2 * sizeof(UInt32); return 0;
            }
            case kAudioDevicePropertyPreferredChannelLayout: {
                AudioChannelLayout *l = (AudioChannelLayout*)outData;
                l->mChannelLayoutTag = kAudioChannelLayoutTag_UseChannelDescriptions;
                l->mChannelBitmap = 0;
                UInt32 nch = scope_nch(sc);
                l->mNumberChannelDescriptions = nch;
                for (UInt32 i = 0; i < nch; i++) {
                    l->mChannelDescriptions[i].mChannelLabel = kAudioChannelLabel_Discrete_0 + i;
                    l->mChannelDescriptions[i].mChannelFlags = 0;
                }
                *outSize = offsetof(AudioChannelLayout, mChannelDescriptions) + nch * sizeof(AudioChannelDescription);
                return 0;
            }
            case kAudioObjectPropertyElementName: {
                /* The model's channel names (SixtyModels.h) [inferred]; the descriptors name the channels
                   only "CH1 Out".."CH10 Out" and "CH1 In".."CH12 In" [read]. */
                const SixtyModel *m = sixty_model();
                UInt32 el = addr->mElement;
                if (el >= 1 && el <= scope_nch(sc)) {
                    const char *nm = (sc == kAudioObjectPropertyScopeInput) ? m->in_names[el-1] : m->out_names[el-1];
                    *(CFStringRef*)outData = CFStringCreateWithCString(NULL, nm, kCFStringEncodingUTF8);
                } else {
                    *(CFStringRef*)outData = CFSTR("");
                }
                *outSize = sizeof(CFStringRef);
                return 0;
            }
            case kAudioObjectPropertyCustomPropertyInfoList: {
                UInt32 n = inSize / sizeof(AudioServerPlugInCustomPropertyInfo);
                if (n > CUSTOM_PROPS_N) n = CUSTOM_PROPS_N;
                memcpy(outData, kCustomProps, n * sizeof(AudioServerPlugInCustomPropertyInfo));
                *outSize = n * sizeof(AudioServerPlugInCustomPropertyInfo);
                return 0;
            }
            case kSixtyPropHIDCommand: {
                /* The reply to this client's last 'sixh' write (sent then), once; never sends. */
                uint8_t reply[HID_REPORT_LEN] = {0};
                /* Take this client's pending reply, if any (all zeros if none). */
                pthread_mutex_lock(&g_mutex);
                for (int i = 0; i < HID_CLIENTS; i++)
                    if (g_hid_replies[i].used && g_hid_replies[i].pid == pid && g_hid_replies[i].pending) {
                        memcpy(reply, g_hid_replies[i].reply, HID_REPORT_LEN);
                        g_hid_replies[i].pending = false;
                    }
                pthread_mutex_unlock(&g_mutex);
                /* Return it as a new CFData, which the caller releases. */
                *(CFDataRef*)outData = CFDataCreate(kCFAllocatorDefault, reply, HID_REPORT_LEN);
                *outSize = sizeof(CFDataRef);
                return 0;
            }
            case kSixtyPropStatus: {
                /* The status packet: fill in the live fields (the HID code keeps the rest up to
                   date), then return a copy as CFData. */
                pthread_mutex_lock(&g_mutex);
                ST_LOCK();
                g_st.connected = atomic_load(&g_hw_connected) ? 1 : 0;
                g_st.streaming = atomic_load(&g_io_running) ? 1 : 0;
                g_st.sample_rate = (uint32_t)g_sr;
                g_st.cap_frames = atomic_load(&g_total_cap_frames);
                g_st.play_frames = atomic_load(&g_total_play_frames);
                g_st.boot_mode = atomic_load(&g_boot_mode) ? 1 : 0;
                g_st.debug_build = SIXTY_DEBUG ? 1 : 0;
                g_st.in_safety_us = (uint32_t)atomic_load(&g_in_safety_us);
                g_st.early_read = atomic_load(&g_early_state);
                g_st.in_safety_auto_us = (uint32_t)in_safety_auto();
                g_st.hub_depth = atomic_load(&g_hub_depth);
                g_st.in_dropouts = atomic_load(&g_in_dropouts);
                g_st.in_lost = atomic_load(&g_in_lost);
                g_st.in_lost_at = (uint64_t)atomic_load(&g_in_lost_at);
#if SIXTY_DEBUG
                g_st.simulated = sim_on() ? sim_status_mark() : 0;
#endif
                SixtyStatusPacket copy = g_st;
                ST_UNLOCK();
                pthread_mutex_unlock(&g_mutex);
                *(CFDataRef*)outData = CFDataCreate(kCFAllocatorDefault, (const UInt8*)&copy, sizeof(copy));
                *outSize = sizeof(CFDataRef);
                return 0;
            }
            case kSixtyPropInSafety: {
                /* The input safety offset setting, in us (the status says what the HAL is using). */
                int us = in_safety_setting();
                *(CFNumberRef*)outData = CFNumberCreate(kCFAllocatorDefault, kCFNumberIntType, &us);
                *outSize = sizeof(CFNumberRef);
                return 0;
            }
            case kSixtyPropMidiSettings: {
                /* The attached model's MIDI settings, as a CFData holding a SixtyMidiSettingsBlock. */
                const SixtyModel *m = sixty_model();
                SixtyMidiSettingsBlock b = { .model_pid = m->pid };
                os_unfair_lock_lock(&g_midi_lock);
                b.s = g_midi_settings[model_index(m)];
                b.channel_sets = g_midi_channel_sets[model_index(m)];
                b.clock_sets = g_midi_clock_sets[model_index(m)];
                os_unfair_lock_unlock(&g_midi_lock);
                *(CFDataRef*)outData = CFDataCreate(kCFAllocatorDefault, (const UInt8*)&b, sizeof b);
                *outSize = sizeof(CFDataRef);
                return 0;
            }
            case kSixtyPropMeters: {
                /* The peaks since the last read, each reset as it is taken; reading also keeps the
                   meters running for another METER_IDLE_MS. */
                Float32 v[METER_MAX];
                UInt32 n = meter_take(pid, v);
                *(CFDataRef*)outData = CFDataCreate(kCFAllocatorDefault, (const UInt8*)v, n * sizeof(Float32));
                *outSize = sizeof(CFDataRef);
                return 0;
            }
            case kSixtyPropUnsolQueue: {
                /* This client's reports since its last read, oldest first. */
                pthread_mutex_lock(&g_unsol_mtx);
                /* Its read position; if it fell over UNSOL_Q_MAX behind, skip to the oldest kept. */
                uint64_t *r = unsol_cursor(pid);
                if (g_unsol_w - *r > UNSOL_Q_MAX) *r = g_unsol_w - UNSOL_Q_MAX;
                /* Copy every report from there to the newest, moving its position past them. */
                CFMutableDataRef md = CFDataCreateMutable(kCFAllocatorDefault, (CFIndex)(g_unsol_w - *r) * HID_REPORT_LEN);
                for (; *r < g_unsol_w; (*r)++) CFDataAppendBytes(md, g_unsol_q[*r % UNSOL_Q_MAX], HID_REPORT_LEN);
                pthread_mutex_unlock(&g_unsol_mtx);
                *(CFDataRef*)outData = md;
                *outSize = sizeof(CFDataRef);
                return 0;
            }
        }
    }

    /* The input and output streams */
    if (oid == kObjStreamIn || oid == kObjStreamOut) {
        switch (s) {
            case kAudioObjectPropertyBaseClass: *(AudioClassID*)outData = kAudioObjectClassID; *outSize = sizeof(AudioClassID); return 0;
            case kAudioObjectPropertyClass: *(AudioClassID*)outData = kAudioStreamClassID; *outSize = sizeof(AudioClassID); return 0;
            case kAudioObjectPropertyOwner: *(AudioObjectID*)outData = kObjDevice; *outSize = sizeof(AudioObjectID); return 0;
            case kAudioObjectPropertyName:
                *(CFStringRef*)outData = CFStringCreateWithFormat(NULL, NULL, CFSTR("%s %s Stream"), sixty_model()->name,
                                                                  oid == kObjStreamIn ? "Input" : "Output");
                *outSize = sizeof(CFStringRef); return 0;
            case kAudioStreamPropertyIsActive: *(UInt32*)outData = 1; *outSize = sizeof(UInt32); return 0;
            case kAudioStreamPropertyDirection: *(UInt32*)outData = (oid == kObjStreamIn) ? 1 : 0; *outSize = sizeof(UInt32); return 0;
            case kAudioStreamPropertyTerminalType:
                *(UInt32*)outData = (oid == kObjStreamIn) ? kAudioStreamTerminalTypeLine : kAudioStreamTerminalTypeSpeaker;
                *outSize = sizeof(UInt32); return 0;
            case kAudioStreamPropertyStartingChannel: *(UInt32*)outData = 1; *outSize = sizeof(UInt32); return 0;
            case kAudioStreamPropertyLatency:
                /* Clients add device and stream latency: OUT_STREAM_LATENCY_MS on the output stream
                   and none on the input (see IN_DEVICE_LATENCY_FRAMES for the measured totals). */
                *(UInt32*)outData = (oid == kObjStreamOut) ? out_stream_latency_frames() : 0;
                *outSize = sizeof(UInt32); return 0;
            case kAudioStreamPropertyVirtualFormat:
            case kAudioStreamPropertyPhysicalFormat:
                fill_asbd((AudioStreamBasicDescription*)outData, g_sr, stream_nch(oid));
                *outSize = sizeof(AudioStreamBasicDescription);
                return 0;
            case kAudioStreamPropertyAvailableVirtualFormats:
            case kAudioStreamPropertyAvailablePhysicalFormats: {
                /* One format, at 48 kHz (see kAudioDevicePropertyAvailableNominalSampleRates). */
                AudioStreamRangedDescription *rd = (AudioStreamRangedDescription*)outData;
                fill_asbd(&rd[0].mFormat, g_sr, stream_nch(oid));
                rd[0].mSampleRateRange.mMinimum = g_sr; rd[0].mSampleRateRange.mMaximum = g_sr;
                *outSize = sizeof(AudioStreamRangedDescription);
                return 0;
            }
        }
    }
    return kAudioHardwareUnknownPropertyError;
}

/* The size of one element of an array-valued property, or 0 if the property is a single value. */
static UInt32 property_element_size(AudioObjectPropertySelector s) {
    switch (s) {
        case kAudioObjectPropertyOwnedObjects:
        case kAudioPlugInPropertyDeviceList:
        case kAudioDevicePropertyStreams:
        case kAudioDevicePropertyRelatedDevices:              return sizeof(AudioObjectID);
        case kAudioDevicePropertyAvailableNominalSampleRates: return sizeof(AudioValueRange);
        case kAudioDevicePropertyPreferredChannelsForStereo:  return sizeof(UInt32);
        case kAudioStreamPropertyAvailableVirtualFormats:
        case kAudioStreamPropertyAvailablePhysicalFormats:    return sizeof(AudioStreamRangedDescription);
        case kAudioObjectPropertyCustomPropertyInfoList:      return sizeof(AudioServerPlugInCustomPropertyInfo);
    }
    return 0;
}

/* GetPropertyData: never write past the caller's buffer (inSize). A buffer big enough for the whole
   property gets it; a smaller one gets as many whole elements of an array as fit; a single value
   that doesn't fit is an error. */
static OSStatus SIXTY_GetPropertyData(AudioServerPlugInDriverRef d, AudioObjectID oid, pid_t pid, const AudioObjectPropertyAddress *addr, UInt32 qsz, const void *qd, UInt32 inSize, UInt32 *outSize, void *outData) {
    if (!addr || !outSize || !outData) return kAudioHardwareIllegalOperationError;

    /* How much the property needs, and the common case: the buffer is big enough. */
    UInt32 need = 0;
    OSStatus st = SIXTY_GetPropertyDataSize(d, oid, pid, addr, qsz, qd, &need);
    if (st) return st;
    if (inSize >= need) return get_property_data(d, oid, pid, addr, qsz, qd, inSize, outSize, outData);

    /* Too small: produce the whole array in a scratch buffer and copy the elements that fit. */
    UInt32 elem = property_element_size(addr->mSelector);
    uint8_t tmp[1024];
    if (!elem || need > sizeof tmp) return kAudioHardwareBadPropertySizeError;
    UInt32 got = 0;
    st = get_property_data(d, oid, pid, addr, qsz, qd, need, &got, tmp);
    if (st) return st;
    UInt32 n = (inSize / elem) * elem;
    if (n > got) n = got;
    memcpy(outData, tmp, n);
    *outSize = n;
    return 0;
}

#if SIXTY_DEBUG
/* 'sixh' debug commands: SIXTY_CMD_DBG_* (the enum at the top gives each one's arguments, from byte [5] onwards). */
static OSStatus dbg_command(const uint8_t *c, CFIndex len) {
    /* Every command needs at least its first argument byte, [5]. */
    if (len < 6) return kAudioHardwareBadPropertySizeError;
    switch (c[0]) {
        case SIXTY_CMD_DBG_STALL:
            if (len < 7) return kAudioHardwareBadPropertySizeError;
            atomic_store(&dbg_stall_ms, ((uint32_t)c[5] << 8) | c[6]);
            DBG_LOG("DBG next capture completion stalls the USB queue for %u ms", atomic_load(&dbg_stall_ms));
            return 0;
        case SIXTY_CMD_DBG_ERRPKTS:
            atomic_store(&dbg_err_pkts, c[5]);
            DBG_LOG("DBG next %u capture packets treated as errored", c[5]);
            return 0;
        case SIXTY_CMD_DBG_NOEARLY:
            atomic_store(&dbg_no_early, c[5] != 0);
            DBG_LOG("DBG early capture read %{public}s", c[5] ? "off" : "on");
            return 0;
        case SIXTY_CMD_DBG_CAPDEPTH:
        case SIXTY_CMD_DBG_PLAYDEPTH:
            if (len < 7) return kAudioHardwareBadPropertySizeError;
            atomic_store(c[0] == SIXTY_CMD_DBG_CAPDEPTH ? &dbg_cap_depth : &dbg_play_depth, ((uint32_t)c[5] << 8) | c[6]);
            DBG_LOG("DBG the next streams' %{public}s depth: %u (0: the driver's own)",
                    c[0] == SIXTY_CMD_DBG_CAPDEPTH ? "capture" : "playback", ((uint32_t)c[5] << 8) | c[6]);
            return 0;
        case SIXTY_CMD_DBG_CAPLEAD:
            atomic_store(&dbg_cap_lead, c[5]);
            DBG_LOG("DBG the next streams' capture lead: %u frames (0: the driver's 32)", c[5]);
            return 0;
        case SIXTY_CMD_DBG_LOSE:
            if (len < 7) return kAudioHardwareBadPropertySizeError;
            atomic_store(&dbg_lose_ms, ((uint32_t)c[5] << 8) | c[6]);
            DBG_LOG("DBG the next capture request skips %u USB frames", atomic_load(&dbg_lose_ms));
            return 0;
        case SIXTY_CMD_DBG_RESERVE:
            atomic_store(&dbg_reserve, (int8_t)c[5]);
            DBG_LOG("DBG playback reserve %+d samples beside the driver's own %d, from the next stream", (int8_t)c[5], DP_RESERVE);
            return 0;
        case SIXTY_CMD_DBG_OLDCLOCK:
            /* For the mixer that is open, unless it is streaming, and for each one opened after it. */
            atomic_store(&dbg_old_clock, c[5] != 0);
            pthread_mutex_lock(&g_mutex);
            if (g_dev && !atomic_load(&g_io_running))
                g_has_microframes = !c[5] && [g_dev respondsToSelector:@selector(currentMicroframeWithTime:error:)];
            pthread_mutex_unlock(&g_mutex);
            DBG_LOG("DBG USB clock from %{public}s", g_has_microframes ? "microframes" : "frame numbers");
            return 0;
    }
    return kAudioHardwareIllegalOperationError;
}
#endif

static OSStatus SIXTY_SetPropertyData(AudioServerPlugInDriverRef d, AudioObjectID oid, pid_t pid, const AudioObjectPropertyAddress *addr, UInt32 qsz, const void *qd, UInt32 inSize, const void *inData) {
#if SIXTY_DEBUG
    /* 'sixS': the simulator's switch and its events (SixtySim.m). */
    if (oid == kObjPlugIn && addr->mSelector == kSixtyPropSim) {
        if (inSize != sizeof(CFPropertyListRef) || !inData) return kAudioHardwareBadPropertySizeError;
        return sim_command(*(const CFPropertyListRef *)inData);
    }
#endif
    /* 'sixi': the input safety offset setting, in us (IN_SAFETY_MIN_US to IN_SAFETY_MAX_US). The HAL
       reads safety offsets only when it sets the device up, so it changes only with nothing
       streaming: refused otherwise. The setting is kept, and the device set up again with it; the next
       stream judges the early read afresh. */
    if (oid == kObjDevice && addr->mSelector == kSixtyPropInSafety) {
        if (inSize != sizeof(CFNumberRef) || !inData) return kAudioHardwareBadPropertySizeError;
        CFNumberRef n = *(CFNumberRef*)inData;
        int us = 0;
        if (!n || CFGetTypeID(n) != CFNumberGetTypeID() || !CFNumberGetValue(n, kCFNumberIntType, &us) ||
            us < IN_SAFETY_MIN_US || us > IN_SAFETY_MAX_US) return kAudioHardwareIllegalOperationError;
        if (atomic_load(&g_io_running)) return kAudioHardwareIllegalOperationError;
        atomic_store(&g_in_safety_set_us, us == in_safety_auto() ? 0 : us);   /* what the driver would choose: leave it to it */
        atomic_store(&g_early_state, atomic_load(&g_late_input) ? EARLY_NONE : EARLY_UNKNOWN);   /* judged again, where it can be */
        in_safety_save();
        LOG("Input safety offset setting: %.1f ms", us / 1000.0);
        relist_if_safety_changed();
        return 0;
    }
    /* 'sixc': a change to the attached model's MIDI settings, a CFData holding a SixtyMidiSettingsWrite.
       Only the fields it names change. Refused: a value of another size (as Rane's kexts refuse one that
       isn't their 8 bytes), a write for another model, or one that names no field. Kept and stored, and
       the change announced to the HAL's listeners; clients that poll see it at their next read. */
    if (oid == kObjDevice && addr->mSelector == kSixtyPropMidiSettings) {
        if (inSize != sizeof(CFDataRef) || !inData) return kAudioHardwareBadPropertySizeError;
        CFDataRef cd = *(CFDataRef*)inData;
        if (!cd || CFGetTypeID(cd) != CFDataGetTypeID() || CFDataGetLength(cd) != (CFIndex)sizeof(SixtyMidiSettingsWrite))
            return kAudioHardwareBadPropertySizeError;
        SixtyMidiSettingsWrite w;
        memcpy(&w, CFDataGetBytePtr(cd), sizeof w);
        const SixtyModel *m = sixty_model();
        if (w.model_pid != m->pid || !w.fields || (w.fields & ~(uint32_t)SIXTY_MIDI_FIELDS_ALL))
            return kAudioHardwareIllegalOperationError;
        /* Change the fields named, then store the model's settings. */
        SixtyMidiSettings ms = midi_settings_apply(m, w.fields, w.s);
        midi_settings_save(m, ms);
        LOG("MIDI settings: channel in %d, out %d; beat clock send %d, receive %d",
            ms.in_channel, ms.out_channel, ms.clock_send, ms.clock_receive);
        /* Tell the HAL, which tells clients listening to the property. */
        if (g_host) {
            AudioObjectPropertyAddress a = { kSixtyPropMidiSettings, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
            g_host->PropertiesChanged(g_host, kObjDevice, 1, &a);
        }
        return 0;
    }
    /* 'sixh': a client's HID command for the box (a CFData report); its reply is kept for the
       client's next read of 'sixh'. */
    if (oid == kObjDevice && addr->mSelector == kSixtyPropHIDCommand) {
        if (inSize == sizeof(CFDataRef) && inData) {
            CFDataRef cd = *(CFDataRef*)inData;
            /* Debug commands (SIXTY_CMD_DEBUG_FIRST and up) are handled by the driver, never sent to the box. */
            if (cd && CFGetTypeID(cd) == CFDataGetTypeID() && CFDataGetLength(cd) >= 1 &&
                CFDataGetBytePtr(cd)[0] >= SIXTY_CMD_DEBUG_FIRST) {
#if SIXTY_DEBUG
                return dbg_command(CFDataGetBytePtr(cd), CFDataGetLength(cd));
#else
                return kAudioHardwareIllegalOperationError;
#endif
            }
            /* A box command: copy it into a full-length, zero-padded report. */
            if (!cd || CFGetTypeID(cd) != CFDataGetTypeID() || CFDataGetLength(cd) < 1 ||
                CFDataGetLength(cd) > HID_REPORT_LEN) return kAudioHardwareBadPropertySizeError;
            uint8_t req[HID_REPORT_LEN] = {0};
            memcpy(req, CFDataGetBytePtr(cd), (size_t)CFDataGetLength(cd));
            uint8_t reply[HID_REPORT_LEN] = {0};
            bool answered;

            /* Send it to the box. A refusal is an answer too: the client sees it. */
            pthread_mutex_lock(&g_mutex);
            answered = usb_ensure_hid() && hid_cmd(req[0], req + 5, HID_MAX_ARGS, reply, req + 1);
            pthread_mutex_unlock(&g_mutex);
            if (reply_refused(reply[0])) answered = true;

            /* Keep the reply for this client's next read of 'sixh', in its own slot or else the
               slot used least recently. */
            pthread_mutex_lock(&g_mutex);
            int slot = 0;
            for (int i = 0; i < HID_CLIENTS; i++) {
                if (g_hid_replies[i].used && g_hid_replies[i].pid == pid) { slot = i; break; }
                if (!g_hid_replies[i].used || g_hid_replies[i].last < g_hid_replies[slot].last) slot = i;
            }
            g_hid_replies[slot] = (HidClientReply){ .used = true, .pending = true, .pid = pid, .last = mach_absolute_time() };
            memcpy(g_hid_replies[slot].reply, reply, HID_REPORT_LEN);
            pthread_mutex_unlock(&g_mutex);
            return answered ? 0 : kAudioHardwareUnspecifiedError;
        }
        return kAudioHardwareBadPropertySizeError;
    }
    /* A new rate, set on the device or through a stream's format: ask the HAL to change it. */
    if (oid == kObjDevice && addr->mSelector == kAudioDevicePropertyNominalSampleRate) {
        if (inSize < sizeof(Float64) || !inData) return kAudioHardwareBadPropertySizeError;
        return request_sample_rate(*(const Float64*)inData);
    }
    if ((oid == kObjStreamIn || oid == kObjStreamOut) &&
        (addr->mSelector == kAudioStreamPropertyVirtualFormat || addr->mSelector == kAudioStreamPropertyPhysicalFormat)) {
        if (inSize < sizeof(AudioStreamBasicDescription) || !inData) return kAudioHardwareBadPropertySizeError;
        return request_sample_rate(((const AudioStreamBasicDescription*)inData)->mSampleRate);
    }
    return kAudioHardwareUnsupportedOperationError;
}

static OSStatus SIXTY_StartIO(AudioServerPlugInDriverRef d, AudioObjectID oid, UInt32 cid) {
    /* The first client starts the stream; if the box can't be opened, the client gets an error
       rather than silence on a timeline with no box behind it. */
    pthread_mutex_lock(&g_mutex);
    if (g_io_clients >= IO_CLIENTS_MAX) {
        pthread_mutex_unlock(&g_mutex);
        LOG("StartIO refused: %d clients already running", IO_CLIENTS_MAX);
        return kAudioHardwareUnspecifiedError;
    }
    g_idle_wait++;   /* a wait for silence (relist_after_idle) ends */
    /* The HAL's IO buffers have the model's channels from now on (g_io_nch_out). */
    if (g_io_clients == 0) {
        atomic_store(&g_io_nch_out, sixty_model()->nch_out);
        atomic_store(&g_io_nch_in, sixty_model()->nch_in);
    }
    if (g_io_clients == 0 && !usb_open_all()) {
        pthread_mutex_unlock(&g_mutex);
        LOG("StartIO failed: the mixer could not be opened");
        return kAudioHardwareNotRunningError;
    }
    /* Count the client, by its ID; StopIO stops the stream when the last one leaves. */
    g_io_cids[g_io_clients++] = cid;
    pthread_mutex_unlock(&g_mutex);
    return 0;
}

static OSStatus SIXTY_StopIO(AudioServerPlugInDriverRef d, AudioObjectID oid, UInt32 cid) {
    /* The last client stops the stream. A client not counted is one whose session ended with an
       unplug (on_usb_removed clears the clients): its StopIO, however late, mustn't stop a stream
       started since the replug. */
    pthread_mutex_lock(&g_mutex);
    int at = -1;
    for (UInt32 i = 0; i < g_io_clients; i++) if (g_io_cids[i] == cid) { at = (int)i; break; }
    if (at >= 0) {
        g_io_cids[at] = g_io_cids[--g_io_clients];
        if (g_io_clients == 0) {
            usb_stop_streaming(true);
            relist_after_idle();   /* the device set up again for the HAL, if a stream put that off at the open */
        }
    } else {
        LOG("StopIO from a client not running (its session ended when the box was unplugged)");
    }
    pthread_mutex_unlock(&g_mutex);
    return 0;
}

/* The latest period boundary on the timeline (see g_clk_*) at or before now, and its host time.
   A boundary has one host time, whenever it is asked for (clk_zero). */
static OSStatus SIXTY_GetZeroTimeStamp(AudioServerPlugInDriverRef d, AudioObjectID oid, UInt32 cid, Float64 *outSampleTime, UInt64 *outHostTime, UInt64 *outSeed) {
    clk_zero(outSampleTime, outHostTime);
    *outSeed = 1;   /* the timeline restarts only when IO starts */
    return 0;
}

static OSStatus SIXTY_WillDoIOOperation(AudioServerPlugInDriverRef d, AudioObjectID oid, UInt32 cid, UInt32 op, Boolean *outWillDo, Boolean *outIsInPlace) {
    *outIsInPlace = true;
    /* ProcessMix: the output meters read the mix there, just before WriteMix. */
    *outWillDo = (op == kAudioServerPlugInIOOperationReadInput || op == kAudioServerPlugInIOOperationProcessMix ||
                  op == kAudioServerPlugInIOOperationWriteMix);
    return 0;
}

static OSStatus SIXTY_BeginIOOperation(AudioServerPlugInDriverRef d, AudioObjectID oid, UInt32 cid, UInt32 op, UInt32 frames, const AudioServerPlugInIOCycleInfo *ci) { return 0; }

static OSStatus SIXTY_DoIOOperation(AudioServerPlugInDriverRef d, AudioObjectID oid, AudioObjectID sid, UInt32 cid, UInt32 op, UInt32 frames, const AudioServerPlugInIOCycleInfo *ci, void *ioMain, void *ioSec) {
    float *buf = (float*)ioMain;
#if SIXTY_DEBUG
    /* The simulator's stream: its own IO, never the USB engine's. */
    if (atomic_load_explicit(&g_sim_io, memory_order_acquire)) return sim_do_io(op, sid, frames, ci, buf);
#endif
    /* ReadInput: from the capture ring, at the HAL's input sample time. */
    if (op == kAudioServerPlugInIOOperationReadInput) {
        /* Copy each frame from the capture ring, or silence where capture has not written yet (it
           is later than the input safety offset, or the box is gone) or wrote too long ago. */
        uint64_t pos = (uint64_t)ci->mInputTime.mSampleTime;
        /* First the packets that have arrived since the last completion (see "Early read"). */
        cap_read_early();
        uint64_t done_head = atomic_load_explicit(&g_cap_head, memory_order_acquire);
        uint64_t early_head = atomic_load_explicit(&g_cap_early_head, memory_order_acquire);
        uint64_t head = early_head > done_head ? early_head : done_head;
        /* After the first capture: count what ReadInput asked for, and, once capture has caught up with it, the cycles it
           had to fill with silence because the frames weren't captured in time. */
        if (done_head) {
            if (SIXTY_DEBUG || !atomic_load_explicit(&g_er_judged, memory_order_relaxed))
                atomic_fetch_add_explicit(&g_rd_frames, frames, memory_order_relaxed);
            if (pos + frames <= head) atomic_store_explicit(&g_rd_served, true, memory_order_relaxed);
            else if (atomic_load_explicit(&g_rd_served, memory_order_relaxed))
                atomic_fetch_add_explicit(&g_in_dropouts, 1, memory_order_relaxed);
        }
#if SIXTY_DEBUG
        if (done_head) {   /* how much the early read gave, and the margin */
            uint64_t end = pos + frames;
            if (end > done_head) {
                uint64_t from = pos > done_head ? pos : done_head;
                uint64_t upto = end < head ? end : head;
                if (upto > from) atomic_fetch_add_explicit(&dbg_rd_early, upto - from, memory_order_relaxed);
            }
            if (end > head) atomic_fetch_add_explicit(&dbg_rd_short, end - (pos > head ? pos : head), memory_order_relaxed);
            int64_t margin = (int64_t)head - (int64_t)end;
            if (margin < atomic_load_explicit(&dbg_rd_margin_min, memory_order_relaxed))
                atomic_store_explicit(&dbg_rd_margin_min, margin, memory_order_relaxed);
        }
#endif
        const int nch = atomic_load_explicit(&g_io_nch_in, memory_order_relaxed);
        for (UInt32 f = 0; f < frames; f++) {
            uint64_t p = pos + f;
            if (p >= head || head - p > CAP_VALID_SPAN) {
                memset(buf + f * nch, 0, nch * sizeof(float));
                continue;
            }
            memcpy(buf + f * nch, &g_in_ring[(p & RING_MASK) * nch], nch * sizeof(float));
        }

        /* ProcessMix: the mix of all clients, before WriteMix. First silence, for this buffer, any channel
           holding data that isn't audio (SixtyMix.h), so it reaches neither the meters nor the mixer; then the
           output meters. */
    } else if (op == kAudioServerPlugInIOOperationProcessMix) {
        if (sid == kObjStreamOut && buf) {
            int nout = (int)atomic_load_explicit(&g_io_nch_out, memory_order_relaxed);
            uint32_t not_audio = mix_mute_non_audio(buf, frames, nout);
            atomic_fetch_add_explicit(&g_mix_samples, (uint64_t)frames * nout, memory_order_relaxed);
            if (not_audio) atomic_fetch_add_explicit(&g_mix_not_audio, not_audio, memory_order_relaxed);
            if (meter_active())
                meter_frames(atomic_load_explicit(&g_io_nch_in, memory_order_relaxed), buf, frames,
                             atomic_load_explicit(&g_io_nch_out, memory_order_relaxed));
        }

        /* WriteMix: into the deep schedule's queued transfers, at the HAL's output sample time. */
    } else if (op == kAudioServerPlugInIOOperationWriteMix) {
        uint64_t pos = (uint64_t)ci->mOutputTime.mSampleTime;
        /* Register as a writer before checking g_dp_active, so dp_stop either sees this call
           or this call sees the schedule switched off. */
        int writers = atomic_fetch_add_explicit(&g_dp_writers, 1, memory_order_seq_cst);
        if (atomic_load_explicit(&g_dp_active, memory_order_seq_cst)) {
#if SIXTY_DEBUG
            {   /* WriteMix calling pattern: with several clients the HAL calls it from more than one
                   IO thread, but never concurrently and never for a position already written (each
                   call carries the full mix; these counters check that), which is what lets
                   dp_write overwrite rather than mix */
                uint64_t tid = (uint64_t)pthread_mach_thread_np(pthread_self());
                if (atomic_exchange_explicit(&dbg_wm_last_thread, tid, memory_order_relaxed) != tid)
                    atomic_fetch_add_explicit(&dbg_wm_thread_switches, 1, memory_order_relaxed);
                if (writers > 0) atomic_fetch_add_explicit(&dbg_wm_concurrent, 1, memory_order_relaxed);
                uint64_t hi = atomic_load_explicit(&dbg_wm_high, memory_order_relaxed);
                if (pos < hi) {
                    uint64_t over = hi - pos;
                    atomic_fetch_add_explicit(&dbg_wm_rewritten, (uint32_t)(over < frames ? over : frames), memory_order_relaxed);
                }
                if (pos + frames > hi) atomic_store_explicit(&dbg_wm_high, pos + frames, memory_order_relaxed);
            }
#else
            (void)writers;
#endif
            dp_write(buf, frames, pos);
            atomic_fetch_sub_explicit(&g_dp_writers, 1, memory_order_release);
            return 0;
        }
        /* The schedule is off (not started yet, or stopping): the mix is dropped. */
        atomic_fetch_sub_explicit(&g_dp_writers, 1, memory_order_release);
    }
    return 0;
}

static OSStatus SIXTY_EndIOOperation(AudioServerPlugInDriverRef d, AudioObjectID oid, UInt32 cid, UInt32 op, UInt32 frames, const AudioServerPlugInIOCycleInfo *ci) { return 0; }

static AudioServerPlugInDriverInterface g_interface = {
    NULL,
    SIXTY_QueryInterface,
    SIXTY_AddRef,
    SIXTY_Release,
    SIXTY_Initialize,
    SIXTY_CreateDevice,
    SIXTY_DestroyDevice,
    SIXTY_AddDeviceClient,
    SIXTY_RemoveDeviceClient,
    SIXTY_PerformDeviceConfigurationChange,
    SIXTY_AbortDeviceConfigurationChange,
    SIXTY_HasProperty,
    SIXTY_IsPropertySettable,
    SIXTY_GetPropertyDataSize,
    SIXTY_GetPropertyData,
    SIXTY_SetPropertyData,
    SIXTY_StartIO,
    SIXTY_StopIO,
    SIXTY_GetZeroTimeStamp,
    SIXTY_WillDoIOOperation,
    SIXTY_BeginIOOperation,
    SIXTY_DoIOOperation,
    SIXTY_EndIOOperation
};

static AudioServerPlugInDriverInterface *g_driver_ptr = &g_interface;

__attribute__((visibility("default")))
void* SixtyDevice_Create(CFAllocatorRef allocator, CFUUIDRef requestedTypeUUID) {
    if (CFEqual(requestedTypeUUID, kAudioServerPlugInTypeUUID)) {
        return &g_driver_ptr;
    }
    return NULL;
}
