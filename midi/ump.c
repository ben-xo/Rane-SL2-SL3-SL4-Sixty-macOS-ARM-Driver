// SPDX-License-Identifier: GPL-3.0-or-later
/* ump.c — MIDI 1.0 messages to and from Universal MIDI Packets (see ump.h). */
#include "ump.h"

enum {
    UMP_SYSTEM      = 0x1,   /* message types */
    UMP_MIDI1_VOICE = 0x2,
    UMP_SYSEX7      = 0x3,
    UMP_GROUP       = 0,     /* the group the mixers' MIDI uses */
    SYSEX7_COMPLETE = 0,     /* type 3 packet statuses */
    SYSEX7_START    = 1,
    SYSEX7_CONTINUE = 2,
    SYSEX7_END      = 3,
    SYSEX7_BYTES    = 6,     /* data bytes per type 3 packet */
};

/* Words per packet, by message type [the UMP format's table of message sizes]. */
static size_t ump_words(uint32_t w0) {
    static const uint8_t n[16] = { 1, 1, 1, 2, 2, 4, 1, 1, 2, 2, 2, 3, 3, 4, 4, 4 };
    return n[w0 >> 28];
}

static uint32_t head(uint32_t type) { return type << 28 | (uint32_t)UMP_GROUP << 24; }

void ump_from_event(const HidiEvent *ev, ump_emit_fn emit, void *ctx) {
    /* A message: one word, status then data, as type 2 (channel voice) or type 1 (system). */
    if (ev->kind == HIDI_EV_MESSAGE) {
        if (ev->len == 0) return;
        uint8_t s = ev->bytes[0];
        uint32_t w = head(s < 0xF0 ? UMP_MIDI1_VOICE : UMP_SYSTEM) | (uint32_t)s << 16;
        if (ev->len > 1) w |= (uint32_t)ev->bytes[1] << 8;
        if (ev->len > 2) w |= ev->bytes[2];
        emit(&w, 1, ctx);
        return;
    }
    /* A sysex run: type 3 packets of up to 6 bytes. The first is the sysex's start if the run starts
       it, the last its end if the run ends it; an empty run is one empty packet, to carry its start or
       end. */
    int npk = ev->len ? (ev->len + SYSEX7_BYTES - 1) / SYSEX7_BYTES : 1;
    for (int k = 0; k < npk; k++) {
        bool first = k == 0 && (ev->sysex_flags & HIDI_SX_START);
        bool last = k == npk - 1 && (ev->sysex_flags & HIDI_SX_END);
        uint32_t status = first && last ? SYSEX7_COMPLETE : first ? SYSEX7_START : last ? SYSEX7_END : SYSEX7_CONTINUE;
        int off = k * SYSEX7_BYTES, n = ev->len - off < SYSEX7_BYTES ? ev->len - off : SYSEX7_BYTES;
        if (n < 0) n = 0;
        uint8_t b[SYSEX7_BYTES] = { 0 };
        for (int i = 0; i < n; i++) b[i] = ev->bytes[off + i];
        uint32_t w[2] = {
            head(UMP_SYSEX7) | status << 20 | (uint32_t)n << 16 | (uint32_t)b[0] << 8 | b[1],
            (uint32_t)b[2] << 24 | (uint32_t)b[3] << 16 | (uint32_t)b[4] << 8 | b[5],
        };
        emit(w, 2, ctx);
    }
}

size_t ump_to_bytes(const uint32_t *words, size_t nwords, uint8_t *out) {
    size_t k = 0, i = 0;
    while (i < nwords) {
        /* One packet, skipped if it is cut off at the end. */
        uint32_t w0 = words[i];
        size_t size = ump_words(w0);
        if (i + size > nwords) break;
        uint32_t type = w0 >> 28;
        uint8_t s = (uint8_t)(w0 >> 16);
        /* Types 1 and 2: the message's bytes, as many as its status gives. Sysex statuses can't come
           in type 1, and a type 2 status must be a channel-voice one; others are skipped. */
        if ((type == UMP_SYSTEM && s > 0xF0 && s != 0xF7) ||
            (type == UMP_MIDI1_VOICE && s >= 0x80 && s < 0xF0)) {
            size_t n = hidi_msg_length(s);
            out[k++] = s;
            if (n > 1) out[k++] = (uint8_t)(w0 >> 8) & 0x7F;
            if (n > 2) out[k++] = (uint8_t)w0 & 0x7F;
        }
        /* Type 3: F0 for a start or whole sysex, the data bytes, F7 for an end or whole one. */
        else if (type == UMP_SYSEX7) {
            uint32_t status = (w0 >> 20) & 0xF, n = (w0 >> 16) & 0xF;
            if (n > SYSEX7_BYTES) n = SYSEX7_BYTES;
            uint8_t b[SYSEX7_BYTES] = { (uint8_t)(w0 >> 8), (uint8_t)w0, (uint8_t)(words[i + 1] >> 24),
                                        (uint8_t)(words[i + 1] >> 16), (uint8_t)(words[i + 1] >> 8), (uint8_t)words[i + 1] };
            if (status == SYSEX7_COMPLETE || status == SYSEX7_START) out[k++] = 0xF0;
            for (uint32_t j = 0; j < n; j++) out[k++] = b[j] & 0x7F;
            if (status == SYSEX7_COMPLETE || status == SYSEX7_END) out[k++] = 0xF7;
        }
        i += size;
    }
    return k;
}
