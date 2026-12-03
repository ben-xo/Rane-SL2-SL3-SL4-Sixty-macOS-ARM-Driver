// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * ump.h — MIDI 1.0 messages to and from Universal MIDI Packets (UMP) of the MIDI 1.0 protocol, the
 * words CoreMIDI's event lists carry (MIDIEventList, kMIDIProtocol_1_0) for a version 3 MIDI driver
 * (docs/SIXTY-MIDI.md). Pure C, with no CoreMIDI in it, so that tools/tests/miditest.c can check it.
 *
 * The packets used, from the UMP format (the MIDI Association's "Universal MIDI Packet and MIDI 2.0
 * Protocol"), each starting with its message type in the top 4 bits and its group in the next 4:
 *   type 1, 1 word:  a system real-time or system common message: status, then up to 2 data bytes
 *   type 2, 1 word:  a MIDI 1.0 channel-voice message: status, then up to 2 data bytes
 *   type 3, 2 words: up to 6 bytes of a sysex's data (no F0, no F7), with a status saying whether the
 *                    packet is the whole sysex (0), its start (1), a continuation (2) or its end (3)
 * Every other type is skipped by its size. The mixers' MIDI is on group 0.
 */
#ifndef SIXTY_UMP_H
#define SIXTY_UMP_H
#include <stddef.h>
#include <stdint.h>
#include "hidi.h"

#define UMP_MAX_WORDS 2   /* the most words of one packet ump_from_event passes on */

typedef void (*ump_emit_fn)(const uint32_t *words, int nwords, void *ctx);

/* One event from the mixer (hidi_in_feed) as UMP packets, each passed to emit, in order. */
void ump_from_event(const HidiEvent *ev, ump_emit_fn emit, void *ctx);

/* The MIDI 1.0 bytes of nwords UMP words, in order, written to out, which holds at least 4 bytes per
   word (a sysex packet's two words give at most 8: F0, 6 data bytes, F7). Returns the bytes written. */
size_t ump_to_bytes(const uint32_t *words, size_t nwords, uint8_t *out);

#endif
