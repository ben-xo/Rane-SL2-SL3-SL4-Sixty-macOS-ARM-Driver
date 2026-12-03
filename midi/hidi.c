// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * hidi.c — the mixers' Hidi messages to and from MIDI 1.0 bytes (see hidi.h).
 *
 * Rane's Sixty MIDI plug-ins (2.0.0b3) copy the bytes both ways and touch them in only two ways: they
 * drop MIDI real-time bytes, and on the Sixty-One and Sixty-Eight they set the channel of the mixer's
 * channel messages [read: SixtyTwoMidiDriver ConvertToMidi 0x5940, ConvertFromMidi 0x5ac0; the
 * per-model differences in SixtyModels.h, midi_settings]. They never parse sysex, so sysex (Serato's
 * Sixty-Four handshake among it) passes through unchanged. This file does the same.
 *
 * It differs from Rane's in how it splits the bytes into messages, because CoreMIDI's event lists carry
 * whole MIDI 1.0 messages (Universal MIDI Packets), where Rane's plug-ins hand CoreMIDI packets of raw
 * bytes:
 *   - Mixer to host, Rane's cut the bytes by a table of lengths per status byte, and pass sysex on one
 *     byte per packet [read: SixtyTwoMidiDriver USBMIDIHandleInput 0x51f0, table at 0x6d90]. Here sysex
 *     goes on in runs of data bytes, each Hidi message's run passed on before the next arrives.
 *   - Rane's give a data byte with no status before it a packet of its own, leaving it to the client to
 *     read as running status [read: as above]. A Universal MIDI Packet can't carry a lone data byte, so
 *     here such a byte takes the last channel status (running status, as MIDI 1.0 defines it), and one
 *     with no channel status to take is dropped. Whether the mixers send running status at all needs a
 *     mixer to check.
 *   - Host to mixer, Rane's pack messages by the same lengths, and each sysex byte as a unit of its own
 *     [read: USBMIDIPrepareOutput 0x5480]. Here a whole sysex that fits one Hidi message is kept in one
 *     (Serato's 26-byte Sixty-Four handshake among them): whether the mixers' firmware joins a sysex cut
 *     across two Hidi messages is unknown, so the packer cuts one only when it must.
 */
#include "hidi.h"
#include "SixtyModels.h"
#include <string.h>

/* MIDI 1.0 bytes */
enum {
    MIDI_STATUS        = 0x80,   /* status bytes are 0x80-0xFF, data bytes 0x00-0x7F */
    MIDI_SYSTEM        = 0xF0,   /* channel-voice statuses are 0x80-0xEF, system ones 0xF0-0xFF */
    MIDI_SYSEX_START   = 0xF0,
    MIDI_SYSEX_END     = 0xF7,
    MIDI_REALTIME      = 0xF8,   /* real-time bytes are 0xF8-0xFF: a message of one byte, which may come
                                    between the bytes of any other */
};

/* ---- Policies ---- */

bool hidi_is_filtered_realtime(uint8_t b) {
    /* Rane's test: bit (b - 0xF8) of 0xDD, so F8 FA FB FC FE FF and not F9 FD [read: ConvertToMidi]. */
    return b >= MIDI_REALTIME && ((0xDDu >> (b - MIDI_REALTIME)) & 1u);
}

/* For a product ID that isn't a Sixty (the driver never asks for one): nothing rewritten, real-time
   dropped, as on the models that drop it always. */
static HidiPolicy policy_default(void) {
    return (HidiPolicy){ .off = false, .drop_realtime = true, .channel = 0 };
}

/* Mixer to host [read: SixtyOneMidiDriver HandleHidiMessageCallback 0x566d-0x5675; SixtyTwoMidiDriver
   0x5660, 0x537b-0x5387]. */
HidiPolicy hidi_policy_in(int pid, const SixtyMidiSettings *s) {
    const SixtyModel *m = sixty_model_for_pid(pid);
    HidiPolicy p = policy_default();
    if (!m) return p;
    if (m->midi_settings == SIXTY_MIDI_CHANNELS) {
        /* The Sixty-One and Sixty-Eight: channel 0 is MIDI off; 1-16 is the channel their messages get
           (Rane's plug-ins pass the setting minus 1 as the low nibble). What Rane's do with a setting
           above 16 wasn't traced; here it leaves the channel as it is [inferred: the conservative
           choice]. Real-time bytes are always dropped. */
        if (s->out_channel == 0) p.off = true;
        else if (s->out_channel >= 1 && s->out_channel <= 16) p.channel = s->out_channel;
    } else {
        /* The Sixty-Two and Sixty-Four: channels as they are; real-time bytes pass only with beat clock
           to the host on. */
        p.drop_realtime = s->clock_send == 0;
    }
    return p;
}

/* Host to mixer: Rane's ConvertFromMidi copies every byte whatever the channel, so nothing is rewritten
   this way [read: SixtyTwoMidiDriver 0x5ba5-0x5bca; SixtyOneMidiDriver PrepareOutput 0x5449-0x5457]. */
HidiPolicy hidi_policy_out(int pid, const SixtyMidiSettings *s) {
    const SixtyModel *m = sixty_model_for_pid(pid);
    HidiPolicy p = policy_default();
    if (!m) return p;
    if (m->midi_settings == SIXTY_MIDI_CHANNELS) p.off = s->in_channel == 0;
    else p.drop_realtime = s->clock_receive == 0;
    return p;
}

/* A status byte as the policy has it: a channel-voice status gets the policy's channel, if it has one. */
static uint8_t rewrite(const HidiPolicy *pol, uint8_t b) {
    if (b >= MIDI_STATUS && b < MIDI_SYSTEM && pol->channel >= 1 && pol->channel <= 16)
        return (uint8_t)((b & 0xF0) | (pol->channel - 1));
    return b;
}

/* The length of the message a status byte starts, status included (MIDI 1.0). Sysex is handled apart;
   the undefined F4 F5 F9 FD count as one byte. */
static uint8_t msg_length(uint8_t status) {
    switch (status & 0xF0) {
        case 0x80: case 0x90: case 0xA0: case 0xB0: case 0xE0: return 3;
        case 0xC0: case 0xD0: return 2;
    }
    switch (status) {
        case 0xF1: case 0xF3: return 2;   /* MTC quarter frame, song select */
        case 0xF2: return 3;              /* song position */
        default:   return 1;
    }
}

/* ---- Mixer to host ---- */

void hidi_in_reset(HidiIn *st) { memset(st, 0, sizeof *st); }

static void emit_message(const uint8_t *b, uint8_t n, hidi_emit_fn emit, void *ctx) {
    HidiEvent ev = { .kind = HIDI_EV_MESSAGE, .len = n };
    memcpy(ev.bytes, b, n);
    emit(&ev, ctx);
}

/* Pass on the sysex data collected in sx, with the start if it hasn't gone yet and the end if end. An
   empty run goes only to carry an end. */
static void sysex_flush(HidiIn *st, HidiEvent *sx, bool end, hidi_emit_fn emit, void *ctx) {
    if (sx->len == 0 && !end) return;
    sx->kind = HIDI_EV_SYSEX;
    sx->sysex_flags = (uint8_t)((st->sysex_start ? HIDI_SX_START : 0) | (end ? HIDI_SX_END : 0));
    emit(sx, ctx);
    st->sysex_start = false;
    sx->len = 0;
}

void hidi_in_feed(HidiIn *st, const HidiPolicy *pol, const uint8_t *data, size_t len,
                  hidi_emit_fn emit, void *ctx) {
    /* MIDI off this way: nothing goes on. */
    if (pol->off) return;
    HidiEvent sx = { .kind = HIDI_EV_SYSEX };
    for (size_t i = 0; i < len; i++) {
        /* The policy: drop real-time bytes, set the channel. */
        uint8_t b = data[i];
        if (pol->drop_realtime && hidi_is_filtered_realtime(b)) continue;
        b = rewrite(pol, b);

        /* A real-time byte is a message of its own, even in the middle of another; a sysex run so far
           goes first, to keep the order. */
        if (b >= MIDI_REALTIME) {
            if (st->in_sysex) sysex_flush(st, &sx, false, emit, ctx);
            emit_message(&b, 1, emit, ctx);
            continue;
        }
        /* F7 ends a sysex; with none open it means nothing, and is dropped. */
        if (b == MIDI_SYSEX_END) {
            if (st->in_sysex) sysex_flush(st, &sx, true, emit, ctx);
            st->in_sysex = false;
            continue;
        }
        /* Any other status byte ends an open sysex (MIDI 1.0) and drops an unfinished message, then
           starts its own: a sysex, or a message whose length it gives. Sysex and system common messages
           cancel running status. */
        if (b >= MIDI_STATUS) {
            if (st->in_sysex) sysex_flush(st, &sx, true, emit, ctx);
            st->in_sysex = false;
            st->msg_len = 0;
            if (b == MIDI_SYSEX_START) {
                st->in_sysex = true;
                st->sysex_start = true;
                st->running = 0;
                continue;
            }
            st->running = b < MIDI_SYSTEM ? b : 0;
            st->msg[0] = b;
            st->msg_len = 1;
            st->msg_need = msg_length(b);
            if (st->msg_need == 1) { emit_message(st->msg, 1, emit, ctx); st->msg_len = 0; }
            continue;
        }
        /* A data byte in a sysex: collect it. */
        if (st->in_sysex) {
            if (sx.len == HIDI_MAX_LEN) sysex_flush(st, &sx, false, emit, ctx);
            sx.bytes[sx.len++] = b;
            continue;
        }
        /* A data byte with no message open: running status, if there is a channel status to run on;
           else it is dropped. */
        if (st->msg_len == 0) {
            if (!st->running) continue;
            st->msg[0] = st->running;
            st->msg_len = 1;
            st->msg_need = msg_length(st->running);
        }
        /* Add it to the message, and pass the message on when it is whole. */
        st->msg[st->msg_len++] = b;
        if (st->msg_len == st->msg_need) { emit_message(st->msg, st->msg_len, emit, ctx); st->msg_len = 0; }
    }
    /* Pass on this Hidi message's sysex data now, not when the sysex ends. */
    if (st->in_sysex) sysex_flush(st, &sx, false, emit, ctx);
}

/* ---- Host to mixer ---- */

typedef struct {
    uint8_t buf[HIDI_MAX_LEN];
    uint8_t len;
    hidi_send_fn send;
    void *ctx;
} Packer;

static void pack_flush(Packer *p) {
    if (p->len) p->send(p->buf, p->len, p->ctx);
    p->len = 0;
}

/* Add a unit (at most HIDI_MAX_LEN bytes) to the Hidi message being built, first sending that one if
   the unit doesn't fit in it. */
static void pack_unit(Packer *p, const uint8_t *u, size_t n) {
    if (p->len + n > HIDI_MAX_LEN) pack_flush(p);
    memcpy(p->buf + p->len, u, n);
    p->len = (uint8_t)(p->len + n);
}

void hidi_pack(const HidiPolicy *pol, const uint8_t *bytes, size_t n, hidi_send_fn send, void *ctx) {
    /* MIDI off this way: nothing goes to the mixer. */
    if (pol->off) return;
    Packer p = { .send = send, .ctx = ctx };
    size_t i = 0;
    while (i < n) {
        uint8_t b = bytes[i];
        /* Dropped by the policy. */
        if (pol->drop_realtime && hidi_is_filtered_realtime(b)) { i++; continue; }

        /* A sysex: find its end (F7, or the next status byte other than real-time) and its length once
           the policy has filtered it. */
        if (b == MIDI_SYSEX_START) {
            size_t j = i + 1, len = 1;
            bool whole = false;
            while (j < n) {
                uint8_t c = bytes[j];
                if (c == MIDI_SYSEX_END) { len++; j++; whole = true; break; }
                if (c >= MIDI_STATUS && c < MIDI_REALTIME) break;
                if (!(pol->drop_realtime && hidi_is_filtered_realtime(c))) len++;
                j++;
            }
            /* One that fits goes whole into one Hidi message. */
            if (whole && len <= HIDI_MAX_LEN) {
                uint8_t u[HIDI_MAX_LEN];
                size_t k = 0;
                for (; i < j; i++)
                    if (!(pol->drop_realtime && hidi_is_filtered_realtime(bytes[i]))) u[k++] = bytes[i];
                pack_unit(&p, u, k);
                continue;
            }
            /* A longer one (or one whose end hasn't come) starts a Hidi message of its own and is cut
               where each one fills. */
            pack_flush(&p);
            for (; i < j; i++)
                if (!(pol->drop_realtime && hidi_is_filtered_realtime(bytes[i]))) pack_unit(&p, &bytes[i], 1);
            continue;
        }

        /* Any other message is kept whole: its status and the data bytes after it, up to its length.
           A data byte with no status before it is a unit on its own, as in Rane's packer. */
        uint8_t u[3];
        size_t k = 0, need = b >= MIDI_STATUS ? msg_length(b) : 1;
        u[k++] = rewrite(pol, b);
        i++;
        while (k < need && i < n && bytes[i] < MIDI_STATUS) u[k++] = bytes[i++];
        pack_unit(&p, u, k);
    }
    /* Everything given goes out now. */
    pack_flush(&p);
}
