// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * miditest: host-side checks of the MIDI driver's byte handling, with no mixer and nothing installed
 * (make miditest). It builds the driver's own sources (midi/hidi.c, midi/ump.c) and checks, for every
 * model:
 *   - host to mixer, Hidi messages are at most 58 bytes, cut only between messages, and carry every
 *     byte in order;
 *   - sysex goes through unchanged both ways, across Hidi messages: a long one from the host is cut
 *     into 58-byte messages, one from the mixer split over reports comes out whole;
 *   - running status from the mixer;
 *   - the channel handling and MIDI off on the Sixty-One and Sixty-Eight, on every channel, against
 *     Rane's plug-ins byte for byte, and none on the Sixty-Two and Sixty-Four; a setting outside 0-16
 *     leaves every channel as it is;
 *   - the channels Serato DJ Pro's descriptions map, through the Sixty-One's and Sixty-Eight's channel
 *     handling: the Sixty-Eight's FlexFX notes on channel 2 reach it on channel 2;
 *   - real-time bytes, dropped both ways on the Sixty-One and Sixty-Eight, gated by the beat-clock
 *     settings on the Sixty-Two and Sixty-Four;
 *   - Serato DJ Pro's 26-byte Sixty-Four handshake sysex, both ways, byte for byte, in one Hidi message;
 *   - the Sixty-One's lamp unlock (F0 17 18 55 F7) after its init_midi_string, unchanged and whole in one Hidi
 *     message, with every setting that lets MIDI reach the mixer;
 *   - Serato's init_midi_string for each model (plugin/SixtyModels.h), packed into one Hidi message unchanged;
 *   - the Universal MIDI Packets CoreMIDI's event lists carry: every kind of message and sysex run to
 *     packets and back unchanged, sysex packet statuses, packets of other types skipped by their size,
 *     and the handshake through the whole path each way (Hidi report -> packets -> bytes, and
 *     packets -> bytes -> Hidi message).
 * Prints PASS or FAIL and exits 0 or 1.
 */
#include "../../midi/hidi.c"
#include "../../midi/ump.c"
#include <stdio.h>
#include <stdlib.h>

static int g_fails;
#define CHECK(cond, ...) do { if (!(cond)) { if (g_fails++ < 30) { printf("FAIL: " __VA_ARGS__); printf("\n"); } } } while (0)

/* ---- Collecting what the code under test passes on ---- */

/* Hidi messages from hidi_pack */
typedef struct { int n; uint8_t len[256]; uint8_t msg[256][HIDI_MAX_LEN]; } Sent;
static void on_send(const uint8_t *msg, uint8_t len, void *ctx) {
    Sent *s = ctx;
    if (s->n < 256) { s->len[s->n] = len; memcpy(s->msg[s->n], msg, len); }
    s->n++;
}
/* All the bytes sent, in order. */
static size_t sent_bytes(const Sent *s, uint8_t *out) {
    size_t k = 0;
    for (int i = 0; i < s->n && i < 256; i++) { memcpy(out + k, s->msg[i], s->len[i]); k += s->len[i]; }
    return k;
}
static void pack(const HidiPolicy *pol, const uint8_t *b, size_t n, Sent *s) {
    memset(s, 0, sizeof *s);
    hidi_pack(pol, b, n, on_send, s);
}

/* Events from hidi_in_feed, and the MIDI byte stream they make (sysex runs with F0 and F7 put back) */
typedef struct { int n; HidiEvent ev[512]; size_t nbytes; uint8_t bytes[8192]; } Got;
static void on_event(const HidiEvent *ev, void *ctx) {
    Got *g = ctx;
    if (g->n < 512) g->ev[g->n] = *ev;
    g->n++;
    if (ev->kind == HIDI_EV_SYSEX && (ev->sysex_flags & HIDI_SX_START)) g->bytes[g->nbytes++] = 0xF0;
    memcpy(g->bytes + g->nbytes, ev->bytes, ev->len);
    g->nbytes += ev->len;
    if (ev->kind == HIDI_EV_SYSEX && (ev->sysex_flags & HIDI_SX_END)) g->bytes[g->nbytes++] = 0xF7;
}
/* Feed the mixer's bytes, cut into Hidi messages of at most `cut` bytes, through a fresh parser. */
static void feed(const HidiPolicy *pol, const uint8_t *b, size_t n, size_t cut, Got *g) {
    memset(g, 0, sizeof *g);
    HidiIn st;
    hidi_in_reset(&st);
    for (size_t off = 0; off < n; off += cut)
        hidi_in_feed(&st, pol, b + off, n - off < cut ? n - off : cut, on_event, g);
}

/* ---- Test data ---- */

