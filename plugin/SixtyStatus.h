/*
 * SixtyStatus.h — the driver's status packet ('sixs') and MIDI settings ('sixc'): the one definition of
 * each, used by the driver (plugin/SixtyDevice.m), SixtyApi, sixtypanel and the control panel (C
 * structs, so Swift sees the same layout the driver writes). The status fields up to usb_link are laid
 * out as the SL 2's; new fields go at the end, so an older client reads a newer packet (clients
 * zero-fill a shorter one).
 */
#ifndef SIXTY_STATUS_H
#define SIXTY_STATUS_H
#include <stddef.h>
#include <stdint.h>

typedef struct {
    uint32_t connected;
    uint32_t streaming;
    uint32_t sample_rate;    /* the device's sample rate: 48000, the mixers' only rate */
    uint32_t version_maj;
    uint32_t version_min;
    uint8_t  serial[32];
    uint8_t  reserved1[8];   /* always 0: where the SL drivers keep their phono and thru state, which the
                                mixers don't have (kept, so the fields after it lie as in the SL 2's) */
    uint8_t  port_a;         /* this Mac's USB port on the box (0x45): 1 = A, 2 = B, 0 = not known */
    uint8_t  port_b;         /* the box's other USB port: 1 = A, 2 = B, 0 = no computer there */
    uint64_t cap_frames;
    uint64_t play_frames;
    uint32_t boot_mode;      /* 1 = the box is in its firmware updater (bcdDevice 0x9900): no audio until
                                its firmware is written again */
    uint32_t debug_build;    /* 1 = this driver was built with SIXTY_DEBUG (make plugin DEBUG=1) */
    /* Input health (see "Early read" and the input safety offset) */
    uint32_t in_safety_us;          /* the input safety offset the HAL is using, in us */
    uint32_t early_read;            /* 0 = not judged yet on this connection, 1 = working, 2 = not working,
                                       3 = not possible on this Mac's USB controller (the driver chose the input offset for it) */
    uint32_t hub_depth;             /* USB hubs between the box and the Mac: 0 = connected directly */
    uint64_t in_dropouts;           /* IO cycles in which input wasn't captured in time, since the device was
                                       set up (the box connected, or the input safety offset changed) */
    uint32_t usb_link;              /* the box's USB link (0x0a): 2 = high speed, 1 = full speed (no audio),
                                       0 = not known */
    /* The mixer's model (plugin/SixtyModels.h), set when it connects and kept after it goes */
    uint32_t model_pid;             /* its USB product ID: 0x0011 Sixty-One, 0x0009 Sixty-Two, 0x0017 Sixty-Four,
                                       0x0004 Sixty-Eight; 0 = no mixer has connected yet */
    uint32_t nch_out;               /* its channels to the mixer: 8 or 10 */
    uint32_t nch_in;                /* its channels from the mixer: 12 */
    uint32_t simulated;             /* not 0 = no mixer: a debug build's simulator stands in for one (sixtysim,
                                       docs/SIMULATOR.md), and everything here is canned: SIXTY_SIMULATED, or
                                       SIXTY_SIMULATED_REPLAY while it replays a tester's results (sixtysim
                                       replay); 0 = a mixer */
    uint32_t in_safety_auto_us;     /* the input safety offset the driver chooses with no setting, for this Mac's USB
                                       controller, in us; 0 from a driver too old to say */
    uint32_t in_lost;               /* times the Mac missed the mixer's input in mid-stream (a gap the driver filled
                                       with silence: "ms not captured"), since the mixer connected */
    uint8_t  reserved2[4];          /* always 0: the padding before in_lost_at, which is aligned to 8 bytes */
    uint64_t in_lost_at;            /* when it last did, in seconds since 1970; 0 = never */
} SixtyStatusPacket;

/* The layout is fixed: clients read the packet by offset, including ones built apart from this repository, so a
   field never moves or changes size, and a new one goes after the last. The build fails if one moves, on every
   slice. */
