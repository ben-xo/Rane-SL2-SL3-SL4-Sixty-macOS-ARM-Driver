// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * hidi.h — the mixers' Hidi messages to and from MIDI 1.0 bytes, as Rane's Sixty MIDI driver plug-ins
 * convert them (docs/SIXTY-MIDI.md). Pure C, with no CoreMIDI or CoreAudio in it, so that
 * tools/test-midi.c can check it on any Mac.
 *
 * A Hidi message is what one HID report carries: a length byte, then up to HIDI_MAX_LEN bytes of raw
 * MIDI, in 0x41 reports to the mixer and 0x40 reports from it [read: Rane's RHApi.h,
 * RH_hidimsg_data_t {uint8 length; uint8 msg[58];}].
 */
#ifndef SIXTY_HIDI_H
#define SIXTY_HIDI_H
#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include "SixtyMidiSettings.h"

/* The most MIDI bytes one Hidi message holds. A 64-byte HID report is [0] opcode, [1..4] tag, [5]
   length, [6..63] the bytes: 58 of them. Rane's header says the same (RH_MAX_HIDI_MESSAGE_LENGTH 58),
   and Rane's kexts refuse a longer message [read: SixtyTwo.10.9 kext 0x5de3, cmpl $0x39]. Rane's MIDI
   plug-ins pack up to 61 bytes before they hand a message on [read: SixtyTwoMidiDriver
   USBMIDIPrepareOutput 0x5480], which can't fit, so this packer cuts at 58. */
#define HIDI_MAX_LEN 58

/* What happens to the bytes going one way, for one model and its MIDI settings. */
typedef struct {
    bool off;            /* MIDI is off this way: every byte is dropped */
    bool drop_realtime;  /* the real-time bytes F8 FA FB FC FE FF are dropped (F9 and FD pass) */
    uint16_t move_from;  /* bit n set: a channel-voice status byte on channel n+1 is moved to move_to */
    int  move_to;        /* 1-16: the channel those status bytes get; 0 = every channel is left as it is */
} HidiPolicy;

/* The policy for the mixer's MIDI to the host, and for the host's to the mixer, for the model with
   this product ID and these settings ('sixc'). */
HidiPolicy hidi_policy_in(int pid, const SixtyMidiSettings *s);
HidiPolicy hidi_policy_out(int pid, const SixtyMidiSettings *s);

/* True for the real-time bytes Rane's filter drops: F8, FA, FB, FC, FE, FF. */
bool hidi_is_filtered_realtime(uint8_t b);

/* The length of the message a status byte starts, status included (MIDI 1.0): 3, 2 or 1. Sysex is
   handled apart; the undefined F4 F5 F9 FD count as one byte. */
uint8_t hidi_msg_length(uint8_t status);

/* ---- Mixer to host ---- */

/* One thing the mixer sent, in MIDI 1.0 terms:
   HIDI_EV_MESSAGE: a whole message other than sysex, status first (1-3 bytes);
   HIDI_EV_SYSEX:   a run of a system-exclusive message's data bytes (no F0, no F7), flagged when it is
                    the message's start (F0 came just before it) and its end (F7 came just after). A run
                    may be empty, to carry a start or an end alone. */
enum { HIDI_EV_MESSAGE = 1, HIDI_EV_SYSEX = 2 };
enum { HIDI_SX_START = 1, HIDI_SX_END = 2 };
typedef struct {
    uint8_t kind;
    uint8_t sysex_flags;
    uint8_t len;
    uint8_t bytes[HIDI_MAX_LEN];
} HidiEvent;
typedef void (*hidi_emit_fn)(const HidiEvent *ev, void *ctx);

/* The parser's state between Hidi messages: a sysex or a channel message can go on in the next one. */
typedef struct {
    bool    in_sysex;        /* inside a sysex (F0 seen, no F7 yet) */
    bool    sysex_start;     /* ... whose start hasn't been passed on yet */
    uint8_t running;         /* the last channel-voice status, for running status; 0 = none */
    uint8_t msg[3];          /* a message being collected */
    uint8_t msg_len, msg_need;
} HidiIn;

void hidi_in_reset(HidiIn *st);

/* One Hidi message from the mixer (data[0..len-1], the bytes after the length byte): filtered and
   rewritten by the policy, then split into events, each passed to emit in order. Everything in it is
   passed on before this returns, except the first bytes of a channel message the next Hidi message
   finishes. */
void hidi_in_feed(HidiIn *st, const HidiPolicy *pol, const uint8_t *data, size_t len,
                  hidi_emit_fn emit, void *ctx);

/* ---- Host to mixer ---- */

typedef void (*hidi_send_fn)(const uint8_t *msg, uint8_t len, void *ctx);

/* MIDI 1.0 bytes from the host (whole messages, no running status, as CoreMIDI delivers them): filtered
   by the policy, then packed into Hidi messages of at most HIDI_MAX_LEN bytes, each passed to send in
   order. Every byte given goes out before this returns. */
void hidi_pack(const HidiPolicy *pol, const uint8_t *bytes, size_t n, hidi_send_fn send, void *ctx);

#endif