/* Serato DJ Pro 2.5.5's Sixty-Four handshake (MIDIDeviceVerifier, builder at 0x100178206): its header,
   a random byte, an 8-byte challenge as 16 nibbles, F7: 26 bytes. The reply has the same shape. The
   nibbles here are arbitrary. */
static void handshake(uint8_t out[26]) {
    static const uint8_t head[8] = { 0xF0, 0x00, 0x20, 0x7F, 0x01, 0x02, 0x01, 0x01 };
    memcpy(out, head, 8);
    out[8] = (uint8_t)arc4random_uniform(0x80);
    for (int i = 0; i < 16; i++) out[9 + i] = (uint8_t)arc4random_uniform(0x10);
    out[25] = 0xF7;
}

/* Every combination of the settings that matter: channel 0, 1 and 5 each way, beat clock each way. */
static int settings_list(SixtyMidiSettings *out) {
    static const int ch[] = { 0, 1, 5 };
    int n = 0;
    for (int a = 0; a < 3; a++) for (int b = 0; b < 3; b++) for (int s = 0; s < 2; s++) for (int r = 0; r < 2; r++)
        out[n++] = (SixtyMidiSettings){ .in_channel = ch[a], .out_channel = ch[b], .clock_send = s, .clock_receive = r };
    return n;
}

/* ---- The checks ---- */

/* Host to mixer: at most 58 bytes per Hidi message, cut only between messages, every byte in order. */
static void test_cut(void) {
    HidiPolicy pol = { 0 };
    Sent s;
    uint8_t in[600], out[600];
    /* 40 note-ons (120 bytes): 19 to a message (57 bytes), never one cut in two. */
    for (int i = 0; i < 40; i++) { in[3 * i] = 0x90; in[3 * i + 1] = (uint8_t)i; in[3 * i + 2] = 0x7F; }
    pack(&pol, in, 120, &s);
    CHECK(s.n == 3 && s.len[0] == 57 && s.len[1] == 57 && s.len[2] == 6, "40 note-ons: %d messages (%d, %d, %d)",
          s.n, s.len[0], s.len[1], s.len[2]);
    for (int i = 0; i < s.n; i++) CHECK(s.len[i] % 3 == 0 && s.msg[i][0] == 0x90, "a note-on cut across messages");
    CHECK(sent_bytes(&s, out) == 120 && memcmp(in, out, 120) == 0, "40 note-ons: the bytes changed");
    /* 29 program changes fill exactly 58 bytes; the 30th starts the next message. */
    for (int i = 0; i < 30; i++) { in[2 * i] = 0xC3; in[2 * i + 1] = (uint8_t)i; }
    pack(&pol, in, 58, &s);
    CHECK(s.n == 1 && s.len[0] == 58, "29 program changes: %d messages, the first %d bytes", s.n, s.len[0]);
    pack(&pol, in, 60, &s);
    CHECK(s.n == 2 && s.len[0] == 58 && s.len[1] == 2, "30 program changes: %d messages", s.n);
    /* Random mixes of messages: never over 58, every byte in order, no message cut. */
    for (int t = 0; t < 2000; t++) {
        size_t n = 0;
        while (n < 500) {
            switch (arc4random_uniform(4)) {
                case 0: in[n++] = 0x80 | (uint8_t)arc4random_uniform(0x70); in[n++] = 0x12; in[n++] = 0x34; break;
                case 1: in[n++] = 0xC0 | (uint8_t)arc4random_uniform(16); in[n++] = 0x05; break;
                case 2: in[n++] = 0xF8; break;
                default: {
                    size_t len = 2 + arc4random_uniform(90);
                    if (n + len > 590) { n = 590; break; }
                    in[n++] = 0xF0;
                    for (size_t k = 0; k < len - 2; k++) in[n++] = (uint8_t)arc4random_uniform(0x80);
                    in[n++] = 0xF7;
                }
            }
            if (n >= 590) break;
        }
        pack(&pol, in, n, &s);
        for (int i = 0; i < s.n; i++) CHECK(s.len[i] >= 1 && s.len[i] <= HIDI_MAX_LEN, "a Hidi message of %d bytes", s.len[i]);
        CHECK(sent_bytes(&s, out) == n && memcmp(in, out, n) == 0, "random mix %d: the bytes changed", t);
        for (int i = 0; i < s.n; i++) {
            uint8_t first = s.msg[i][0];
            /* A message starts with a status byte, or continues a sysex too long for one. */
            bool continues = first < 0x80 || first == 0xF7;
            if (continues) {
                CHECK(i > 0 && s.len[i - 1] == HIDI_MAX_LEN, "message %d starts mid-message after a short one", i);
            }
        }
    }
}

