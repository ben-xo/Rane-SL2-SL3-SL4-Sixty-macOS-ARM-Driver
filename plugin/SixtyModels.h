// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * SixtyModels.h — the Sixty-series mixers: one row per model in kRaneModels[] (the struct in plugin/RaneModel.h, which
 * says how the four Rane drivers' model tables work), with what tells the models apart, and the facts the four share
 * given once, as macros. Everything else the driver needs is the same on all four (docs/SIXTY-MIXERS.md). Each value is
 * [read] from the FX2 descriptors in the model's firmware and from Rane's kexts, unless it is marked otherwise;
 * docs/SIXTY-COMMANDS.md will give the details. The driver, the MIDI driver and the tools read the macros and the rows.
 */
#ifndef SIXTY_MODELS_H
#define SIXTY_MODELS_H
#include "RaneModel.h"

/* The driver: its log subsystem and the stem of its UIDs. A model's device UID is SIXTY_DEVICE_UID_PREFIX and the model's
   uid, its model UID SIXTY_MODEL_UID_PREFIX and the uid (rane_device_uid, rane_model_uid): users' Audio MIDI Setup
   settings are kept under them, so they never change. */
#define SIXTY_DRIVER_ID          "com.rane.sixty"
#define SIXTY_DEVICE_UID_PREFIX  SIXTY_DRIVER_ID ".hal.device."
#define SIXTY_MODEL_UID_PREFIX   SIXTY_DRIVER_ID ".hal.model."

/* Its custom CoreAudio properties, on the device. */
#define kSixtyPropHIDCommand  'sixh'   /* CFDataRef (64B cmd in -> 64B reply out) */
#define kSixtyPropStatus      'sixs'   /* CFDataRef (RaneStatusPacket out: plugin/RaneStatus.h) */
#define kSixtyPropUnsolQueue  'sixq'   /* CFDataRef (this client's queued 64B reports, oldest first); its
                                          listeners are told when reports arrive (prop_notify) */
#define kSixtyPropMeters      'sixm'   /* CFDataRef (Float32 peak levels: the model's inputs, then its outputs:
                                          12 + 8 or 12 + 10) */
#define kSixtyPropInSafety    'sixi'   /* CFNumberRef (int): the input safety offset setting in us; set with nothing streaming */
#define kSixtyPropMidiSettings 'sixc'  /* CFDataRef: read a SixtyMidiSettingsBlock, write a SixtyMidiSettingsWrite
                                          (SixtyMidiSettings.h): the attached model's MIDI channels and beat clock */

/* Rane's USB vendor ID; the product IDs are the models' (the rows below). */
#define SIXTY_VID  0x1cc5

/* The largest values in the table below, for storage sized for any model. */
#define SIXTY_NCH_OUT_MAX  10
#define SIXTY_NCH_IN_MAX   12
#define SIXTY_PKT_OUT_MAX  280
#define SIXTY_PKT_IN_MAX   336
#define SIXTY_PKT_FRAMES_MAX 7   /* frames a packet holds: wMaxPacketSize / frame bytes, every model, both ways */

/* The sample rate: 48 kHz, the mixers' only rate, on every model. Their clock is internal and fixed, they have no rate
   command, and Rane's driver offers 48 kHz alone [read: the clock source descriptor, the HID dispatch in each model's
   firmware, Rane's kexts]. */
#define SIXTY_RATE_48K     48000
#define SIXTY_RATE_OWNER   RANE_RATE_FIXED
static const double kSixtyRates[] = { SIXTY_RATE_48K };

/* What every model has the same way, after each row's own facts: the rate above; no analogue thru, as the mixers have
   none (docs/SIXTY-MIXERS.md, "How they differ from the SL 4"); its pairs named from its channel names; no LINE /
   PHONO switch, power supply or overload flag reported to the driver; and no model's firmware written by
   sixtyflash, so the flasher isn't proven on any. */
#define SIXTY_ROW_COMMON .rates = kSixtyRates, .nrates = sizeof kSixtyRates / sizeof *kSixtyRates, \
                         .rate_owner = SIXTY_RATE_OWNER, .thru_pairs = 0, \
                         .phono_switches = 0, .reports_power = false, .overload_flags = 0, \
                         .flasher_proven = false