_Static_assert(offsetof(SixtyStatusPacket, connected)    ==   0, "status layout: connected");
_Static_assert(offsetof(SixtyStatusPacket, streaming)    ==   4, "status layout: streaming");
_Static_assert(offsetof(SixtyStatusPacket, sample_rate)  ==   8, "status layout: sample_rate");
_Static_assert(offsetof(SixtyStatusPacket, version_maj)  ==  12, "status layout: version_maj");
_Static_assert(offsetof(SixtyStatusPacket, version_min)  ==  16, "status layout: version_min");
_Static_assert(offsetof(SixtyStatusPacket, serial)       ==  20, "status layout: serial");
_Static_assert(offsetof(SixtyStatusPacket, reserved1)    ==  52, "status layout: reserved1");
_Static_assert(offsetof(SixtyStatusPacket, port_a)       ==  60, "status layout: port_a");
_Static_assert(offsetof(SixtyStatusPacket, port_b)       ==  61, "status layout: port_b");
_Static_assert(offsetof(SixtyStatusPacket, cap_frames)   ==  64, "status layout: cap_frames");
_Static_assert(offsetof(SixtyStatusPacket, play_frames)  ==  72, "status layout: play_frames");
_Static_assert(offsetof(SixtyStatusPacket, boot_mode)    ==  80, "status layout: boot_mode");
_Static_assert(offsetof(SixtyStatusPacket, debug_build)  ==  84, "status layout: debug_build");
_Static_assert(offsetof(SixtyStatusPacket, in_safety_us) ==  88, "status layout: in_safety_us");
_Static_assert(offsetof(SixtyStatusPacket, early_read)   ==  92, "status layout: early_read");
_Static_assert(offsetof(SixtyStatusPacket, hub_depth)    ==  96, "status layout: hub_depth");
_Static_assert(offsetof(SixtyStatusPacket, in_dropouts)  == 104, "status layout: in_dropouts");
_Static_assert(offsetof(SixtyStatusPacket, usb_link)     == 112, "status layout: usb_link");
_Static_assert(offsetof(SixtyStatusPacket, model_pid)    == 116, "status layout: model_pid");
_Static_assert(offsetof(SixtyStatusPacket, nch_out)      == 120, "status layout: nch_out");
_Static_assert(offsetof(SixtyStatusPacket, nch_in)       == 124, "status layout: nch_in");
_Static_assert(offsetof(SixtyStatusPacket, simulated)    == 128, "status layout: simulated");
_Static_assert(offsetof(SixtyStatusPacket, in_safety_auto_us) == 132, "status layout: in_safety_auto_us");
_Static_assert(offsetof(SixtyStatusPacket, in_lost)      == 136, "status layout: in_lost");
_Static_assert(offsetof(SixtyStatusPacket, reserved2)    == 140, "status layout: reserved2");
_Static_assert(offsetof(SixtyStatusPacket, in_lost_at)   == 144, "status layout: in_lost_at");
_Static_assert(sizeof(SixtyStatusPacket)                 == 152, "status layout: size");

/* The status's simulated. */
#define SIXTY_SIMULATED        1
#define SIXTY_SIMULATED_REPLAY 2

/* The MIDI settings ('sixc'): which MIDI channels the mixer's messages use, and whether MIDI beat clock
   passes each way. They are the host's, not the mixer's: Rane's kexts keep them in memory, store what a
   client sets without checking the values, and tell every client of a change; nothing goes over USB
   [read: Rane's Sixty kexts, userclient ProtectedSetMidiData and ProtectedSetMidiBeatClock, e.g.
   SixtyTwo.10.9 0x6846, 0x68cc]. Here the driver keeps them, and the Api frameworks and the MIDI driver
   read and set them. The first two fields are Rane's RH_midi_ch_data_t, the last two its beat-clock
   struct (MP26_midi_beat_clock_data_t), each 8 bytes [read: SIXTY-EIGHTApi Headers/RHApi.h; the
   Sixty-Two control panel's updateMidiBeatClockSettings]. */
typedef struct {
    int32_t in_channel;      /* MIDI to the mixer: its channel 1-16, or 0 = off (RH_midi_ch_data_t inChannel) */
    int32_t out_channel;     /* MIDI from the mixer: its channel 1-16, or 0 = off (outChannel) */
    int32_t clock_send;      /* 1 = beat clock (MIDI real-time messages) passes from the mixer to the host */
    int32_t clock_receive;   /* 1 = beat clock passes from the host to the mixer */
} SixtyMidiSettings;

/* Rane's defaults: channel 1 both ways; beat clock to the host off, from the host on [read: the kexts'
   _sMidiData {1, 1} and _sMidiBeatClock {0, 1}]. */
#define SIXTY_MIDI_SETTINGS_DEFAULT ((SixtyMidiSettings){ .in_channel = 1, .out_channel = 1, .clock_send = 0, .clock_receive = 1 })

/* Each model has its own settings, as each model had its own kext: 'sixc' reads the attached model's,
   and a write changes only the fields it names, of the attached model, so two clients setting different
   fields at once can't lose each other's change. Every write counts as a set, even of the value already
   there: Rane's kexts tell every client of every set, with no comparison [read: SixtyTwo.10.9
   ProtectedSetMidiData stores and jumps to SendMidiDataChange, 0x6870 -> 0x687f; beat clock 0x68f6 ->
   0x6905], so clients count sets rather than compare values. */
typedef struct {
    uint32_t model_pid;             /* the attached model's product ID */
    uint32_t channel_sets;          /* writes naming a channel field, since the driver started */
    uint32_t clock_sets;            /* writes naming a beat-clock field, since the driver started */
    SixtyMidiSettings s;
} SixtyMidiSettingsBlock;           /* 'sixc' read */

enum {                              /* SixtyMidiSettingsWrite.fields */
    SIXTY_MIDI_FIELD_IN_CHANNEL    = 1 << 0,
    SIXTY_MIDI_FIELD_OUT_CHANNEL   = 1 << 1,
    SIXTY_MIDI_FIELD_CLOCK_SEND    = 1 << 2,
    SIXTY_MIDI_FIELD_CLOCK_RECEIVE = 1 << 3,
    SIXTY_MIDI_FIELDS_ALL          = 0xF,
};
typedef struct {
    uint32_t model_pid;             /* must be the attached model's, or the write is refused */
    uint32_t fields;                /* SIXTY_MIDI_FIELD_*: the fields to change, at least one */
    SixtyMidiSettings s;            /* their new values; the others are ignored */
} SixtyMidiSettingsWrite;           /* 'sixc' write */

#endif