/* Sysex both ways, across Hidi messages. */
static void test_sysex(void) {
    HidiPolicy pol = { 0 };
    Sent s;
    Got g;
    uint8_t in[256], out[256];
    /* Host to mixer: a CC then a 100-byte sysex: the CC alone, then the sysex from a message of its own,
       cut at 58. */
    in[0] = 0xB0; in[1] = 1; in[2] = 2;
    in[3] = 0xF0;
    for (int i = 4; i < 102; i++) in[i] = (uint8_t)(i & 0x7F);
    in[102] = 0xF7;
    pack(&pol, in, 103, &s);
    CHECK(s.n == 3 && s.len[0] == 3 && s.len[1] == 58 && s.len[2] == 42, "CC + 100-byte sysex: %d messages (%d, %d, %d)",
          s.n, s.len[0], s.len[1], s.len[2]);
    CHECK(sent_bytes(&s, out) == 103 && memcmp(in, out, 103) == 0, "CC + 100-byte sysex: the bytes changed");
    /* Host to mixer: a sysex whose end comes in a later call goes out at once, and the rest follows. */
    pack(&pol, in + 3, 40, &s);
    CHECK(s.n == 1 && s.len[0] == 40 && memcmp(s.msg[0], in + 3, 40) == 0, "an unfinished sysex wasn't sent as it was");
    pack(&pol, in + 43, 60, &s);
    CHECK(sent_bytes(&s, out) == 60 && memcmp(out, in + 43, 60) == 0, "the rest of a sysex wasn't sent as it was");
    /* Mixer to host: a 100-byte sysex in reports of every size from 1 to 58 comes out whole, its start
       flagged once and its end once, with each report's bytes passed on before the next report. */
    for (size_t cut = 1; cut <= HIDI_MAX_LEN; cut++) {
        feed(&pol, in + 3, 100, cut, &g);
        CHECK(g.nbytes == 100 && memcmp(g.bytes, in + 3, 100) == 0, "a sysex in %zu-byte reports changed", cut);
        int starts = 0, ends = 0;
        for (int i = 0; i < g.n; i++) {
            CHECK(g.ev[i].kind == HIDI_EV_SYSEX, "a sysex in %zu-byte reports gave a message event", cut);
            starts += !!(g.ev[i].sysex_flags & HIDI_SX_START);
            ends += !!(g.ev[i].sysex_flags & HIDI_SX_END);
        }
        CHECK(starts == 1 && ends == 1 && (g.ev[0].sysex_flags & HIDI_SX_START) && (g.ev[g.n - 1].sysex_flags & HIDI_SX_END),
              "a sysex in %zu-byte reports: %d starts, %d ends", cut, starts, ends);
        CHECK(g.n >= (int)((100 + cut - 1) / cut) - 1, "a sysex in %zu-byte reports waited for its end (%d events)", cut, g.n);
    }
    /* Mixer to host: a real-time byte inside a sysex comes out between its runs, in order. */
    pol.drop_realtime = false;
    uint8_t rt[] = { 0xF0, 0x01, 0x02, 0xF8, 0x03, 0xF7 };
    feed(&pol, rt, sizeof rt, 58, &g);
    CHECK(g.n == 3 && g.ev[1].kind == HIDI_EV_MESSAGE && g.ev[1].bytes[0] == 0xF8 && g.nbytes == 6 &&
          memcmp(g.bytes, (uint8_t[]){ 0xF0, 0x01, 0x02, 0xF8, 0x03, 0xF7 }, 6) == 0, "a clock inside a sysex: out of order");
    /* Mixer to host: a status byte ends an open sysex; a stray F7 is dropped. */
    uint8_t cut[] = { 0xF0, 0x01, 0x90, 0x40, 0x7F, 0xF7 };
    feed(&pol, cut, sizeof cut, 58, &g);
    CHECK(g.n == 2 && (g.ev[0].sysex_flags & HIDI_SX_END) && g.ev[1].kind == HIDI_EV_MESSAGE && g.ev[1].len == 3,
          "a sysex ended by a note-on: %d events", g.n);
}

/* Mixer to host: running status, and data bytes with no status to run on. */
static void test_running_status(void) {
    HidiPolicy pol = { 0 };
    Got g;
    uint8_t a[] = { 0x90, 0x40, 0x7F, 0x41, 0x7F, 0x42, 0x00 };
    feed(&pol, a, sizeof a, 58, &g);
    CHECK(g.n == 3 && g.nbytes == 9 && memcmp(g.bytes, (uint8_t[]){ 0x90, 0x40, 0x7F, 0x90, 0x41, 0x7F, 0x90, 0x42, 0x00 }, 9) == 0,
          "running status: %d events", g.n);
    /* Across reports. */
    feed(&pol, a, sizeof a, 2, &g);
    CHECK(g.n == 3 && g.nbytes == 9, "running status across reports: %d events", g.n);
    /* No status yet, or a system message cancelled it: dropped. */
    uint8_t b[] = { 0x40, 0x7F, 0xF6, 0x40, 0x7F, 0xF0, 0x01, 0xF7, 0x40 };
    feed(&pol, b, sizeof b, 58, &g);
    CHECK(g.n == 2 && g.ev[0].bytes[0] == 0xF6 && g.ev[1].kind == HIDI_EV_SYSEX, "stray data bytes: %d events", g.n);
}