/* The fields of RaneModel that only the Sixty-series fills, each [read] as follows:
   pid: the same in running firmware (bcdDevice 0x0100) and in the firmware updater (0x9900).
   alt_pid: Rane's driver doesn't match it either.
   frame_out, frame_in: 4 bytes per channel (32-bit float); pkt_out, pkt_in: 7 frames each way.
   name: as Rane's driver names the device: Serato DJ Pro finds the device by it (its mac_audio_device_name).
   uid: the model's part of the device and model UIDs (SIXTY_DEVICE_UID_PREFIX above), and of its saved MIDI settings.
   midi_name: shared by the MIDI device's entity and endpoints, as Rane's MIDI plug-ins name it: Serato DJ Pro finds the
     mixer's MIDI ports by it [read: Rane's <model>MidiDriver CreateDevice, e.g. SixtyTwoMidiDriver 0x5090; Serato DJ
     Pro 2.5.5's port-name table at 0x100b96d4d].
   midi_settings: which of the MIDI settings ('sixc') Rane's MIDI plug-in applies to the model's MIDI
     (docs/SIXTY-MIDI.md; SIXTY_MIDI_* below).
   offers: which of the MIDI settings sixtypanel and the control panel show for the model (SIXTY_OFFERS_* below): the
     ones that change its MIDI.
   usb_ports: 1 (A only) or 2 (A and B, one FX2 each) [read: docs/SIXTY-MIXERS.md, "Two USB ports"].
   fw_maj, fw_min: the firmware in Rane's last driver for the model, 2.0.0b3: the newest Rane released [read:
     tools/firmware/README.md].
   init_midi: Serato DJ Pro 2.5.5's init_midi_string for the model: the MIDI it sends the mixer on every connect, whole
     messages in order [read: its device descriptions; docs/SIXTY-MIDI.md].
   title: the model's name as people read it ("Sixty-Four"), where name is the string Serato matches. */

/* RaneModel.midi_settings [read: Rane's <model>MidiDriver PrepareOutput and HandleHidiMessageCallback,
   e.g. SixtyOneMidiDriver 0x5449, 0x566d; SixtyTwoMidiDriver 0x5427, 0x5660]:
   SIXTY_MIDI_CHANNELS: the MIDI channels (0 = MIDI off); real-time bytes are always dropped.
   SIXTY_MIDI_BEAT_CLOCK: the beat-clock switches gate real-time bytes; channels are left as they are. */
enum { SIXTY_MIDI_CHANNELS = 1, SIXTY_MIDI_BEAT_CLOCK = 2 };

/* RaneModel.offers [read]:
   SIXTY_OFFERS_MIDI_CHANNELS: the MIDI channels, which Rane's Api framework for the model gets and sets
   (SixtyOneApi, SixtyTwoApi, SIXTY-EIGHTApi: docs/SIXTY-AUDIO-ENGINE.md, section 8) and Rane's MIDI plug-in applies to the
   model's MIDI (midi_settings above). Not offered on the Sixty-Two: SixtyTwoApi gets and sets its
   channels, but Rane's MIDI plug-in leaves them as the mixer sends them and has no MIDI off
   [read: SixtyTwoMidiDriver 0x5660; docs/SIXTY-MIDI.md, "Per model"], so a channel setting there would
   change nothing. The driver still keeps the Sixty-Two's channels ('sixc') for SixtyTwoApi's clients.
   SIXTY_OFFERS_BEAT_CLOCK: the model's beat clock is switched each way: SixtyTwoApi's
   get/set_midi_beat_clock, and Rane's MIDI plug-ins for the Sixty-Two and Sixty-Four gate real-time
   bytes by it (midi_settings above). */
enum { SIXTY_OFFERS_MIDI_CHANNELS = 1, SIXTY_OFFERS_BEAT_CLOCK = 2 };

