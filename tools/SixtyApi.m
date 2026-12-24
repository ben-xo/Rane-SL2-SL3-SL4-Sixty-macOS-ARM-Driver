// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * SixtyApi.m — Universal (arm64 + x86_64) replacements for Rane's Api frameworks for the Sixty-One,
 * Sixty-Two and Sixty-Eight, from one source built once per mixer (make api, with SIXTY_API_MODEL):
 *   61  /Library/Frameworks/SixtyOneApi.framework: the RH61_* functions and the bare RH_* ones
 *   62  /Library/Frameworks/SixtyTwoApi.framework: the RH62_* functions and the bare RH_* ones
 *   68  /Library/Frameworks/SIXTY-EIGHTApi.framework: the bare RH_* functions, which are its own set
 * The prefixed functions call the bare ones, as Rane's do [read: e.g. SixtyOneApi 2.0.0b3 _RH61_open
 * at 0x72f6 is a jmp to _RH_open].
 *
 * Rane's frameworks (2.0.0b3) are the libraries Serato DJ Pro 2.5.5 and Rane's control panels, MIDI
 * drivers and settings services load to talk to these mixers (PLAN.md, section 5). Their RH_* code is
 * Rane's SL4Api's [read: the same classes, reports and HID commands]. These export the same functions,
 * with the same arguments, structures, results, return codes and callbacks as Rane's (compared with
 * their disassembly; make api checks the names against Rane's lists in tools/api-exports/), on top
 * of the SixtyDevice CoreAudio HAL plug-in's custom properties:
 *   'sixh'  write a 64-byte HID command; the next read returns the box's reply
 *   'sixs'  read the driver's status (RaneStatusPacket, plugin/RaneStatus.h)
 *   'sixq'  read this process's queued unsolicited reports (the box's 0x40 0x43 0x46 0x49)
 *   'sixc'  read and set this model's MIDI channel and beat-clock settings (SixtyMidiSettingsBlock, SixtyMidiSettingsWrite: SixtyMidiSettings.h)
 * Without the plug-in there is no path to the box: every call that needs it returns "not connected".
 * Beneath the exports, the handles, the driver's device and status, the commands, the events (IOKit's
 * and the driver's notifications: nothing is polled) and the connect sequence are the Api core the four
 * Rane drivers share (tools/RaneApiCore.inc.m); this file keeps the exports, Rane's types, the report
 * dispatch and the MIDI settings.
 *
 * Serato DJ Pro 2.5.5 looks up five functions in the Sixty-One's and the Sixty-Two's framework:
 * open, close, driver_timer, get_usb_port_status and get_driver_version, with its prefix (it never
 * calls the last). In the Sixty-Eight's it looks up seven: RH_open, RH_close, RH_driver_timer,
 * RH_get_usb_port_status, RH_send_bridge_packet, RH_set_bridgepacket_callback and
 * RH_set_usb_port_status_callback [read: Serato DJ Pro 2.5.5 at 0x1009f5ae6, 0x1009f5616, 0x1009f4f20].
 * Those behave as Rane's in every case.
 *
 * Several of these frameworks can be loaded in one process with Rane's SL 2 or SL 4 ones, which
 * export the same bare RH_* names: Serato looks up every name with dlsym on the framework's own
 * handle [read: 0x1009f4ed2], and the frameworks are two-level, as Rane's are. So each keeps its
 * state in file-static variables, calls its own functions directly, defines no Objective-C class and
 * no weak symbol, and logs under its own subsystem and queue label.
 *
 * Return codes, as Rane's: 0 = done, 4 = no reply from the box (or the request could not be made),
 * 8 = bad handle or argument, 9 = the Hidi message does not fit, 10 = empty Hidi message, 11 = the
 * box answered with another opcode (0xFF unknown, 0xFE refused, 0xFD update busy), 12 = not
 * connected. Handles are opaque counters from 1, each with its own callbacks. Callbacks are called
 * on this library's own serial queue, as Rane's are on its monitor thread.
 *
 * Not done here, deliberately: firmware update (the box's updater runs in boot mode, which the
 * driver never opens, so it can't be reached through 'sixh'; tools/firmware/sixtyflash does it) and
 * the alternate product ID (0x1a makes the box re-enumerate as a device the driver does not match).
 */

#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>
#import <IOKit/IOKitLib.h>
#import <IOKit/usb/IOUSBLib.h>
#import <IOKit/usb/IOUSBHostFamilyDefinitions.h>
#include <pthread.h>
#include <stdatomic.h>
#include <os/log.h>

#ifndef SIXTY_VERSION
#error "SIXTY_VERSION is set by the Makefile, from VERSION"
#endif

/* Which framework this build is (the Makefile sets SIXTY_API_MODEL): its mixer's product ID, the
   prefix of its own functions (the Sixty-Eight's are the bare RH_* ones), its log subsystem, which
   also names its queue, and the firmware version Rane's framework embeds, the one in Rane's 2.0.0b3
   package [read: the immediates in each framework's _RH_get_firmware_embedded_version, SixtyOneApi
   0x2193, SixtyTwoApi 0x27d3, SIXTY-EIGHTApi 0x208b]. */
#if SIXTY_API_MODEL == 61
#define PID              0x0011
#define API_PREFIX       RH61_
#define API_LOG          "com.rane.sixtyoneapi"
#define FW_EMBEDDED_MAJOR 1
#define FW_EMBEDDED_MINOR 20
#elif SIXTY_API_MODEL == 62
#define PID              0x0009
#define API_PREFIX       RH62_
#define API_LOG          "com.rane.sixtytwoapi"
#define FW_EMBEDDED_MAJOR 2
#define FW_EMBEDDED_MINOR 53
#elif SIXTY_API_MODEL == 68
#define PID              0x0004
#define API_LOG          "com.rane.sixtyeightapi"
#define FW_EMBEDDED_MAJOR 1
#define FW_EMBEDDED_MINOR 40
#else
#error "SIXTY_API_MODEL is set by the Makefile: 61, 62 or 68"
#endif

#define VID              0x1cc5
#define BCD_RUNNING      0x0100   /* bcdDevice of the running firmware; 0x9900 = boot mode (no driver) */

#define kSixtyPropHIDCommand  'sixh'
#define kSixtyPropStatus      'sixs'
#define kSixtyPropUnsolQueue  'sixq'
#define kSixtyPropMidiSettings 'sixc'

enum {
    RH_OK                = 0,
    RH_ERR_NO_REPLY      = 4,    /* Rane's: IOKit error, or no reply within 5 s */
    RH_ERR_BAD_ARG       = 8,
    RH_ERR_HIDI_FULL     = 9,    /* the message does not fit one Hidi report */
    RH_ERR_HIDI_EMPTY    = 10,
    RH_ERR_WRONG_REPLY   = 11,   /* the reply's opcode is not the request's */
    RH_ERR_NOT_CONNECTED = 12,
};

/* The box's HID protocol (docs/SIXTY-COMMANDS.md): one 64-byte report per command and
   reply, [0] = opcode, [1..4] = tag, [5..] = arguments / results. */
enum {
    HID_REPORT_LEN          = 64,
    HID_MAX_ARGS            = HID_REPORT_LEN - 5,
    HIDI_MAX_LEN            = 58,    /* bytes of Hidi messages one 0x41 / 0x40 report carries */
    BRIDGE_PACKET_LEN       = 59,    /* bytes of a bridge packet, [5..63] of 0x42 / 0x43 */
    CHALLENGE_LEN           = 8,
    SIXTY_CMD_VERSION         = 0x01,  /* reply [5] major, [6] minor, [7..10] build stamp (BE) */
    SIXTY_CMD_PORT_SPEED      = 0x0a,  /* reply [5] USB state: 0 unconfigured, 1 full, 2 high speed */
    SIXTY_CMD_BOOT_DEVICE     = 0x13,  /* reply [5] != 0: the box runs its firmware updater */
    SIXTY_CMD_CHALLENGE       = 0x37,  /* [5..12] challenge; reply [5..12] answer (computed by the FX2) */
    SIXTY_CMD_HIDI            = 0x41,  /* [5] length <= 58, [6..] MIDI-style messages; reply 0x41 or 0xFE */
    SIXTY_CMD_BRIDGE          = 0x42,  /* [5..63] packet for the other port; reply 0x42, or 0xFE without one */
    SIXTY_CMD_PORT_STATUS     = 0x45,  /* reply [5] this port's index (0/1), [6] 1 = other port connected */
    SIXTY_REPORT_HIDI         = 0x40,  /* [5] length, [6..] messages: the mixer's controls */
    SIXTY_REPORT_BRIDGE       = 0x43,  /* [5..63] the other port's 0x42 packet */
    SIXTY_REPORT_OTHER_GONE   = 0x46,  /* [5] the other port's index: its computer disconnected */
    SIXTY_REPORT_OTHER_CAME   = 0x49,  /* [5] the other port's index: a computer connected there */
};

/* Hidi (MIDI-style) bytes, as Rane's AHidiStringWriter builds them */
enum {
    MIDI_NOTE_OFF       = 0x80,
    MIDI_NOTE_ON        = 0x90,
    MIDI_CONTROL_CHANGE = 0xB0,
    SYSEX_START         = 0xF0,
    SYSEX_RANE          = 0x17,
    SYSEX_END           = 0xF7,
    SYSEX_STATE_DUMP    = 0x04,  /* F0 17 04 F7: the mixer reports every control's state as 0x40 [read:
                                    SIXTY-EIGHTApi Headers/RHApi.h, RH_SYSEX_COMMAND_GET_ALL] */
    SYSEX_CONTROL_POINT = 0x52,  /* F0 17 52 <1|2> F7: set the control point to USB port A or B [read:
                                    RHApi.h, RH_SYSEX_COMMAND_SET_CONTROL_PT] */
};

/* The driver's status ('sixs', plugin/RaneStatus.h), its MIDI settings ('sixc', plugin/SixtyMidiSettings.h), and the mixers' table */
#include "RaneStatus.h"
#include "SixtyMidiSettings.h"
#include "SixtyModels.h"

/* Rane's API types, as its RHApi.h declares them (sizes from Rane's copies of them) */
typedef struct {
    uint8_t length;                     /* bytes of data, 1..HIDI_MAX_LEN */
    uint8_t data[HIDI_MAX_LEN];
} RH_hidimsg_data_t;

typedef struct {
    uint8_t data[BRIDGE_PACKET_LEN];
} RH_bridgepacket_data_t;

typedef struct {
    int this_port;                      /* this computer's port: 1 or 2, 0 = not connected */
    int other_port;                     /* the other port's number, 0 = no computer there */
} RH_usb_port_status_t;

typedef struct {
    int in_channel;                     /* MIDI to the mixer: channel 1-16, 0 = off (RH_midi_ch_t inChannel) */
    int out_channel;                    /* MIDI from the mixer: channel 1-16, 0 = off (outChannel) */
} RH_midi_ch_data_t;

typedef struct {
    int major, minor, sub, build;
} RH_version_t;

typedef struct {
    uint8_t percent;                    /* 0-100 */
} RH_firmware_status_data_t;

/* The Sixty-Two's beat-clock setting: no header declares it; the name is from Rane's C++ symbols and
   the field order from its control panel [read: SixtyTwoApi ASixtyTwoApiState::GetMidiBeatClock; the
   Sixty-Two control panel's updateMidiBeatClockSettings at 0xa40e]. */
typedef struct {
    int send;                           /* 1 = beat clock passes from the mixer to the host */
    int receive;                        /* 1 = beat clock passes from the host to the mixer */
} MP26_midi_beat_clock_data_t;

_Static_assert(sizeof(RH_hidimsg_data_t) == 59, "Rane's RH_hidimsg_data_t is 59 bytes");
_Static_assert(sizeof(RH_bridgepacket_data_t) == 59, "Rane's RH_bridgepacket_data_t is 59 bytes");
_Static_assert(sizeof(RH_version_t) == 16, "Rane's RH_version_t is 16 bytes");
_Static_assert(sizeof(RH_midi_ch_data_t) == 8, "Rane's RH_midi_ch_data_t is 8 bytes");
_Static_assert(sizeof(MP26_midi_beat_clock_data_t) == 8, "Rane's beat-clock struct is 8 bytes");

typedef void (*hidi_cb_t)(RH_hidimsg_data_t *);
typedef void (*bridge_cb_t)(RH_bridgepacket_data_t *);
typedef void (*port_cb_t)(RH_usb_port_status_t *);
typedef void (*midi_cb_t)(RH_midi_ch_data_t *);
typedef void (*clock_cb_t)(MP26_midi_beat_clock_data_t *);

/* The shared core (tools/RaneApiCore.inc.m): handles, the driver's device and status, commands, its events, the connect
   sequence. Rane's Sixty frameworks ask the box whether it is a boot device (0x13) when it connects, and report {0, 0}
   when that fails or is refused [read: HandleDeviceConnected, SixtyTwoApi 2.0.0b3 at 0x6f44, the reply's opcode
   checked at 0x6f83; SixtyOneApi at 0x6854, SIXTY-EIGHTApi at 0x674c, the same code]: CMD_BOOT_DEVICE. The device UID
   is this model's: the driver's com.rane.sixty.hal.device.<uid>, with the model's uid in plugin/SixtyModels.h. */
#if SIXTY_API_MODEL == 61
#define DEVICE_UID       "com.rane.sixty.hal.device.sixty-one"
#elif SIXTY_API_MODEL == 62
#define DEVICE_UID       "com.rane.sixty.hal.device.sixty-two"
#else
#define DEVICE_UID       "com.rane.sixty.hal.device.sixty-eight"
#endif
#define API_SUBSYSTEM    API_LOG
#define API_EVENT_QUEUE  API_LOG ".events"
#define PLUGIN_BUNDLE    "io.github.ben-xo.sixtydevice"
#define PROP_HID_COMMAND kSixtyPropHIDCommand
#define PROP_STATUS      kSixtyPropStatus
#define PROP_UNSOL_QUEUE kSixtyPropUnsolQueue
#define STATUS_T         RaneStatusPacket
#define CMD_PORT_STATUS  SIXTY_CMD_PORT_STATUS
#define CMD_BOOT_DEVICE  SIXTY_CMD_BOOT_DEVICE
#define CLIENT_CALLBACKS hidi_cb_t hidi; bridge_cb_t bridge; port_cb_t port; midi_cb_t midi; clock_cb_t clock;
#define STATUS_CONNECTED(st) status_connected(&(st))
#define EXTRA_CONNECT(dev) midi_settings_read((dev), false)
#define EXTRA_LISTEN(dev, add) midi_settings_listen((dev), (add))
static bool status_connected(const RaneStatusPacket *st);
static void midi_settings_read(AudioObjectID dev, bool tell);
static void midi_settings_listen(AudioObjectID dev, bool add);
static void dispatch_report(const uint8_t pkt[HID_REPORT_LEN]);
#include "RaneApiCore.inc.m"

static SixtyMidiSettingsBlock g_midi_seen;   /* the MIDI settings and set counts as last read (g_event_q) */
static bool g_have_midi_seen;            /* ... if they could be read */

/* The status says this framework's mixer is connected (the driver has opened it). The model is
   checked as well as the UID, for a cached device that another model's mixer took over before the
   device-list change reached this process. */
static bool status_connected(const RaneStatusPacket *st) {
    return st->connected && st->model_pid == PID;
}

/* The MIDI settings ('sixc') the driver keeps for this model's mixer: read them; false if they can't
   be, or if the attached mixer is another model's. */
static bool hal_get_midi_block(AudioObjectID dev, SixtyMidiSettingsBlock *b) {
    AudioObjectPropertyAddress a = { kSixtyPropMidiSettings, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    CFDataRef d = NULL;
    UInt32 sz = sizeof(d);
    if (AudioObjectGetPropertyData(dev, &a, 0, NULL, &sz, &d) != noErr || !d) return false;
    bool ok = CFDataGetLength(d) == (CFIndex)sizeof *b;
    if (ok) { memcpy(b, CFDataGetBytePtr(d), sizeof *b); ok = b->model_pid == PID; }
    CFRelease(d);
    return ok;
}
static bool hal_get_midi_settings(AudioObjectID dev, SixtyMidiSettings *ms) {
    SixtyMidiSettingsBlock b;
    if (!hal_get_midi_block(dev, &b)) return false;
    *ms = b.s;
    return true;
}

/* Set the fields `fields` names (SIXTY_MIDI_FIELD_*) to their values in `ms`. The driver changes only
   those, so a client setting the channels and another setting the beat clock at once both keep their
   change. */
static bool hal_set_midi_settings(AudioObjectID dev, uint32_t fields, const SixtyMidiSettings *ms) {
    AudioObjectPropertyAddress a = { kSixtyPropMidiSettings, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    SixtyMidiSettingsWrite w = { .model_pid = PID, .fields = fields, .s = *ms };
    CFDataRef d = CFDataCreate(kCFAllocatorDefault, (const UInt8 *)&w, sizeof w);
    if (!d) return false;
    OSStatus st = AudioObjectSetPropertyData(dev, &a, 0, NULL, sizeof(CFDataRef), &d);
    CFRelease(d);
    return st == noErr;
}

/* Send Hidi messages (0x41). Rane's hands them to its kernel extension, which writes them to the box
   without waiting for the answer, so the result only says whether they were sent: RH_OK for any
   reply (0x41 accepted, 0xFE refused), RH_ERR_NO_REPLY if none came. Which messages each mixer acts on
   needs a mixer to check. */
static int send_hidi(const uint8_t *msg, uint8_t len) {
    TRACE(": %{public}.*P", (int)len, msg);
    uint8_t args[1 + HIDI_MAX_LEN];
    args[0] = len;
    memcpy(args + 1, msg, len);
    uint8_t r[HID_REPORT_LEN];
    int e = hid_request(SIXTY_CMD_HIDI, args, 1u + len, r);
    if (e == RH_OK && r[0] != SIXTY_CMD_HIDI) TRACE(": the box refused the message (0x%02x)", r[0]);
    return e;
}

/* ============================================================================
 * Reports and events, read from the driver as it tells of them and passed to the client's callbacks
 * ============================================================================ */

/* One report from 'sixq' to the callbacks, as Rane's HandleUnsolicitedData. */
static void dispatch_report(const uint8_t pkt[HID_REPORT_LEN]) {
    int n;
    Client *cs = clients_snapshot(&n);
    switch (pkt[0]) {
    case SIXTY_REPORT_HIDI:
        /* The mixer's control messages, the state dump's among them: [5] length (a longer one is
           dropped), [6..] the messages. */
        if (pkt[5] > HIDI_MAX_LEN) break;
        TRACE(": hidimsg callback %{public}.*P", (int)pkt[5], pkt + 6);
        for (int i = 0; i < n; i++) {
            if (!cs[i].hidi) continue;
            RH_hidimsg_data_t m = { .length = pkt[5] };
            memcpy(m.data, pkt + 6, pkt[5]);
            cs[i].hidi(&m);
        }
        break;
    case SIXTY_REPORT_BRIDGE:
        /* The other computer's bridge packet: the 59 bytes from [5]. */
        TRACE(": bridge callback");
        for (int i = 0; i < n; i++) {
            if (!cs[i].bridge) continue;
            RH_bridgepacket_data_t b;
            memcpy(b.data, pkt + 5, BRIDGE_PACKET_LEN);
            cs[i].bridge(&b);
        }
        break;
    case SIXTY_REPORT_OTHER_GONE:
        /* The computer on the other port went: {this port, 0}. */
        notify_port_status(g_this_port, 0);
        break;
    case SIXTY_REPORT_OTHER_CAME:
        /* A computer connected to the other port: [5] is its index (0/1 -> port 1/2). */
        notify_port_status(g_this_port, pkt[5] ? 2 : 1);
        break;
    default:
        break;
    }
    free(cs);
}

/* The most callbacks of one kind a single read of the settings makes: sets beyond this, counted since the
   last read, are passed on as this many. */
#define MIDI_CALLBACKS_MAX 16

/* The MIDI settings were set (by another client, or this one): for every set counted since they were
   last read, call every handle's callback of that kind, with the current value as Rane's kernel extension's
   notification carries it, its low byte. Rane's tells every handle of every set, even of the value
   already there, with no comparison [read: SixtyTwo.10.9 userclient ProtectedSetMidiData, 0x6870 ->
   SendMidiDataChange 0x687f; SixtyTwoApi ASixtyTwoApiState::HandleNotificationCallback at 0x5a8c,
   notifications 0xE0 and 0xE1, which calls every callback]; so do these, counting sets
   (SixtyMidiSettingsBlock) rather than comparing values. Sets the driver tells of in one notification (it
   tells the HAL from a queue of its own, and writes made before it does share the call) each get a
   callback, all with the value read then: the values in between aren't kept. */
static void notify_midi_settings(const SixtyMidiSettingsBlock *was, const SixtyMidiSettingsBlock *now) {
    uint32_t chan = now->channel_sets - was->channel_sets, clock = now->clock_sets - was->clock_sets;
    if (!chan && !clock) return;
    if (chan > MIDI_CALLBACKS_MAX) chan = MIDI_CALLBACKS_MAX;
    if (clock > MIDI_CALLBACKS_MAX) clock = MIDI_CALLBACKS_MAX;
    int n;
    Client *cs = clients_snapshot(&n);
    /* The channels: every handle's MIDI-channel callback, once per set. */
    for (uint32_t k = 0; k < chan; k++) {
        TRACE(": MIDI-channel callback {%d, %d}", now->s.in_channel, now->s.out_channel);
        for (int i = 0; i < n; i++) {
            if (!cs[i].midi) continue;
            RH_midi_ch_data_t ch = { now->s.in_channel & 0xFF, now->s.out_channel & 0xFF };
            cs[i].midi(&ch);
        }
    }
    /* Beat clock: every handle's beat-clock callback, once per set (only the Sixty-Two's framework has
       them). */
    for (uint32_t k = 0; k < clock; k++) {
        TRACE(": beat-clock callback {%d, %d}", now->s.clock_send, now->s.clock_receive);
        for (int i = 0; i < n; i++) {
            if (!cs[i].clock) continue;
            MP26_midi_beat_clock_data_t bc = { now->s.clock_send & 0xFF, now->s.clock_receive & 0xFF };
            cs[i].clock(&bc);
        }
    }
    free(cs);
}

/* Note the MIDI settings read now, and, if `tell`, pass on the sets since they were last read (g_event_q). */
static void midi_settings_seen(const SixtyMidiSettingsBlock *now, bool tell) {
    if (tell && g_have_midi_seen) notify_midi_settings(&g_midi_seen, now);
    g_midi_seen = *now;
    g_have_midi_seen = true;
}
static void midi_settings_read(AudioObjectID dev, bool tell) {
    SixtyMidiSettingsBlock now;
    if (hal_get_midi_block(dev, &now)) midi_settings_seen(&now, tell);
}

/* The driver tells of every change to the settings ('sixc', its prop_notify) while its device is listed (a HAL
   thread): on g_event_q, they are read, and the sets since the last read passed on while the clients have been told
   of the mixer (before, only noted: Rane's clients hear nothing before a connect). */
static OSStatus midi_settings_changed(AudioObjectID o, UInt32 n, const AudioObjectPropertyAddress *a, void *c) {
    dispatch_async(g_event_q, EVENT_Q_BLOCK({ if (g_listened != kAudioObjectUnknown) midi_settings_read(g_listened, g_told != 0); }));
    return 0;
}

/* The core moves its listeners to the device the list has now (EXTRA_LISTEN, on g_event_q): the settings' listener
   goes with them. On the new device the settings are read again and only noted: the device may be another one (a
   restart of the driver, whose set counts start again from 0; the model's mixer back after another model's took
   over, under its own UID), and sets made while it was out of the list brought no notification, as a connect's
   (EXTRA_CONNECT) are only noted. */
static void midi_settings_listen(AudioObjectID dev, bool add) {
    AudioObjectPropertyAddress a = { kSixtyPropMidiSettings, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    if (!add) {
        AudioObjectRemovePropertyListener(dev, &a, midi_settings_changed, NULL);
        return;
    }
    AudioObjectAddPropertyListener(dev, &a, midi_settings_changed, NULL);
    midi_settings_read(dev, false);
}

/* ============================================================================
 * Exported RH_* functions, as Rane's
 * ============================================================================ */

#define EXPORT __attribute__((visibility("default")))

EXPORT void *RH_open(void) { return open_handle(0); }

/* Rane's returns nothing [read: SixtyTwoApi _RH_close at 0x1aa1, a tail call to CloseHandle]. */
EXPORT void RH_close(void *h) { close_handle(h); }

EXPORT int RH_get_vendor_id(void *h, int *v) {
    if (!handle_ok(h) || !v) return RET(RH_ERR_BAD_ARG);
    if (!is_connected()) return RET(RH_ERR_NOT_CONNECTED);
    *v = VID;
    return RET(RH_OK);
}

EXPORT int RH_get_product_id(void *h, int *p) {
    if (!handle_ok(h) || !p) return RET(RH_ERR_BAD_ARG);
    if (!is_connected()) return RET(RH_ERR_NOT_CONNECTED);
    *p = PID;
    return RET(RH_OK);
}

/* No handle; Rane's constant {2, 0, 0, 3} [read: each framework's _RH_get_api_version]. */
EXPORT int RH_get_api_version(RH_version_t *v) {
    if (!v) return RET(RH_ERR_BAD_ARG);
    *v = (RH_version_t){ 2, 0, 0, 3 };
    return RET(RH_OK);
}

/* Rane's reports its kernel extension's version. There is no kernel extension here: report this
   driver's version (SIXTY_VERSION, major.minor.patch, build 0). Serato DJ Pro 2.5.5 looks it up in the
   Sixty-One's and Sixty-Two's frameworks but never calls it [read: no call in its Rane61API or
   Rane62API methods]. */
EXPORT int RH_get_driver_version(void *h, RH_version_t *v) {
    if (!handle_ok(h) || !v) return RET(RH_ERR_BAD_ARG);
    if (!is_connected()) return RET(RH_ERR_NOT_CONNECTED);
    int maj = 0, min = 0, rev = 0;
    sscanf(SIXTY_VERSION, "%d.%d.%d", &maj, &min, &rev);
    *v = (RH_version_t){ maj, min, rev, 0 };
    return RET(RH_OK);
}

/* The latency slider in Rane's control panels, also set by its settings services [read: nm -u of
   each]. Rane's kernel extension used it as the USB buffer size; the HAL plug-in's playback latency
   does not depend on a buffer size, so a value is validated (1-50 ms) and kept, and reading it back
   gives the plug-in's real output latency plus safety offset, rounded up. Serato DJ Pro 2.5.5 doesn't call these: its own "USB buffer size" sets
   the CoreAudio IO buffer size, which the HAL owns. */
EXPORT int RH_set_buffer_millisecs(void *h, int ms) {
    if (!h || ms < 1 || ms > 50 || !handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    if (!is_connected()) return RET(RH_ERR_NOT_CONNECTED);
    pthread_mutex_lock(&g_state_lock);
    g_buffer_ms = ms;
    pthread_mutex_unlock(&g_state_lock);
    return RET(RH_OK);
}

EXPORT int RH_get_buffer_millisecs(void *h, int *ms) {
    if (!h || !ms || !handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    AudioObjectID dev = ready_hal_device();
    if (dev == kAudioObjectUnknown) return RET(RH_ERR_NOT_CONNECTED);
    /* Read the output latency and safety offset (in frames). */
    UInt32 lat = 0, safety = 0, sz = sizeof(UInt32);
    Float64 sr = 0;
    AudioObjectPropertyAddress la = { kAudioDevicePropertyLatency, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain };
    AudioObjectPropertyAddress sa = { kAudioDevicePropertySafetyOffset, kAudioObjectPropertyScopeOutput, kAudioObjectPropertyElementMain };
    AudioObjectPropertyAddress ra = { kAudioDevicePropertyNominalSampleRate, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
    AudioObjectGetPropertyData(dev, &la, 0, NULL, &sz, &lat);
    sz = sizeof(UInt32);
    AudioObjectGetPropertyData(dev, &sa, 0, NULL, &sz, &safety);
    /* Read the sample rate and convert the frames to ms, rounded up; without a usable rate, give
       back the stored setting. */
    sz = sizeof(Float64);
    if (AudioObjectGetPropertyData(dev, &ra, 0, NULL, &sz, &sr) != noErr || sr <= 0) {
        pthread_mutex_lock(&g_state_lock);
        *ms = g_buffer_ms;
        pthread_mutex_unlock(&g_state_lock);
        return RET(RH_OK);
    }
    *ms = (int)ceil((double)(lat + safety) * 1000.0 / sr);
    return RET(RH_OK);
}

/* {this port, other port}, from 0x45: this = 1 or 2 (the box's port index 0 or 1), other = the
   other number if a computer is connected there, else 0. Serato DJ Pro 2.5.5 takes this != 0 as
   "box present" [read: SixtyTwoApi _RH_get_usb_port_status at 0x21a5 asks 0x45 with this mapping]. */
EXPORT int RH_get_usb_port_status(void *h, RH_usb_port_status_t *st) {
    if (!st || !handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    int e = port_status_ask(&st->this_port, &st->other_port);
    if (e) return RET(e);
    TRACE(": {%d, %d}", st->this_port, st->other_port);
    return RET(RH_OK);
}

/* The box's USB link (0x0a): 0 unconfigured, 1 full speed (no audio), 2 high speed. */
EXPORT int RH_get_port_speed(void *h, int *speed) {
    if (!speed || !handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    uint8_t r[HID_REPORT_LEN];
    int e = hid_command(SIXTY_CMD_PORT_SPEED, NULL, 0, r);
    if (e) return RET(e);
    *speed = r[5];
    return RET(RH_OK);
}

/* Set the control point to USB port A (1) or B (2): F0 17 52 <port> F7, as Rane's builds it [read:
   RHApi.h, RH_set_control_point and RH_SYSEX_COMMAND_SET_CONTROL_PT]. Only the Sixty-Eight's own set
   has it, though every framework exports it bare. Nothing of Rane's or Serato's calls it [read: nm -u],
   and what a mixer does with it needs a mixer to check (c.f. the SL 4, which refuses it). */
EXPORT int RH_set_control_point(void *h, const int *point) {
    if (!point || !handle_ok(h) || *point < 1 || *point > 2) return RET(RH_ERR_BAD_ARG);
    if (!is_connected()) return RET(RH_ERR_NOT_CONNECTED);
    uint8_t msg[5] = { SYSEX_START, SYSEX_RANE, SYSEX_CONTROL_POINT, (uint8_t)*point, SYSEX_END };
    return RET(send_hidi(msg, sizeof msg));
}

/* The challenge Serato uses to check it is talking to genuine Rane hardware: send the 8-byte
   challenge with 0x37 and return the box's 8-byte answer. Both lengths must be 8. */
EXPORT int RH_driver_timer(void *h, const uint8_t *in, int inlen, uint8_t *out, int outlen) {
    TRACE(": challenge %{public}.*P (%d bytes, answer buffer %d)", in && inlen == CHALLENGE_LEN ? CHALLENGE_LEN : 0, in, inlen, outlen);
    if (!handle_ok(h) || outlen != CHALLENGE_LEN || inlen != CHALLENGE_LEN || !in || !out) return RET(RH_ERR_BAD_ARG);
    uint8_t r[HID_REPORT_LEN];
    int e = hid_command(SIXTY_CMD_CHALLENGE, in, CHALLENGE_LEN, r);
    if (e) return RET(e);
    memcpy(out, r + 5, CHALLENGE_LEN);
    TRACE(": answer %{public}.*P", CHALLENGE_LEN, out);
    return RET(RH_OK);
}

/* Ask the box (0x01): {major, minor, 0, the 32-bit build stamp from [7..10], big-endian}. */
EXPORT int RH_get_firmware_version(void *h, RH_version_t *v) {
    if (!handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    if (!is_connected()) return RET(RH_ERR_NOT_CONNECTED);
    if (!v) return RET(RH_ERR_BAD_ARG);
    uint8_t r[HID_REPORT_LEN];
    int e = hid_command(SIXTY_CMD_VERSION, NULL, 0, r);
    if (e) return RET(e);
    v->major = r[5];
    v->minor = r[6];
    v->sub = 0;
    v->build = (int)(((uint32_t)r[7] << 24) | ((uint32_t)r[8] << 16) | ((uint32_t)r[9] << 8) | r[10]);
    return RET(RH_OK);
}

/* The firmware Rane's library embeds, Rane's constant for the model (FW_EMBEDDED_MAJOR and _MINOR:
   Sixty-One 1.20, Sixty-Two 2.53, Sixty-Eight 1.40). Like Rane's, it writes only {major, minor}, the
   first 8 bytes of the RH_version_t. This library embeds no firmware; the constant is kept so a
   control panel offers an update only where Rane's would (a mixer with older firmware), and the
   update itself then fails (see RH_set_update_firmware). */
EXPORT int RH_get_firmware_embedded_version(void *h, RH_version_t *v) {
    if (!v || !handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    v->major = FW_EMBEDDED_MAJOR;
    v->minor = FW_EMBEDDED_MINOR;
    return RET(RH_OK);
}

/* Ask the box for a state dump (F0 17 04 F7), as Rane's does. The mixer answers with 0x40 reports of
   its controls' state [read: RHApi.h], which reach the hidimsg callback like any other report. */
EXPORT int RH_get_all_controls(void *h) {
    if (!handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    if (!is_connected()) return RET(RH_ERR_NOT_CONNECTED);
    uint8_t msg[4] = { SYSEX_START, SYSEX_RANE, SYSEX_STATE_DUMP, SYSEX_END };
    return RET(send_hidi(msg, sizeof msg));
}

/* Send MIDI-style messages to the box with 0x41: m->length bytes (1-58) from m->data. Rane's MIDI
   drivers send the host's MIDI to the mixer this way [read: nm -u of Rane's Sixty MIDI driver
   plug-ins]. */
EXPORT int RH_send_hidimsg(void *h, const RH_hidimsg_data_t *m) {
    if (!m || !handle_ok(h) || m->length == 0) return RET(RH_ERR_BAD_ARG);
    if (!is_connected()) return RET(RH_ERR_NOT_CONNECTED);
    if (m->length > HIDI_MAX_LEN) return RET(RH_ERR_BAD_ARG);
    return RET(send_hidi(m->data, m->length));
}

/* One three-byte message, as Rane's note and control-change functions build it. */
static int send_three(void *h, uint8_t a, uint8_t b, uint8_t c) {
    if (!handle_ok(h)) return RH_ERR_BAD_ARG;
    if (!is_connected()) return RH_ERR_NOT_CONNECTED;
    uint8_t msg[3] = { a, b, c };
    return send_hidi(msg, sizeof msg);
}

/* 90 <note> <velocity> and 80 <note> 00, as Rane's builds them. On the Sixty-Eight, notes from the
   host light its lamps (notes 0x5C-0x5F among them; velocity 0 off, 64 backlight, 127 full) [read:
   RHApi.h, RH_H2D_LED_* and RH_velocity_t]. RHApi.h gives note_off a velocity too, but Rane's code
   takes only the note [read: SIXTY-EIGHTApi _RH_send_note_off]. */
EXPORT int RH_send_note_on(void *h, uint8_t note, uint8_t vel) { return RET(send_three(h, MIDI_NOTE_ON, note, vel)); }
EXPORT int RH_send_note_off(void *h, uint8_t note)             { return RET(send_three(h, MIDI_NOTE_OFF, note, 0x00)); }

/* Sends B0 <cc> <val> as Rane's does; Rane's control panels call it [read: nm -u of the Sixty
   control panels]. What each mixer does with it needs a mixer to check. */
EXPORT int RH_send_control_change(void *h, uint8_t cc, uint8_t val) { return RET(send_three(h, MIDI_CONTROL_CHANGE, cc, val)); }

/* SysEx: Rane's wraps the bytes as F0 17 <bytes> F7, which must fit one report (9 if not). */
EXPORT int RH_send_sys_ex(void *h, const void *d, uint8_t len) {
    if (!d || !handle_ok(h) || len == 0) return RET(RH_ERR_BAD_ARG);
    if (!is_connected()) return RET(RH_ERR_NOT_CONNECTED);
    if (len + 3u > HIDI_MAX_LEN) return RET(RH_ERR_HIDI_FULL);
    /* Build F0 17 <bytes> F7 and send it as one Hidi message. */
    uint8_t msg[HIDI_MAX_LEN];
    msg[0] = SYSEX_START;
    msg[1] = SYSEX_RANE;
    memcpy(msg + 2, d, len);
    msg[2 + len] = SYSEX_END;
    return RET(send_hidi(msg, (uint8_t)(len + 3)));
}


EXPORT int RH_set_hidimsg_callback(void *h, hidi_cb_t cb) { return RET(SET_CALLBACK(h, hidi, cb)); }

/* Bridge packets: a 59-byte mailbox between the computers on the box's two USB ports. 0x42 queues
   the packet for the other port, which receives it as 0x43; the Sixty-Two refuses it (0xFE: 11) unless a
   computer is connected to each port, and the Sixty-Eight's main firmware drops it then [read]. Serato's changeover on the
   Sixty-Eight runs on these (docs/SIXTY-COMMANDS.md, "Two computers on one mixer"). */
EXPORT int RH_send_bridge_packet(void *h, const RH_bridgepacket_data_t *p) {
    if (!p || !handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    uint8_t r[HID_REPORT_LEN];
    return RET(hid_command(SIXTY_CMD_BRIDGE, p->data, BRIDGE_PACKET_LEN, r));
}

EXPORT int RH_set_bridgepacket_callback(void *h, bridge_cb_t cb) { return RET(SET_CALLBACK(h, bridge, cb)); }

/* Called with {this, other} when the box becomes reachable (from 0x13 and 0x45; {0, 0} if they fail), {0, 0} when
   its USB device goes, {this, 0} when the other port's computer goes (0x46) and {this, other} when one comes
   (0x49). */
EXPORT int RH_set_usb_port_status_callback(void *h, port_cb_t cb) { return RET(SET_CALLBACK(h, port, cb)); }

/* Firmware update. Rane's sends 0x17 (the box invalidates its image and restarts in its firmware
   updater, bcdDevice 0x9900), reopens the box, then writes the image with 0x15 / 0x14 and finishes
   with 0x16. The driver never opens a box in boot mode, so after 0x17 nothing in this library could
   reach it: the box would be left in its updater until reflashed. These never send anything and
   return 12 (not connected: the updater cannot be reached from here); tools/firmware/sixtyflash does
   the update, with a box in either mode. This library embeds no firmware. */
EXPORT int RH_set_update_firmware(void *h, const uint8_t *img, unsigned int len, void (*cb)(RH_firmware_status_data_t *)) {
    if (!handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    TRACE(": not available here: use sixtyflash");
    return RET(RH_ERR_NOT_CONNECTED);
}
EXPORT int RH_set_update_firmware_from_embedded(void *h, void (*cb)(RH_firmware_status_data_t *)) {
    if (!handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    TRACE(": no firmware is embedded: use sixtyflash");
    return RET(RH_ERR_NOT_CONNECTED);
}

/* Rane's sends 0x1a: the mixer disconnects and comes back with its alternate product ID (alt_pid in
   SixtyModels.h), which neither Rane's driver nor this one opens, until it is power-cycled. Never sent
   here: returns 4 (not done). */
EXPORT int RH_set_alt_product_id(void *h) {
    if (!handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    if (!is_connected()) return RET(RH_ERR_NOT_CONNECTED);
    TRACE(": 0x1a is not sent");
    return RET(RH_ERR_NO_REPLY);
}

/* Ask the box (0x13): [5] != 0 means it runs its firmware updater. The driver never opens a box in
   boot mode, so through it this is always 0. */
EXPORT int RH_is_boot_device(void *h, int *b) {
    if (!b || !handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    uint8_t r[HID_REPORT_LEN];
    int e = hid_command(SIXTY_CMD_BOOT_DEVICE, NULL, 0, r);
    if (e) return RET(e);
    *b = r[5];
    return RET(RH_OK);
}

/* The MIDI channels: which channel the mixer's MIDI uses each way (0 = off), a setting Rane's kernel
   extension keeps for every client [read: SixtyTwo.10.9 userclient ProtectedSetMidiData at 0x6846].
   Here the driver keeps it ('sixc', with the beat-clock setting), as it was set, and every handle's
   callback in every process is called for every set, as Rane's (notify_midi_settings). Rane's MIDI
   drivers for the Sixty-One and Sixty-Eight move the mixer's messages to the out channel, all but those
   on channel 2, and the host's on the in channel to channel 1 [read: docs/SIXTY-MIDI.md, "Per model"].
   As Rane's: 8 for a bad handle or a NULL pointer, 12 without a mixer. */
EXPORT int RH_get_midi_channels(void *h, RH_midi_ch_data_t *ch) {
    if (!ch || !handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    AudioObjectID dev = ready_hal_device();
    if (dev == kAudioObjectUnknown) return RET(RH_ERR_NOT_CONNECTED);
    SixtyMidiSettings ms;
    if (!hal_get_midi_settings(dev, &ms)) return RET(RH_ERR_NO_REPLY);
    *ch = (RH_midi_ch_data_t){ ms.in_channel, ms.out_channel };
    return RET(RH_OK);
}

EXPORT int RH_set_midi_channels(void *h, const RH_midi_ch_data_t *ch) {
    if (!ch || !handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    AudioObjectID dev = ready_hal_device();
    if (dev == kAudioObjectUnknown) return RET(RH_ERR_NOT_CONNECTED);
    /* Change the channels in the driver's settings; the beat clock is left alone. */
    SixtyMidiSettings ms = { .in_channel = ch->in_channel, .out_channel = ch->out_channel };
    bool ok = hal_set_midi_settings(dev, SIXTY_MIDI_FIELD_IN_CHANNEL | SIXTY_MIDI_FIELD_OUT_CHANNEL, &ms);
    return RET(ok ? RH_OK : RH_ERR_NO_REPLY);
}

EXPORT int RH_set_midi_ch_callback(void *h, midi_cb_t cb) { return RET(SET_CALLBACK(h, midi, cb)); }

/* Rane's flushes its kernel extension's queue of outgoing Hidi messages; every message here is sent
   at once. As Rane's: 4 without a box (no kernel connection to ask). */
EXPORT int RH_flush_hidi_queue(void *h) {
    if (!handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    return RET(is_connected() ? RH_OK : RH_ERR_NO_REPLY);
}

/* ============================================================================
 * Exported RH61_* / RH62_* functions: Rane's forward to the RH_* ones. Each framework has Rane's own
 * set [read: nm -gU of SixtyOneApi and SixtyTwoApi 2.0.0b3]; the Sixty-Eight's has none.
 * ============================================================================ */

#ifdef API_PREFIX
#define API_NAME_(prefix, name) prefix##name
#define API_NAME(prefix, name)  API_NAME_(prefix, name)
#define API(name)               API_NAME(API_PREFIX, name)

EXPORT void *API(open)(void)                                        { return RH_open(); }
EXPORT void API(close)(void *h)                                     { RH_close(h); }
EXPORT int API(get_vendor_id)(void *h, int *v)                      { return RH_get_vendor_id(h, v); }
EXPORT int API(get_product_id)(void *h, int *p)                     { return RH_get_product_id(h, p); }
EXPORT int API(get_api_version)(RH_version_t *v)                 { return RH_get_api_version(v); }
EXPORT int API(get_driver_version)(void *h, RH_version_t *v)     { return RH_get_driver_version(h, v); }
EXPORT int API(get_buffer_millisecs)(void *h, int *ms)              { return RH_get_buffer_millisecs(h, ms); }
EXPORT int API(set_buffer_millisecs)(void *h, int ms)               { return RH_set_buffer_millisecs(h, ms); }
EXPORT int API(get_usb_port_status)(void *h, RH_usb_port_status_t *st) { return RH_get_usb_port_status(h, st); }
EXPORT int API(get_port_speed)(void *h, int *speed)                 { return RH_get_port_speed(h, speed); }
EXPORT int API(driver_timer)(void *h, const uint8_t *in, int inlen, uint8_t *out, int outlen) {
    return RH_driver_timer(h, in, inlen, out, outlen);
}
EXPORT int API(get_firmware_version)(void *h, RH_version_t *v)   { return RH_get_firmware_version(h, v); }
EXPORT int API(get_firmware_embedded_version)(void *h, RH_version_t *v) { return RH_get_firmware_embedded_version(h, v); }
EXPORT int API(get_all_controls)(void *h)                           { return RH_get_all_controls(h); }
EXPORT int API(send_hidimsg)(void *h, const RH_hidimsg_data_t *m)   { return RH_send_hidimsg(h, m); }
EXPORT int API(send_note_on)(void *h, uint8_t note, uint8_t vel)    { return RH_send_note_on(h, note, vel); }
EXPORT int API(send_note_off)(void *h, uint8_t note)                { return RH_send_note_off(h, note); }
EXPORT int API(send_control_change)(void *h, uint8_t cc, uint8_t val) { return RH_send_control_change(h, cc, val); }
EXPORT int API(send_sys_ex)(void *h, const void *d, uint8_t len)    { return RH_send_sys_ex(h, d, len); }
EXPORT int API(set_hidimsg_callback)(void *h, hidi_cb_t cb)         { return RH_set_hidimsg_callback(h, cb); }
EXPORT int API(set_usb_port_status_callback)(void *h, port_cb_t cb) { return RH_set_usb_port_status_callback(h, cb); }
EXPORT int API(set_update_firmware)(void *h, const uint8_t *img, unsigned int len, void (*cb)(RH_firmware_status_data_t *)) {
    return RH_set_update_firmware(h, img, len, cb);
}
EXPORT int API(set_update_firmware_from_embedded)(void *h, void (*cb)(RH_firmware_status_data_t *)) {
    return RH_set_update_firmware_from_embedded(h, cb);
}
EXPORT int API(set_alt_product_id)(void *h)                         { return RH_set_alt_product_id(h); }
EXPORT int API(is_boot_device)(void *h, int *b)                     { return RH_is_boot_device(h, b); }
EXPORT int API(flush_hidi_queue)(void *h)                           { return RH_flush_hidi_queue(h); }
EXPORT int API(get_midi_channels)(void *h, RH_midi_ch_data_t *ch)   { return RH_get_midi_channels(h, ch); }
EXPORT int API(set_midi_channels)(void *h, const RH_midi_ch_data_t *ch) { return RH_set_midi_channels(h, ch); }
EXPORT int API(set_midi_ch_callback)(void *h, midi_cb_t cb)         { return RH_set_midi_ch_callback(h, cb); }
#endif

#if SIXTY_API_MODEL == 62
/* Bridge packets: the Sixty-Two's prefixed set has them, the Sixty-One's doesn't (it has one USB
   port) [read: nm -gU]. */
EXPORT int RH62_send_bridge_packet(void *h, const RH_bridgepacket_data_t *p) { return RH_send_bridge_packet(h, p); }
EXPORT int RH62_set_bridgepacket_callback(void *h, bridge_cb_t cb)  { return RH_set_bridgepacket_callback(h, cb); }

/* MIDI beat clock, the Sixty-Two's alone among these frameworks, and only with its prefix: whether
   MIDI real-time messages pass from the mixer to the host (send) and from the host to the mixer
   (receive). Rane's MIDI driver for the Sixty-Two filters them by it [read]. Like the MIDI channels, a
   setting Rane's kernel extension keeps for every client [read: SixtyTwo.10.9 userclient
   ProtectedSetMidiBeatClock at 0x68cc], kept here by the driver ('sixc'), with every handle's callback
   called for every set. Results as Rane's: 8 for a bad handle or a NULL pointer, 12 without a mixer
   [read: SixtyTwoApi _RH62_get_midi_beat_clock at 0x7ce6, _RH62_set_midi_beat_clock at 0x7d4b]. */
EXPORT int RH62_get_midi_beat_clock(void *h, MP26_midi_beat_clock_data_t *bc) {
    if (!bc || !handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    AudioObjectID dev = ready_hal_device();
    if (dev == kAudioObjectUnknown) return RET(RH_ERR_NOT_CONNECTED);
    SixtyMidiSettings ms;
    if (!hal_get_midi_settings(dev, &ms)) return RET(RH_ERR_NO_REPLY);
    *bc = (MP26_midi_beat_clock_data_t){ ms.clock_send, ms.clock_receive };
    return RET(RH_OK);
}

EXPORT int RH62_set_midi_beat_clock(void *h, const MP26_midi_beat_clock_data_t *bc) {
    if (!bc || !handle_ok(h)) return RET(RH_ERR_BAD_ARG);
    AudioObjectID dev = ready_hal_device();
    if (dev == kAudioObjectUnknown) return RET(RH_ERR_NOT_CONNECTED);
    /* Change the beat clock in the driver's settings; the channels are left alone. */
    SixtyMidiSettings ms = { .clock_send = bc->send, .clock_receive = bc->receive };
    bool ok = hal_set_midi_settings(dev, SIXTY_MIDI_FIELD_CLOCK_SEND | SIXTY_MIDI_FIELD_CLOCK_RECEIVE, &ms);
    return RET(ok ? RH_OK : RH_ERR_NO_REPLY);
}

EXPORT int RH62_set_midi_beat_clock_callback(void *h, clock_cb_t cb) { return RET(SET_CALLBACK(h, clock, cb)); }
#endif

/* ============================================================================
 * C++ entry points Rane's library also exports (mangled names, C linkage here)
 * ============================================================================ */

EXPORT void *_Z8RaneOpenv(void)              { return RH_open(); }
EXPORT void *_Z15RaneOpenPrivatei(int ms)    { return open_handle(ms); }
EXPORT void *_Z15RH_open_privatei(int ms)    { return open_handle(ms); }

/* The result of the last attempt to open Rane's kernel extension (its control panel warns on
   kIOReturnNotReady). There is no kernel extension to open here: always kIOReturnSuccess. */
EXPORT kern_return_t _Z32RH_private_last_connection_errorv(void) { return KERN_SUCCESS; }