/* Rane's channel handling on the Sixty-One and Sixty-Eight, one byte at a time, written from the
   disassembly rather than from hidi.c, for a setting of 1-16 (c is the setting minus 1):
   - mixer to host, a channel-voice status keeps its channel if that is channel 2 (low nibble 1), and
     otherwise gets c (SixtyEightMidiDriver ConvertToMidi 0x5a05-0x5a22);
   - host to mixer, a channel-voice status on channel c+1 goes to channel 1 (low nibble 0), and any other
     is copied (ConvertFromMidi 0x5b68-0x5b6b, 0x5c00-0x5c15).
   Data bytes and system messages are copied both ways. */
static uint8_t rane_to_host(uint8_t b, int setting) {
    if (b < 0x80 || b >= 0xF0 || (b & 0x0F) == 1) return b;
    return (uint8_t)((b & 0xF0) | (setting - 1));
}
static uint8_t rane_to_mixer(uint8_t b, int setting) {
    if (b < 0x80 || b >= 0xF0 || (b & 0x0F) != setting - 1) return b;
    return (uint8_t)(b & 0xF0);
}

/* The channel handling and MIDI off, per model and setting, on every channel. */
static void test_channels(void) {
    /* A note-on, a CC, a program change and a pitch bend on each of the 16 channels, then a sysex. */
    uint8_t msgs[16 * 11 + 4];
    size_t n = 0;
    for (int ch = 0; ch < 16; ch++) {
        const uint8_t one[11] = { (uint8_t)(0x90 | ch), 0x40, 0x7F, (uint8_t)(0xB0 | ch), 0x2E, 0x7F,
                                  (uint8_t)(0xC0 | ch), 0x05, (uint8_t)(0xE0 | ch), 0x00, 0x40 };
        memcpy(msgs + n, one, sizeof one);
        n += sizeof one;
    }
    memcpy(msgs + n, (uint8_t[]){ 0xF0, 0x17, 0x04, 0xF7 }, 4);
    n += 4;
    static const int chans[] = { 0, 1, 2, 3, 5, 16 };
    for (size_t mi = 0; mi < SIXTY_NMODELS; mi++) {
        const SixtyModel *m = &kSixtyModels[mi];
        bool channels = m->pid == 0x0011 || m->pid == 0x0004;   /* the Sixty-One and Sixty-Eight */
        CHECK(channels == (m->midi_settings == SIXTY_MIDI_CHANNELS), "%s: the wrong MIDI settings kind", m->name);
        for (size_t a = 0; a < sizeof chans / sizeof chans[0]; a++) for (size_t b = 0; b < sizeof chans / sizeof chans[0]; b++) {
            SixtyMidiSettings set = { .in_channel = chans[a], .out_channel = chans[b], .clock_send = 0, .clock_receive = 1 };
            HidiPolicy in = hidi_policy_in(m->pid, &set), out = hidi_policy_out(m->pid, &set);
            Got g;
            Sent s;
            uint8_t sent[sizeof msgs], want[sizeof msgs];
            feed(&in, msgs, n, 58, &g);
            pack(&out, msgs, n, &s);
            size_t ns = sent_bytes(&s, sent);
            /* Mixer to host: off, or each byte as Rane's has it (unchanged on the Sixty-Two and
               Sixty-Four). */
            if (channels && set.out_channel == 0) {
                CHECK(g.n == 0, "%s, MIDI off from the mixer: %d events", m->name, g.n);
            } else {
                for (size_t i = 0; i < n; i++) want[i] = channels ? rane_to_host(msgs[i], set.out_channel) : msgs[i];
                CHECK(g.nbytes == n && memcmp(g.bytes, want, n) == 0,
                      "%s, out channel %d: the mixer's messages came out wrong", m->name, set.out_channel);
            }
            /* Host to mixer: the same. */
            if (channels && set.in_channel == 0) {
                CHECK(s.n == 0, "%s, MIDI off to the mixer: %d messages sent", m->name, s.n);
            } else {
                for (size_t i = 0; i < n; i++) want[i] = channels ? rane_to_mixer(msgs[i], set.in_channel) : msgs[i];
                CHECK(ns == n && memcmp(sent, want, n) == 0,
                      "%s, in channel %d: the host's messages came out wrong", m->name, set.in_channel);
            }
        }
        /* A setting outside 0-16 (17, Rane's "leave it" value 100, a negative one): every channel left
           as it is, both ways. Rane's would corrupt most of the mixer's status bytes, and at 100 move
           the host's messages to channel 1 (docs/SIXTY-MIDI.md). */
        static const int outside[] = { 17, 100, -1 };
        for (size_t a = 0; a < sizeof outside / sizeof outside[0]; a++) {
            SixtyMidiSettings set = { .in_channel = outside[a], .out_channel = outside[a], .clock_send = 0, .clock_receive = 1 };
            HidiPolicy in = hidi_policy_in(m->pid, &set), out = hidi_policy_out(m->pid, &set);
            Got g;
            Sent s;
            uint8_t sent[sizeof msgs];
            feed(&in, msgs, n, 58, &g);
            pack(&out, msgs, n, &s);
            CHECK(g.nbytes == n && memcmp(g.bytes, msgs, n) == 0, "%s, out channel %d: the mixer's messages changed", m->name, outside[a]);
            CHECK(sent_bytes(&s, sent) == n && memcmp(sent, msgs, n) == 0, "%s, in channel %d: the host's messages changed", m->name, outside[a]);
        }
    }
}