/* The channels [read: Rane's owner's manuals' USB tables; Serato DJ Pro's endpoint order agrees]: pair n of
   Serato's endpoint list for the model is USB channels 2n-1 and 2n (docs/SIXTY-MIXERS.md, "Channel order"). The names
   are Serato's, not places and not the mixer's labels: which channel a playback pair reaches is set on the mixer,
   differently per model [read: the manuals]. On the Sixty-One and Sixty-Eight a channel's selector picks the pair
   (the USB symbol with 1 picks "Deck 1 Out", on either of the channels that offer it); on the Sixty-Two and
   Sixty-Four "Deck n Out" plays on one channel only, at its position for the port: the nth from the left, labelled
   DECK 1 and DECK 2 on the Sixty-Two, and DECK 3, DECK 1, DECK 2, DECK 4 on the Sixty-Four. What a Deck or PGM record
   pair carries is chosen in the mixer's menus or in Rane's control panel (sixty_inputs_set_on_mixer, below): on the
   Sixty-One and Sixty-Two "Deck 1 In" is input PH/CD 1 or 2 before the selector, and the panel's DECK 1 channel is
   "PGM 1 In". Serato matches the names, so they stay; no prompt or user-facing doc uses one for a physical channel
   (docs/SIXTY-AUDIO-ENGINE.md, "Channel names are Serato's"). Serato's own deck numbers are a user setting and name no
   channel (docs/SIXTY-MIXERS.md, "Which channel each USB pair reaches"). */
static const char *const kSixty2DeckOut[8] = {
    "Deck 1 Out L", "Deck 1 Out R", "Deck 2 Out L", "Deck 2 Out R",
    "Aux Out L", "Aux Out R", "USB Insert Out L", "USB Insert Out R"
};
static const char *const kSixty2DeckIn[12] = {
    "PGM 1 In L", "PGM 1 In R", "PGM 2 In L", "PGM 2 In R", "Deck 1 In L", "Deck 1 In R",
    "Deck 2 In L", "Deck 2 In R", "USB Insert In L", "USB Insert In R", "Record In L", "Record In R"
};
static const char *const kSixty4DeckOut[10] = {
    "Deck 1 Out L", "Deck 1 Out R", "Deck 2 Out L", "Deck 2 Out R", "Deck 3 Out L", "Deck 3 Out R",
    "Deck 4 Out L", "Deck 4 Out R", "USB Insert Out L", "USB Insert Out R"
};
static const char *const kSixty4DeckIn[12] = {
    "Deck 1 In L", "Deck 1 In R", "Deck 2 In L", "Deck 2 In R", "Deck 3 In L", "Deck 3 In R",
    "Deck 4 In L", "Deck 4 In R", "USB Insert In L", "USB Insert In R", "Record In L", "Record In R"
};

/* Serato DJ Pro 2.5.5's init_midi_string [read: its device descriptions]: F0 17 04 F7 asks for every
   control's state; F0 17 20 01 F7, F0 17 55 00 F7 and B0 2E 7F mean something to the firmware alone. */
static const uint8_t kSixtyInitMidi61[]    = { 0xF0, 0x17, 0x04, 0xF7, 0xF0, 0x17, 0x20, 0x01, 0xF7, 0xF0, 0x17, 0x55, 0x00, 0xF7 };
static const uint8_t kSixtyInitMidi62_68[] = { 0xB0, 0x2E, 0x7F, 0xF0, 0x17, 0x04, 0xF7, 0xF0, 0x17, 0x20, 0x01, 0xF7,
                                               0xF0, 0x17, 0x55, 0x00, 0xF7 };
static const uint8_t kSixtyInitMidi64[]    = { 0xB0, 0x2E, 0x7F, 0xF0, 0x17, 0x04, 0xF7 };

/* Each model's uid, which its row holds and the Api frameworks' device UIDs (SIXTY_DEVICE_UID_PREFIX and it) are built
   from at compile time. */
#define SIXTY_ONE_UID    "sixty-one"
#define SIXTY_TWO_UID    "sixty-two"
#define SIXTY_FOUR_UID   "sixty-four"
#define SIXTY_EIGHT_UID  "sixty-eight"

