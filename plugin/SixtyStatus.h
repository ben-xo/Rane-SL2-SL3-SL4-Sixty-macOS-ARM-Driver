/*
 * SixtyStatus.h — the Sixty-series driver's own parts of what it tells its clients, for the driver
 * (plugin/SixtyDevice.m), SixtyApi, sixtypanel, the MIDI driver, the kit and the control panel (C structs,
 * so Swift sees the same layout the driver writes): the values of the status's `simulated`, and the MIDI
 * settings ('sixc'). The status packet itself ('sixs') is the one the four Rane drivers share,
 * RaneStatusPacket (plugin/RaneStatus.h), included here: on the Sixty its phono, thru, ext_power and
 * overload are always 0 (the mixers have none of them), box_rate is 48000 (their only rate), model_pid is
 * the model the driver drives (plugin/SixtyModels.h: the attached mixer's, kept after it goes), and a
 * client takes that model's channel counts from the model table.
 */
#ifndef SIXTY_STATUS_H
#define SIXTY_STATUS_H
#include <stddef.h>
#include <stdint.h>
#include "RaneStatus.h"

/* The status's simulated: not 0 = no mixer: a debug build's simulator stands in for one (sixtysim,
   docs/SIMULATOR.md), and everything in the status is canned: SIXTY_SIMULATED, or SIXTY_SIMULATED_REPLAY
   while it replays a tester's results (sixtysim replay); 0 = a mixer. */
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