/* What Serato DJ Pro 2.5.5's descriptions map, through the Sixty-Eight's and Sixty-One's channel
   handling with Rane's default settings (channel 1 both ways): its Sixty-Eight description reads the
   channels' FLEXFX buttons as notes 80, 82, 84 and 86 on channel 2 and everything else on channel 1; its
   Sixty-One description uses channel 1 alone. Each must reach Serato on the channel it maps, and
   Serato's channel-1 lamp notes must reach the mixer as they are. */
static void test_serato_channels(void) {
    SixtyMidiSettings def = SIXTY_MIDI_SETTINGS_DEFAULT;
    static const uint8_t flexfx[] = { 0x91, 80, 0x7F, 0x91, 82, 0x7F, 0x91, 84, 0x00, 0x91, 86, 0x7F };
    static const uint8_t ch1[] = { 0xB0, 116, 0x01, 0xB0, 83, 0x40, 0x90, 31, 0x7F };
    static const uint8_t lamps[] = { 0x90, 0x5C, 0x7F, 0x90, 0x5D, 0x40, 0x90, 0x5E, 0x00 };
    for (int pid = 0; pid < 2; pid++) {
        const SixtyModel *m = sixty_model_for_pid(pid ? 0x0004 : 0x0011);
        HidiPolicy in = hidi_policy_in(m->pid, &def), out = hidi_policy_out(m->pid, &def);
        Got g;
        Sent s;
        uint8_t sent[64];
        if (m->pid == 0x0004) {
            feed(&in, flexfx, sizeof flexfx, 58, &g);
            CHECK(g.nbytes == sizeof flexfx && memcmp(g.bytes, flexfx, sizeof flexfx) == 0,
                  "%s: the FlexFX notes on channel 2 didn't reach the host on channel 2", m->name);
        }
        feed(&in, ch1, sizeof ch1, 58, &g);
        CHECK(g.nbytes == sizeof ch1 && memcmp(g.bytes, ch1, sizeof ch1) == 0, "%s: channel 1 from the mixer changed", m->name);
        pack(&out, lamps, sizeof lamps, &s);
        CHECK(sent_bytes(&s, sent) == sizeof lamps && memcmp(sent, lamps, sizeof lamps) == 0, "%s: channel 1 to the mixer changed", m->name);
    }
    /* The Sixty-Eight with the MIDI out channel set to 5: its channel-1 controls come on 5, and the
       FlexFX notes still on 2. With the in channel set to 3: the host's channel-3 notes reach the mixer
       on channel 1, and its channel-1 notes as they are. */
    const SixtyModel *m = sixty_model_for_pid(0x0004);
    SixtyMidiSettings five = def, three = def;
    five.out_channel = 5;
    three.in_channel = 3;
    HidiPolicy in5 = hidi_policy_in(m->pid, &five), out3 = hidi_policy_out(m->pid, &three);
    Got g;
    Sent s;
    uint8_t sent[16];
    static const uint8_t mixed[] = { 0xB0, 83, 0x40, 0x91, 80, 0x7F };
    feed(&in5, mixed, sizeof mixed, 58, &g);
    CHECK(g.nbytes == 6 && g.bytes[0] == 0xB4 && g.bytes[3] == 0x91, "Sixty-Eight, out channel 5: %02x %02x", g.bytes[0], g.bytes[3]);
    static const uint8_t host[] = { 0x92, 0x5C, 0x7F, 0x90, 0x5D, 0x7F };
    pack(&out3, host, sizeof host, &s);
    CHECK(sent_bytes(&s, sent) == 6 && sent[0] == 0x90 && sent[3] == 0x90, "Sixty-Eight, in channel 3: %02x %02x", sent[0], sent[3]);
}