/* The Sixty-Two Z has no entry of its own: it probably reports the Sixty-Two's product ID [inferred]. */
static const RaneModel kRaneModels[] = {
    { .pid = 0x0011, .alt_pid = 0x0012, .nch_out = 8, .nch_in = 12, .frame_out = 32, .frame_in = 48,
      .pkt_out = 224, .pkt_in = 336, .name = "Sixty-One", .product = "Rane SIXTY-ONE", .uid = SIXTY_ONE_UID,
      .out_names = kSixty2DeckOut, .in_names = kSixty2DeckIn,
      .midi_name = "SixtyOne", .midi_settings = SIXTY_MIDI_CHANNELS,
      .offers = SIXTY_OFFERS_MIDI_CHANNELS, .usb_ports = 1, .fw_maj = 1, .fw_min = 20,
      .init_midi = kSixtyInitMidi61, .init_midi_len = sizeof kSixtyInitMidi61,
      .title = "Sixty-One", SIXTY_ROW_COMMON },
    { .pid = 0x0009, .alt_pid = 0x000A, .nch_out = 8, .nch_in = 12, .frame_out = 32, .frame_in = 48,
      .pkt_out = 224, .pkt_in = 336, .name = "Sixty-Two", .product = "Rane SIXTY-TWO", .uid = SIXTY_TWO_UID,
      .out_names = kSixty2DeckOut, .in_names = kSixty2DeckIn,
      .midi_name = "SixtyTwo", .midi_settings = SIXTY_MIDI_BEAT_CLOCK,
      .offers = SIXTY_OFFERS_BEAT_CLOCK, .usb_ports = 2, .fw_maj = 2, .fw_min = 53,
      .init_midi = kSixtyInitMidi62_68, .init_midi_len = sizeof kSixtyInitMidi62_68,
      .title = "Sixty-Two", SIXTY_ROW_COMMON },
    { .pid = 0x0017, .alt_pid = 0, .nch_out = 10, .nch_in = 12, .frame_out = 40, .frame_in = 48,
      .pkt_out = 280, .pkt_in = 336, .name = "Rane Sixty-Four", .product = "Rane Sixty-Four", .uid = SIXTY_FOUR_UID,
      .out_names = kSixty4DeckOut, .in_names = kSixty4DeckIn,
      .midi_name = "Rane Sixty-Four", .midi_settings = SIXTY_MIDI_BEAT_CLOCK,
      .offers = SIXTY_OFFERS_BEAT_CLOCK, .usb_ports = 2, .fw_maj = 1, .fw_min = 11,
      .init_midi = kSixtyInitMidi64, .init_midi_len = sizeof kSixtyInitMidi64,
      .title = "Sixty-Four", SIXTY_ROW_COMMON },
    { .pid = 0x0004, .alt_pid = 0x0005, .nch_out = 10, .nch_in = 12, .frame_out = 40, .frame_in = 48,
      .pkt_out = 280, .pkt_in = 336, .name = "SIXTY-EIGHT", .product = "Rane SIXTY-EIGHT", .uid = SIXTY_EIGHT_UID,
      .out_names = kSixty4DeckOut, .in_names = kSixty4DeckIn,
      .midi_name = "SIXTY-EIGHT", .midi_settings = SIXTY_MIDI_CHANNELS,
      .offers = SIXTY_OFFERS_MIDI_CHANNELS, .usb_ports = 2, .fw_maj = 1, .fw_min = 40,
      .init_midi = kSixtyInitMidi62_68, .init_midi_len = sizeof kSixtyInitMidi62_68,
      .title = "Sixty-Eight", SIXTY_ROW_COMMON },
};
#define RANE_NMODELS (sizeof kRaneModels / sizeof kRaneModels[0])

/* The model with this product ID (running firmware or firmware updater), or NULL if it isn't one. */
static inline const RaneModel *sixty_model_for_pid(int pid) {
    for (size_t i = 0; i < RANE_NMODELS; i++)
        if (kRaneModels[i].pid == pid) return &kRaneModels[i];
    return NULL;
}

/* Whether the mixer's own menus choose which signal its inputs (the record pairs) carry: the Sixty-Two's and
   Sixty-Four's do; on the Sixty-One and Sixty-Eight only Rane's control panel sets it, and this driver has no such setting
   [read: Rane's owner's manuals; docs/SIXTY-MIXERS.md, "Which channel each USB pair reaches"]. */
static inline bool sixty_inputs_set_on_mixer(const RaneModel *m) { return m->pid == 0x0009 || m->pid == 0x0017; }

#endif
