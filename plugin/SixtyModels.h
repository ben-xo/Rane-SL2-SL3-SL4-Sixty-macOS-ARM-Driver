// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * SixtyModels.h — the Sixty-series mixers: one entry per model, with what tells the models apart.
 * Everything else the driver needs is the same on all four (PLAN.md, section 2). Each value is [read]
 * from the FX2 descriptors in the model's firmware and from Rane's kexts, unless it is marked
 * otherwise; docs/SIXTY-COMMANDS.md will give the details.
 */
#ifndef SIXTY_MODELS_H
#define SIXTY_MODELS_H
#include <stddef.h>
#include <stdint.h>

/* The largest values in the table below, for storage sized for any model. */
#define SIXTY_NCH_OUT_MAX  10
#define SIXTY_NCH_IN_MAX   12
#define SIXTY_PKT_OUT_MAX  280
#define SIXTY_PKT_IN_MAX   336
#define SIXTY_PKT_FRAMES_MAX 7   /* frames a packet holds: wMaxPacketSize / frame bytes, every model, both ways */

typedef struct {
    uint16_t pid;                   /* USB product ID, the same in running firmware (bcdDevice 0x0100) and
                                       in the firmware updater (0x9900) */
    uint16_t alt_pid;               /* the product ID the mixer reconnects with after 0x1A, which Rane's
                                       driver doesn't match either; 0 = the model has no 0x1A */
    uint8_t  nch_out, nch_in;       /* channels to the mixer (EP 0x06) and from it (EP 0x82) */
    uint8_t  frame_out, frame_in;   /* bytes per frame: 4 per channel (32-bit float) */
    uint16_t pkt_out, pkt_in;       /* wMaxPacketSize of EP 0x06 and EP 0x82: 7 frames each way */
    const char *name;               /* the audio device's name, as Rane's driver names it (Serato DJ Pro
                                       finds the device by it: its mac_audio_device_name) */
    const char *product;            /* the USB product string */
    const char *uid;                /* the model's part of the device and model UIDs */
    const char *const *out_names;   /* the name of each channel to the mixer: nch_out of them */
    const char *const *in_names;    /* ... and from it: nch_in */
    const char *midi_name;          /* the MIDI device's name, which its entity and endpoints share, as
                                       Rane's MIDI plug-ins name it: Serato DJ Pro finds the mixer's MIDI
                                       ports by it [read: Rane's <model>MidiDriver CreateDevice, e.g.
                                       SixtyTwoMidiDriver 0x5090; Serato DJ Pro 2.5.5's port-name table
                                       at 0x100b96d4d] */
    uint8_t midi_settings;          /* which of the MIDI settings ('sixc') Rane's MIDI plug-in applies to
                                       the model's MIDI (docs/SIXTY-MIDI.md) */
    uint8_t offers;                 /* which of the MIDI settings sixtypanel and the control panel show for
                                       the model (SIXTY_OFFERS_*): the ones that change its MIDI */
    uint8_t usb_ports;              /* the mixer's USB ports: 1 (A only) or 2 (A and B, one FX2 each)
                                       [read: PLAN.md, section 2] */
    uint8_t fw_maj, fw_min;         /* the firmware in Rane's last driver for the model, 2.0.0b3: the newest
                                       Rane released [read: tools/firmware/README.md] */
    const uint8_t *init_midi;       /* Serato DJ Pro 2.5.5's init_midi_string for the model: the MIDI it sends
                                       the mixer on every connect, whole messages in order [read: its device
                                       descriptions; docs/SIXTY-MIDI.md] */
    uint8_t init_midi_len;
} SixtyModel;

/* SixtyModel.midi_settings [read: Rane's <model>MidiDriver PrepareOutput and HandleHidiMessageCallback,
   e.g. SixtyOneMidiDriver 0x5449, 0x566d; SixtyTwoMidiDriver 0x5427, 0x5660]:
   SIXTY_MIDI_CHANNELS: the MIDI channels (0 = MIDI off); real-time bytes are always dropped.
   SIXTY_MIDI_BEAT_CLOCK: the beat-clock switches gate real-time bytes; channels are left as they are. */
enum { SIXTY_MIDI_CHANNELS = 1, SIXTY_MIDI_BEAT_CLOCK = 2 };

/* SixtyModel.offers [read]:
   SIXTY_OFFERS_MIDI_CHANNELS: the MIDI channels, which Rane's Api framework for the model gets and sets
   (SixtyOneApi, SixtyTwoApi, SIXTY-EIGHTApi: PLAN.md, section 5) and Rane's MIDI plug-in applies to the
   model's MIDI (midi_settings above). Not offered on the Sixty-Two: SixtyTwoApi gets and sets its
   channels, but Rane's MIDI plug-in leaves them as the mixer sends them and has no MIDI off
   [read: SixtyTwoMidiDriver 0x5660; docs/SIXTY-MIDI.md, "Per model"], so a channel setting there would
   change nothing. The driver still keeps the Sixty-Two's channels ('sixc') for SixtyTwoApi's clients.
   SIXTY_OFFERS_BEAT_CLOCK: the model's beat clock is switched each way: SixtyTwoApi's
   get/set_midi_beat_clock, and Rane's MIDI plug-ins for the Sixty-Two and Sixty-Four gate real-time
   bytes by it (midi_settings above). */