/* Real-time bytes, per model and beat-clock setting. */
static void test_realtime(void) {
    static const uint8_t rt[] = { 0xF8, 0xF9, 0xFA, 0xFB, 0xFC, 0xFD, 0xFE, 0xFF };
    static const uint8_t pass_always[] = { 0xF9, 0xFD };
    SixtyMidiSettings set[64];
    int nset = settings_list(set);
    for (size_t mi = 0; mi < SIXTY_NMODELS; mi++) {
        const SixtyModel *m = &kSixtyModels[mi];
        bool channels = m->midi_settings == SIXTY_MIDI_CHANNELS;
        for (int k = 0; k < nset; k++) {
            HidiPolicy in = hidi_policy_in(m->pid, &set[k]), out = hidi_policy_out(m->pid, &set[k]);
            Got g;
            Sent s;
            uint8_t sent[16];
            feed(&in, rt, sizeof rt, 58, &g);
            pack(&out, rt, sizeof rt, &s);
            size_t ns = sent_bytes(&s, sent);
            /* Which pass: on the Sixty-One and Sixty-Eight only F9 FD (if MIDI is on that way); on the
               Sixty-Two and Sixty-Four, all of them with beat clock on that way, else F9 FD. */
            bool in_all = !channels && set[k].clock_send, out_all = !channels && set[k].clock_receive;
            bool in_off = channels && set[k].out_channel == 0, out_off = channels && set[k].in_channel == 0;
            if (in_off) CHECK(g.nbytes == 0, "%s: real-time from the mixer with MIDI off", m->name);
            else if (in_all) CHECK(g.nbytes == 8 && memcmp(g.bytes, rt, 8) == 0, "%s, beat clock to the host on: %zu bytes", m->name, g.nbytes);
            else CHECK(g.nbytes == 2 && memcmp(g.bytes, pass_always, 2) == 0, "%s, real-time from the mixer: %zu bytes", m->name, g.nbytes);
            if (out_off) CHECK(ns == 0, "%s: real-time to the mixer with MIDI off", m->name);
            else if (out_all) CHECK(ns == 8 && memcmp(sent, rt, 8) == 0, "%s, beat clock from the host on: %zu bytes", m->name, ns);
            else CHECK(ns == 2 && memcmp(sent, pass_always, 2) == 0, "%s, real-time to the mixer: %zu bytes", m->name, ns);
        }
    }
}

/* Serato's Sixty-Four handshake both ways, byte for byte, in one Hidi message, whatever the model,
   settings or what came before it. */
static void test_handshake(void) {
    SixtyMidiSettings set[64];
    int nset = settings_list(set);
    for (int t = 0; t < 200; t++) {
        uint8_t hs[26], in[128];
        handshake(hs);
        for (size_t mi = 0; mi < SIXTY_NMODELS; mi++) {
            const SixtyModel *m = &kSixtyModels[mi];
            for (int k = 0; k < nset; k++) {
                HidiPolicy pin = hidi_policy_in(m->pid, &set[k]), pout = hidi_policy_out(m->pid, &set[k]);
                bool in_off = m->midi_settings == SIXTY_MIDI_CHANNELS && set[k].out_channel == 0;
                bool out_off = m->midi_settings == SIXTY_MIDI_CHANNELS && set[k].in_channel == 0;
                /* Host to mixer, alone and after 13 CCs (39 bytes, so it doesn't fit after them). */
                Sent s;
                pack(&pout, hs, 26, &s);
                if (!out_off) CHECK(s.n == 1 && s.len[0] == 26 && memcmp(s.msg[0], hs, 26) == 0, "%s: the handshake to the mixer changed", m->name);
                for (int i = 0; i < 13; i++) { in[3 * i] = 0xB0; in[3 * i + 1] = (uint8_t)i; in[3 * i + 2] = 0; }
                memcpy(in + 39, hs, 26);
                pack(&pout, in, 65, &s);
                if (!out_off) CHECK(s.n == 2 && s.len[1] == 26 && memcmp(s.msg[1], hs, 26) == 0, "%s: the handshake after CCs was cut", m->name);
                /* Mixer to host, in one report and split over two. */
                Got g;
                feed(&pin, hs, 26, 58, &g);
                if (!in_off) CHECK(g.nbytes == 26 && memcmp(g.bytes, hs, 26) == 0, "%s: the reply from the mixer changed", m->name);
                size_t cut = 1 + arc4random_uniform(25);
                feed(&pin, hs, 26, cut, &g);
                if (!in_off) CHECK(g.nbytes == 26 && memcmp(g.bytes, hs, 26) == 0, "%s: the reply split at %zu changed", m->name, cut);
            }
        }
    }
}

/* init_midi_string: one Hidi message per model, unchanged, with Rane's default settings. */
static void test_init_string(void) {
    SixtyMidiSettings def = SIXTY_MIDI_SETTINGS_DEFAULT;
    for (size_t mi = 0; mi < SIXTY_NMODELS; mi++) {
        const SixtyModel *m = &kSixtyModels[mi];
        const uint8_t *init = m->init_midi;
        size_t n = m->init_midi_len;
        HidiPolicy pol = hidi_policy_out(m->pid, &def);
        Sent s;
        pack(&pol, init, n, &s);
        CHECK(s.n == 1 && s.len[0] == n && memcmp(s.msg[0], init, n) == 0, "%s: init_midi_string packed as %d messages", m->name, s.n);
    }
}

/* The Sixty-One's lamp unlock (F0 17 18 55 F7: its firmware passes the host's notes to its lamps only after it
   [read: Sixty-One 2.0.0b3, 0x9308], and its Hidi takes F0 17 18 only as 5 bytes in one message [read: around
   0xeaa8]) after Serato's init_midi_string for it: unchanged and whole in one Hidi message, with every
   setting that lets MIDI reach the mixer. */
static void test_unlock_61(void) {
    static const uint8_t unlock[5] = { 0xF0, 0x17, 0x18, 0x55, 0xF7 };
    SixtyMidiSettings set[64];
    int nset = settings_list(set);
    const SixtyModel *m = sixty_model_for_pid(0x0011);
    uint8_t in[64], out[64];
    size_t n = m->init_midi_len;
    memcpy(in, m->init_midi, n);
    memcpy(in + n, unlock, sizeof unlock);
    for (int k = 0; k < nset; k++) {
        if (set[k].in_channel == 0) continue;   /* MIDI off to the mixer */
        HidiPolicy pol = hidi_policy_out(m->pid, &set[k]);
        Sent s;
        pack(&pol, in, n + sizeof unlock, &s);
        CHECK(sent_bytes(&s, out) == n + sizeof unlock && memcmp(in, out, n + sizeof unlock) == 0,
              "Sixty-One, MIDI in channel %d: init_midi_string and the unlock changed", set[k].in_channel);
        bool whole = false;
        for (int i = 0; i < s.n; i++)
            for (size_t j = 0; j + sizeof unlock <= s.len[i]; j++)
                if (!memcmp(s.msg[i] + j, unlock, sizeof unlock)) whole = true;
        CHECK(whole, "Sixty-One, MIDI in channel %d: the unlock was cut across Hidi messages", set[k].in_channel);
        pack(&pol, unlock, sizeof unlock, &s);
        CHECK(s.n == 1 && s.len[0] == 5 && !memcmp(s.msg[0], unlock, 5), "Sixty-One, MIDI in channel %d: the unlock alone changed", set[k].in_channel);
    }
}

/* ---- Universal MIDI Packets ---- */

/* Packets from ump_from_event, one after another */
typedef struct { int npk; size_t nwords; uint32_t w[4096]; int size[2048]; } Words;
static void on_words(const uint32_t *w, int n, void *ctx) {
    Words *u = ctx;
    if (u->nwords + (size_t)n <= 4096 && u->npk < 2048) { memcpy(u->w + u->nwords, w, sizeof(uint32_t) * (size_t)n); u->size[u->npk] = n; }
    u->nwords += (size_t)n;
    u->npk++;
}
/* The mixer's bytes, in reports of `cut`, through the parser and into packets. */
static void to_words(const HidiPolicy *pol, const uint8_t *b, size_t n, size_t cut, Words *u) {
    Got g;
    feed(pol, b, n, cut, &g);
    memset(u, 0, sizeof *u);
    for (int i = 0; i < g.n; i++) ump_from_event(&g.ev[i], on_words, u);
}