enum { SIXTY_OFFERS_MIDI_CHANNELS = 1, SIXTY_OFFERS_BEAT_CLOCK = 2 };

/* The channels [read: Rane's owner's manuals' USB tables; Serato DJ Pro's endpoint order agrees]: pair n of
   Serato's endpoint list for the model is USB channels 2n-1 and 2n (PLAN.md, section 2). The names are Serato's,
   not places and not the mixer's labels: which channel a playback pair reaches is set on the mixer, differently
   per model [read: the manuals]. On the Sixty-One and Sixty-Eight a channel's selector picks the pair (the USB
   symbol with 1 picks "Deck 1 Out", on either of the channels that offer it); on the Sixty-Two "Deck n Out"
   plays on the nth channel at its USB A or USB B position, by the port; only on the Sixty-Four is "Deck n Out"
   tied to the nth channel from the left, labelled DECK 3, DECK 1, DECK 2, DECK 4. What a Deck or PGM record pair
   carries is chosen on the mixer or in Rane's control panel: on the Sixty-One and Sixty-Two "Deck 1 In" is input
   PH/CD 1 or 2 before the selector, and the panel's DECK 1 channel is "PGM 1 In". Serato matches the names, so
   they stay; no prompt or user-facing doc uses one for a physical channel (docs/SIXTY-AUDIO-ENGINE.md, "Channel
   names are Serato's"). Serato's own deck numbers are a user setting and name no channel (PLAN.md, section 2,
   "Which channel each USB pair reaches"). */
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

/* The Sixty-Two Z has no entry of its own: it probably reports the Sixty-Two's product ID [inferred]. */
static const SixtyModel kSixtyModels[] = {
    { .pid = 0x0011, .alt_pid = 0x0012, .nch_out = 8, .nch_in = 12, .frame_out = 32, .frame_in = 48,
      .pkt_out = 224, .pkt_in = 336, .name = "Sixty-One", .product = "Rane SIXTY-ONE", .uid = "sixty-one",
      .out_names = kSixty2DeckOut, .in_names = kSixty2DeckIn,
      .midi_name = "SixtyOne", .midi_settings = SIXTY_MIDI_CHANNELS,
      .offers = SIXTY_OFFERS_MIDI_CHANNELS, .usb_ports = 1, .fw_maj = 1, .fw_min = 20,
      .init_midi = kSixtyInitMidi61, .init_midi_len = sizeof kSixtyInitMidi61 },
    { .pid = 0x0009, .alt_pid = 0x000A, .nch_out = 8, .nch_in = 12, .frame_out = 32, .frame_in = 48,
      .pkt_out = 224, .pkt_in = 336, .name = "Sixty-Two", .product = "Rane SIXTY-TWO", .uid = "sixty-two",
      .out_names = kSixty2DeckOut, .in_names = kSixty2DeckIn,
      .midi_name = "SixtyTwo", .midi_settings = SIXTY_MIDI_BEAT_CLOCK,
      .offers = SIXTY_OFFERS_BEAT_CLOCK, .usb_ports = 2, .fw_maj = 2, .fw_min = 53,
      .init_midi = kSixtyInitMidi62_68, .init_midi_len = sizeof kSixtyInitMidi62_68 },
    { .pid = 0x0017, .alt_pid = 0, .nch_out = 10, .nch_in = 12, .frame_out = 40, .frame_in = 48,
      .pkt_out = 280, .pkt_in = 336, .name = "Rane Sixty-Four", .product = "Rane Sixty-Four", .uid = "sixty-four",
      .out_names = kSixty4DeckOut, .in_names = kSixty4DeckIn,
      .midi_name = "Rane Sixty-Four", .midi_settings = SIXTY_MIDI_BEAT_CLOCK,
      .offers = SIXTY_OFFERS_BEAT_CLOCK, .usb_ports = 2, .fw_maj = 1, .fw_min = 11,
      .init_midi = kSixtyInitMidi64, .init_midi_len = sizeof kSixtyInitMidi64 },
    { .pid = 0x0004, .alt_pid = 0x0005, .nch_out = 10, .nch_in = 12, .frame_out = 40, .frame_in = 48,
      .pkt_out = 280, .pkt_in = 336, .name = "SIXTY-EIGHT", .product = "Rane SIXTY-EIGHT", .uid = "sixty-eight",
      .out_names = kSixty4DeckOut, .in_names = kSixty4DeckIn,
      .midi_name = "SIXTY-EIGHT", .midi_settings = SIXTY_MIDI_CHANNELS,
      .offers = SIXTY_OFFERS_MIDI_CHANNELS, .usb_ports = 2, .fw_maj = 1, .fw_min = 40,
      .init_midi = kSixtyInitMidi62_68, .init_midi_len = sizeof kSixtyInitMidi62_68 },
};
#define SIXTY_NMODELS (sizeof kSixtyModels / sizeof kSixtyModels[0])

/* The model with this product ID (running firmware or firmware updater), or NULL if it isn't one. */
static inline const SixtyModel *sixty_model_for_pid(int pid) {
    for (size_t i = 0; i < SIXTY_NMODELS; i++)
        if (kSixtyModels[i].pid == pid) return &kSixtyModels[i];
    return NULL;
}

#endif