static void test_ump(void) {
    HidiPolicy pol = { 0 };
    Words u;
    uint8_t out[8192];
    /* Every kind of message, to packets and back. */
    static const uint8_t msgs[] = { 0x80, 0x01, 0x02, 0x9F, 0x7F, 0x7F, 0xA3, 0x10, 0x20, 0xB0, 0x2E, 0x7F, 0xC5, 0x09,
                                    0xD6, 0x44, 0xE7, 0x00, 0x40, 0xF1, 0x12, 0xF2, 0x34, 0x56, 0xF3, 0x07, 0xF6,
                                    0xF8, 0xFA, 0xFB, 0xFC, 0xFE, 0xFF };
    to_words(&pol, msgs, sizeof msgs, 58, &u);
    size_t n = ump_to_bytes(u.w, u.nwords, out);
    CHECK(n == sizeof msgs && memcmp(out, msgs, n) == 0, "messages to packets and back: %zu bytes", n);
    CHECK(u.w[0] == 0x20800102u && u.w[7] == 0x10F11200u, "packet layout: %08x %08x", u.w[0], u.w[7]);
    /* Sysex runs of every length, in reports of every size: back unchanged, with the right statuses. */
    for (int len = 0; len <= 130; len++) {
        uint8_t sx[140];
        sx[0] = 0xF0;
        for (int i = 0; i < len; i++) sx[1 + i] = (uint8_t)arc4random_uniform(0x80);
        sx[len + 1] = 0xF7;
        for (size_t cut = 1; cut <= HIDI_MAX_LEN; cut += 7) {
            to_words(&pol, sx, (size_t)len + 2, cut, &u);
            n = ump_to_bytes(u.w, u.nwords, out);
            CHECK(n == (size_t)len + 2 && memcmp(out, sx, n) == 0, "a %d-byte sysex in %zu-byte reports changed", len, cut);
            /* One start (or one complete) first, one end (or the complete) last, continuations between. */
            size_t at = 0;
            for (int p = 0; p < u.npk; p++) {
                uint32_t st = (u.w[at] >> 20) & 0xF, cnt = (u.w[at] >> 16) & 0xF;
                CHECK(u.size[p] == 2 && (u.w[at] >> 28) == 3 && cnt <= 6, "a %d-byte sysex: packet %d isn't type 3", len, p);
                uint32_t want = u.npk == 1 ? 0 : p == 0 ? 1 : p == u.npk - 1 ? 3 : 2;
                CHECK(st == want, "a %d-byte sysex in %zu-byte reports: packet %d of %d has status %u", len, cut, p, u.npk, st);
                at += 2;
            }
        }
    }
    /* Packets of other types are skipped by their size; a packet cut off at the end is dropped. */
    uint32_t mixed[] = { 0x40904000u, 0x12345678u,                         /* type 4, 2 words (MIDI 2.0) */
                         0x20904064u,                                       /* note-on */
                         0x50000000u, 0, 0, 0,                              /* type 5, 4 words */
                         0x00000000u,                                       /* type 0, 1 word (utility) */
                         0x10F80000u,                                       /* clock */
                         0xD0000000u, 0, 0, 0,                              /* type D, 4 words */
                         0x30060102u, 0x03040506u,                          /* a whole 6-byte sysex */
                         0x30000000u };                                     /* a cut-off sysex packet */
    n = ump_to_bytes(mixed, sizeof mixed / sizeof mixed[0], out);
    static const uint8_t want[] = { 0x90, 0x40, 0x64, 0xF8, 0xF0, 1, 2, 3, 4, 5, 6, 0xF7 };
    CHECK(n == sizeof want && memcmp(out, want, n) == 0, "mixed packet types: %zu bytes", n);
}

/* Serato's handshake through the whole path each way, for every model and setting that lets it pass. */
static void test_handshake_ump(void) {
    SixtyMidiSettings set[64];
    int nset = settings_list(set);
    for (int t = 0; t < 100; t++) {
        uint8_t hs[26], out[256];
        handshake(hs);
        for (size_t mi = 0; mi < SIXTY_NMODELS; mi++) {
            const SixtyModel *m = &kSixtyModels[mi];
            for (int k = 0; k < nset; k++) {
                bool chans = m->midi_settings == SIXTY_MIDI_CHANNELS;
                HidiPolicy pin = hidi_policy_in(m->pid, &set[k]), pout = hidi_policy_out(m->pid, &set[k]);
                /* Mixer to host: a 0x40 report's bytes -> packets -> the bytes a client reads. */
                Words u;
                to_words(&pin, hs, 26, 1 + arc4random_uniform(58), &u);
                size_t n = ump_to_bytes(u.w, u.nwords, out);
                if (!(chans && set[k].out_channel == 0))
                    CHECK(n == 26 && memcmp(out, hs, 26) == 0, "%s: the reply through packets changed", m->name);
                /* Host to mixer: Serato's packets -> bytes -> one Hidi message. */
                HidiPolicy none = { 0 };
                to_words(&none, hs, 26, 58, &u);
                n = ump_to_bytes(u.w, u.nwords, out);
                Sent s;
                pack(&pout, out, n, &s);
                if (!(chans && set[k].in_channel == 0))
                    CHECK(s.n == 1 && s.len[0] == 26 && memcmp(s.msg[0], hs, 26) == 0, "%s: the handshake through packets changed", m->name);
            }
        }
    }
}

int main(void) {
    test_cut();
    test_sysex();
    test_running_status();
    test_channels();
    test_serato_channels();
    test_realtime();
    test_handshake();
    test_init_string();
    test_unlock_61();
    test_ump();
    test_handshake_ump();
    printf(g_fails ? "miditest: FAIL (%d)\n" : "miditest: PASS (%d failures)\n", g_fails);
    return g_fails ? 1 : 0;
}
