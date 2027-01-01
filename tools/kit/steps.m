// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * steps.m — the test kit's steps, grouped here as docs/COMMUNITY-TESTING.md's test script (section 8) groups them
 * (no cables, MIDI, audio out, audio in, the loopback, sleep and replug, Serato DJ Pro 2.5.5, uninstall), each
 * recording the questions of docs/OPEN-QUESTIONS.md it answers, by ID, and the checks of what is built. A run
 * takes them in the order of the Sixty-series' table (tools/kit/boxes/sixty.json): by phase, every automatic step first.
 *
 * The audio analyses follow the latency tools' methods (tools/latency/README.md): rtlat's clicks for the
 * round trip, sinetest's sine recurrence for glitches and level drops, startcheck's tone-then-silence for
 * stale audio, chrec's first signal. Captured samples are compared allowing the lowest mantissa bit
 * (docs/SIXTY-AUDIO-ENGINE.md, "Capture samples"). Tones play at the run's level (-30 dBFS by default).
 */
#import "kit.h"
#include "hidi.h"
#include "simdata.h"
#include <assert.h>
#include <math.h>

#define ANS @"answered"
#define PAR @"partial"
#define SKP @"skipped"
#define NAK @"not-asked"
#define FLD @"failed"

/* Why a part the kit could ask is left out: its sends, or a debug build. */
#define NOT_SENT(what) [NSString stringWithFormat:@"%@ not sent: the kit sends only the read-only queries and Serato's connect MIDI (COMMUNITY-TESTING.md, section 8)", what]
#define DEBUG_ONLY @"needs a debug build, which the kit never asks for"

/* ============================================================================
 * Helpers
 * ============================================================================ */

static id num(double x) { return isfinite(x) ? @(round(x * 1000.0) / 1000.0) : (id)[NSNull null]; }
static double dbfs(double x) { return x > 0 ? 20.0 * log10(x) : -INFINITY; }
static NSString *hexs(const uint8_t *b, size_t n) {
    NSMutableString *s = [NSMutableString string];
    for (size_t i = 0; i < n; i++) [s appendFormat:i ? @" %02x" : @"%02x", b[i]];
    return s;
}
static NSString *hexd(NSData *d) { return hexs(d.bytes, d.length); }
static NSData *bytes_of(const uint8_t *b, size_t n) { return [NSData dataWithBytes:b length:n]; }

/* The Hidi bytes of a 0x40 report, or nil. */
static NSData *hidi_of(NSData *report) {
    const uint8_t *r = report.bytes;
    if (report.length < KIT_REPORT_LEN || r[0] != 0x40 || r[5] > HIDI_MAX_LEN) return nil;
    return [NSData dataWithBytes:r + 6 length:r[5]];
}

/* The messages in the Hidi bytes of a run of reports, in order, joining a sysex across reports. Each is
   {t, bytes, sysex, spans (a sysex that began in an earlier report), running (a channel message whose status
   was missing: running status)}; a data byte with no status before it and nothing to run on is a message
   of its own, flagged orphan. */
static NSArray<NSDictionary *> *midi_messages(NSArray<NSDictionary *> *reports) {
    NSMutableArray *out = [NSMutableArray array];
    NSMutableData *sx = nil;
    BOOL sx_spans = NO;
    uint8_t running = 0;
    for (NSDictionary *r in reports) {
        NSData *h = hidi_of(r[@"bytes"]);
        if (!h) continue;
        const uint8_t *b = h.bytes;
        size_t n = h.length, i = 0;
        if (sx) sx_spans = YES;
        while (i < n) {
            uint8_t c = b[i];
            if (sx) {
                [sx appendBytes:&c length:1];
                i++;
                if (c == 0xF7) {
                    [out addObject:@{ @"t": r[@"t"], @"bytes": sx, @"sysex": @YES, @"spans": @(sx_spans) }];
                    sx = nil;
                }
                continue;
            }
            if (c == 0xF0) { sx = [NSMutableData dataWithBytes:&c length:1]; sx_spans = NO; i++; continue; }
            if (c >= 0xF8) { [out addObject:@{ @"t": r[@"t"], @"bytes": bytes_of(&c, 1), @"realtime": @YES }]; i++; continue; }
            if (c >= 0x80) {
                size_t len = hidi_msg_length(c);
                if (c < 0xF0) running = c;
                size_t take = MIN(len, n - i);
                [out addObject:@{ @"t": r[@"t"], @"bytes": bytes_of(b + i, take) }];
                i += take;
                continue;
            }
            /* A data byte where a status should be. */
            if (running) {
                size_t len = hidi_msg_length(running) - 1, take = MIN(len, n - i);
                NSMutableData *m = [NSMutableData dataWithBytes:&running length:1];
                [m appendBytes:b + i length:take];
                [out addObject:@{ @"t": r[@"t"], @"bytes": m, @"running": @YES }];
                i += take;
            } else {
                [out addObject:@{ @"t": r[@"t"], @"bytes": bytes_of(b + i, 1), @"orphan": @YES }];
                i++;
            }
        }
    }
    return out;
}

static NSArray *sysexes(NSArray<NSDictionary *> *msgs) {
    return [msgs filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"sysex == YES"]];
}

/* Reports of one opcode. */
static NSArray *reports_op(NSArray<NSDictionary *> *reports, uint8_t op) {
    return [reports filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *r, NSDictionary *b) {
        return ((const uint8_t *)[r[@"bytes"] bytes])[0] == op;
    }]];
}

/* A summary of channel messages: "b0 54 (ch 1): 0-127, 40 messages". */
static NSArray *control_summary(NSArray<NSDictionary *> *msgs) {
    NSMutableDictionary *seen = [NSMutableDictionary dictionary];
    NSMutableArray *order = [NSMutableArray array];
    for (NSDictionary *m in msgs) {
        NSData *d = m[@"bytes"];
        const uint8_t *b = d.bytes;
        if ([m[@"sysex"] boolValue]) {
            NSString *key = [NSString stringWithFormat:@"sysex %@", hexs(b, MIN(d.length, (NSUInteger)4))];
            if (!seen[key]) { seen[key] = [@{ @"message": key, @"count": @0, @"example": hexd(d) } mutableCopy]; [order addObject:key]; }
            seen[key][@"count"] = @([seen[key][@"count"] intValue] + 1);
            continue;
        }
        if (d.length < 2 || b[0] < 0x80 || b[0] >= 0xF0) continue;
        NSString *key = [NSString stringWithFormat:@"%02x %02x", b[0], b[1]];
        int v = d.length > 2 ? b[2] : -1;
        if (!seen[key]) {
            seen[key] = [@{ @"message": key, @"type": (b[0] & 0xF0) == 0xB0 ? @"cc" : (b[0] & 0xF0) == 0x90 || (b[0] & 0xF0) == 0x80 ? @"note" : @"other",
                            @"number": @(b[1]), @"channel": @((b[0] & 0x0F) + 1), @"count": @0, @"min": @(v), @"max": @(v) } mutableCopy];
            [order addObject:key];
        }
        NSMutableDictionary *e = seen[key];
        e[@"count"] = @([e[@"count"] intValue] + 1);
        if (v < [e[@"min"] intValue]) e[@"min"] = @(v);
        if (v > [e[@"max"] intValue]) e[@"max"] = @(v);
    }
    NSMutableArray *out = [NSMutableArray array];
    for (NSString *key in order) [out addObject:seen[key]];
    return out;
}

/* A line per report, for an evidence file: its time from t0 and its bytes. */
static NSString *report_lines(NSArray<NSDictionary *> *reports, double t0) {
    NSMutableString *s = [NSMutableString string];
    for (NSDictionary *r in reports) {
        NSData *d = r[@"bytes"];
        const uint8_t *b = d.bytes;
        NSData *h = hidi_of(d);
        [s appendFormat:@"%+9.3f ms  %02x %@%@\n", ([r[@"t"] doubleValue] - t0) * 1000.0, b[0],
                        h ? @"hidi: " : @"", h ? hexd(h) : hexs(b + 1, 16)];
    }
    return s;
}

/* The state request, F0 17 04 F7, and the model's init_midi_string's messages one by one. */
static NSData *state_request(void) { return bytes_of((const uint8_t[]){ 0xF0, 0x17, 0x04, 0xF7 }, 4); }
static NSArray<NSData *> *init_messages(const RaneModel *sm) {
    NSMutableArray *out = [NSMutableArray array];
    const uint8_t *b = sm->init_midi;
    size_t n = sm->init_midi_len;
    for (size_t i = 0; i < n;) {
        size_t len = 1;
        if (b[i] == 0xF0) { while (i + len < n && b[i + len - 1] != 0xF7) len++; }
        else len = hidi_msg_length(b[i]);
        [out addObject:bytes_of(b + i, len)];
        i += len;
    }
    return out;
}

/* Sixty-Four handshake request: Serato DJ Pro 2.5.5's format (docs/SIXTY-MIDI.md), with a random byte and
   a random 8-byte challenge as 16 nibbles. The kit keeps the challenge and the answer for maintainers to
   check offline; it holds no key and computes nothing. */
static NSData *handshake_request(void) {
    uint8_t m[26] = { 0xF0, 0x00, 0x20, 0x7F, 0x01, 0x02, 0x01, 0x01 };
    m[8] = (uint8_t)arc4random_uniform(0x80);
    for (int i = 9; i < 25; i++) m[i] = (uint8_t)arc4random_uniform(0x10);
    m[25] = 0xF7;
    return bytes_of(m, 26);
}

/* Wait up to s seconds for a CoreMIDI message from t0 that passes test; its entry, or nil. */
static NSDictionary *wait_midi(KitRun *k, double t0, double s, BOOL (^test)(NSData *)) {
    double end = t0 + s;
    while ([k.be now] < end) {
        for (NSDictionary *m in [k midiFrom:t0 to:INFINITY]) if (test(m[@"bytes"])) return m;
        [k.be sleep:0.002];
    }
    for (NSDictionary *m in [k midiFrom:t0 to:INFINITY]) if (test(m[@"bytes"])) return m;
    return nil;
}
static NSDictionary *wait_report(KitRun *k, double t0, double s, BOOL (^test)(NSData *)) {
    double end = t0 + s;
    while ([k.be now] < end) {
        for (NSDictionary *r in [k reportsFrom:t0 to:INFINITY]) if (test(r[@"bytes"])) return r;
        [k.be sleep:0.002];
    }
    for (NSDictionary *r in [k reportsFrom:t0 to:INFINITY]) if (test(r[@"bytes"])) return r;
    return nil;
}
/* An answer, to the waits above: MIDI with a message in it, never the beat clock alone (kit_has_message). */
static BOOL (^is_message)(NSData *) = ^BOOL(NSData *d) { return kit_has_message(d.bytes, d.length); };
static BOOL (^is_message_report)(NSData *) = ^BOOL(NSData *d) { NSData *h = hidi_of(d); return h && is_message(h); };
/* The reports with a message in them, as the kit counts the mixer's answers. */
static NSArray<NSDictionary *> *message_reports(NSArray<NSDictionary *> *reports) {
    return [reports filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *r, NSDictionary *b) { return is_message_report(r[@"bytes"]); }]];
}

static double median(NSArray<NSNumber *> *v) {
    if (!v.count) return NAN;
    NSArray *s = [v sortedArrayUsingSelector:@selector(compare:)];
    return [s[s.count / 2] doubleValue];
}
static double maxof(NSArray<NSNumber *> *v) {
    double m = -INFINITY;
    for (NSNumber *x in v) m = fmax(m, x.doubleValue);
    return v.count ? m : NAN;
}

/* The mixer's channels: 2 on the Sixty-One and Sixty-Two, 4 on the others. */
static int channels(KitRun *k) { return k.sm->nch_out == 8 ? 2 : 4; }
/* The USB port this Mac is on: 1 = A, 2 = B, 0 = not known. */
static int port_of(KitRun *k) {
    RaneStatusPacket st;
    return [k statusNow:&st] && (st.port_a == 1 || st.port_a == 2) ? st.port_a : 0;
}
/* A prompt in the mixer's words: its template, English or Spanish, with every control filled in as the model prints
   it (labels.m), ch the channel a {ch...} means. A channel is named by its place from the left and its labels, never
   by a Serato deck number, which depends on the tester's Serato set-up. */
static NSString *te(KitRun *k, int ch, NSString *t) { return kit_fill(k.model, port_of(k), ch, t, NO); }
static NSString *ts(KitRun *k, int ch, NSString *t) { return kit_fill(k.model, port_of(k), ch, t, YES); }
static NSString *ask_t(KitRun *k, NSString *key, int ch, NSString *en, NSString *es, KitAskKind kind) {
    return [k ask:key en:te(k, ch, en) es:ts(k, ch, es) kind:kind];
}
/* The same, in English, for the results. */
static NSString *channel_key(int s) { return [NSString stringWithFormat:@"channel_%d_from_left", s]; }

/* An input or output pair's name: "Deck 1 In". */
static NSString *pair_name(const char *const *names, int pair) {
    NSString *l = @(names[pair * 2]);
    return [l hasSuffix:@" L"] ? [l substringToIndex:l.length - 2] : l;
}
static int find_channel(const char *const *names, int n, const char *name) {
    for (int c = 0; c < n; c++) if (!strcmp(names[c], name)) return c;
    return -1;
}

/* ============================================================================
 * Audio: generators and analyses
 * ============================================================================ */

/* A sine on the channels in mask (bit c = channel c), at amp. */
static KitGenerator tone(uint32_t mask, double freq, double amp) {
    __block double phase = 0;
    return ^(float *out, UInt32 nch, UInt32 frames, double st) {
        double w = 2 * M_PI * freq / KIT_RATE;
        for (UInt32 f = 0; f < frames; f++) {
            float v = (float)(amp * sin(phase));
            phase += w;
            for (UInt32 c = 0; c < nch; c++) out[f * nch + c] = (mask >> c) & 1 ? v : 0.0f;
        }
        phase = fmod(phase, 2 * M_PI);
    };
}

/* Two levels in turn: amp for the first `split` seconds of output, then amp2. */
static KitGenerator two_levels(uint32_t mask, double freq, double amp, double amp2, double split) {
    __block double phase = 0, first = -1;
    return ^(float *out, UInt32 nch, UInt32 frames, double st) {
        if (first < 0) first = st;
        double w = 2 * M_PI * freq / KIT_RATE;
        for (UInt32 f = 0; f < frames; f++) {
            double a = (st + f - first) < split * KIT_RATE ? amp : amp2;
            float v = (float)(a * sin(phase));
            phase += w;
            for (UInt32 c = 0; c < nch; c++) out[f * nch + c] = (mask >> c) & 1 ? v : 0.0f;
        }
        phase = fmod(phase, 2 * M_PI);
    };
}

/* rtlat's clicks: 48 samples at amp on one channel, every 0.5 s from 0.75 s into the output, their
   output sample times kept in clicks->t. */
#define KIT_CLICKS_MAX 16
#define KIT_CLICK_LEN 48
typedef struct { int ch, max, written; double next, amp, t[KIT_CLICKS_MAX]; } Clicks;
static KitGenerator clicks_gen(Clicks *cl) {
    return ^(float *out, UInt32 nch, UInt32 frames, double st) {
        memset(out, 0, sizeof(float) * nch * frames);
        if (cl->next < 0) cl->next = st + KIT_RATE * 0.75;
        while (cl->written < cl->max && cl->next < st + frames) {
            if (cl->next >= st) {
                UInt32 s0 = (UInt32)(cl->next - st);
                for (UInt32 f = s0; f < frames && f < s0 + KIT_CLICK_LEN; f++)
                    if ((UInt32)cl->ch < nch) out[f * nch + cl->ch] = (float)cl->amp;
                cl->t[cl->written++] = cl->next;
            }
            cl->next += KIT_RATE * 0.5;
        }
    };
}

/* Peak and RMS of input channel ch over frames [a, b). */
static void level(KitCapture *c, UInt32 ch, size_t a, size_t b, double *peak, double *rms) {
    double p = 0, s = 0;
    size_t n = 0;
    const float *x = c.data;
    for (size_t i = a; i < b && i < c.frames; i++, n++) {
        double v = x[i * c.nch + ch];
        p = fmax(p, fabs(v));
        s += v * v;
    }
    if (peak) *peak = p;
    if (rms) *rms = n ? sqrt(s / n) : 0;
}

/* Every input channel's peak over [a, b), in dBFS, by name. */
static NSDictionary *input_levels(KitRun *k, KitCapture *c, size_t a, size_t b) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (UInt32 ch = 0; ch < c.nch && ch < k.sm->nch_in; ch++) {
        double p;
        level(c, ch, a, b, &p, NULL);
        d[@(k.sm->in_names[ch])] = num(dbfs(p));
    }
    return d;
}

/* The input pairs that carry signal over [a, b): above -60 dBFS and within 20 dB of the loudest. */
static NSArray *pairs_with_signal(KitRun *k, KitCapture *c, size_t a, size_t b) {
    double best = 0, pk[SIXTY_NCH_IN_MAX] = { 0 };
    for (UInt32 ch = 0; ch < c.nch && ch < SIXTY_NCH_IN_MAX; ch++) { level(c, ch, a, b, &pk[ch], NULL); best = fmax(best, pk[ch]); }
    NSMutableArray *out = [NSMutableArray array];
    for (int p = 0; p < (int)c.nch / 2; p++) {
        double v = fmax(pk[2 * p], pk[2 * p + 1]);
        if (dbfs(v) > -60 && dbfs(v) > dbfs(best) - 20) [out addObject:pair_name(k.sm->in_names, p)];
    }
    return out;
}

/* Run audio for s seconds with a generator; the capture, or nil (and *err) if IO didn't start. */
static KitCapture *play(KitRun *k, KitGenerator g, double s, UInt32 buffer, NSString **err) {
    KitAudioSpec *spec = [KitAudioSpec new];
    spec.generator = g;
    spec.bufferFrames = buffer;
    spec.maxSeconds = s + 1;
    NSString *e = [k audioStart:spec];
    if (e) { if (err) *err = e; return nil; }
    [k.be sleep:s];
    return [k.be audioStop];
}

/* The loudest |sample| over every capture of the run, and how many went beyond +-1.0 (FMT-02). */
static double g_peak_all;
static long g_over_one;
static void note_capture(KitCapture *c) {
    const float *x = c.data;
    for (size_t i = 0; i < c.frames * c.nch; i++) {
        double v = fabs(x[i]);
        if (v > g_peak_all) g_peak_all = v;
        if (v > 1.0) g_over_one++;
    }
}

/* rtlat's analysis: each click found in input ch, its hidden latency (input sample time where it appears
   less the output sample time it was written at). */
static NSDictionary *click_latency(KitCapture *c, UInt32 ch, const Clicks *cl, double amp) {
    const float *x = c.data;
    double sr = c.rate ? c.rate : KIT_RATE;
    size_t quiet_end = cl->written && cl->t[0] > c.firstInSample ? (size_t)(cl->t[0] - c.firstInSample) : 0;
    double noise = 0;
    for (size_t i = (size_t)(0.3 * sr); i < quiet_end && i < c.frames; i++) noise = fmax(noise, fabs(x[i * c.nch + ch]));
    double thresh = fmax(noise * 4.0, amp * 0.05);
    NSMutableArray *hidden = [NSMutableArray array];
    for (int i = 0; i < cl->written; i++) {
        double o = cl->t[i] - c.firstInSample;
        size_t from = o > 0 ? (size_t)o : 0, to = (size_t)(o + sr * 0.45);
        for (size_t j = from; j < to && j < c.frames; j++)
            if (fabs(x[j * c.nch + ch]) > thresh) { [hidden addObject:@((double)j - o)]; break; }
    }
    double gap = 0;
    if (c.cycles.length >= sizeof(KitCycle)) {
        const KitCycle *cy = c.cycles.bytes;
        size_t n = c.cycles.length / sizeof(KitCycle);
        gap = cy[n - 1].out_sample - cy[n - 1].in_sample;
    }
    double h = 0;
    for (NSNumber *v in hidden) h += v.doubleValue;
    h = hidden.count ? h / hidden.count : NAN;
    return @{ @"buffer_frames": @(c.bufferFrames), @"clicks": @(cl->written), @"found": @(hidden.count),
              @"hidden_ms": num(1000.0 * h / sr), @"cycle_gap_ms": num(1000.0 * gap / sr),
              @"round_trip_ms": num(1000.0 * (h + gap) / sr), @"noise_floor": num(noise) };
}

static int cmpd(const void *a, const void *b) { double x = *(const double *)a, y = *(const double *)b; return (x > y) - (x < y); }

/* sinetest's analysis of input ch, after the first second: glitches (the sine recurrence broken) and level
   drops (a 10 ms window below half the typical). */
static NSDictionary *sine_check(KitCapture *c, UInt32 ch, double freq) {
    double sr = c.rate ? c.rate : KIT_RATE;
    size_t start = (size_t)sr;
    if (c.frames < start + 1000) return @{ @"error": @"too little captured" };
    const float *x = c.data;
    size_t m = c.frames - 1 - start;
    double c2 = 2 * cos(2 * M_PI * freq / sr), peak = 0;
    double *r = malloc(m * sizeof(double)), *sorted = malloc(m * sizeof(double));
    for (size_t i = 0; i < m; i++) {
        size_t n = start + i;
        double a = x[(n - 1) * c.nch + ch], b = x[n * c.nch + ch], d = x[(n + 1) * c.nch + ch];
        r[i] = fabs(d - c2 * b + a);
        peak = fmax(peak, fabs(b));
    }
    memcpy(sorted, r, m * sizeof(double));
    qsort(sorted, m, sizeof(double), cmpd);
    double thresh = fmax(sorted[m / 2] * 30.0, peak * 0.02);
    int glitches = 0;
    size_t last = 0;
    for (size_t i = 0; i < m; i++)
        if (r[i] > thresh) { if (!glitches || start + i - last > 64) glitches++; last = start + i; }
    size_t win = (size_t)(sr / 100), nw = m / win;
    double *wp = malloc((nw + 1) * sizeof(double)), *ws = malloc((nw + 1) * sizeof(double));
    for (size_t j = 0; j < nw; j++) {
        double p = 0;
        for (size_t i = 0; i < win; i++) p = fmax(p, fabs(x[(start + j * win + i) * c.nch + ch]));
        wp[j] = ws[j] = p;
    }
    qsort(ws, nw, sizeof(double), cmpd);
    double typical = nw ? ws[nw / 2] : 0;
    int drops = 0;
    for (size_t j = 0; j < nw; j++)
        if (wp[j] < typical * 0.5 && (j == 0 || wp[j - 1] >= typical * 0.5)) drops++;
    NSDictionary *out = @{ @"seconds_analysed": num((double)m / sr), @"glitches": @(glitches), @"level_drops": @(drops),
                           @"peak": num(peak), @"typical_level_dbfs": num(dbfs(typical)), @"input_gaps": @(c.inputGaps),
                           @"hal_overloads": @(c.overloads) };
    free(r); free(sorted); free(wp); free(ws);
    return out;
}

/* The mixer's clock against the Mac's, from the capture's timestamps: the input samples per host second,
   by a straight-line fit over the run. */
static NSDictionary *clock_rate(KitCapture *c) {
    size_t n = c.cycles.length / sizeof(KitCycle);
    if (n < 10) return @{ @"error": @"too few IO cycles" };
    const KitCycle *cy = c.cycles.bytes;
    double sx = 0, sy = 0, sxx = 0, sxy = 0;
    for (size_t i = 0; i < n; i++) {
        double t = (cy[i].host_ns - cy[0].host_ns) / 1e9, s = cy[i].in_sample - cy[0].in_sample;
        sx += t; sy += s; sxx += t * t; sxy += t * s;
    }
    double rate = (n * sxy - sx * sy) / (n * sxx - sx * sx);
    double secs = (cy[n - 1].host_ns - cy[0].host_ns) / 1e9;
    return @{ @"measured_hz": num(rate), @"ppm_from_48000": num((rate / 48000.0 - 1.0) * 1e6), @"seconds": num(secs) };
}

/* The DSP's copy of bit 0 of channel 2k into 2k+1 on every other frame (FMT-04): for each input pair,
   how often the two low bits agree on even and on odd frames (by input sample time), where the first
   channel isn't silent; and what each silent channel holds. */
static NSDictionary *lsb_pattern(KitRun *k, KitCapture *c, size_t a, size_t b) {
    const float *x = c.data;
    NSMutableDictionary *pairs = [NSMutableDictionary dictionary], *silent = [NSMutableDictionary dictionary];
    for (UInt32 p = 0; p < c.nch / 2; p++) {
        long agree[2] = { 0 }, total[2] = { 0 };
        for (size_t i = a; i < b && i < c.frames; i++) {
            float l = x[i * c.nch + 2 * p], r = x[i * c.nch + 2 * p + 1];
            if (l == 0) continue;
            uint32_t ul, ur;
            memcpy(&ul, &l, 4); memcpy(&ur, &r, 4);
            int par = ((long long)(c.firstInSample + i)) & 1;
            total[par]++;
            if ((ul & 1) == (ur & 1)) agree[par]++;
        }
        if (total[0] + total[1] > 100)
            pairs[pair_name(k.sm->in_names, (int)p)] = @{ @"even_frames_agree": num(total[0] ? (double)agree[0] / total[0] : NAN),
                                                          @"odd_frames_agree": num(total[1] ? (double)agree[1] / total[1] : NAN),
                                                          @"frames": @(total[0] + total[1]) };
    }
    for (UInt32 ch = 0; ch < c.nch && ch < k.sm->nch_in; ch++) {
        long zero = 0, tiny = 0, other = 0;
        double pk;
        level(c, ch, a, b, &pk, NULL);
        if (pk > 1e-6) continue;
        for (size_t i = a; i < b && i < c.frames; i++) {
            uint32_t u;
            float v = x[i * c.nch + ch];
            memcpy(&u, &v, 4);
            if ((u & 0x7FFFFFFF) == 0) zero++; else if ((u & 0x7FFFFFFF) == 1) tiny++; else other++;
        }
        silent[@(k.sm->in_names[ch])] = @{ @"zero": @(zero), @"smallest_denormal": @(tiny), @"other": @(other) };
    }
    return @{ @"pairs": pairs, @"silent_channels": silent };
}

/* The loopback's channels: out "Deck 1 Out L" and "R" (USB playback 1-2), in "Record In L" and "R" (the main mix's
   record pair), through the leftmost channel on its selector's position for playback 1-2 (tools/latency/README.md).
   Every model's names have both (plugin/SixtyModels.h): the asserts say so to the static analyzer. */
static int loop_out(KitRun *k) {
    int c = find_channel(k.sm->out_names, k.sm->nch_out, "Deck 1 Out L");
    assert(c >= 0);
    return c;
}
static int loop_in(KitRun *k) {
    int c = find_channel(k.sm->in_names, k.sm->nch_in, "Record In L");
    assert(c >= 0);
    return c;
}

/* Parts that need the loopback, when it doesn't work. */
static void no_loopback(KitRun *k, NSArray *ids) {
    for (NSString *qid in ids)
        [k part:qid name:@"loopback" status:SKP value:nil evidence:nil notes:@"the loopback through the mixer didn't carry the tone (CH-06)"];
}

/* ============================================================================
 * 0. Start
 * ============================================================================ */

/* Ask the tester to quit Serato DJ Pro, then check it has: Serato talks to the mixer, which nothing may do while the
   kit does. After the tester's Return, wait up to 10 s for Serato to finish quitting; while it still runs, say so
   and ask again, until it has quit or the tester types x. */
/* Open the copy c of Serato DJ Pro, and wait up to a minute for it to run (Ben, 2026-12-17: better to open it by itself).
   YES if it runs; if not, the step asks the person to open it. */
static BOOL open_serato(KitRun *k, NSDictionary *c) {
    NSString *name = [c[@"path"] lastPathComponent].stringByDeletingPathExtension;
    [k sayEn:[NSString stringWithFormat:@"Opening %@ %@.", name, kit_serato_from(c[@"path"], NO)]
          es:[NSString stringWithFormat:@"Abriendo %@ %@.", name, kit_serato_from(c[@"path"], YES)]];
    if (![k.be openSerato:c[@"path"]]) return NO;
    for (double t0 = [k.be now]; ![k.be seratoRunning] && [k.be now] - t0 < 60; ) [k.be sleep:0.5];
    return [k.be seratoRunning];
}
static void ask_serato_quit(KitRun *k, NSString *key, NSString *en, NSString *es) {
    for (NSString *a = [k ask:key en:en es:es kind:KitAskDo]; a; ) {
        /* Serato takes a moment to quit after Cmd-Q. */
        double t0 = [k.be now];
        while ([k.be seratoRunning] && [k.be now] - t0 < 10) [k.be sleep:0.5];
        if (![k.be seratoRunning]) return;
        a = [k ask:key en:@"Serato DJ Pro is still running. Quit it (Cmd-Q in its window), then press Return."
                es:@"Serato DJ Pro sigue abierto. Ciérralo (Cmd-Q en su ventana) y pulsa Retorno." kind:KitAskDo];
    }
    /* The tester can't quit it: the run goes on, and says so. */
    if ([k.be seratoRunning])
        [k sayEn:@"Serato DJ Pro is still running: what it sends the mixer may show in the results."
              es:@"Serato DJ Pro sigue abierto: lo que envía al mezclador puede aparecer en los resultados."];
}

static void step_start(KitRun *k) {
    /* Nothing else may talk to the mixer meanwhile: asked first, before the kit sends anything. */
    ask_serato_quit(k, @"start.quit", @"Quit Serato DJ Pro and any other app using the mixer, then press Return.",
                    @"Cierra Serato DJ Pro y cualquier otra app que use el mezclador, y pulsa Retorno.");
    RaneStatusPacket st;
    [k statusNow:&st];
    NSDictionary *mac = [k.be macInfo], *inst = [k.be installed];
    NSArray *usb = [k.be usbDevices];
    NSDictionary *props = usb.count ? usb[0][@"props"] : @{};
    uint8_t r[KIT_REPORT_LEN] = { 0 };
    NSString *fw = @"not known", *build = @"";
    if ([k query:0x01 reply:r]) {
        fw = [NSString stringWithFormat:@"%u.%02u", r[5], r[6]];
        build = [NSString stringWithFormat:@"%02x%02x%02x%02x", r[7], r[8], r[9], r[10]];
    }
    /* Running firmware or the updater, from the registry's bcdDevice; 0x01 is the mixer's one version query (the
       USB, DSP and FPGA code are sections of the same image [read: docs/SIXTY-COMMANDS.md]). */
    int bcd = [props[@"bcdDevice"] intValue];
    const RaneModel *sm = sixty_model_for_pid(k.model->pid);
    NSString *mode = bcd == 0x0100 ? @"running firmware (bcdDevice 0x0100)" : bcd == 0x9900 ? @"firmware updater (bcdDevice 0x9900)"
                   : [NSString stringWithFormat:@"bcdDevice 0x%04x", bcd];
    [k.config addEntriesFromDictionary:@{
        @"model": @(k.model->title), @"model_key": @(k.model->key), @"product_id": [NSString stringWithFormat:@"0x%04x", [props[@"idProduct"] intValue]],
        @"firmware": fw, @"firmware_build_stamp": build, @"firmware_mode": mode,
        @"firmware_rane_last": sm ? [NSString stringWithFormat:@"%u.%02u", sm->fw_maj, sm->fw_min] : @"not known",
        @"macos": mac[@"macos"] ?: @"", @"arch": mac[@"arch"] ?: @"", @"process_arch": mac[@"process_arch"] ?: @"",
        @"mac_model": mac[@"mac_model"] ?: @"",
        @"usb_port": st.port_a == 1 ? @"A" : st.port_a == 2 ? @"B" : @"not known", @"hub_depth": @(st.hub_depth),
        @"usb_link": st.usb_link == 2 ? @"high speed" : st.usb_link == 1 ? @"full speed" : @"not known",
        @"driver_version": inst[@"driver_version"] ?: @"not installed", @"driver_build": st.debug_build ? @"debug" : @"release",
        @"kit_version": @(SIXTY_VERSION), @"tester_language": g_kit_es ? @"es" : @"en",
        @"serato_version": inst[@"serato_version"] ?: @"not installed", @"test_level_dbfs": num(dbfs(k.level)),
    }];
    /* The process the driver runs in, which the survival checks watch (SYS-09): its case, and the name it was
       found by, never a path. */
    NSDictionary *host = [k.be driverHost];
    k.config[@"driver_host"] = host[@"case"];
    k.config[@"driver_host_name"] = host[@"name"];
    BOOL found = ![host[@"case"] isEqual:@"none"];
    [k part:@"SYS-09" name:@"host" status:found ? ANS : FLD
      value:@{ @"host": host[@"case"], @"name": host[@"name"], @"macos": mac[@"macos"] ?: @"" } evidence:nil
      notes:found ? @"" : @"no \"Core Audio Driver (SixtyDevice.driver)\" process: macOS isn't running the driver"];
    /* macOS's question about the microphone, while the tester is at the Mac: the automatic steps next start a stream. */
    kit_microphone(k, @"start");
    [k check:KIT_CHECK_MIXER(k) result:@"pass"
      detail:[NSString stringWithFormat:@"%s, firmware %@", k.model->title, fw]];
}

/* ============================================================================
 * 1. Plugged in, nothing else cabled
 * ============================================================================ */

/* What a tester reads in a check's detail: the model by name, the USB link in words (the numbers stay in the
   results). */
static NSString *status_model(KitRun *k, uint16_t pid) {
    return pid == k.sm->pid ? @(k.model->title) : [NSString stringWithFormat:@"product ID 0x%04x, not the %s's", pid, k.model->title];
}
static NSString *link_words(unsigned link) {
    return link == 2 ? @"high-speed USB" : link == 1 ? @"full-speed USB (too slow for audio)" : link ? [NSString stringWithFormat:@"USB link %u", link] : @"not configured";
}

static void step_status(KitRun *k) {
    RaneStatusPacket st;
    BOOL ok = [k statusNow:&st];
    BOOL pass = ok && st.connected && !st.boot_mode && st.model_pid == k.sm->pid && (st.version_maj || st.version_min) &&
                st.usb_link == 2 && (st.port_a == 1 || st.port_a == 2) && st.sample_rate == 48000;
    [k check:@"status: the model, running firmware, its version, a high-speed link, the USB port"
      result:pass ? @"pass" : @"fail"
      detail:[NSString stringWithFormat:@"%@, firmware %u.%02u, %@, port %@, %u Hz%@", status_model(k, st.model_pid), st.version_maj,
              st.version_min, link_words(st.usb_link), st.port_a == 1 ? @"A" : st.port_a == 2 ? @"B" : @"not known", st.sample_rate,
              st.boot_mode ? @", in its updater" : @""]];
}

/* The registry's view of the mixer (USB-01, USB-02, USB-04, USB-05's link speed). */
static void step_usb_registry(KitRun *k) {
    NSArray *devs = [k.be usbDevices];
    NSDictionary *dev = devs.firstObject ?: @{};
    NSMutableDictionary *props = [dev[@"props"] mutableCopy] ?: [NSMutableDictionary dictionary];
    /* The serial only as "RH.01.00" or "other": never its value. */
    NSString *serial = props[@"kUSBSerialNumberString"] ?: props[@"USB Serial Number"];
    NSString *serialClass = !serial ? @"none" : [serial isEqual:@"RH.01.00"] ? @"RH.01.00" : @"other";
    for (NSString *key in @[ @"kUSBSerialNumberString", @"USB Serial Number", @"iSerialNumber" ]) if (props[key]) props[key] = [key isEqual:@"iSerialNumber"] ? props[key] : serialClass;
    NSMutableDictionary *clean = [dev mutableCopy] ?: [NSMutableDictionary dictionary];
    clean[@"props"] = props;
    NSString *ev = [k writeJSON:clean name:@"captures/usb-registry.json"];

    NSArray *ifs = dev[@"interfaces"] ?: @[];
    NSMutableArray *ifsum = [NSMutableArray array];
    BOOL endpoints = NO;
    for (NSDictionary *i in ifs) {
        NSMutableDictionary *s = [NSMutableDictionary dictionary];
        for (NSString *key in @[ @"bInterfaceNumber", @"bAlternateSetting", @"bInterfaceClass", @"bInterfaceSubClass",
                                 @"bInterfaceProtocol", @"bNumEndpoints", @"kUSBString", @"endpoints" ])
            if (i[key]) s[key] = i[key];
        if ([i[@"endpoints"] count]) endpoints = YES;
        [ifsum addObject:s];
    }
    [k part:@"USB-01" name:@"registry" status:ifs.count ? (endpoints ? ANS : PAR) : FLD
      value:@{ @"interfaces": ifsum } evidence:@[ ev ]
      notes:endpoints ? @"" : @"the registry lists each interface's class and endpoint count, not the endpoints' addresses, sizes or intervals; reading those needs the device opened, which the kit doesn't do"];

    NSString *product = props[@"kUSBProductString"] ?: props[@"USB Product Name"] ?: @"";
    int pid = [props[@"idProduct"] intValue], bcd = [props[@"bcdDevice"] intValue];
    NSDictionary *v2 = @{ @"product": product, @"vendor": props[@"kUSBVendorString"] ?: props[@"USB Vendor Name"] ?: @"",
                          @"serial": serialClass, @"bcdDevice": [NSString stringWithFormat:@"0x%04x", bcd],
                          @"product_id": [NSString stringWithFormat:@"0x%04x", pid], @"model_named_by_tester": @(k.model->title),
                          @"product_as_read": @([product isEqual:@(k.sm->product)]), @"bcd_running": @((BOOL)(bcd == 0x0100)) };
    [k part:@"USB-02" name:@"strings" status:product.length ? ANS : FLD value:v2 evidence:@[ ev ] notes:nil];
    if (k.model->bit == KM62Z)
        [k part:@"USB-04" name:@"identity" status:product.length ? ANS : FLD
          value:@{ @"product_id": v2[@"product_id"], @"product": product, @"bcdDevice": v2[@"bcdDevice"] } evidence:@[ ev ]
          notes:@"the firmware version (0x01) is in config.firmware"];
    id speed = props[@"Device Speed"] ?: props[@"UsbDeviceSpeed"] ?: props[@"kUSBDeviceSpeed"];
    [k part:@"USB-05" name:@"registry_speed" status:speed ? ANS : PAR value:@{ @"registry_speed": speed ?: [NSNull null] }
   evidence:@[ ev ] notes:speed ? @"0 low, 1 full, 2 high, 3 super speed" : @"the registry gave no link speed"];
    /* macOS's counts for the USB ports to the mixer, for USB-06 to compare at the end (step_end_usb). */
    k.scratch[@"usb_ports_start"] = [k.be usbPorts] ?: @"";
}

/* IOServiceNameMatching with the product string, as Serato looks the mixer up (USB-03). */
static void step_name_match(KitRun *k) {
    NSDictionary *m = [k.be nameMatch:@(k.sm->product)];
    BOOL found = [m[@"found"] boolValue];
    BOOL ids = m[@"idVendor"] && m[@"idProduct"];
    [k part:@"USB-03" name:@"name_matching" status:found ? ANS : FLD value:m evidence:nil
      notes:found ? (ids ? @"" : @"the node found has no idVendor/idProduct") : @"no registry entry has the product string as its name"];
    [k check:@"the mixer's registry name is its product string (Serato's lookup)" result:found && ids ? @"pass" : @"fail"
      detail:[NSString stringWithFormat:@"%@", m[@"class"] ?: @"not found"]];
}

/* The read-only queries: what each answers, and how (HID-01, FW-01, FW-02, USB-05, PORT-01, PORT-02). */
static void step_hid_queries(KitRun *k) {
    struct { uint8_t op; const char *name; } q[] = { { 0x01, "version" }, { 0x0a, "usb_state" }, { 0x13, "boot_device" }, { 0x45, "port_status" } };
    NSMutableDictionary *replies = [NSMutableDictionary dictionary];
    BOOL all = YES;
    uint8_t r[4][KIT_REPORT_LEN];
    BOOL ok[4];
    for (int i = 0; i < 4; i++) {
        memset(r[i], 0, KIT_REPORT_LEN);
        ok[i] = [k query:q[i].op reply:r[i]];
        all &= ok[i];
        replies[@(q[i].name)] = @{ @"opcode": [NSString stringWithFormat:@"0x%02x", q[i].op], @"answered": @(ok[i]),
                                   @"reply_opcode": [NSString stringWithFormat:@"0x%02x", r[i][0]], @"reply": hexs(r[i], 16) };
    }
    [k part:@"HID-01" name:@"echo" status:all ? ANS : FLD value:replies evidence:nil
      notes:@"the driver matches each reply to its request by the tag the mixer echoes, so an answered query echoed its opcode and tag"];
    [k part:@"HID-01" name:@"0x4a" status:NAK value:nil evidence:nil notes:NOT_SENT(@"0x4A, the SL 4's rate query,")];
    [k part:@"FW-01" name:@"version" status:ok[0] ? ANS : FLD
      value:@{ @"major": @(r[0][5]), @"minor": @(r[0][6]), @"version": [NSString stringWithFormat:@"%u.%02u", r[0][5], r[0][6]],
               @"build_stamp": [NSString stringWithFormat:@"%02x%02x%02x%02x", r[0][7], r[0][8], r[0][9], r[0][10]],
               @"rane_last": [NSString stringWithFormat:@"%u.%02u", k.sm->fw_maj, k.sm->fw_min] } evidence:nil notes:nil];
    [k part:@"FW-02" name:@"boot_device" status:ok[2] ? ANS : FLD value:@{ @"byte5": @(r[2][5]) } evidence:nil
      notes:ok[2] && r[2][5] == 0 ? @"0 on a running mixer, as expected" : @""];
    [k part:@"USB-05" name:@"0x0a" status:ok[1] ? ANS : FLD value:@{ @"usb_state": @(r[1][5]) } evidence:nil
      notes:@"0 unconfigured, 1 full speed, 2 high speed (compare registry_speed)"];
    NSDictionary *ports = @{ @"this_port_index": @(r[3][5]), @"other_port_byte": @(r[3][6]), @"this_port": r[3][5] ? @"B" : @"A" };
    if (k.model->bit == KM61) [k part:@"PORT-02" name:@"0x45" status:ok[3] ? ANS : FLD value:ports evidence:nil notes:nil];
    else [k part:@"PORT-01" name:@"start_port" status:ok[3] ? ANS : FLD value:ports evidence:nil
           notes:@"the port this Mac is on at the start; the jacks A and B are tried in the replug section"];
    [k check:@"the mixer answers its read-only queries: firmware, USB link, start-up mode, port" result:all ? @"pass" : @"fail"
      detail:[NSString stringWithFormat:@"firmware %u.%02u, %@, %@, port %c", r[0][5], r[0][6], link_words(r[1][5]),
              r[2][5] ? [NSString stringWithFormat:@"start-up mode %u", r[2][5]] : @"starts its firmware (not the updater)", r[3][5] ? 'B' : 'A']];
}

/* Each query's round trip, a hundred times (HID-02). */
static void step_hid_timing(KitRun *k) {
    uint8_t ops[] = { 0x01, 0x0a, 0x13, 0x45 };
    NSMutableDictionary *v = [NSMutableDictionary dictionary];
    double worst = 0;
    int fails = 0;
    for (int i = 0; i < 4; i++) {
        NSMutableArray *ms = [NSMutableArray array];
        for (int n = 0; n < 100; n++) {
            uint8_t r[KIT_REPORT_LEN];
            double t0 = [k.be now];
            if ([k query:ops[i] reply:r]) [ms addObject:@(([k.be now] - t0) * 1000.0)]; else fails++;
        }
        worst = fmax(worst, maxof(ms));
        v[[NSString stringWithFormat:@"0x%02x", ops[i]]] = @{ @"median_ms": num(median(ms)), @"max_ms": num(maxof(ms)), @"answered": @(ms.count) };
    }
    [k part:@"HID-02" name:@"round_trip" status:fails < 400 ? ANS : FLD value:@{ @"queries": v, @"slowest_ms": num(worst), @"unanswered": @(fails) }
   evidence:nil notes:@"through the driver's 'sixh' passthrough, which waits up to 150 ms for each reply"];
}

/* The driver's CoreAudio device (FMT-05's rates). */
static void step_audio_device(KitRun *k) {
    NSDictionary *d = [k.be audioDeviceInfo];
    NSString *ev = [k writeJSON:d name:@"captures/audio-device.json"];
    BOOL rate = [d[@"rate"] doubleValue] == 48000 && [d[@"rates"] isEqual:@[ @48000 ]];
    BOOL chans = [d[@"channels_in"] intValue] == k.sm->nch_in && [d[@"channels_out"] intValue] == k.sm->nch_out;
    [k check:@"the audio device: 48 kHz only" result:rate ? @"pass" : @"fail" detail:[NSString stringWithFormat:@"%@ Hz, lists %@", d[@"rate"], [d[@"rates"] componentsJoinedByString:@", "]]];
    [k check:@"the audio device: the model's channels" result:chans ? @"pass" : @"fail"
      detail:[NSString stringWithFormat:@"%@ in, %@ out", d[@"channels_in"], d[@"channels_out"]]];
    [k part:@"FMT-05" name:@"device_rates" status:d.count ? ANS : FLD value:@{ @"rate": d[@"rate"] ?: [NSNull null], @"rates": d[@"rates"] ?: @[] }
   evidence:@[ ev ] notes:nil];
    [k part:@"FMT-05" name:@"0x4a" status:NAK value:nil evidence:nil notes:NOT_SENT(@"0x4A")];
}

/* ============================================================================
 * 2. MIDI, still no audio cables
 * ============================================================================ */

static void step_midi_device(KitRun *k) {
    NSDictionary *m = [k.be midiInfo];
    NSMutableDictionary *kept = [m mutableCopy];
    [kept removeObjectForKey:@"unique_id"];
    NSString *ev = [k writeJSON:kept name:@"captures/midi-device.json"];
    BOOL found = [m[@"found"] boolValue], online = found && ![m[@"offline"] boolValue];
    /* Rane's name; against a debug driver's simulator, with the MIDI driver's " (SIMULATED)" after it, or
       " (SIMULATED REPLAY)" against a replay. */
    NSString *want = k.replayMixer ? [NSString stringWithFormat:@"%s (SIMULATED REPLAY)", k.sm->midi_name]
                   : k.simulatedMixer ? [NSString stringWithFormat:@"%s (SIMULATED)", k.sm->midi_name] : @(k.sm->midi_name);
    BOOL named = [m[@"name"] isEqual:want] && [m[@"manufacturer"] isEqual:@"Rane"];
    [k check:@"the MIDI device: Rane's name, online" result:found && online && named ? @"pass" : @"fail"
      detail:[NSString stringWithFormat:@"%@ by %@, %@", m[@"name"] ?: @"none", m[@"manufacturer"] ?: @"?", online ? @"online" : @"offline"]];
    [k part:@"SYS-01" name:@"device_online" status:online ? ANS : FLD value:@{ @"online": @(online), @"name": m[@"name"] ?: @"" } evidence:@[ ev ] notes:nil];
    [k part:@"SYS-02" name:@"before" status:found ? ANS : FLD value:@{ @"has_unique_id": @((BOOL)(m[@"unique_id"] != nil)), @"offline": m[@"offline"] ?: [NSNull null] }
   evidence:@[ ev ] notes:@"the unique ID itself isn't kept: only whether it stays the same"];
    k.scratch[@"midi_unique_id"] = m[@"unique_id"] ?: [NSNull null];
}

/* F0 17 04 F7 through 'sixh': the mixer's answer to the 0x41 report, and the state dump (HID-04, START-03,
   MIDI-01's dump). */
static void step_hidi_ack(KitRun *k) {
    NSMutableArray *ms = [NSMutableArray array], *ops = [NSMutableArray array];
    double first = [k.be now];
    for (int i = 0; i < 5; i++) {
        uint8_t r[KIT_REPORT_LEN] = { 0 };
        double t0 = [k.be now];
        BOOL ok = [k hidi:state_request() reply:r];
        if (ok || r[0]) [ms addObject:@(([k.be now] - t0) * 1000.0)];
        [ops addObject:[NSString stringWithFormat:@"0x%02x", r[0]]];
        [k.be sleep:0.6];
    }
    /* The evidence keeps every report; the dump is those with a message in them. */
    NSArray *reps = [k reportsFrom:first to:first + 0.6], *dump = message_reports(reps);
    NSArray *msgs = midi_messages(dump);
    NSString *ev = [k writeText:report_lines(reps, first) name:@"captures/state-dump.txt"];
    [k part:@"HID-04" name:@"answer" status:ms.count ? ANS : FLD
      value:@{ @"reply_opcodes": ops, @"median_ms": num(median(ms)), @"max_ms": num(maxof(ms)) } evidence:nil
      notes:@"0x41 accepted, 0xfe refused, 0x00 no answer within the driver's 150 ms"];
    [k part:@"START-03" name:@"dump_after_0x36" status:dump.count ? ANS : FLD value:@{ @"reports": @(dump.count) } evidence:@[ ev ]
      notes:@"the state dump came in answer to F0 17 04 F7, after the driver's 0x36 at connect"];
    [k part:@"MIDI-01" name:@"state_dump" status:dump.count ? ANS : FLD
      value:@{ @"reports": @(dump.count), @"seconds": num(dump.count ? [[dump.lastObject objectForKey:@"t"] doubleValue] - first : 0),
               @"messages": control_summary(msgs) } evidence:@[ ev ] notes:@"reports with only a beat clock aren't counted"];
    [k check:@"the mixer answers the state request (F0 17 04 F7)" result:dump.count ? @"pass" : @"fail"
      detail:[NSString stringWithFormat:@"%lu reports", (unsigned long)dump.count]];
}

/* Each message of the model's init_midi_string alone, and what follows in 2 s (MIDI-05, PORT-06, HS-05). */
static void step_init_each(KitRun *k) {
    NSMutableArray *v = [NSMutableArray array];
    NSMutableString *lines = [NSMutableString string];
    NSArray *dumpSysex = @[];
    for (NSData *m in init_messages(k.sm)) {
        uint8_t r[KIT_REPORT_LEN] = { 0 };
        double t0 = [k.be now];
        [k hidi:m reply:r];
        [k.be sleep:2.0];
        NSArray *all = [k reportsFrom:t0 to:t0 + 2.0], *reps = message_reports(all);
        NSArray *msgs = midi_messages(reps);
        [v addObject:@{ @"sent": hexd(m), @"reply_opcode": [NSString stringWithFormat:@"0x%02x", r[0]], @"reports": @(reps.count),
                        @"seconds": num(reps.count ? [[reps.lastObject objectForKey:@"t"] doubleValue] - t0 : 0),
                        @"messages": control_summary(msgs) }];
        [lines appendFormat:@"== sent %@ (reply 0x%02x)\n%@\n", hexd(m), r[0], report_lines(all, t0)];
        if ([m isEqual:state_request()]) dumpSysex = sysexes(msgs);
    }
    NSString *ev = [k writeText:lines name:@"captures/init-midi-each.txt"];
    [k part:@"MIDI-05" name:@"each_alone" status:ANS value:v evidence:@[ ev ] notes:@"each message sent alone through 'sixh', in Serato's order; reports with only a beat clock aren't counted"];
    NSMutableArray *sx = [NSMutableArray array];
    for (NSDictionary *s in dumpSysex) {
        NSData *d = s[@"bytes"];
        [sx addObject:@{ @"bytes": hexd(d), @"byte3": d.length > 3 ? @(((const uint8_t *)d.bytes)[3]) : [NSNull null] }];
    }
    if (k.model->bit == KM68)
        [k part:@"PORT-06" name:@"in_state_dump" status:sx.count ? ANS : PAR value:@{ @"sysex": sx, @"start_port": k.config[@"usb_port"] ?: @"" }
       evidence:@[ ev ] notes:sx.count ? @"Serato reads usb_port_active from byte 3" : @"no sysex in the state dump"];
    if (k.model->bit == KM64)
        [k part:@"HS-05" name:@"in_state_dump" status:ANS value:@{ @"sysex_after_state_request": sx } evidence:@[ ev ] notes:nil];
}

/* A sysex cut across two Hidi messages, to the mixer (MIDI-07): not asked. Serato never sends one, and
   what the firmware does with half a sysex is unknown, so the kit sends only whole messages Serato sends
   (docs/COMMUNITY-TESTING.md, section 8). How the mixer itself sends a long sysex is answered from the
   run's reports (end.analysis). */
static void step_split_sysex(KitRun *k) {
    [k part:@"MIDI-07" name:@"split" status:NAK value:nil evidence:nil
      notes:@"not asked: a sysex cut across two Hidi messages is something Serato never sends, and the firmware's handling of half a sysex is unknown"];
}

/* F0 17 04 F7 through CoreMIDI, against 'sixh' (LAT-03, SYS-01). */
static void step_coremidi_latency(KitRun *k) {
    NSMutableArray *viaMidi = [NSMutableArray array], *viaQ = [NSMutableArray array], *direct = [NSMutableArray array];
    for (int i = 0; i < 10; i++) {
        double t0 = [k.be now];
        [k midiSend:state_request()];
        NSDictionary *m = wait_midi(k, t0, 0.5, is_message);
        NSDictionary *q = wait_report(k, t0, 0.01, is_message_report);
        if (m) [viaMidi addObject:@(([m[@"t"] doubleValue] - t0) * 1000.0)];
        if (q) [viaQ addObject:@(([q[@"t"] doubleValue] - t0) * 1000.0)];
        [k.be sleep:0.6];
        uint8_t r[KIT_REPORT_LEN];
        double t1 = [k.be now];
        [k hidi:state_request() reply:r];
        NSDictionary *q2 = wait_report(k, t1, 0.5, is_message_report);
        if (q2) [direct addObject:@(([q2[@"t"] doubleValue] - t1) * 1000.0)];
        [k.be sleep:0.6];
    }
    double a = median(viaMidi), b = median(direct);
    [k part:@"LAT-03" name:@"round_trip" status:viaMidi.count && direct.count ? ANS : FLD
      value:@{ @"coremidi_to_coremidi_median_ms": num(a), @"coremidi_to_coremidi_max_ms": num(maxof(viaMidi)),
               @"coremidi_to_sixq_median_ms": num(median(viaQ)), @"sixh_to_sixq_median_ms": num(b),
               @"midi_driver_path_ms": num(a - b), @"answered": @(viaMidi.count) }
   evidence:@[ [k capture:@"sent.txt"], [k capture:@"coremidi-in.txt"] ] notes:@"from the request sent to the first message of the state dump"];
    [k part:@"SYS-01" name:@"coremidi_round_trip" status:viaMidi.count ? ANS : FLD value:@{ @"answered_of_10": @(viaMidi.count) } evidence:nil
      notes:@"MIDI sent through CoreMIDI, answered through CoreMIDI: the MIDI driver reads 'sixq' and writes 'sixh' inside MIDIServer"];
    [k check:@"MIDI through CoreMIDI, both ways" result:viaMidi.count ? @"pass" : @"fail"
      detail:[NSString stringWithFormat:@"%lu of 10 answered, median %.1f ms", (unsigned long)viaMidi.count, isfinite(a) ? a : 0]];
}

/* The model's Api framework, as Serato loads it, in both architectures (API-02, API-03). */
static void step_api(KitRun *k) {
    NSDictionary *mac = [k.be macInfo];
    NSMutableArray *archs = [NSMutableArray arrayWithObject:mac[@"process_arch"] ?: @"arm64"];
    if ([archs[0] isEqual:@"arm64"] && [mac[@"rosetta"] boolValue]) [archs addObject:@"x86_64"];
    NSMutableDictionary *v = [NSMutableDictionary dictionary];
    BOOL port = YES, hidi = YES;
    for (NSString *a in archs) {
        NSDictionary *p = [k.be apiProbe:k.model arch:a];
        v[a] = p;
        port &= [p[@"port_callback"] boolValue] && [p[@"port_status"] count] == 2;
        hidi &= [p[@"hidimsg_reports"] intValue] > 0;
        [k check:[NSString stringWithFormat:@"%s as Serato loads it (%@)", k.model->api, a]
          result:[p[@"opened"] boolValue] && [p[@"port_callback"] boolValue] ? @"pass" : @"fail"
          detail:p[@"error"] ?: [NSString stringWithFormat:@"port %@, %@ state reports", [p[@"port_status"] componentsJoinedByString:@","], p[@"hidimsg_reports"]]];
    }
    NSString *ev = [k writeJSON:v name:@"captures/api-probe.json"];
    [k part:@"API-02" name:@"port_status_at_open" status:port ? ANS : FLD value:v evidence:@[ ev ]
      notes:@"a new handle's port-status callback at open, and get_usb_port_status at once (x86_64 is the slice Serato loads)"];
    [k part:@"API-02" name:@"driver_timer" status:NAK value:nil evidence:nil notes:NOT_SENT(@"driver_timer's 0x37 challenge")];
    [k part:@"API-03" name:@"get_all_controls" status:hidi ? ANS : FLD value:v evidence:@[ ev ] notes:@"the state dump reaching the hidimsg callback"];
    [k part:@"API-03" name:@"sends" status:NAK value:nil evidence:nil notes:NOT_SENT(@"send_hidimsg's, the note and CC sends' MIDI")];
}

/* The Sixty-Four's handshake: Serato's request format with random challenges; the answers and their times,
   never checked against a key (HS-01, HS-02, HS-03, HS-05). */
static NSDictionary *handshake_once(KitRun *k, NSData *req, double wait) {
    double t0 = [k.be now];
    [k midiSend:req];
    NSDictionary *m = wait_midi(k, t0, wait, ^BOOL(NSData *d) { return d.length && ((const uint8_t *)d.bytes)[0] == 0xF0; });
    NSArray *reps = [k reportsFrom:t0 to:t0 + wait];
    NSMutableDictionary *r = [@{ @"challenge": hexd(req), @"sent_at": num(t0) } mutableCopy];
    if (m) {
        NSData *d = m[@"bytes"];
        const uint8_t *b = d.bytes;
        BOOL nib9 = d.length >= 25, nib10 = d.length >= 26;
        for (size_t i = 9; i < 25 && i < d.length; i++) nib9 &= b[i] <= 0x0F;
        for (size_t i = 10; i < 26 && i < d.length; i++) nib10 &= b[i] <= 0x0F;
        NSUInteger inReports = 0;
        for (NSDictionary *rep in reps) { NSData *h = hidi_of(rep[@"bytes"]); if (h && memchr(h.bytes, 0xF0, h.length)) inReports++; }
        [r addEntriesFromDictionary:@{ @"answer": hexd(d), @"ms": num(([m[@"t"] doubleValue] - t0) * 1000.0), @"length": @(d.length),
                                       @"header": hexs(b, MIN(d.length, (NSUInteger)8)),
                                       @"same_header_as_request": @((BOOL)(d.length >= 8 && !memcmp(b, req.bytes, 8))),
                                       @"nibbles_from_9": @(nib9), @"nibbles_from_10": @(nib10), @"reports_with_sysex": @(inReports) }];
    }
    return r;
}

static void step_handshake(KitRun *k) {
    NSDictionary *a = handshake_once(k, handshake_request(), 5.0);
    [k.be sleep:0.5];
    NSDictionary *b = handshake_once(k, handshake_request(), 5.0);
    BOOL got = a[@"answer"] && b[@"answer"];
    NSString *ev = [k writeJSON:@[ a, b ] name:@"captures/handshake.json"];
    [k part:@"HS-01" name:@"answers" status:a[@"answer"] ? ANS : FLD value:@{ @"answered": @((BOOL)(a[@"answer"] != nil)) } evidence:@[ ev ]
      notes:@"the kit sends Serato's request format with its own random challenge"];
    [k part:@"HS-02" name:@"shape" status:got ? ANS : (a[@"answer"] ? PAR : FLD)
      value:@{ @"first": a, @"second": b, @"different_answers": @((BOOL)(got && ![a[@"answer"] isEqual:b[@"answer"]])) } evidence:@[ ev ]
      notes:@"the kit holds no key and doesn't check the answers: a maintainer checks them offline against the challenges"];
    /* Twenty more, for the time. */
    NSMutableArray *ms = [NSMutableArray array], *runs = [NSMutableArray array];
    for (int i = 0; i < 20; i++) {
        NSDictionary *h = handshake_once(k, handshake_request(), 5.0);
        [runs addObject:h];
        if (h[@"ms"]) [ms addObject:h[@"ms"]];
        [k.be sleep:0.2];
    }
    NSString *ev3 = [k writeJSON:runs name:@"captures/handshake-timing.json"];
    [k part:@"HS-03" name:@"timing" status:ms.count ? ANS : FLD
      value:@{ @"answered_of_20": @(ms.count), @"median_ms": num(median(ms)), @"max_ms": num(maxof(ms)), @"serato_waits_ms": @5000 }
   evidence:@[ ev3 ] notes:@"from the write to the answer, both through CoreMIDI"];
    /* A handshake straight after init_midi_string: is the first sysex back its answer? */
    double t0 = [k.be now];
    [k midiSend:bytes_of(k.sm->init_midi, k.sm->init_midi_len)];
    NSData *req = handshake_request();
    [k midiSend:req];
    NSDictionary *first = wait_midi(k, t0, 5.0, ^BOOL(NSData *d) { return d.length && ((const uint8_t *)d.bytes)[0] == 0xF0; });
    NSData *fb = first[@"bytes"];
    BOOL isAnswer = fb && kit_is_handshake_answer(fb.bytes, fb.length);
    [k part:@"HS-05" name:@"after_init" status:first ? ANS : FLD
      value:@{ @"first_sysex": fb ? hexd(fb) : [NSNull null], @"is_the_answer": @(isAnswer) } evidence:nil
      notes:@"Serato takes the first sysex after its request as the answer"];
    [k check:@"the Sixty-Four answers the handshake request (shape only)" result:got ? @"pass" : @"fail"
      detail:got ? [NSString stringWithFormat:@"%@ ms", a[@"ms"]] : @"no answer within 5 s"];
}

/* ---- The mixer's own account of its settings ---- */

static NSString *simulator_drive(KitRun *k, NSArray<NSArray<NSString *> *> *moves);

/* Each CC's latest value on the mixer's MIDI channel in messages msgs, by its number. */
static NSDictionary<NSNumber *, NSNumber *> *values_in(NSArray<NSDictionary *> *msgs) {
    NSMutableDictionary *v = [NSMutableDictionary dictionary];
    for (NSDictionary *m in msgs) {
        const uint8_t *b = [m[@"bytes"] bytes];
        if ([m[@"bytes"] length] != 3 || b[0] != (0xB0 | (SIMDATA_MIDI_CHANNEL - 1))) continue;
        v[@(b[1])] = @(b[2]);
    }
    return v;
}

/* A setting a step needs: the control's name in the facts ("fader1"), the channel a {ch...} in its prompt means, how it
   should be (below), and what to ask of the tester when the mixer reports it otherwise. */
typedef struct { NSString *ctl; int ch; const char *want, *en, *es; int from; } KitSetting;
/* want: up (a fader at least half way), down (a fader closed), middle (a crossfader or filter away from both ends), some (a
   level off its stop), usb (a selector on the position that plays its own USB pair to this Mac), analogue (on one of its
   inputs), moved (not at `from`).
   A fader sends 0 closed and 127 open: with the selector and the source left alone, Record In carried the leftmost
   channel's source at -12.8 and -14.0 dBFS with CC 83 at 127, and exact zero between them, with it at 0 [measured: #8, a
   Sixty-Four; the others inferred]. What REVERSE does to the value isn't known, so the value is what counts, and a fader's
   prompt allows for REVERSE being on. */
#define FADER_UP(c) { [NSString stringWithFormat:@"fader%d", (c)], (c), "up", \
    "Raise {ch.fader} all the way up{?ch.reverse|. If it is already up, turn {ch.reverse} off}.", \
    "Sube del todo {ch.fader}{?ch.reverse|. Si ya está arriba, desactiva {ch.reverse}}.", 0 }
#define FADER_DOWN(c) { [NSString stringWithFormat:@"fader%d", (c)], (c), "down", \
    "Pull {ch.fader} all the way down{?ch.reverse|. If it is already down, turn {ch.reverse} off}.", \
    "Baja del todo {ch.fader}{?ch.reverse|. Si ya está abajo, desactiva {ch.reverse}}.", 0 }
#define SOURCE_USB(c) { [NSString stringWithFormat:@"input%d", (c)], (c), "usb", \
    "Turn {ch.source} to {ch.source.usb}.", "Gira {ch.source} a {ch.source.usb}.", 0 }
#define SOURCE_ANALOGUE(c) { [NSString stringWithFormat:@"input%d", (c)], (c), "analogue", \
    "Turn {ch.source} to the input the source is on ({ch.source.analogue}).", "Gira {ch.source} a la entrada de la fuente ({ch.source.analogue}).", 0 }

/* What the selector of channel ch sends where it plays its own USB pair to this Mac; -1 not known. */
static int usb_value(KitRun *k, int ch) {
    const SimdataLabel *l = panel_label(k.sm->uid, [NSString stringWithFormat:@"channel%d.source", ch].UTF8String);
    int port = port_of(k);
    if (!l || !l->label || !l->usb[0]) return -1;
    for (NSString *u in [@(l->usb) componentsSeparatedByString:@"|"]) {
        /* "<position>=<pair>:<port>" */
        NSString *end = [u componentsSeparatedByString:@"="].lastObject, *at = [end componentsSeparatedByString:@":"].lastObject;
        if (end.intValue == ch && (!at.length || (port && [at isEqual:port == 1 ? @"A" : @"B"])))
            return panel_sends(l, [u substringToIndex:u.length - end.length - 1].UTF8String);
    }
    return -1;
}
/* What it sends on its analogue inputs, the first and the last; NO if not known. */
static BOOL analogue_values(KitRun *k, int ch, int *lo, int *hi) {
    const SimdataLabel *l = panel_label(k.sm->uid, [NSString stringWithFormat:@"channel%d.source", ch].UTF8String);
    if (!l || !l->label || !l->analogue[0]) return NO;
    NSArray<NSString *> *a = [@(l->analogue) componentsSeparatedByString:@"|"];
    *lo = panel_sends(l, a.firstObject.UTF8String);
    *hi = panel_sends(l, a.lastObject.UTF8String);
    return *lo >= 0 && *hi >= *lo;
}

/* What the mixer reports for a control; -1 if it hasn't, or the model has no such control. */
static int reported(KitRun *k, NSDictionary<NSNumber *, NSNumber *> *v, NSString *ctl) {
    SimdataCtl c;
    if (!simdata_find(k.sm, ctl.UTF8String, &c) || c.c->cls == SIMDATA_BUTTON || !v[@(c.number)]) return -1;
    return v[@(c.number)].intValue;
}
/* Whether the mixer reports the setting otherwise than it should be; never for a control it hasn't reported, nor for a
   selector whose values aren't known. */
static BOOL setting_wrong(KitRun *k, NSDictionary<NSNumber *, NSNumber *> *v, const KitSetting *s) {
    int now = reported(k, v, s->ctl), lo, hi;
    if (now < 0) return NO;
    if (!strcmp(s->want, "up")) return now < 64;
    if (!strcmp(s->want, "down")) return now > 8;
    if (!strcmp(s->want, "middle")) return now < 16 || now > 111;
    if (!strcmp(s->want, "some")) return now < 10;
    if (!strcmp(s->want, "moved")) return now == s->from;
    if (!strcmp(s->want, "usb")) return usb_value(k, s->ch) >= 0 && now != usb_value(k, s->ch);
    return analogue_values(k, s->ch, &lo, &hi) && (now < lo || now > hi);
}

/* Ask the mixer for its state, at time t0, and wait for it to come: up to 1 s, then for the rest of its messages, which
   come over about 40 ms [measured: #8, #12]. */
static void ask_state(KitRun *k, double t0) {
    uint8_t r[KIT_REPORT_LEN];
    [k hidi:state_request() reply:r];
    for (int i = 0; i < 20 && !values_in(midi_messages([k reportsFrom:t0 to:INFINITY])).count; i++) [k.be sleep:0.05];
    [k.be sleep:0.1];
}

/* Before a step that needs settings the mixer reports: ask the mixer for them, and for each that isn't right, in turn, say
   that one and wait until the mixer reports it right (<step>.<control>.<want>). Nothing is asked when all are right, or
   when the mixer doesn't answer. NO if the tester typed x, or didn't do it in time. asked gets each one asked for, with
   the value it was found at. Against a debug driver's simulated mixer the kit moves it itself; a replay's controls can't
   be moved, so nothing is checked. */
static BOOL settle(KitRun *k, NSString *step, const KitSetting *s, int n, NSMutableArray *asked) {
    if (k.replayMixer) return YES;
    double t0 = [k.be now];
    ask_state(k, t0);
    NSDictionary *(^values)(void) = ^NSDictionary * { return values_in(midi_messages([k reportsFrom:t0 to:INFINITY])); };
    /* Each is asked for twice at most, should a control be moved away again. */
    for (int round = 0; round < 2 * n; round++) {
        NSDictionary *v = values();
        int w = 0;
        while (w < n && !setting_wrong(k, v, &s[w])) w++;
        if (w == n) return YES;
        const KitSetting one = s[w];
        const KitSetting *p = &one;
        [asked addObject:@{ @"control": one.ctl, @"found": @(reported(k, v, one.ctl)), @"wanted": @(one.want) }];
        if (k.simulatedMixer) {
            SimdataCtl c;
            int to = !strcmp(one.want, "up") ? 127 : !strcmp(one.want, "middle") ? 64 : !strcmp(one.want, "usb") ? usb_value(k, one.ch) : 0;
            if (simdata_find(k.sm, one.ctl.UTF8String, &c) &&
                simulator_drive(k, @[ @[ c.c->cls == SIMDATA_SWITCH ? @"switch" : @"knob", one.ctl, [NSString stringWithFormat:@"%d", to] ] ])) {
                [k.be sleep:0.2];
                continue;
            }
        }
        /* Asked again every 5 s, in case a move's report was missed. */
        __block double last = [k.be now], right = -1;
        if (![k waitFor:[NSString stringWithFormat:@"%@.%@.%s", step, one.ctl, one.want] en:te(k, one.ch, @(one.en)) es:ts(k, one.ch, @(one.es))
                  until:^BOOL {
                      if ([k.be now] - last > 5) {
                          uint8_t again[KIT_REPORT_LEN];
                          [k hidi:state_request() reply:again];
                          last = [k.be now];
                      }
                      if (setting_wrong(k, values(), p)) right = -1;
                      else if (right < 0) right = [k.be now];
                      return right >= 0 && [k.be now] - right >= KIT_SETTING_HELD;
                  } timeout:KIT_WAIT_PERSON]) return NO;
    }
    return YES;
}

/* The tester moves controls; the kit captures the raw reports and the MIDI the device delivers (MIDI-01,
   MIDI-03, CH-02's input selectors). */
typedef struct { const char *key, *en, *es; } KitControl;

/* The controls that moved in messages msgs, each its status byte and number, and in *last when the last of them sent
   something (-1 if none moved). A button's note counts, and any change of a switch or selector the facts know; another CC
   counts once it has gone KIT_CONTROL_LEAST from end to end of where it has been, before (its value before msgs) included,
   so a knob that only wobbles where it stands never does. */
static NSSet<NSNumber *> *moved_controls(KitRun *k, NSArray<NSDictionary *> *msgs, NSDictionary<NSNumber *, NSNumber *> *before, double *last) {
    NSMutableDictionary<NSNumber *, NSMutableArray<NSNumber *> *> *seen = [NSMutableDictionary dictionary];   /* lowest, highest, last sent */
    for (NSDictionary *m in msgs) {
        const uint8_t *b = [m[@"bytes"] bytes];
        if ([m[@"sysex"] boolValue] || [m[@"realtime"] boolValue] || [m[@"bytes"] length] < 2 || b[0] < 0x80) continue;
        NSNumber *key = @(b[0] << 8 | b[1]);
        int v = [m[@"bytes"] length] > 2 ? b[2] : 0;
        if (!seen[key]) {
            NSNumber *was = b[0] == (0xB0 | (SIMDATA_MIDI_CHANNEL - 1)) ? before[@(b[1])] : nil;
            seen[key] = [@[ was ?: @(v), was ?: @(v), @0 ] mutableCopy];
        }
        NSMutableArray<NSNumber *> *s = seen[key];
        s[0] = @(MIN(s[0].intValue, v));
        s[1] = @(MAX(s[1].intValue, v));
        s[2] = m[@"t"];
    }
    SimdataCtl ctl[64];
    int n = simdata_controls(k.sm, ctl, 64);
    NSMutableSet *out = [NSMutableSet set];
    *last = -1;
    for (NSNumber *key in seen) {
        int least = (key.intValue >> 12) == 0xB ? KIT_CONTROL_LEAST : 0;
        for (int i = 0; i < n; i++)
            if (ctl[i].c->cls == SIMDATA_SWITCH && (ctl[i].status << 8 | ctl[i].number) == key.intValue) least = 1;
        if (seen[key][1].intValue - seen[key][0].intValue < least) continue;
        [out addObject:key];
        *last = fmax(*last, seen[key][2].doubleValue);
    }
    return out;
}

/* Against a debug driver's simulated mixer (not a replay) the kit moves each control itself, with sixtysim's
   commands (docs/SIMULATOR.md): the moves a tester would make, sweeping a knob or fader end to end, pressing a
   button twice. nil for a step it can't act out (the record source, set in a menu the simulator doesn't have). */
static NSArray<NSArray<NSString *> *> *simulator_moves(KitRun *k, NSString *key) {
    NSString *c = [key substringFromIndex:9];
    NSArray *sweep = @[ @"0", @"127", @"64" ];
    NSMutableArray *m = [NSMutableArray array];
    if ([c isEqual:@"crossfader"]) for (NSString *v in @[ @"0", @"127", @"0" ]) [m addObject:@[ @"xfader", v ]];
    else if ([c isEqual:@"fader2"]) for (NSString *v in @[ @"127", @"0" ]) [m addObject:@[ @"fader", @"2", v ]];
    else if ([c isEqual:@"eq1"]) for (NSString *v in sweep) [m addObject:@[ @"knob", @"eq-hi1", v ]];
    else if ([c isEqual:@"filter1"]) for (NSString *v in sweep) [m addObject:@[ @"knob", @"filter1", v ]];
    else if ([c isEqual:@"cue1"]) for (int i = 0; i < 2; i++) [m addObject:@[ @"button", @"cue1" ]];
    else if ([c isEqual:@"fx"]) for (int i = 0; i < 2; i++) [m addObject:@[ @"button", @"fx1" ]];
    else if ([c hasPrefix:@"selector"])
        for (NSString *v in @[ @"127", @"0" ]) [m addObject:@[ @"switch", [NSString stringWithFormat:@"input%d", [c substringFromIndex:8].intValue], v ]];
    else if ([c isEqual:@"flexfx"]) for (int ch = 1; ch <= channels(k); ch++) [m addObject:@[ @"button", [NSString stringWithFormat:@"fx%d", ch] ]];
    else return nil;
    return m;
}

/* The kit acts the moves out on the simulated mixer, instead of a prompt: the sixtysim commands it sent, for the
   step's result line ("xfader 0; xfader 127; xfader 0"); nil if it can't (sixtysim missing or refusing), and the
   prompt is shown as for a mixer. */
static NSString *simulator_drive(KitRun *k, NSArray<NSArray<NSString *> *> *moves) {
    if (!k.simulatedMixer || k.replayMixer || !moves.count) return nil;
    NSMutableArray *said = [NSMutableArray array];
    for (NSArray<NSString *> *args in moves) {
        if (![k.be simulatorMove:args]) return nil;
        [said addObject:[args componentsJoinedByString:@" "]];
        [k.be sleep:0.1];
    }
    return [said componentsJoinedByString:@"; "];
}

/* What a control sent, in one line: each message by its type, number and MIDI channel, with its range and count. */
static NSString *control_line(NSArray *summary) {
    if (!summary.count) return kit_l(@"nothing", @"nada");
    NSMutableArray *out = [NSMutableArray array];
    for (NSDictionary *e in summary) {
        if (!e[@"type"]) { [out addObject:[NSString stringWithFormat:@"%@ x%@", e[@"message"], e[@"count"]]]; continue; }
        NSString *range = [e[@"min"] isEqual:e[@"max"]] ? [e[@"min"] description] : [NSString stringWithFormat:@"%@-%@", e[@"min"], e[@"max"]];
        [out addObject:[NSString stringWithFormat:@"%@ %@ ch %@, %@, x%@", [e[@"type"] isEqual:@"cc"] ? @"CC" : [e[@"type"] isEqual:@"note"] ? @"note" : e[@"message"],
                        e[@"number"], e[@"channel"], range, e[@"count"]]];
    }
    return [out componentsJoinedByString:@"; "];
}

/* One control: the kit waits for one to move (moved_controls), and the step ends once what moved has sent nothing for
   KIT_CONTROL_QUIET s, with nothing to press (docs/TEST-DESIGN.md, goal 2). The kit doesn't wait for a known message:
   finding out which messages each control sends is the point (MIDI-01). What moved is kept as the control's messages (raw),
   even if the wait ran out or the tester typed x after moving it, and what only wobbled beside it (also_sent); nothing
   moved is a skip. untilEnter: a procedure that pauses on its own
   (a menu), which may send nothing at all; it ends when the tester presses Return instead. */
static NSDictionary *capture_control(KitRun *k, NSString *key, NSString *en, NSString *es, BOOL untilEnter) {
    double t0 = [k.be now];
    NSDictionary *before = values_in(midi_messages([k reportsFrom:-INFINITY to:t0]));
    NSString *sent = simulator_drive(k, simulator_moves(k, key));
    if (sent) {
        [k.be sleep:0.5];
        untilEnter = YES;
    } else if (untilEnter) {
        if (![k ask:key en:en es:es kind:KitAskDo]) {
            kit_print("    %s: %s\n", [key substringFromIndex:9].UTF8String, kit_l(@"skipped", @"saltado").UTF8String);
            return nil;
        }
        [k.be sleep:0.3];
    } else {
        [k waitFor:key en:en es:es until:^BOOL {
            double last;
            moved_controls(k, midi_messages([k reportsFrom:t0 to:[k.be now]]), before, &last);
            return last >= 0 && [k.be now] - last >= KIT_CONTROL_QUIET;
        } timeout:KIT_WAIT_PERSON];
    }
    double t1 = [k.be now];
    NSArray *all = [k reportsFrom:t0 to:t1], *reps = message_reports(all);
    NSString *name = [key substringFromIndex:9];
    NSMutableArray *moves = [NSMutableArray array], *rest = [NSMutableArray array];
    double last;
    NSArray *msgs = midi_messages(reps);
    NSSet *moved = moved_controls(k, msgs, before, &last);
    for (NSDictionary *m in msgs) {
        const uint8_t *b = [m[@"bytes"] bytes];
        BOOL own = untilEnter || [m[@"sysex"] boolValue] || ([m[@"bytes"] length] > 1 && [moved containsObject:@(b[0] << 8 | b[1])]);
        [own ? moves : rest addObject:m];
    }
    if (!untilEnter && !moved.count) { kit_print("    %s: %s\n", name.UTF8String, kit_l(@"skipped", @"saltado").UTF8String); return nil; }
    NSArray *midi = [k midiFrom:t0 to:t1];
    NSMutableArray *delivered = [NSMutableArray array];
    for (NSDictionary *m in midi) if (delivered.count < 64) [delivered addObject:hexd(m[@"bytes"])];
    NSArray *raw = control_summary(moves);
    /* The control's result, as it goes: what the kit sent the simulated mixer, if it did, and what came back. */
    kit_print("    %s: %s%s %s\n", name.UTF8String, sent ? [NSString stringWithFormat:kit_l(@"sent %@; ", @"enviado %@; "), sent].UTF8String : "",
               kit_l(@"got", @"recibido").UTF8String, control_line(raw).UTF8String);
    return @{ @"raw": raw, @"also_sent": control_summary(rest), @"raw_reports": @(reps.count), @"coremidi": delivered, @"log": report_lines(all, t0) };
}

static void step_controls(KitRun *k) {
    KitControl c[] = {
        { "midi.ctl.crossfader", "Move {xfader} from one end to the other and back.",
          "Mueve {xfader} de un extremo al otro y vuelve." },
        { "midi.ctl.fader2", "Move {ch2.fader} all the way up and down.",
          "Mueve {ch2.fader} hasta arriba y hasta abajo." },
        { "midi.ctl.eq1", "Turn {ch1.eq_high} from one end to the other, then back to the middle.",
          "Gira {ch1.eq_high} de un extremo al otro y déjalo en el centro." },
        { "midi.ctl.filter1", "Turn {ch1.filter} from one end to the other, then back to the middle.",
          "Gira {ch1.filter} de un extremo al otro y déjalo en el centro." },
        { "midi.ctl.cue1", "Press {ch1.cue} twice.",
          "Pulsa dos veces {ch1.cue}." },
        { "midi.ctl.fx", "Press {ch1.flexfx}, then press it again to put it back as it was.",
          "Pulsa {ch1.flexfx} y púlsalo otra vez para dejarlo como estaba." },
        /* No Sixty has a record source selector on its panel [read: each owner's manual]: the Sixty-Two and Sixty-Four set
           each channel's in a menu (SHIFT and the channel's CUE), the Sixty-One and Sixty-Eight only in Rane's control
           panel, so there it isn't asked. Serato's CC 33 is a message Serato sends the mixer, not a control. */
        { "midi.ctl.recsource", "Change the record source of {ch1} in the mixer's menu, and set it back: {proc.record_source}; then the same again, "
          "back to the record source it had. Press Return.",
          "Cambia la fuente de grabación de {ch1} en el menú del mezclador, y vuelve a dejarla: {proc.record_source}; después lo mismo otra vez, "
          "hasta la fuente de grabación que tenía. Pulsa Retorno." },
    };
    NSMutableDictionary *v = [NSMutableDictionary dictionary];
    NSMutableString *log = [NSMutableString string];
    int done = 0, asked = 0;
    for (size_t i = 0; i < sizeof c / sizeof c[0]; i++) {
        NSString *none = !strcmp(c[i].key, "midi.ctl.recsource") ? kit_none(k.model, @"record_source") : nil;
        if (!none && k.simulatedMixer && !k.replayMixer && !simulator_moves(k, @(c[i].key)))
            none = @"a simulated mixer has no menu to set it in";
        if (none) { v[[@(c[i].key) substringFromIndex:9]] = [@"not asked: " stringByAppendingString:none]; continue; }
        asked++;
        NSDictionary *r = capture_control(k, @(c[i].key), te(k, 1, @(c[i].en)), ts(k, 1, @(c[i].es)), !strcmp(c[i].key, "midi.ctl.recsource"));
        NSString *name = [@(c[i].key) substringFromIndex:9];
        v[name] = r ? [r dictionaryWithValuesForKeys:@[ @"raw", @"also_sent", @"raw_reports", @"coremidi" ]] : @"skipped";
        if (r) { done++; [log appendFormat:@"== %@\n%@\n", name, r[@"log"]]; }
    }
    /* Each channel's input selector, leftmost first (CH-02, MIDI-01). */
    NSMutableDictionary *sel = [NSMutableDictionary dictionary];
    int selDone = 0;
    for (int ch = 1; ch <= channels(k); ch++) {
        NSDictionary *r = capture_control(k, [NSString stringWithFormat:@"midi.ctl.selector%d", ch],
                                          te(k, ch, @"Turn {ch.source} through each of its positions ({ch.source.positions}), then back to where it was."),
                                          ts(k, ch, @"Pasa {ch.source} por cada una de sus posiciones ({ch.source.positions}) y vuelve a dejarlo como estaba."), NO);
        sel[channel_key(ch)] = r ? [r dictionaryWithValuesForKeys:@[ @"raw", @"also_sent", @"raw_reports", @"coremidi" ]] : @"skipped";
        if (r) { selDone++; [log appendFormat:@"== input selector, channel %d from the left\n%@\n", ch, r[@"log"]]; }
    }
    NSString *ev = [k writeText:log name:@"captures/midi-controls.txt"];
    [k part:@"MIDI-01" name:@"controls" status:done == asked ? ANS : done ? PAR : SKP value:v evidence:@[ ev ]
      notes:done == asked ? @"" : @"some controls were skipped"];
    [k part:@"MIDI-01" name:@"input_selectors" status:selDone == channels(k) ? ANS : selDone ? PAR : SKP value:sel evidence:@[ ev ] notes:nil];
    [k part:@"CH-02" name:@"input_selectors" status:selDone == channels(k) ? ANS : selDone ? PAR : SKP value:sel evidence:@[ ev ]
      notes:@"the CC each channel's selector sends, by its place from the left"];
    /* The Sixty-Eight's FLEXFX buttons: the raw channel and note, and what CoreMIDI delivers (MIDI-03). */
    if (k.model->bit == KM68) {
        NSDictionary *r = capture_control(k, @"midi.ctl.flexfx", te(k, 1, @"Press the {q:ch.flexfx} button of each channel in turn, from the left, once each."),
                                          ts(k, 1, @"Pulsa el botón {q:ch.flexfx} de cada canal por turno, desde la izquierda, una vez cada uno."), NO);
        if (r) [log appendFormat:@"== FLEXFX buttons\n%@\n", r[@"log"]];
        [k writeText:log name:@"captures/midi-controls.txt"];
        [k part:@"MIDI-03" name:@"flexfx" status:r ? ANS : SKP value:r ? [r dictionaryWithValuesForKeys:@[ @"raw", @"coremidi" ]] : nil
       evidence:@[ ev ] notes:@"raw: as the mixer sent them ('sixq'); coremidi: as the MIDI device delivered them, after the channel setting"];
    }
}

/* The labels the kit names that no drawing of Rane's shows (the front panels: docs/OPEN-QUESTIONS.md, PANEL): the
   prompts give each as the manual names it, "(labelled 'PHONES'?)", and here the tester reads each off the mixer.
   Not on the Sixty-Four and Sixty-Two, whose labels testers have read [measured: #8, #12]. */
static void step_panel_labels(KitRun *k) {
    NSMutableDictionary<NSString *, NSMutableDictionary *> *byQ = [NSMutableDictionary dictionary];
    for (NSDictionary *u in kit_unconfirmed(k.model)) {
        NSString *a = ask_t(k, [@"panel." stringByAppendingString:u[@"id"]], 0,
                            [NSString stringWithFormat:@"What is printed on the mixer for {%@}? Type it exactly as printed, or \"none\" if nothing is.", u[@"id"]],
                            [NSString stringWithFormat:@"¿Qué hay impreso en el mezclador para {%@}? Escríbelo tal como está impreso, o \"none\" si no hay nada.", u[@"id"]],
                            KitAskText);
        for (NSString *q in [u[@"ids"] componentsSeparatedByString:@", "]) {
            NSMutableDictionary *v = byQ[q] ?: (byQ[q] = [NSMutableDictionary dictionary]);
            v[u[@"id"]] = @{ @"read": a ?: @"skipped", @"manual_name": u[@"guess"], @"evidence": [NSString stringWithFormat:@"[%@: %@]", u[@"tag"], u[@"source"]] };
        }
    }
    for (NSString *q in byQ) {
        NSUInteger read = [[byQ[q] allValues] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"read != 'skipped'"]].count;
        [k part:q name:@"labels" status:read == byQ[q].count ? ANS : read ? PAR : SKP value:byQ[q] evidence:nil
          notes:@"what the tester read on the mixer, beside the manual's own name for it; a reading goes into tools/sim/simdata.json's panel, tagged measured"];
    }
}

/* ============================================================================
 * 3. Audio out
 * ============================================================================ */

static void step_out_pairs(KitRun *k) {
    if (!ask_t(k, @"out.setup", 1, @"Set each channel to play from this Mac, and keep every fader down: {each.source.usb}. Press Return.",
               @"Pon cada canal a tocar desde este Mac, y deja todos los faders abajo: {each.source.usb}. Pulsa Retorno.", KitAskDo)) {
        [k part:@"CH-01" name:@"pairs" status:SKP value:nil evidence:nil notes:@"the tester couldn't set the channels to play from the Mac"];
        [k part:@"CH-02" name:@"deck_places" status:SKP value:nil evidence:nil notes:nil];
        return;
    }
    /* Each selector on the position asked for, as the mixer reports it; with x, the meters still say. */
    KitSetting need[4];
    int nneed = channels(k);
    for (int c = 0; c < nneed; c++) need[c] = (KitSetting)SOURCE_USB(c + 1);
    settle(k, @"out.setup", need, nneed, nil);
    NSMutableDictionary *v = [NSMutableDictionary dictionary], *places = [NSMutableDictionary dictionary];
    NSMutableArray *evs = [NSMutableArray array];
    int npairs = k.sm->nch_out / 2;
    /* A pair's tone, and where the tester sees it; asked again, its first answer is kept beside the new one. */
    void (^pair)(int) = ^(int p) {
        NSString *pn = pair_name(k.sm->out_names, p);
        NSDictionary *was = v[pn];
        KitAudioSpec *spec = [KitAudioSpec new];
        spec.generator = tone(3u << (2 * p), 440.0, k.level);
        spec.maxSeconds = 600;
        NSString *err = [k audioStart:spec];
        if (err) { if (!was) v[pn] = @{ @"error": err }; return; }
        NSString *ans = ask_t(k, [NSString stringWithFormat:was ? @"out.pair%d.again" : @"out.pair%d", p + 1], 1,
                              [NSString stringWithFormat:@"A quiet tone is playing on the Mac's USB output channels %d-%d. Which of the mixer's channels "
                               "shows it on its meter? Type its place from the left and its label as printed on the mixer (for {ch1.place}: 1 {ch1.label}), "
                               "\"main\" if only the main meter shows it, or \"none\".", 2 * p + 1, 2 * p + 2],
                              [NSString stringWithFormat:@"Suena un tono suave en los canales de salida USB %d-%d del Mac. ¿Qué medidor de canal se mueve? "
                               "Escribe su posición desde la izquierda y su etiqueta tal como está impresa en el mezclador (para {ch1.place}: 1 {ch1.label}), "
                               "\"main\" si solo se mueve el medidor principal, o \"none\".", 2 * p + 1, 2 * p + 2], KitAskText);
        KitCapture *cap = [k.be audioStop];
        note_capture(cap);
        if (was && !ans) return;
        size_t a = cap.frames > 24000 ? cap.frames - 24000 : 0;
        NSString *wav = [k writeWav:cap from:a frames:12000 name:[NSString stringWithFormat:@"out-pair%d.wav", p + 1]];
        if (wav && ![evs containsObject:wav]) [evs addObject:wav];
        NSScanner *sc = ans ? [NSScanner scannerWithString:ans] : nil;
        NSInteger place = 0;
        BOOL hasPlace = sc && [sc scanInteger:&place];
        /* The inputs that carried the tone, from the capture; macOS refusing the microphone makes it silence. */
        NSString *refused = kit_mic_refused(k);
        NSMutableDictionary *now = [@{ @"answer": ans ?: [NSNull null], @"place_from_left": hasPlace ? @(place) : [NSNull null],
                                       @"inputs_with_signal": refused ? (id)refused : cap ? pairs_with_signal(k, cap, a, cap.frames) : @[] } mutableCopy];
        if (was) now[@"first_answer"] = was[@"first_answer"] ?: was[@"answer"] ?: [NSNull null];
        v[pn] = now;
        if ([pn hasPrefix:@"Deck "] && ans) places[pn] = hasPlace ? @(place) : ans;
    };
    for (int p = 0; p < npairs; p++) pair(p);
    /* The answers, to put right before the step ends: a tester sees where to look only once a pair has shown there. */
    for (int round = 1; round <= npairs; round++) {
        NSMutableArray *said = [NSMutableArray array];
        for (int p = 0; p < npairs; p++) {
            id ans = v[pair_name(k.sm->out_names, p)][@"answer"];
            if (ans && ans != [NSNull null]) [said addObject:[NSString stringWithFormat:@"%d-%d: \"%@\"", 2 * p + 1, 2 * p + 2, ans]];
        }
        if (!said.count) break;
        NSString *list = [said componentsJoinedByString:@"; "];
        NSString *a = [k ask:round == 1 ? @"out.pairs.check" : [NSString stringWithFormat:@"out.pairs.check%d", round]
                          en:[NSString stringWithFormat:@"Your answers: %@. To hear a pair again and change its answer, type its first channel (1, 3, 5...). If they are right, type ok.", list]
                          es:[NSString stringWithFormat:@"Tus respuestas: %@. Para volver a oír un par y cambiar su respuesta, escribe su primer canal (1, 3, 5...). Si son correctas, escribe ok.", list]
                        kind:KitAskText];
        int ch = a.intValue;
        if (ch < 1 || ch > 2 * npairs) break;
        pair((ch - 1) / 2);
    }
    int answered = 0;
    for (NSString *pn in v) answered += v[pn][@"answer"] && v[pn][@"answer"] != [NSNull null];
    [k part:@"CH-01" name:@"pairs" status:answered == npairs ? ANS : answered ? PAR : SKP value:v evidence:evs
      notes:@"the tester's answer for each output pair, and which inputs carried the tone meanwhile"];
    [k part:@"CH-02" name:@"deck_places" status:places.count ? ANS : SKP value:places evidence:evs
      notes:@"with each channel's selector on the position the panel data gives for its own pair (out.setup), Deck n Out should show on the nth channel from the left [read: Rane's owner's manuals; docs/SIXTY-MIXERS.md, 'Which channel each USB pair reaches']"];
}

static void step_aux_insert(KitRun *k) {
    /* The USB aux (Serato's "Aux Out", USB playback 5-6), on the Sixty-One and Sixty-Two. */
    int aux = find_channel(k.sm->out_names, k.sm->nch_out, "Aux Out L");
    if (aux >= 0) {
        KitAudioSpec *spec = [KitAudioSpec new];
        spec.generator = tone(3u << aux, 440.0, k.level);
        spec.maxSeconds = 600;
        NSString *ans = nil;
        /* With the level at 0 there is nothing to see or hear: where the mixer reports it, it is up first. */
        const KitSetting up = { @"aux", 1, "some", "Turn {aux.level} up a little.", "Sube un poco {aux.level}.", 0 };
        BOOL level_up = YES;
        if (![k audioStart:spec]) {
            level_up = settle(k, @"out.aux", &up, 1, nil);
            if (level_up)
                ans = ask_t(k, @"out.aux", 1, @"A quiet tone is playing on the Mac's USB output channels 5-6. With {aux.level} up a little, where is the tone "
                            "seen or heard (a channel's meter, the main meter, headphones in {front.phones_jacks}, an output)? Type it, or \"none\".",
                            @"Suena un tono suave en los canales de salida USB 5-6 del Mac. Con {aux.level} un poco arriba, ¿dónde se ve o se oye el tono "
                            "(el medidor de un canal, el medidor principal, unos auriculares en {front.phones_jacks}, una salida)? Escríbelo, o \"none\".", KitAskText);
            note_capture([k.be audioStop]);
        }
        [k part:@"CH-05" name:@"aux" status:ans ? ANS : SKP value:@{ @"answer": ans ?: [NSNull null] } evidence:nil
          notes:level_up ? nil : @"the USB AUX level wasn't turned up, so there was nothing to see or hear"];
    }
    /* The USB insert is the FlexFX bus's, not a channel's [read: each owner's manual's FlexFX pages]: the leftmost
       channel goes onto the bus with its FLEXFX button, then the insert button and, where the model has one, the
       FlexFX section's ON (the panel's usb_insert procedure). The kit plays to the insert's return (Serato's "USB
       Insert Out") and records its send ("USB Insert In"). */
    int io = find_channel(k.sm->out_names, k.sm->nch_out, "USB Insert Out L"), ii = find_channel(k.sm->in_names, k.sm->nch_in, "USB Insert In L");
    if (!ask_t(k, @"out.insert", 1, @"Put {ch1} on the FlexFX bus and turn on the bus's USB insert: {proc.usb_insert}. Press Return.",
               @"Pon {ch1} en el bus FlexFX y activa el USB insert del bus: {proc.usb_insert}. Pulsa Retorno.", KitAskDo)) {
        [k part:@"CH-05" name:@"insert" status:SKP value:nil evidence:nil notes:nil];
        return;
    }
    /* The tone plays until the tester has answered. */
    KitAudioSpec *spec = [KitAudioSpec new];
    spec.generator = tone(3u << io, 440.0, k.level);
    spec.maxSeconds = 600;
    NSString *err = [k audioStart:spec], *ans = nil;
    KitCapture *cap = nil;
    if (!err) {
        [k.be sleep:1.0];
        ans = ask_t(k, @"out.insert.heard", 1,
                    [NSString stringWithFormat:@"A quiet tone is playing on the Mac's USB output channels %d-%d (the USB insert's return). Where is it "
                     "seen or heard (a channel's meter, the main meter, headphones in {front.phones_jacks} with {phones.level} up a little)? Type it, or \"none\".", io + 1, io + 2],
                    [NSString stringWithFormat:@"Suena un tono suave en los canales de salida USB %d-%d del Mac (el retorno del USB insert). ¿Dónde se ve "
                     "o se oye (el medidor de un canal, el medidor principal, unos auriculares en {front.phones_jacks} con {phones.level} un poco arriba)? Escríbelo, o \"none\".", io + 1, io + 2],
                    KitAskText);
        cap = [k.be audioStop];
    }
    ask_t(k, @"out.insert.off", 1, @"Turn the USB insert off again: {proc.usb_insert_off}. Press Return.",
          @"Desactiva otra vez el USB insert: {proc.usb_insert_off}. Pulsa Retorno.", KitAskDo);
    if (cap) note_capture(cap);
    double pk = 0;
    size_t from = cap.frames > 24000 ? cap.frames - 24000 : 0;
    if (cap) level(cap, (UInt32)ii, from, cap.frames, &pk, NULL);
    NSString *wav = cap ? [k writeWav:cap from:from frames:12000 name:@"insert.wav"] : nil;
    /* The insert's send, from the capture; macOS refusing the microphone makes it silence, so only the tester's answer is kept. */
    NSString *refused = kit_mic_refused(k);
    NSArray *heard = refused || !cap ? @[] : pairs_with_signal(k, cap, from, cap.frames);
    /* With no answer and the tone on no input, nothing says whether the insert works. */
    BOOL nothing = cap && !ans && !heard.count;
    [k part:@"CH-05" name:@"insert" status:!cap ? FLD : nothing ? PAR : ANS
      value:@{ @"insert_in_peak_dbfs": refused ? (id)refused : num(dbfs(pk)), @"played_dbfs": num(dbfs(k.level)), @"answer": ans ?: [NSNull null],
               @"inputs_with_signal": refused ? (id)refused : heard }
   evidence:wav ? @[ wav ] : @[] notes:err ?: nothing ? @"no answer, and no input carried the tone: whether the insert works isn't known" : @"the FlexFX bus's USB insert, with the leftmost channel on the bus: the tone played to its return, its send recorded"];
}

/* ============================================================================
 * 4. Audio in
 * ============================================================================ */

/* Recorded while the tester does what the prompt asks, then puts right any of settings s the mixer reports otherwise, and
   for 1 s after; nil if they can't. The levels are taken from the end, once everything is set. */
static KitCapture *record_while(KitRun *k, NSString *key, NSString *en, NSString *es, const KitSetting *s, int n) {
    KitAudioSpec *spec = [KitAudioSpec new];
    spec.maxSeconds = 900;
    if ([k audioStart:spec]) return nil;
    BOOL ok = [k ask:key en:en es:es kind:KitAskDo] != nil && settle(k, key, s, n, nil);
    [k.be sleep:1.0];
    KitCapture *cap = [k.be audioStop];
    note_capture(cap);
    return ok ? cap : nil;
}

/* The same, where a source has to be playing: if no input peaked at floor dBFS or more in the last second, the tester is
   asked once more (againEn, againEs; <key>.again). *heard says whether one did; nil as for record_while. */
static KitCapture *record_source(KitRun *k, NSString *key, NSString *en, NSString *es, NSString *againEn, NSString *againEs,
                                 const KitSetting *s, int n, double floor, BOOL *heard) {
    KitCapture *got = nil;
    *heard = NO;
    for (int attempt = 0; attempt < 2 && !*heard; attempt++) {
        KitCapture *cap = attempt ? record_while(k, [key stringByAppendingString:@".again"], againEn, againEs, s, n) : record_while(k, key, en, es, s, n);
        if (!cap) return got;
        got = cap;
        /* macOS refusing the microphone is silence too, and nothing the tester can put right at the mixer. */
        if (kit_mic_refused(k)) return got;
        for (UInt32 ch = 0; ch < cap.nch; ch++) {
            double p;
            level(cap, ch, cap.frames > 48000 ? cap.frames - 48000 : 0, cap.frames, &p, NULL);
            *heard |= dbfs(p) >= floor;
        }
    }
    return got;
}
#define NO_SOURCE_EN "The kit heard no source on the Mac's USB inputs. Check that it is playing into an input of {ch}, with {ch.source} on that " \
    "input ({ch.source.analogue}). Press Return while it plays."
#define NO_SOURCE_ES "El kit no ha oído ninguna fuente en las entradas USB del Mac. Comprueba que suena en una entrada de {ch}, con {ch.source} en " \
    "esa entrada ({ch.source.analogue}). Pulsa Retorno mientras suena."

static void step_in_channels(KitRun *k) {
    NSMutableDictionary *v = [NSMutableDictionary dictionary];
    NSMutableArray *evs = [NSMutableArray array];
    int done = 0;
    for (int s = 1; s <= channels(k); s++) {
        const KitSetting input = SOURCE_ANALOGUE(s);
        BOOL heard;
        KitCapture *cap = record_source(k, [NSString stringWithFormat:@"in.channel%d", s],
            te(k, s, @"Play something (a turntable, a CD player, a phone) into an input of {ch}, with {ch.source} on that input "
               "({ch.source.analogue}). Press Return while it plays."),
            ts(k, s, @"Reproduce algo (un plato, un CD, un móvil) en una entrada de {ch}, con {ch.source} en esa entrada "
               "({ch.source.analogue}). Pulsa Retorno mientras suena."),
            te(k, s, @NO_SOURCE_EN), ts(k, s, @NO_SOURCE_ES), &input, 1, KIT_SOURCE_DBFS, &heard);
        if (!cap) { v[channel_key(s)] = @"skipped"; continue; }
        size_t a = cap.frames > 48000 ? cap.frames - 48000 : 0;
        NSString *wav = [k writeWav:cap from:a frames:12000 name:[NSString stringWithFormat:@"in-channel%d.wav", s]];
        if (wav) [evs addObject:wav];
        v[channel_key(s)] = @{ @"source_heard": @(heard), @"inputs_with_signal": heard ? pairs_with_signal(k, cap, a, cap.frames) : @[],
                               @"levels_dbfs": input_levels(k, cap, a, cap.frames) };
        done += heard;
    }
    [k ask:@"in.stop" en:@"Stop the source. Press Return." es:@"Para la fuente. Pulsa Retorno." kind:KitAskDo];
    [k part:@"CH-03" name:@"sources" status:done == channels(k) ? ANS : done ? PAR : SKP value:v evidence:evs
      notes:done == channels(k) ? @"which input pairs carried a source played into each channel, by its place from the left"
                                : @"which input pairs carried a source played into each channel, by its place from the left; a channel skipped, or with no source heard, answers nothing"];
}

static void step_in_settings(KitRun *k) {
    KitControl moves[] = {
        { "in.set.base", "Play a source into an input of {ch}, with {ch.source} on it ({ch.source.analogue}), {ch.fader} all the way up, "
          "and its {q:ch.eq_high}, {q:ch.eq_mid} and {q:ch.eq_low} knobs centred. Press Return while it plays.",
          "Reproduce una fuente en una entrada de {ch}, con {ch.source} en ella ({ch.source.analogue}), {ch.fader} arriba del todo, "
          "y sus mandos {q:ch.eq_high}, {q:ch.eq_mid} y {q:ch.eq_low} centrados. Pulsa Retorno mientras suena." },
        { "in.set.fader", "Pull {ch.fader} all the way down. Press Return.", "Baja del todo {ch.fader}. Pulsa Retorno." },
        { "in.set.eq", "Put {ch.fader} back up, then turn its {q:ch.eq_low} knob all the way down. Press Return.",
          "Vuelve a subir {ch.fader} y gira su mando {q:ch.eq_low} al mínimo. Pulsa Retorno." },
        { "in.set.selector", "Centre {q:ch.eq_low} again, then turn {ch.source} to another position. Press Return.",
          "Centra otra vez {q:ch.eq_low} y gira {ch.source} a otra posición. Pulsa Retorno." },
        /* The record source, where the panel sets it (the Sixty-Two's and Sixty-Four's menu; see step_controls). */
        { "in.set.record", "Turn {ch.source} back to its input ({ch.source.analogue}); then change the record source of {ch}: {proc.record_source}. Press Return.",
          "Vuelve a poner {ch.source} en su entrada ({ch.source.analogue}); después cambia la fuente de grabación de {ch}: {proc.record_source}. Pulsa Retorno." },
    };
    NSMutableDictionary *v = [NSMutableDictionary dictionary];
    NSString *none = kit_none(k.model, @"record_source");
    int done = 0, n = sizeof moves / sizeof moves[0] - (none ? 1 : 0);
    if (none) v[@"record"] = [@"not asked: " stringByAppendingString:none];
    /* What each move leaves, as the mixer reports it: the selector on the source's input and the fader as asked; then the
       selector anywhere but where it was. */
    const KitSetting input = SOURCE_ANALOGUE(1), up = FADER_UP(1), down = FADER_DOWN(1);
    KitSetting other = { @"input1", 1, "moved", "Turn {ch.source} to another position.", "Gira {ch.source} a otra posición.", -1 };
    for (int i = 0; i < n; i++) {
        NSString *name = [@(moves[i].key) substringFromIndex:7];
        const KitSetting need[2] = { [name isEqual:@"selector"] ? other : input, [name isEqual:@"fader"] ? down : up };
        KitCapture *cap;
        if (!i) {
            BOOL heard;
            cap = record_source(k, @(moves[i].key), te(k, 1, @(moves[i].en)), ts(k, 1, @(moves[i].es)), te(k, 1, @NO_SOURCE_EN), ts(k, 1, @NO_SOURCE_ES),
                                need, 2, KIT_SOURCE_DBFS, &heard);
            /* With no source there is nothing for the moves to change. */
            if (!heard) {
                if (cap) v[name] = input_levels(k, cap, cap.frames > 48000 ? cap.frames - 48000 : 0, cap.frames);
                [k part:@"CH-04" name:@"moves" status:SKP value:v evidence:nil
                  notes:cap ? @"no source was heard on the USB inputs, so moving the controls would show nothing" : @"the tester couldn't play a source"];
                return;
            }
            other.from = reported(k, values_in(midi_messages([k reportsFrom:-INFINITY to:INFINITY])), @"input1");
        } else cap = record_while(k, @(moves[i].key), te(k, 1, @(moves[i].en)), ts(k, 1, @(moves[i].es)), need, 2);
        if (!cap) { v[name] = @"skipped"; continue; }
        size_t a = cap.frames > 48000 ? cap.frames - 48000 : 0;
        v[name] = input_levels(k, cap, a, cap.frames);
        done++;
    }
    if (none) ask_t(k, @"in.set.done", 1, @"Turn {ch.source} back to its input ({ch.source.analogue}), and stop the source. Press Return.",
                    @"Vuelve a poner {ch.source} en su entrada ({ch.source.analogue}), y para la fuente. Pulsa Retorno.", KitAskDo);
    else ask_t(k, @"in.set.done", 1, @"Set the record source of {ch} back as it was, the same way: {proc.record_source}. Then stop the source. Press Return.",
               @"Vuelve a dejar la fuente de grabación de {ch} como estaba, de la misma manera: {proc.record_source}. Después para la fuente. Pulsa Retorno.", KitAskDo);
    [k part:@"CH-04" name:@"moves" status:done == n ? ANS : done ? PAR : SKP value:v evidence:nil
      notes:none ? @"each input's peak (dBFS) after each move, in order: base, fader down, low EQ down, selector moved; the record source not asked: only Rane's control panel sets it on this model"
                 : @"each input's peak (dBFS) after each move, in order: base, fader down, low EQ down, selector moved, the channel's record source changed in the mixer's menu"];
}

static void step_clip(KitRun *k) {
    double before = g_peak_all;
    long over = g_over_one;
    g_peak_all = 0; g_over_one = 0;
    /* No Sixty has a clip lamp: the top lamp of the channel's meter is red [read: each owner's manual's drawing]. */
    const KitSetting input = SOURCE_ANALOGUE(1);
    BOOL loud;
    KitCapture *cap = record_source(k, @"in.clip",
        te(k, 1, @"Keep {main.level} and {phones.level} down. Play a loud source into {ch1} and turn its {q:ch.level} knob up until the top "
           "lamp of its meter (the red one) lights. Press Return while it does."),
        ts(k, 1, @"Deja {main.level} y {phones.level} abajo. Reproduce una fuente fuerte en {ch1} y sube su mando {q:ch.level} hasta que se "
           "encienda el piloto de arriba de su medidor (el rojo). Pulsa Retorno mientras lo hace."),
        te(k, 1, @"The kit heard no loud source on the Mac's USB inputs. Check that it is playing into {ch1}, with {ch.source} on its input "
           "({ch.source.analogue}), and turn {q:ch.level} up until the red lamp lights. Press Return while it does."),
        ts(k, 1, @"El kit no ha oído ninguna fuente fuerte en las entradas USB del Mac. Comprueba que suena en {ch1}, con {ch.source} en su entrada "
           "({ch.source.analogue}), y sube {q:ch.level} hasta que se encienda el piloto rojo. Pulsa Retorno mientras lo hace."),
        &input, 1, KIT_LOUD_DBFS, &loud);
    ask_t(k, @"in.clip.done", 1, @"Turn {q:ch.level} back down and stop the source. Press Return.", @"Baja otra vez {q:ch.level} y para la fuente. Pulsa Retorno.", KitAskDo);
    NSString *wav = cap ? [k writeWav:cap from:cap.frames > 24000 ? cap.frames - 24000 : 0 frames:12000 name:@"clip.wav"] : nil;
    [k part:@"FMT-02" name:@"clip" status:loud ? ANS : SKP
      value:cap ? @{ @"peak": num(g_peak_all), @"peak_dbfs": num(dbfs(g_peak_all)), @"samples_beyond_1": @(g_over_one) } : nil
   evidence:wav ? @[ wav ] : @[] notes:cap && !loud ? @"no loud source was heard on the USB inputs, so the channel wasn't clipping"
                                                    : @"the captured peak with the channel clipping: beyond 1.0 means the mixer sends samples past full scale"];
    g_peak_all = fmax(before, g_peak_all);
    g_over_one += over;
}

/* ============================================================================
 * 5. The loopback through the mixer
 * ============================================================================ */

/* What the loopback's tone needs of what the mixer reports: the channel's selector and fader; the crossfader away from the
   end that cuts the channel, where no switch takes it out of the channel's path (the Sixty-One and Sixty-Two); the filter
   away from its ends; and no other channel in the mix. How many. */
#define KIT_LOOP_NEEDS 8
static int loop_needs(KitRun *k, KitSetting need[KIT_LOOP_NEEDS]) {
    int nneed = 0, nch = channels(k);
    need[nneed++] = (KitSetting)SOURCE_USB(1);
    need[nneed++] = (KitSetting)FADER_UP(1);
    if (!kit_has_control(k.model, @"channel1.xfader_assign"))
        need[nneed++] = (KitSetting){ @"xfader", 1, "middle", "Move {xfader} to the middle.", "Pon {xfader} en el centro.", 0 };
    need[nneed++] = (KitSetting){ @"filter1", 1, "middle", "Centre {ch.filter}.", "Centra {ch.filter}.", 0 };
    for (int c = 2; c <= nch; c++) need[nneed++] = (KitSetting)FADER_DOWN(c);
    return nneed;
}

/* For hwtest (sixtykit --check-loopback): the first of them the mixer reports wrong, "<what is wrong>|<what to do>", in
   English, as hwtest speaks; nil when all are right, or the mixer doesn't say. Asks nobody. */
NSString *kit_loopback_wrong(KitRun *k) {
    KitSetting need[KIT_LOOP_NEEDS];
    int n = loop_needs(k, need);
    double t0 = [k.be now];
    ask_state(k, t0);
    NSDictionary *v = values_in(midi_messages([k reportsFrom:t0 to:INFINITY]));
    for (int i = 0; i < n; i++) {
        if (!setting_wrong(k, v, &need[i])) continue;
        NSString *what = !strcmp(need[i].want, "up") ? @"{ch.fader} is down" : !strcmp(need[i].want, "down") ? @"{ch.fader} is up"
                       : !strcmp(need[i].want, "usb") ? @"{ch.source} isn't on {ch.source.usb}"
                       : [need[i].ctl isEqual:@"xfader"] ? @"{xfader} is at one end" : @"{ch.filter} is at one end";
        return [NSString stringWithFormat:@"%@|%@", te(k, need[i].ch, what), te(k, need[i].ch, @(need[i].en))];
    }
    return nil;
}

static void step_loop_setup(KitRun *k) {
    int lo = loop_out(k), li = loop_in(k);
    BOOL driven = NO, settled = YES;
    KitSetting need[KIT_LOOP_NEEDS];
    int nneed = loop_needs(k, need);
    NSMutableArray *asked = [NSMutableArray array];
    for (int attempt = 0; attempt < 2; attempt++) {
        /* Against the driver's simulator the kit opens the loopback itself, and there is no one to ask to check it. */
        if (!attempt) {
            NSString *sent = simulator_drive(k, @[ @[ @"fader", @"1", @"127" ] ]);
            if ((driven = sent != nil)) kit_print("    %s\n", [NSString stringWithFormat:kit_l(@"sent %@: the simulated leftmost fader up", @"enviado %@: el fader de la izquierda simulado arriba"), sent].UTF8String);
        }
        else if (driven) break;
        NSString *a = driven ? @""
            : k.simulatedMixer && !attempt
            /* The simulated mixer's loopback runs through the leftmost channel's fader, which starts down
               (tools/sim/simdata.json, loop_route): the one thing to set, with sixtysim. */
            ? [k ask:@"loop.setup" en:@"Simulated mixer: in the second Terminal, type `sixtysim fader 1 127` (its leftmost fader up; nothing else to set). Press Return."
                  es:@"Mezclador simulado: en la segunda Terminal, escribe `sixtysim fader 1 127` (su fader de la izquierda arriba; nada más que ajustar). Pulsa Retorno."
                kind:KitAskDo]
            : attempt
            ? ask_t(k, @"loop.setup.again", 1, @"The kit's tone didn't come back to the Mac through the mixer. Check that {ch1.source} is on {ch1.source.usb}; {ch1.fader} up; its "
                    "{q:ch.eq_high}, {q:ch.eq_mid}, {q:ch.eq_low} and {q:ch.filter} knobs centred; its {q:ch.flexfx} button off; {proc.through}. Then press "
                    "Return to try again.",
                    @"El tono del kit no ha vuelto al Mac a través del mezclador. Comprueba que {ch1.source} está en {ch1.source.usb}; {ch1.fader} arriba; sus "
                    "mandos {q:ch.eq_high}, {q:ch.eq_mid}, {q:ch.eq_low} y {q:ch.filter} centrados; su botón {q:ch.flexfx} apagado; {proc.through}. Después "
                    "pulsa Retorno para probar otra vez.", KitAskDo)
            : ask_t(k, @"loop.setup", 1, @"Set up the loopback: {ch1.source} on {ch1.source.usb}; {ch1.fader} all the way up; its {q:ch.eq_high}, "
                    "{q:ch.eq_mid}, {q:ch.eq_low} and {q:ch.filter} knobs centred and its {q:ch.flexfx} button off; {proc.through}; every other "
                    "channel's fader down; {proc.mic_off}; {main.level} and {phones.level} down. Press Return.",
                    @"Prepara el bucle: {ch1.source} en {ch1.source.usb}; {ch1.fader} arriba del todo; sus mandos {q:ch.eq_high}, {q:ch.eq_mid}, "
                    "{q:ch.eq_low} y {q:ch.filter} centrados y su botón {q:ch.flexfx} apagado; {proc.through}; el fader de los demás canales abajo; "
                    "{proc.mic_off}; {main.level} y {phones.level} abajo. Pulsa Retorno.", KitAskDo);
        if (!a) break;
        /* Any of it the mixer reports otherwise. With x, the tone is tried all the same: whether it comes back is what counts. */
        settled = settle(k, @"loop.setup", need, nneed, asked);
        NSString *err = nil;
        KitCapture *cap = play(k, tone(3u << lo, 440.0, k.level), 0.8, 0, &err);
        if (!cap) { [k part:@"CH-06" name:@"level" status:FLD value:nil evidence:nil notes:err]; return; }
        note_capture(cap);
        size_t a0 = cap.frames / 3;
        double pk, rms;
        level(cap, (UInt32)li, a0, cap.frames, &pk, &rms);
        double gain = dbfs(pk) - dbfs(k.level);
        BOOL found = gain > -22;
        NSString *wav = [k writeWav:cap from:a0 frames:12000 name:@"loopback-setup.wav"];
        [k part:@"CH-06" name:@"setup" status:ANS value:@{ @"attempts": @(attempt + 1), @"put_right": [asked copy] } evidence:nil
          notes:@"put_right: each setting the mixer reported wrong, and what it was at"];
        [k part:@"CH-06" name:@"level" status:found ? ANS : FLD
          value:@{ @"record_in_peak_dbfs": num(dbfs(pk)), @"played_dbfs": num(dbfs(k.level)), @"gain_db": num(gain) } evidence:@[ wav ]
          notes:@"usable: the tone comes back no more than 22 dB down"];
        [k part:@"CH-03" name:@"loopback" status:found ? ANS : PAR
          value:@{ @"inputs_with_deck1_tone": pairs_with_signal(k, cap, a0, cap.frames) } evidence:@[ wav ] notes:nil];
        if (found) {
            k.loopbackWorks = YES;
            [k check:@"the loopback through the mixer carries the tone" result:@"pass" detail:[NSString stringWithFormat:@"%.1f dB", gain]];
            return;
        }
        /* macOS refused the microphone as it captured: the set-up isn't what's wrong, so the tester isn't asked to check it,
           and kit_run_all sets what this step recorded aside. */
        if (kit_mic_refused(k)) return;
        if (!settled) break;
    }
    [k check:@"the loopback through the mixer carries the tone" result:@"fail" detail:@"not found on Record In"];
    [k part:@"CH-06" name:@"setup" status:SKP value:nil evidence:nil notes:@"the loopback wasn't set up or didn't work"];
}

/* A stream starts, and the early read and late input after 3.5 s (START-01, CAP-02). A start that fails is tried once
   more, and both are recorded, with the time each took. */
static void step_loop_start(KitRun *k) {
    RaneStatusPacket s0, s;
    [k statusNow:&s0];
    KitAudioSpec *spec = [KitAudioSpec new];
    spec.maxSeconds = 5;
    if ([kit_mic_refused(k) containsString:@"wasn't answered"]) {
        for (NSString *q in @[ @"START-01", @"CAP-02" ]) [k part:q name:@"loop.start" status:SKP value:nil evidence:nil notes:kit_mic_refused(k)];
        return;
    }
    NSMutableArray *starts = [NSMutableArray array];
    NSString *err = nil;
    for (int i = 0; i < 2 && (!i || err); i++) {
        double ts = [k.be now];
        err = [k audioStart:spec];
        [starts addObject:@{ @"seconds": num([k.be now] - ts), @"error": err ?: [NSNull null] }];
    }
    if (err) {
        [k part:@"START-01" name:@"start" status:FLD value:@{ @"starts": starts } evidence:nil notes:err];
        [k check:@"a stream starts (the frame counts rise within a second)" result:@"fail" detail:err];
        return;
    }
    [k statusNow:&s0];
    /* The driver counts each stream's frames from 0, and keeps the last stream's counts after it stops: a count below
       the one read before the start is this stream's, from 0 (an earlier stream, the kit's or another app's, left the
       higher one: #8). */
    double t0 = [k.be now], rose = -1;
    uint64_t cap0 = s0.cap_frames, play0 = s0.play_frames;
    while ([k.be now] - t0 < 1.0) {
        [k statusNow:&s];
        if (s.cap_frames < cap0 || s.play_frames < play0) cap0 = play0 = 0;
        if (s.cap_frames > cap0 && s.play_frames > play0) { rose = [k.be now] - t0; break; }
        [k.be sleep:0.02];
    }
    [k.be sleep:3.5];
    [k statusNow:&s];
    note_capture([k.be audioStop]);
    [k part:@"START-01" name:@"start" status:rose >= 0 ? ANS : FLD value:@{ @"counters_rose_after_s": num(rose), @"starts": starts } evidence:nil
      notes:@"0x36 at connect and alternate setting 1 only: the captured and played frame counts rose within a second"];
    [k check:@"a stream starts (the frame counts rise within a second)" result:rose >= 0 ? @"pass" : @"fail" detail:rose >= 0 ? [NSString stringWithFormat:@"%.2f s", rose] : @""];
    /* The driver judges the early read from the USB timing, so against the simulated mixer, which has no USB, it is
       never judged: not a failure there, and nothing to measure (docs/SIMULATOR.md). */
    /* On a USB 2 (EHCI) controller only finished packets are read early: the driver says so, and gives the input a longer offset. */
    BOOL early = s.early_read == 1 || s.early_read == 3, unjudgeable = k.simulatedMixer && !s.early_read;
    NSString *state = s.early_read == 1 ? @"working" : s.early_read == 2 ? @"not working" : s.early_read == 3 ? @"finished packets only, on this Mac's USB" : @"not judged";
    [k part:@"CAP-02" name:@"early_read" status:s.early_read ? ANS : unjudgeable ? SKP : FLD
      value:@{ @"early_read": state, @"input_late_during": @(s.in_late - s0.in_late) } evidence:nil
      notes:unjudgeable ? @"a simulated mixer has no USB timing for the driver to judge it by" : nil];
    [k check:@"the early capture read works, no input late" result:unjudgeable ? @"skip" : early && s.in_late == s0.in_late ? @"pass" : @"fail"
      detail:unjudgeable ? @"not judged: a simulated mixer has no USB timing for the driver to judge it by"
                         : [NSString stringWithFormat:@"the early read %@, input late %llu times, hub depth %u", state, s.in_late - s0.in_late, s.hub_depth]];
}

/* Two levels 6 dB apart, the captured level, and the low bits (FMT-01, FMT-02, FMT-04). */
static void step_loop_levels(KitRun *k) {
    if (!k.loopbackWorks) { no_loopback(k, @[ @"FMT-01", @"FMT-02", @"FMT-04" ]); return; }
    int lo = loop_out(k), li = loop_in(k);
    NSString *err = nil;
    double hi = k.level, lo2 = k.level / 2;
    KitCapture *cap = play(k, two_levels(3u << lo, 997.0, hi, lo2, 1.5), 3.2, 0, &err);
    if (!cap) { [k part:@"FMT-01" name:@"levels" status:FLD value:nil evidence:nil notes:err]; return; }
    note_capture(cap);
    /* The first level from 0.5 s to 1.3 s of the capture, the second from 2.0 s to 2.9 s (the loop's latency
       is a few ms). */
    double p1, r1, p2, r2;
    level(cap, (UInt32)li, 24000, 62400, &p1, &r1);
    level(cap, (UInt32)li, 96000, 139200, &p2, &r2);
    double diff = dbfs(r1) - dbfs(r2);
    NSDictionary *sc = sine_check(cap, (UInt32)li, 997.0);
    BOOL clean = [sc[@"glitches"] intValue] <= 1;   /* the level step itself may count as one */
    NSString *wav = [k writeWav:cap from:48000 frames:12000 name:@"loopback-levels.wav"];
    [k part:@"FMT-01" name:@"levels" status:fabs(diff - 6.02) < 1.0 && clean ? ANS : PAR
      value:@{ @"played_dbfs": @[ num(dbfs(hi)), num(dbfs(lo2)) ], @"captured_rms_dbfs": @[ num(dbfs(r1)), num(dbfs(r2)) ],
               @"difference_db": num(diff), @"sine_check": sc } evidence:@[ wav ]
      notes:@"float32 to the mixer: two levels 6.02 dB apart should come back 6 dB apart and clean"];
    [k part:@"FMT-02" name:@"loopback" status:ANS
      value:@{ @"gain_db": num(dbfs(p1) - dbfs(hi)), @"peak_all_captures": num(g_peak_all), @"samples_beyond_1_all_captures": @(g_over_one) }
   evidence:@[ wav ] notes:@"the captured level against the level played, and every input's peak over the run so far"];
    [k part:@"FMT-04" name:@"low_bits" status:ANS value:lsb_pattern(k, cap, 24000, cap.frames) evidence:@[ wav ]
      notes:@"through the mixer the samples are scaled, so they can't be compared bit for bit; the copy of bit 0 of channel 2k into 2k+1 on every other frame shows as one parity agreeing on (nearly) every frame"];
}

/* Stale audio at stream start (startcheck), and what comes first from cold (chrec) (START-05, START-06). */
static void step_loop_stale(KitRun *k) {
    if (!k.loopbackWorks) { no_loopback(k, @[ @"START-05", @"START-06" ]); return; }
    int lo = loop_out(k), li = loop_in(k);
    int bad = 0, deaf = 0, runs = 5;
    NSMutableArray *rv = [NSMutableArray array];
    for (int r = 0; r < runs; r++) {
        KitCapture *t = play(k, tone(3u << lo, 440.0, k.level), 0.5, 0, NULL);
        KitCapture *s = play(k, nil, 0.3, 0, NULL);
        if (!t || !s) continue;
        double tp;
        level(t, (UInt32)li, 0, t.frames, &tp, NULL);
        /* A tone stream that brought no tone back judges nothing: the silent stream after it would show no stale audio either way. */
        if (tp < k.level * 0.1) { deaf++; continue; }
        int cnt = 0, first = -1;
        for (size_t i = 0; i < s.frames; i++)
            if (fabs(s.data[i * s.nch + li]) > k.level * 0.0025) { if (first < 0) first = (int)i; cnt++; }
        if (cnt) bad++;
        [rv addObject:@{ @"tone_peak_dbfs": num(dbfs(tp)), @"silent_frames": @(s.frames), @"frames_with_signal": @(cnt), @"first": @(first) }];
    }
    [k part:@"START-05" name:@"no_stale_audio" status:rv.count == (NSUInteger)runs ? ANS : PAR value:@{ @"runs": rv, @"with_stale_audio": @(bad) }
   evidence:nil notes:@"a tone stream, then a silent one recorded: any signal in the silent one is the earlier stream's audio"];
    [k part:@"START-05" name:@"packet_sizes" status:NAK value:nil evidence:nil notes:DEBUG_ONLY];
    [k check:@"no stale audio at stream start" result:bad == 0 && rv.count && !deaf ? @"pass" : @"fail"
      detail:deaf ? [NSString stringWithFormat:@"the tone didn't come back in %d of %d runs, so they show nothing", deaf, runs]
                  : [NSString stringWithFormat:@"%d of %lu runs", bad, (unsigned long)rv.count]];
    /* From cold, the tone playing from the first sample: what comes before it. */
    KitCapture *c = play(k, tone(3u << lo, 440.0, k.level), 0.6, 0, NULL);
    if (!c) { [k part:@"START-06" name:@"from_cold" status:FLD value:nil evidence:nil notes:@"IO didn't start"]; return; }
    note_capture(c);
    size_t first = c.frames;
    for (size_t i = 0; i < c.frames; i++) if (fabs(c.data[i * c.nch + li]) > k.level * 0.01) { first = i; break; }
    long zeros = 0, tiny = 0, other = 0;
    for (size_t i = 0; i < first; i++) {
        float v = c.data[i * c.nch + li];
        uint32_t u;
        memcpy(&u, &v, 4);
        if ((u & 0x7FFFFFFF) == 0) zeros++; else if ((u & 0x7FFFFFFF) == 1) tiny++; else other++;
    }
    NSString *wav = [k writeWav:c from:0 frames:12000 name:@"from-cold.wav"];
    [k part:@"START-06" name:@"from_cold" status:ANS
      value:@{ @"first_signal_ms": num(1000.0 * first / KIT_RATE), @"before_it": @{ @"zero": @(zeros), @"smallest_denormal": @(tiny), @"other": @(other) },
               @"input_gaps": @(c.inputGaps) } evidence:@[ wav ]
      notes:@"Record In from the stream's first captured frame, with a tone played from the first output frame"];
}

/* 30 s of sine through the loop (START-02, PLAY-01, LAT-02, FMT-05's clock). */
static void step_loop_glitch(KitRun *k) {
    if (!k.loopbackWorks) { no_loopback(k, @[ @"START-02", @"PLAY-01", @"LAT-02", @"FMT-05" ]); return; }
    int lo = loop_out(k), li = loop_in(k);
    RaneStatusPacket s0, s1;
    [k statusNow:&s0];
    NSString *err = nil;
    KitCapture *cap = play(k, tone(3u << lo, 997.0, k.level), 30.0, 128, &err);
    [k statusNow:&s1];
    if (!cap) { [k part:@"START-02" name:@"sine" status:FLD value:nil evidence:nil notes:err]; return; }
    note_capture(cap);
    NSDictionary *sc = sine_check(cap, (UInt32)li, 997.0);
    /* A capture with no tone in it has no glitches to find: it isn't a clean run. */
    BOOL heard = [sc[@"peak"] doubleValue] > k.level * 0.1;
    BOOL clean = heard && [sc[@"glitches"] intValue] == 0 && [sc[@"level_drops"] intValue] == 0;
    long long dplay = (long long)(s1.play_frames - s0.play_frames), dcap = (long long)(s1.cap_frames - s0.cap_frames);
    [k part:@"START-02" name:@"sine" status:ANS value:sc evidence:nil notes:@"no 0x37 heartbeat is sent: any level drop would show"];
    [k part:@"PLAY-01" name:@"idle" status:ANS value:@{ @"sine_check": sc, @"played_less_captured_frames": @(dplay - dcap) } evidence:nil notes:nil];
    [k part:@"PLAY-01" name:@"under_load" status:NAK value:nil evidence:nil notes:DEBUG_ONLY];
    /* Input that went wrong, by its cause, each at most once a second. A count below the one before is a new
       connection's, from 0. */
    uint64_t damaged = s1.in_damaged >= s0.in_damaged ? s1.in_damaged - s0.in_damaged : s1.in_damaged;
    uint32_t lost = s1.in_lost >= s0.in_lost ? s1.in_lost - s0.in_lost : s1.in_lost;
    [k part:@"LAT-02" name:@"dropouts" status:ANS value:@{ @"input_late": @(s1.in_late >= s0.in_late ? s1.in_late - s0.in_late : s1.in_late), @"input_lost": @(lost), @"input_damaged": @(damaged),
                                                            @"input_safety_us": @(s1.in_safety_us) }
   evidence:nil notes:nil];
    [k part:@"LAT-02" name:@"margin" status:NAK value:nil evidence:nil notes:DEBUG_ONLY];
    [k part:@"FMT-05" name:@"clock" status:ANS value:clock_rate(cap) evidence:nil notes:@"the mixer's clock against the Mac's, over the run"];
    [k check:@"glitch test, 30 s, no heartbeat" result:clean ? @"pass" : @"fail"
      detail:heard ? [NSString stringWithFormat:@"%@ glitches, %@ level drops", sc[@"glitches"], sc[@"level_drops"]] : @"no tone captured on Record In"];
}

/* The round trip at each IO buffer size (LAT-01), and restarts. */
static void step_loop_latency(KitRun *k) {
    if (!k.loopbackWorks) { no_loopback(k, @[ @"LAT-01" ]); return; }
    int lo = loop_out(k), li = loop_in(k);
    NSMutableArray *v = [NSMutableArray array];
    int ok = 0, n = 0;
    for (UInt32 buf = 32; buf <= 512; buf = buf == 32 ? 48 : buf == 48 ? 64 : buf == 64 ? 96 : buf == 96 ? 128 : buf * 2) {
        Clicks *cl = calloc(1, sizeof *cl);
        cl->ch = lo; cl->max = 4; cl->next = -1; cl->amp = fmin(k.level * 4, 0.125);
        KitCapture *cap = play(k, clicks_gen(cl), 0.75 + 4 * 0.5 + 1.0, buf, NULL);
        n++;
        if (cap) {
            NSDictionary *r = click_latency(cap, (UInt32)li, cl, cl->amp);
            [v addObject:r];
            if ([r[@"found"] intValue] == cl->written && cl->written) ok++;
        }
        free(cl);
    }
    [k part:@"LAT-01" name:@"round_trip" status:ok == n ? ANS : ok ? PAR : FLD value:v evidence:nil
      notes:@"rtlat's method: hidden = latency the HAL's timestamps don't account for; round trip = hidden + the cycle gap; it includes the mixer's own channel-to-record path"];
    [k check:@"IO buffer sizes 32-512: every click found" result:ok == n ? @"pass" : @"fail" detail:[NSString stringWithFormat:@"%d of %d sizes", ok, n]];
    [k check:@"restarts: each stream starts and finds its clicks" result:ok == n ? @"pass" : @"fail" detail:[NSString stringWithFormat:@"%d streams", n]];
    if (!k.simulatedMixer)   /* a simulated mixer has no selector to put back */
        ask_t(k, @"loop.done", 1, @"The loopback tests are done: turn {ch1.source} back to its usual position. Press Return.",
              @"Las pruebas de bucle han terminado: vuelve a poner {ch1.source} en su posición habitual. Pulsa Retorno.", KitAskDo);
}

/* ============================================================================
 * 6. Sleep, wake and replug
 * ============================================================================ */

static BOOL mixer_gone(KitRun *k) { return [k.be usbDevices].count == 0; }
static BOOL mixer_back(KitRun *k) {
    RaneStatusPacket st;
    return [k.be usbDevices].count == 1 && [k.be driverDevice:NULL] && [k statusNow:&st] && st.connected;
}

/* How often the driver's log says the mixer was disconnected since t; -1 if the log can't be read. */
static int disconnects_since(KitRun *k, double t) {
    NSString *log = [k.be driverLogSince:t];
    if (!log.length || [log containsString:KIT_LOG_UNREAD]) return -1;
    return (int)[log componentsSeparatedByString:@"USB disconnected"].count - 1;
}

/* Unplug, then replug (enPlug/esPlug say where; nil: back into the same jack): YES with the time the mixer was
   back, or NO if the tester skipped. */
static BOOL replug(KitRun *k, NSString *key, NSString *enUnplug, NSString *esUnplug, NSString *enPlug, NSString *esPlug,
                   double *tBack, double *tGone) {
    __weak KitRun *w = k;
    if (![k waitFor:[key stringByAppendingString:@".unplug"] en:enUnplug es:esUnplug until:^BOOL { return mixer_gone(w); } timeout:KIT_WAIT_PERSON]) return NO;
    k.unplugsExpected++;
    if (tGone) *tGone = [k.be now];
    if (![k waitFor:[key stringByAppendingString:@".replug"] en:enPlug ?: @"Plug it back in, into the same jack on the mixer."
                 es:esPlug ?: @"Vuelve a conectarlo, en el mismo conector del mezclador." until:^BOOL { return mixer_back(w); } timeout:KIT_WAIT_PERSON]) return NO;
    if (tBack) *tBack = [k.be now];
    return YES;
}

static void step_replug(KitRun *k) {
    NSDictionary *mBefore = [k.be midiInfo];
    double t0 = [k.be now], tBack = 0, tGone = 0;
    if (!replug(k, @"phys.idle", @"Unplug the mixer's USB cable (nothing is playing).", @"Desconecta el cable USB del mezclador (no suena nada).", nil, nil, &tBack, &tGone)) {
        for (NSString *q in @[ @"SYS-05", @"START-03", @"START-04", @"SYS-02", @"MIDI-06" ])
            [k part:q name:@"replug" status:SKP value:nil evidence:nil notes:@"the tester didn't unplug and replug"];
        [k check:@"unplug and replug, idle" result:@"skip" detail:@""];
        return;
    }
    /* From the connect: the state request every 200 ms for 5 s, and when answers come (START-03, START-04). */
    NSMutableArray *tries = [NSMutableArray array];
    for (int i = 0; i < 25; i++) {
        double ts = [k.be now];
        uint8_t r[KIT_REPORT_LEN] = { 0 };
        [k hidi:state_request() reply:r];
        NSDictionary *got = wait_report(k, ts, 0.18, is_message_report);
        [tries addObject:@{ @"sent_s": num(ts - tBack), @"answered": @((BOOL)(got != nil)), @"reply_opcode": [NSString stringWithFormat:@"0x%02x", r[0]] }];
        double next = ts + 0.2;
        if ([k.be now] < next) [k.be sleep:next - [k.be now]];
    }
    NSArray *answered = [tries filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"answered == YES"]];
    NSArray *missed = [tries filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"answered == NO"]];
    [k part:@"START-04" name:@"after_connect" status:answered.count ? ANS : FLD
      value:@{ @"tries": tries, @"first_answered_s": answered.count ? answered[0][@"sent_s"] : [NSNull null],
               @"unanswered_s": [missed valueForKey:@"sent_s"], @"driver_settle_check_s": @2 } evidence:nil
      notes:@"the state request every 200 ms from the connect: a gap before 2 s that ends at 2 s means the reports were off until the driver's settle check"];
    [k part:@"START-03" name:@"replug" status:answered.count ? ANS : FLD value:@{ @"answered": @(answered.count), @"of": @(tries.count) } evidence:nil
      notes:@"reports again after a replug: the driver's 0x36 at connect works"];
    /* The driver's log: how many open attempts (SYS-05). */
    NSString *log = [k.be driverLogSince:t0];
    NSMutableArray *attempts = [NSMutableArray array];
    for (NSString *l in [log componentsSeparatedByString:@"\n"]) if ([l containsString:@"opened on attempt"] || [l containsString:@"could not open the box"]) [attempts addObject:[k scrub:l]];
    RaneStatusPacket st;
    [k statusNow:&st];
    [k part:@"SYS-05" name:@"idle" status:ANS value:@{ @"back_after_s": num(tBack - tGone), @"open_attempt_lines": attempts, @"connected": @(st.connected) }
   evidence:nil notes:@"\"opened on attempt n\" lines mean the first open was refused"];
    [k check:@"unplug and replug, idle" result:st.connected ? @"pass" : @"fail" detail:[NSString stringWithFormat:@"back in %.1f s", tBack - tGone]];
    /* The MIDI device: offline while unplugged, the same unique ID after (SYS-02). */
    NSDictionary *mAfter = [k.be midiInfo];
    BOOL same = mBefore[@"unique_id"] && [mBefore[@"unique_id"] isEqual:mAfter[@"unique_id"]];
    [k part:@"SYS-02" name:@"replug" status:ANS
      value:@{ @"same_unique_id": @(same), @"same_as_at_the_start": @([mAfter[@"unique_id"] isEqual:k.scratch[@"midi_unique_id"]]),
               @"offline_after": mAfter[@"offline"] ?: [NSNull null] } evidence:nil notes:nil];
    [k check:@"the MIDI device keeps its unique ID across a replug" result:same ? @"pass" : @"fail" detail:@""];
    /* After the replug: each init_midi_string message other than the state request, alone, and what the
       tester saw (MIDI-06). */
    NSMutableDictionary *v = [NSMutableDictionary dictionary];
    int asked = 0, got = 0;
    for (NSData *m in init_messages(k.sm)) {
        if ([m isEqual:state_request()]) continue;
        asked++;
        uint8_t r[KIT_REPORT_LEN] = { 0 };
        double ts = [k.be now];
        [k hidi:m reply:r];
        NSString *a = [k ask:[NSString stringWithFormat:@"phys.midi06.%@", [hexd(m) stringByReplacingOccurrencesOfString:@" " withString:@""]]
                          en:[NSString stringWithFormat:@"The kit just sent the mixer %@ (part of what Serato sends on connect). Did anything on the mixer change: a lamp, the display, a mode? Type it, or \"no\".", hexd(m)]
                          es:[NSString stringWithFormat:@"El kit acaba de enviar al mezclador %@ (parte de lo que Serato envía al conectar). ¿Cambió algo en el mezclador: un piloto, la pantalla, un modo? Escríbelo, o \"no\".", hexd(m)]
                        kind:KitAskText];
        NSArray *reps = [k reportsFrom:ts to:[k.be now]];
        v[hexd(m)] = @{ @"answer": a ?: [NSNull null], @"reply_opcode": [NSString stringWithFormat:@"0x%02x", r[0]],
                        @"reports_after": control_summary(midi_messages(reps)) };
        if (a) got++;
    }
    [k part:@"MIDI-06" name:@"after_replug" status:got == asked ? ANS : got ? PAR : SKP value:v evidence:nil notes:nil];
}

/* Whether the driver survived a step: its host process (SYS-09), which a crash in the driver restarts, and
   coreaudiod, each found before (host0, ca0) and now, with the same pid. Adds driver_host,
   driver_host_survived and coreaudiod_survived to value; *detail says what happened, for a check. */
static BOOL survived(KitRun *k, NSDictionary *host0, int ca0, NSMutableDictionary *value, NSString **detail) {
    NSDictionary *host1 = [k.be driverHost];
    int ca1 = [k.be coreaudiodPid];
    int h0 = [host0[@"pid"] intValue], h1 = [host1[@"pid"] intValue];
    BOOL hostKept = h0 > 0 && h0 == h1, caKept = ca0 > 0 && ca0 == ca1;
    value[@"driver_host"] = host0[@"case"];
    value[@"driver_host_survived"] = @(hostKept);
    value[@"coreaudiod_survived"] = @(caKept);
    if (detail)
        *detail = [NSString stringWithFormat:@"driver host (%@) %@, coreaudiod %@", host0[@"case"],
                   hostKept ? @"kept its pid" : h0 && h1 ? @"restarted" : @"not found", caKept ? @"survived" : ca0 && ca1 ? @"restarted" : @"not found"];
    return hostKept && caKept;
}

/* A replug while a silent stream runs (SYS-05). */
/* The driver's counts of input gone wrong, by cause, since the mixer connected; null with no driver device. */
static id input_counts(KitRun *k) {
    RaneStatusPacket st;
    if (![k statusNow:&st]) return [NSNull null];
    return @{ @"late": @(st.in_late), @"lost": @(st.in_lost), @"damaged": @(st.in_damaged) };
}

static void step_replug_stream(KitRun *k) {
    NSDictionary *host0 = [k.be driverHost];
    int pid0 = [k.be coreaudiodPid];
    double t0 = [k.be now];
    KitAudioSpec *spec = [KitAudioSpec new];
    spec.maxSeconds = 400;
    NSString *err = [k audioStart:spec];
    if (err) { [k part:@"SYS-05" name:@"streaming" status:FLD value:nil evidence:nil notes:err]; return; }
    [k.be sleep:1.0];
    /* The counts start again at each connect, so these are the ones no unplug made; what an unplug itself counts is in the
       driver's log alone. */
    id before = input_counts(k);
    double tBack = 0;
    BOOL did = replug(k, @"phys.stream", @"A silent stream is running: unplug the mixer's USB cable.", @"Hay un stream en silencio: desconecta el cable USB del mezclador.", nil, nil, &tBack, NULL);
    [k.be audioStop];
    if (!did) {
        [k part:@"SYS-05" name:@"streaming" status:SKP value:nil evidence:nil notes:nil];
        [k check:@"unplug and replug, mid-stream" result:@"skip" detail:@""];
        return;
    }
    KitCapture *after = play(k, nil, 2.0, 0, NULL);
    NSString *log = [k.be driverLogSince:t0];
    BOOL ended = [log containsString:@"Streaming stopped (box disconnected)"];
    NSUInteger starts = [log componentsSeparatedByString:@"Streaming started"].count - 1;
    NSMutableDictionary *v = [@{ @"stream_end_logged": @(ended), @"streams_started": @(starts), @"new_stream_after_replug": @((BOOL)(after != nil)) } mutableCopy];
    NSMutableArray *faults = [NSMutableArray array];
    for (NSString *l in [log componentsSeparatedByString:@"\n"]) if ([l containsString:@"Capture: packets that failed"] && faults.count < 20) [faults addObject:[k scrub:l]];
    v[@"input_counts"] = @{ @"before_the_unplug": before, @"after_the_replug": input_counts(k), @"log_lines": faults };
    NSString *what = nil;
    BOOL kept = survived(k, host0, pid0, v, &what);
    BOOL pass = after && kept && ended && starts >= 2;
    [k part:@"SYS-05" name:@"streaming" status:ANS value:v evidence:nil notes:nil];
    [k check:@"unplug and replug, mid-stream" result:pass ? @"pass" : @"fail"
      detail:[NSString stringWithFormat:@"%@, end logged %@, %lu starts", what, ended ? @"yes" : @"no", (unsigned long)starts]];
}

/* The Sixty-Four's handshake before and after init_midi_string, from a fresh connect (HS-04). */
static void step_replug_handshake(KitRun *k) {
    double tBack = 0;
    if (!replug(k, @"phys.hs", @"Unplug the mixer's USB cable once more (for the handshake from a fresh connect).",
                @"Desconecta otra vez el cable USB del mezclador (para el handshake desde una conexión nueva).", nil, nil, &tBack, NULL)) {
        [k part:@"HS-04" name:@"fresh_connect" status:SKP value:nil evidence:nil notes:nil];
        return;
    }
    /* Wait for the MIDI device to be online again. */
    double until = [k.be now] + 10;
    while ([k.be now] < until && [[k.be midiInfo][@"offline"] boolValue]) [k.be sleep:0.1];
    NSDictionary *before = handshake_once(k, handshake_request(), 5.0);
    [k midiSend:bytes_of(k.sm->init_midi, k.sm->init_midi_len)];
    [k.be sleep:1.0];
    NSDictionary *after = handshake_once(k, handshake_request(), 5.0);
    [k part:@"HS-04" name:@"fresh_connect" status:ANS
      value:@{ @"before_init": before, @"after_init": after, @"answered_before_init": @((BOOL)(before[@"answer"] != nil)),
               @"answered_after_init": @((BOOL)(after[@"answer"] != nil)), @"connect_to_first_request_s": num([before[@"sent_at"] doubleValue] - tBack) }
   evidence:nil notes:nil];
}

static void step_sleep(KitRun *k) {
    RaneStatusPacket s0, s1;
    [k statusNow:&s0];
    double t0 = [k.be now];
    __weak KitRun *w = k;
    BOOL woke = [k waitFor:@"phys.sleep" en:@"Put the Mac to sleep (Apple menu > Sleep). Wait about 15 s, then wake it."
                        es:@"Pon el Mac en reposo (menú Apple > Reposo). Espera unos 15 s y despiértalo."
                     until:^BOOL {
        NSArray *ev = [w.be powerEventsSince:t0];
        return [ev containsObject:@"Sleep"] && [ev.lastObject isEqual:@"Wake"];
    } timeout:KIT_WAIT_PERSON];
    if (!woke) {
        [k part:@"SYS-04" name:@"sleep" status:SKP value:nil evidence:nil notes:nil];
        [k check:@"the mixer after the Mac sleeps" result:@"skip" detail:@""];
        return;
    }
    /* The state request right after the wake, and after the driver's check 4 s later. */
    double tw = [k.be now];
    uint8_t r[KIT_REPORT_LEN];
    [k hidi:state_request() reply:r];
    BOOL early = wait_report(k, tw, 0.5, is_message_report) != nil;
    [k.be sleep:fmax(0, tw + 6 - [k.be now])];
    double tl = [k.be now];
    [k hidi:state_request() reply:r];
    BOOL late = wait_report(k, tl, 0.5, is_message_report) != nil;
    [k statusNow:&s1];
    NSString *log = [k scrub:[k.be driverLogSince:t0]];
    NSString *ev = [k writeText:log name:@"captures/driver-log-sleep.txt"];
    /* A Mac can cut its ports' power in sleep: a disconnect here is the sleep's, not the cable's. */
    k.unplugsExpected += MAX(0, disconnects_since(k, t0));
    BOOL pass = s1.connected && s1.sample_rate == 48000 && s1.port_a == s0.port_a && late;
    [k part:@"SYS-04" name:@"sleep" status:ANS
      value:@{ @"connected": @(s1.connected), @"rate": @(s1.sample_rate), @"same_port": @((BOOL)(s1.port_a == s0.port_a)),
               @"answered_right_after_wake": @(early), @"answered_after_driver_check": @(late) } evidence:@[ ev ] notes:nil];
    [k check:@"the mixer after the Mac sleeps" result:pass ? @"pass" : @"fail"
      detail:[NSString stringWithFormat:@"connected %d, %u Hz, port %u (was %u), the state request %@", s1.connected, s1.sample_rate, s1.port_a, s0.port_a,
              late ? @"answered" : @"not answered"]];
}

/* The jacks labelled USB A and USB B (PORT-01), and the Sixty-Four's handshake on each (HS-06). */
static void step_ports(KitRun *k) {
    NSMutableDictionary *v = [NSMutableDictionary dictionary], *hs = [NSMutableDictionary dictionary];
    id locA = nil;   /* where on the Mac's USB the mixer was, on the first jack */
    int done = 0;
    for (int j = 0; j < 2; j++) {
        NSString *jack = j ? @"B" : @"A", *ph = j ? @"{rear.usb_b}" : @"{rear.usb_a}";
        if (!replug(k, [NSString stringWithFormat:@"phys.port%@", jack.lowercaseString],
                    te(k, 1, [NSString stringWithFormat:@"Unplug the USB cable from the mixer, to plug it into %@ next.", ph]),
                    ts(k, 1, [NSString stringWithFormat:@"Desconecta el cable USB del mezclador, para conectarlo después en %@.", ph]),
                    te(k, 1, [NSString stringWithFormat:@"Plug it into %@ on the back of the mixer.", ph]),
                    ts(k, 1, [NSString stringWithFormat:@"Conéctalo en %@ de la parte trasera del mezclador.", ph]), NULL, NULL)) {
            v[jack] = @"skipped";
            continue;
        }
        uint8_t r[KIT_REPORT_LEN] = { 0 };
        BOOL ok = [k query:0x45 reply:r];
        NSDictionary *dev = [k.be usbDevices].firstObject;
        id loc = dev[@"props"][@"locationID"];
        if (!j) locA = loc;
        v[jack] = @{ @"0x45_this_port_index": ok ? @(r[5]) : [NSNull null], @"product_id": dev[@"props"][@"idProduct"] ?: [NSNull null],
                     @"serial": [dev[@"props"][@"kUSBSerialNumberString"] isEqual:@"RH.01.00"] ? @"RH.01.00" : @"other",
                     @"location_differs_from_A": j && locA && loc ? @((BOOL)![loc isEqual:locA]) : [NSNull null] };
        done++;
        if (k.model->bit == KM64) {
            double until = [k.be now] + 10;
            while ([k.be now] < until && [[k.be midiInfo][@"offline"] boolValue]) [k.be sleep:0.1];
            NSMutableArray *runs = [NSMutableArray array];
            for (int i = 0; i < 3; i++) [runs addObject:handshake_once(k, handshake_request(), 5.0)];
            hs[jack] = runs;
        }
    }
    [k part:@"PORT-01" name:@"jacks" status:done == 2 ? ANS : done ? PAR : SKP value:v evidence:nil
      notes:@"0x45 [5] on each jack: 0 is expected on A and 1 on B"];
    if (k.model->bit == KM64) {
        NSString *ev = [k writeJSON:hs name:@"captures/handshake-ports.json"];
        BOOL both = [hs[@"A"] count] && [hs[@"B"] count];
        [k part:@"HS-06" name:@"jacks" status:both ? ANS : hs.count ? PAR : SKP value:hs evidence:@[ ev ] notes:nil];
    }
}

/* Optional: a USB 1.1 hub (USB-05). */
static void step_usb11(KitRun *k) {
    __weak KitRun *w = k;
    BOOL gone = [k waitFor:@"phys.usb11.unplug" en:@"Optional: if you have a USB 1.1 (full-speed) hub, unplug the mixer now to connect it through the hub. Otherwise type x."
                        es:@"Opcional: si tienes un hub USB 1.1 (full speed), desconecta ahora el mezclador para conectarlo a través del hub. Si no, escribe x."
                     until:^BOOL { return mixer_gone(w); } timeout:KIT_WAIT_FETCH];
    k.unplugsExpected += gone;
    if (!gone || ![k waitFor:@"phys.usb11.replug" en:@"Connect the mixer through the USB 1.1 hub." es:@"Conecta el mezclador a través del hub USB 1.1."
                       until:^BOOL { return [w.be usbDevices].count == 1; } timeout:KIT_WAIT_PERSON]) {
        [k part:@"USB-05" name:@"full_speed" status:SKP value:nil evidence:nil notes:@"no USB 1.1 hub"];
        return;
    }
    [k.be sleep:3.0];
    NSDictionary *dev = [k.be usbDevices].firstObject;
    uint8_t r[KIT_REPORT_LEN] = { 0 };
    BOOL ok = [k.be driverDevice:NULL] && [k query:0x0a reply:r];
    NSMutableArray *ifs = [NSMutableArray array];
    for (NSDictionary *i in dev[@"interfaces"]) [ifs addObject:@{ @"number": i[@"bInterfaceNumber"] ?: [NSNull null], @"class": i[@"bInterfaceClass"] ?: [NSNull null] }];
    /* A hub that isn't USB 1.1 leaves the link at high speed, which says nothing of full speed. */
    BOOL full = [dev[@"props"][@"Device Speed"] intValue] == 1;
    [k part:@"USB-05" name:@"full_speed" status:full ? ANS : SKP
      value:@{ @"registry_speed": dev[@"props"][@"Device Speed"] ?: [NSNull null], @"interfaces": ifs, @"0x0a": ok ? @(r[5]) : [NSNull null] } evidence:nil
      notes:full ? nil : @"the mixer wasn't on a full-speed link through the hub, so it isn't a USB 1.1 hub"];
    replug(k, @"phys.usb11.back", @"Unplug the mixer from the hub.", @"Desconecta el mezclador del hub.",
           @"Connect the mixer to the Mac as it was before, without the hub.", @"Vuelve a conectar el mezclador al Mac como estaba, sin el hub.", NULL, NULL);
}

/* Optional: a second computer on the other port (PORT-03, PORT-04, PORT-06). */
static void step_other_computer(KitRun *k) {
    double t0 = [k.be now];
    __weak KitRun *w = k;
    BOOL came = [k waitFor:@"phys.other.connect" en:te(k, 1, @"Optional: connect a second computer (any kind, switched on) to the other of the mixer's USB jacks, {q:rear.usb_a} and {q:rear.usb_b}. Otherwise type x.")
                        es:ts(k, 1, @"Opcional: conecta un segundo ordenador (cualquiera, encendido) al otro de los conectores USB del mezclador, {q:rear.usb_a} y {q:rear.usb_b}. Si no, escribe x.")
                     until:^BOOL { RaneStatusPacket s; return [w statusNow:&s] && s.port_b; } timeout:KIT_WAIT_FETCH];
    if (!came) {
        for (NSString *q in @[ @"PORT-03", @"PORT-04" ]) [k part:q name:@"other_computer" status:SKP value:nil evidence:nil notes:@"no second computer"];
        if (k.model->bit == KM68) [k part:@"PORT-06" name:@"port_change" status:SKP value:nil evidence:nil notes:@"no second computer"];
        return;
    }
    uint8_t r1[KIT_REPORT_LEN] = { 0 }, r2[KIT_REPORT_LEN] = { 0 };
    [k query:0x45 reply:r1];
    [k waitFor:@"phys.other.disconnect" en:@"Now unplug the second computer." es:@"Ahora desconecta el segundo ordenador."
         until:^BOOL { RaneStatusPacket s; return [w statusNow:&s] && !s.port_b; } timeout:KIT_WAIT_PERSON];
    [k query:0x45 reply:r2];
    NSArray *reps = [k reportsFrom:t0 to:[k.be now]];
    NSArray *came49 = reports_op(reps, 0x49), *gone46 = reports_op(reps, 0x46), *bridge = reports_op(reps, 0x43);
    NSString *ev = [k writeText:report_lines(reps, t0) name:@"captures/other-computer.txt"];
    [k part:@"PORT-03" name:@"other_computer" status:ANS
      value:@{ @"0x45_with_it": hexs(r1 + 5, 2), @"0x45_after": hexs(r2 + 5, 2), @"0x49_reports": @(came49.count), @"0x46_reports": @(gone46.count),
               @"0x49_byte5": came49.count ? @(((const uint8_t *)[came49[0][@"bytes"] bytes])[5]) : [NSNull null] } evidence:@[ ev ] notes:nil];
    [k part:@"PORT-04" name:@"bridge_seen" status:bridge.count ? PAR : SKP value:@{ @"0x43_reports": @(bridge.count) } evidence:@[ ev ]
      notes:@"only packets the other computer sends show here"];
    [k part:@"PORT-04" name:@"bridge_sent" status:NAK value:nil evidence:nil notes:NOT_SENT(@"0x42 (a bridge packet)")];
    if (k.model->bit == KM68)
        [k part:@"PORT-06" name:@"port_change" status:ANS value:@{ @"sysex": [[sysexes(midi_messages(reps)) valueForKey:@"bytes"] valueForKey:@"description"] }
       evidence:@[ ev ] notes:nil];
}

/* Optional: two Macs, each with this driver (PORT-05, SERATO-06). */
static void step_two_macs(KitRun *k) {
    double t0 = [k.be now];
    KitAudioSpec *spec = [KitAudioSpec new];
    spec.generator = tone(3u << loop_out(k), 440.0, k.level);
    spec.maxSeconds = 600;
    NSString *ans = nil, *serato = nil;
    if (![k audioStart:spec]) {
        ans = ask_t(k, @"phys.twomacs", 1, @"Optional: with a second Mac, with this driver, on the mixer's other USB jack. This Mac plays a quiet tone to "
                    "{ch1} now ({ch1.source} on {ch1.source.usb}); start audio on the other Mac too. Which do you hear, in headphones in {front.phones_jacks}: this, other, both or neither? "
                    "(Type x if you have no second Mac.)",
                    @"Opcional: con un segundo Mac, con este driver, en el otro conector USB del mezclador. Este Mac toca ahora un tono suave en {ch1} "
                    "({ch1.source} en {ch1.source.usb}); pon audio también en el otro Mac. ¿Cuál oyes, en unos auriculares en {front.phones_jacks}: this, other, both o neither? "
                    "(Escribe x si no tienes un segundo Mac.)", KitAskText);
        note_capture([k.be audioStop]);
    }
    if (ans) serato = [k ask:@"phys.twomacs.serato" en:@"Is Serato DJ Pro running on both Macs?" es:@"¿Está Serato DJ Pro abierto en los dos Mac?" kind:KitAskYesNo];
    NSArray *bridge = reports_op([k reportsFrom:t0 to:[k.be now]], 0x43);
    [k part:@"PORT-05" name:@"two_macs" status:ans ? ANS : SKP value:@{ @"heard": ans ?: [NSNull null] } evidence:nil notes:nil];
    if (k.model->bit & (KM62S | KM68))
        [k part:@"SERATO-06" name:@"bridge_packets" status:ans && [serato isEqual:@"y"] ? ANS : SKP
          value:@{ @"0x43_reports": @(bridge.count), @"examples": [[bridge valueForKey:@"bytes"] count] ? @[ hexd(bridge[0][@"bytes"]) ] : @[] }
       evidence:nil notes:@"bridge packets the other Mac's Serato sent, as the kit read them"];
}

/* Optional: two DJs changing over by the mixer's source knobs, with Serato DJ Pro 2.5.5 on both Macs (SERATO-08). The
   kit plays nothing: Serato has the mixer, as in the Serato steps. Besides the answers, it keeps what the mixer sends this
   Mac: the knobs (CC 116 to 119), the other computer coming and going, and, while a channel belongs to the other
   computer, whether anything still comes from that channel's controls. Nothing else of the mixer's MIDI is kept, as
   Serato's handshake with a Sixty-Four is in it. */
static void step_changeover(KitRun *k) {
    NSString *q = @"SERATO-08", *p = @"changeover";
    if (k.simulatedMixer) {
        [k part:q name:p status:SKP value:nil evidence:nil notes:@"not run: a simulated mixer has no USB device, which Serato needs to find a mixer"];
        return;
    }
    NSDictionary *copy = kit_serato_pick([k.be seratoCopies], @"2.5.5");
    if (!copy) {
        [k part:q name:p status:SKP value:nil evidence:nil notes:@"no copy of Serato DJ Pro 2.5.5 on this Mac"];
        return;
    }
    /* The two channels, left to right: Serato's decks 1 and 2, which are the ones open with two decks. On four channels that
       is the centre pair, unless the tester said it is the leftmost (serato.numbering). The prompts name each by its labels. */
    int a = channels(k) == 2 || [k.config[@"serato_deck_numbering"] hasPrefix:@"a"] ? 1 : 2, port = port_of(k);
    NSString *(^text)(NSString *, BOOL) = ^NSString *(NSString *t, BOOL es) {
        t = [t stringByReplacingOccurrencesOfString:@"{chA" withString:[NSString stringWithFormat:@"{ch%d", a]];
        t = [t stringByReplacingOccurrencesOfString:@"{chB" withString:[NSString stringWithFormat:@"{ch%d", a + 1]];
        t = [t stringByReplacingOccurrencesOfString:@"{jackHere}" withString:port == 2 ? @"{rear.usb_b}" : @"{rear.usb_a}"];
        t = [t stringByReplacingOccurrencesOfString:@"{jackOther}" withString:port == 2 ? @"{rear.usb_a}" : @"{rear.usb_b}"];
        return kit_fill(k.model, port, a, t, es);   /* the port as it was: there is none to ask once this Mac is unplugged */
    };
    NSMutableDictionary *v = [@{ @"this_mac_port": port == 2 ? @"B" : @"A" } mutableCopy];
    /* A question: y and n go in the record, and x, "can't tell", as null. */
    NSString *(^ask)(NSString *, NSString *, NSString *) = ^NSString *(NSString *name, NSString *en, NSString *es) {
        NSString *ans = [k ask:[@"phys.change." stringByAppendingString:name] en:text(en, NO) es:text(es, YES) kind:KitAskYesNo];
        v[name] = ans ? @([ans isEqual:@"y"]) : [NSNull null];
        return ans;
    };
    __weak KitRun *w = k;
    BOOL (^other)(void) = ^BOOL { RaneStatusPacket s; return [w statusNow:&s] && s.port_b; };

    /* Whether to do it at all; the second Mac's cable out of the mixer first, as its arrival is part of the test. */
    NSString *ready = [k ask:@"phys.change.ready" en:@"Optional: two DJs changing over. You need a second Mac with this driver, Serato DJ Pro 2.5.5 and music on both Macs. "
                 "Keep the levels low. Do you want to do it?"
              es:@"Opcional: un cambio de DJ. Necesitas un segundo Mac con este driver, y Serato DJ Pro 2.5.5 y música en los dos Mac. "
                 "Mantén los niveles bajos. ¿Quieres hacerlo?" kind:KitAskYesNo];
    if (![ready isEqual:@"y"]) {
        [k part:q name:p status:SKP value:nil evidence:nil notes:[ready isEqual:@"n"] ? @"not run: the tester answered no" : @"not run: no answer"];
        return;
    }
    if (other() && ![k waitFor:@"phys.change.clear" en:@"Unplug the second Mac's USB cable from the mixer, for now."
                             es:@"Desconecta del mezclador, de momento, el cable USB del segundo Mac." until:^BOOL { return !other(); } timeout:KIT_WAIT_PERSON]) {
        [k part:q name:p status:SKP value:nil evidence:nil notes:@"not run: the second Mac wasn't unplugged first"];
        return;
    }
    double t0 = [k.be now], tTurn = -1, tTurned = -1;
    BOOL unplugged = NO, tried = NO;

    /* The first DJ plays. With nothing heard, the rest would say nothing. */
    NSString *heard = nil;
    BOOL opened = [k.be seratoRunning] || open_serato(k, copy);
    if ([k ask:@"phys.change.setup" en:text([(opened ? @"Serato DJ Pro 2.5.5 is opening on this Mac. " : @"Open Serato DJ Pro 2.5.5 on this Mac. ")
                                             stringByAppendingString:@"Turn {chA.source} to {chA.source.usb}, and {chB.source} to {chB.source.usb}."], NO)
            es:text([(opened ? @"Serato DJ Pro 2.5.5 se está abriendo en este Mac. " : @"Abre Serato DJ Pro 2.5.5 en este Mac. ")
                     stringByAppendingString:@"Gira {chA.source} a {chA.source.usb}, y {chB.source} a {chB.source.usb}."], YES) kind:KitAskDo])
        heard = ask(@"first_heard", @"In Serato, play a track through the channel {chA.label}, its fader up a little. Do you hear it?",
                    @"En Serato, reproduce una pista por el canal {chA.label}, con su fader un poco subido. ¿La oyes?");
    NSString *version = [k.be seratoRunningCopy][@"version"];
    v[@"serato_here"] = version.length ? version : @"not known";

    /* The second DJ comes, on the other port. */
    if ([heard isEqual:@"y"] &&
        [k waitFor:@"phys.change.connect" en:text(@"Listen to the track, and connect the second Mac to {jackOther} on the back of the mixer.", NO)
                es:text(@"Escucha la pista y conecta el segundo Mac en {jackOther} de la parte trasera del mezclador.", YES) until:other timeout:KIT_WAIT_FETCH]) {
        tried = YES;
        ask(@"plays_on_as_it_connects", @"Did the track keep playing, with no click or gap?", @"¿Siguió sonando la pista, sin clics ni cortes?");
        ask(@"plays_on_as_serato_opens", @"Open Serato DJ Pro 2.5.5 on the second Mac. Does this Mac's track still play, with no click or gap?",
            @"Abre Serato DJ Pro 2.5.5 en el segundo Mac. ¿Sigue sonando la pista de este Mac, sin clics ni cortes?");
        /* One channel goes to the second DJ. */
        tTurn = [k.be now];
        ask(@"both_heard", @"Turn {chB.source} to {chB.source.usb_other}. On the second Mac, play a track through that channel, its fader up a little. Do you hear both tracks?",
            @"Gira {chB.source} a {chB.source.usb_other}. En el segundo Mac, reproduce una pista por ese canal, con su fader un poco subido. ¿Oyes las dos pistas?");
        ask(@"marked_in_use", @"In Serato on this Mac, is the deck of that channel black, marked as in use?",
            @"En el Serato de este Mac, ¿está en negro el deck de ese canal, marcado como en uso?");
        tTurned = [k.be now];
        ask(@"controls_follow", @"Turn {chB.eq_high} from one end to the other, then back to the middle. Does it move in Serato on the second Mac, and not on this one?",
            @"Gira {chB.eq_high} de un extremo al otro y déjalo en el centro. ¿Se mueve en el Serato del segundo Mac, y no en el de este?");
    }
    double tControls = [k.be now];

    /* The first DJ leaves, and the second plays on. */
    if (tried) {
        unplugged = [k waitFor:@"phys.change.leave.unplug" en:text(@"Lower {chA.fader}. Then listen to the second Mac's track, and unplug this Mac's USB cable from the mixer.", NO)
                            es:text(@"Baja {chA.fader}. Después escucha la pista del segundo Mac y desconecta del mezclador el cable USB de este Mac.", YES)
                         until:^BOOL { return mixer_gone(w); } timeout:KIT_WAIT_PERSON];
        k.unplugsExpected += unplugged;
        if (unplugged) ask(@"plays_on_as_first_leaves", @"Did the second Mac's track keep playing, with no click or gap?",
                           @"¿Siguió sonando la pista del segundo Mac, sin clics ni cortes?");
        else v[@"plays_on_as_first_leaves"] = [NSNull null];
    }

    /* As it was before, whatever was skipped: no Serato, this Mac on its own port, alone. */
    if (tried || [k.be seratoRunning])
        ask_serato_quit(k, @"phys.change.quit",
                        tried ? text(@"Quit Serato DJ Pro on both Macs, and turn {chB.source} back to {chB.source.usb}.", NO) : @"Quit Serato DJ Pro.",
                        tried ? text(@"Cierra Serato DJ Pro en los dos Mac y vuelve a girar {chB.source} a {chB.source.usb}.", YES) : @"Cierra Serato DJ Pro.");
    if (unplugged)
        [k waitFor:@"phys.change.leave.replug" en:text(@"Plug this Mac's USB cable back into {jackHere} on the mixer.", NO)
                es:text(@"Vuelve a conectar el cable USB de este Mac en {jackHere} del mezclador.", YES) until:^BOOL { return mixer_back(w); } timeout:KIT_WAIT_PERSON];
    if (other())
        [k waitFor:@"phys.change.end" en:@"Unplug the second Mac's USB cable from the mixer." es:@"Desconecta del mezclador el cable USB del segundo Mac."
             until:^BOOL { return !other(); } timeout:KIT_WAIT_PERSON];
    if (!tried) {
        [k part:q name:p status:SKP value:v evidence:nil notes:[heard isEqual:@"y"] ? @"the second Mac wasn't connected"
                                                                       : [heard isEqual:@"n"] ? @"the first Mac's track wasn't heard" : @"no answer about the first Mac's track"];
        return;
    }

    /* What the mixer sent this Mac meanwhile. */
    NSArray *reps = [k reportsFrom:t0 to:[k.be now]];
    NSMutableArray *knobs = [NSMutableArray array];
    NSMutableOrderedSet *ports = [NSMutableOrderedSet orderedSet];
    int here = 0;   /* controls heard here while the tester turned one of the other computer's channel */
    for (NSDictionary *m in midi_messages(reps)) {
        const uint8_t *b = [m[@"bytes"] bytes];
        double t = [m[@"t"] doubleValue];
        if ([m[@"bytes"] length] != 3 || (b[0] & 0xF0) != 0xB0) continue;
        if (b[1] >= 116 && b[1] <= 119) {
            if (knobs.count < 64) [knobs addObject:@{ @"t_s": num(t - t0), @"cc": @(b[1]), @"value": @(b[2]), @"after_the_turn": @((BOOL)(t >= tTurn)) }];
        } else if (k.model->bit == KM64 && b[1] == 53) [ports addObject:@(b[2])];   /* the port this Mac is on, as Serato reads it */
        else if (t >= tTurned && t <= tControls) here++;
    }
    v[@"knob_messages"] = knobs;
    if (k.model->bit == KM64) v[@"cc53_values"] = ports.array;
    v[@"control_messages_here_while_the_other_macs_turned"] = @(here);
    v[@"0x49_reports"] = @(reports_op(reps, 0x49).count);
    v[@"0x46_reports"] = @(reports_op(reps, 0x46).count);
    NSString *ev = [k writeText:report_lines([reps filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(NSDictionary *r, NSDictionary *b) {
        return ((const uint8_t *)[r[@"bytes"] bytes])[0] != 0x40; }]], t0) name:@"captures/changeover.txt"];
    NSString *log = [k writeText:[k scrub:[k.be driverLogSince:t0]] name:@"captures/driver-log-changeover.txt"];

    /* The answers: whole if each was y or n. */
    NSArray *asked = @[ @"first_heard", @"plays_on_as_it_connects", @"plays_on_as_serato_opens", @"both_heard", @"marked_in_use", @"controls_follow", @"plays_on_as_first_leaves" ];
    NSMutableArray *no = [NSMutableArray array], *none = [NSMutableArray array];
    for (NSString *n in asked) { if (v[n] == [NSNull null]) [none addObject:n]; else if (![v[n] boolValue]) [no addObject:n]; }
    [k part:q name:p status:none.count ? PAR : ANS value:v evidence:@[ ev, log ]
      notes:@"control_messages_here_while_the_other_macs_turned: 0 is expected, as a channel's controls go to the computer its knob picks"];
    [k check:@"two DJs change over with Serato DJ Pro 2.5.5" result:no.count ? @"fail" : none.count ? @"skip" : @"pass"
      detail:no.count ? [@"no: " stringByAppendingString:[no componentsJoinedByString:@", "]] : none.count ? [@"not answered: " stringByAppendingString:[none componentsJoinedByString:@", "]]
                      : [NSString stringWithFormat:@"every answer yes; %lu knob messages", (unsigned long)knobs.count]];
}

/* Optional: another model in place of this one, while a tone plays (SYS-06). */
static void step_swap_models(KitRun *k) {
    NSDictionary *host0 = [k.be driverHost];
    int pid0 = [k.be coreaudiodPid];
    double t0 = [k.be now];
    KitAudioSpec *spec = [KitAudioSpec new];
    spec.generator = tone(3u << loop_out(k), 440.0, k.level);
    spec.maxSeconds = 600;
    if ([k audioStart:spec]) { [k part:@"SYS-06" name:@"swap" status:FLD value:nil evidence:nil notes:@"IO didn't start"]; return; }
    __weak KitRun *w = k;
    uint16_t mine = k.sm->pid;
    BOOL swapped = [k waitFor:@"phys.swap" en:@"Optional: if you have a Sixty-series mixer of another model, unplug this one while the tone plays and plug the other in. Otherwise type x."
                           es:@"Opcional: si tienes un mezclador Sixty de otro modelo, desconecta este mientras suena el tono y conecta el otro. Si no, escribe x."
                        until:^BOOL { uint16_t p = 0; return [w.be driverDevice:&p] && p != mine; } timeout:KIT_WAIT_FETCH];
    [k.be audioStop];
    if (!swapped) { [k part:@"SYS-06" name:@"swap" status:SKP value:nil evidence:nil notes:@"no second model"]; return; }
    k.unplugsExpected += 2;   /* this mixer, and then the other as the first goes back */
    uint16_t other = 0;
    [k.be driverDevice:&other];
    [k waitFor:@"phys.swap.back" en:@"Now put the first mixer back." es:@"Ahora vuelve a conectar el primer mezclador."
         until:^BOOL { uint16_t p = 0; return [w.be driverDevice:&p] && p == mine && mixer_back(w); } timeout:KIT_WAIT_PERSON];
    NSString *ev = [k writeText:[k scrub:[k.be driverLogSince:t0]] name:@"captures/driver-log-swap.txt"];
    NSMutableDictionary *v = [@{ @"other_model": [NSString stringWithFormat:@"0x%04x", other] } mutableCopy];
    survived(k, host0, pid0, v, NULL);
    [k part:@"SYS-06" name:@"swap" status:ANS value:v evidence:@[ ev ] notes:nil];
}

/* Optional: an SL box beside the mixer: separate clock domains (SYS-07). */
static void step_sl_box(KitRun *k) {
    __weak KitRun *w = k;
    BOOL both = [k waitFor:@"phys.slbox" en:@"Optional: if you have a Rane SL 2, SL 3 or SL 4 with its driver, connect it too. Otherwise type x."
                        es:@"Opcional: si tienes un Rane SL 2, SL 3 o SL 4 con su driver, conéctalo también. Si no, escribe x."
                     until:^BOOL { return [[w.be audioDeviceInfo][@"rane_clock_domains"] count] > 0; } timeout:KIT_WAIT_FETCH];
    if (!both) { [k part:@"SYS-07" name:@"clock_domains" status:SKP value:nil evidence:nil notes:@"no SL box"]; return; }
    NSDictionary *d = [k.be audioDeviceInfo];
    BOOL differ = ![d[@"rane_clock_domains"] containsObject:d[@"clock_domain"] ?: @0];
    [k part:@"SYS-07" name:@"clock_domains" status:ANS value:@{ @"mixer": d[@"clock_domain"] ?: [NSNull null], @"other_rane_devices": d[@"rane_clock_domains"], @"different": @(differ) }
   evidence:nil notes:nil];
}

/* ============================================================================
 * 7. Serato DJ Pro 2.5.5
 * ============================================================================ */

/* Whether what the tester saw or heard of Serato's audio went through the mixer: Serato opens a stream on it by itself, and
   without one, whatever played or followed didn't. ANS if the driver logged a stream's start since time t0, when Serato was
   opened, or one is running (the driver logs no second app's), or its log can't be read; else FLD, or SKP with the mixer not
   connected, and *why says so. The answers are kept either way. */
static NSString *serato_counts(KitRun *k, double t0, NSString **why) {
    RaneStatusPacket st;
    BOOL known = [k statusNow:&st];
    /* A box whose driver has no such packet: its panel's status. */
    NSDictionary *box = known ? nil : [k boxStatus];
    BOOL connected = known ? st.connected : [box[@"USB Connected"] isEqual:@"YES"];
    BOOL streaming = known ? st.streaming : [box[@"Streaming I/O"] isEqual:@"ACTIVE"];
    NSString *log = [k.be driverLogSince:t0];
    *why = nil;
    if (streaming || [log containsString:@"Streaming started"] || !log || [log containsString:KIT_LOG_UNREAD]) return ANS;
    *why = connected ? @"Serato opened no stream on the mixer, so nothing played through it" : @"the mixer wasn't connected";
    return connected ? FLD : SKP;
}

static void step_serato_open(KitRun *k) {
    double t0 = [k.be now];
    k.scratch[@"serato_t0"] = @(t0);
    /* Against a debug driver's simulated mixer, Serato can't find the mixer: it pairs one by the product string
       and the USB device's idVendor and idProduct in the IORegistry (docs/SIXTY-MIDI.md, "What Serato DJ Pro
       needs" [read]), and the simulated mixer has no USB device (docs/SIMULATOR.md). So the Serato
       steps aren't asked, and say why. */
    if (k.simulatedMixer) {
        for (NSString *q in @[ @"SERATO-01", @"HS-07", @"SERATO-03" ])
            [k part:q name:@"serato" status:SKP value:nil evidence:nil notes:@"not run: a simulated mixer has no USB device, which Serato needs to find a mixer"];
        k.scratch[@"serato_tried"] = @NO;
        return;
    }
    /* The copy of 2.5.5, by bundle ID (seratoCopies), whatever its name; none: say so, with the versions found,
       before any prompt. */
    NSArray<NSDictionary *> *copies = [k.be seratoCopies];
    NSDictionary *c = kit_serato_pick(copies, @"2.5.5");
    if (!c) {
        NSString *why = [NSString stringWithFormat:@"no copy of Serato DJ Pro 2.5.5 on this Mac%@",
                         copies.count ? [NSString stringWithFormat:@" (found: %@)", kit_serato_versions(copies)] : @""];
        for (NSString *q in @[ @"SERATO-01", @"HS-07", @"SERATO-03" ]) [k part:q name:@"serato" status:SKP value:nil evidence:nil notes:why];
        k.scratch[@"serato_tried"] = @NO;
        return;
    }
    NSString *name = [c[@"path"] lastPathComponent].stringByDeletingPathExtension;
    /* Any copy already running quits first, so the copy the tester opens is the one seen. */
    if ([k.be seratoRunning])
        ask_serato_quit(k, @"serato.open.quit", @"Quit Serato DJ Pro, so the kit sees which copy you open. Press Return.",
                        @"Cierra Serato DJ Pro, para que el kit vea qué copia abres. Pulsa Retorno.");
    /* The 2.5.5 copy, opened by the kit; by the person, by its name and where it is, only if macOS doesn't. */
    BOOL byKit = open_serato(k, c);
    NSString *en = byKit ? [NSString stringWithFormat:@"%@ is opening, with the mixer connected. Press Return as soon as its window shows "
                                     "(or type x if you don't use Serato).", name]
                          : [NSString stringWithFormat:@"Open %@ %@ now, with the mixer connected. Press Return as soon as its window shows "
                                     "(or type x if you don't use Serato).", name, kit_serato_from(c[@"path"], NO)];
    NSString *es = byKit ? [NSString stringWithFormat:@"%@ se está abriendo, con el mezclador conectado. Pulsa Retorno en cuanto aparezca su ventana "
                                     "(o escribe x si no usas Serato).", name]
                          : [NSString stringWithFormat:@"Abre ahora %@ %@, con el mezclador conectado. Pulsa Retorno en cuanto aparezca su ventana "
                                     "(o escribe x si no usas Serato).", name, kit_serato_from(c[@"path"], YES)];
    if (![k ask:@"serato.open" en:en es:es kind:KitAskDo]) {
        for (NSString *q in @[ @"SERATO-01", @"HS-07", @"SERATO-03" ]) [k part:q name:@"serato" status:SKP value:nil evidence:nil notes:@"Serato not tried"];
        k.scratch[@"serato_tried"] = @NO;
        return;
    }
    /* The copy that opened, from its process (up to 10 s for it to show): another version answers nothing for
       these questions, so they are skipped, with no question asked. */
    double tw = [k.be now];
    NSDictionary *run = nil;
    while (!(run = [k.be seratoRunningCopy]) && ![k.be seratoRunning] && [k.be now] - tw < 10) [k.be sleep:0.5];
    if (!run && ![k.be seratoRunning]) {
        for (NSString *q in @[ @"SERATO-01", @"HS-07", @"SERATO-03" ]) [k part:q name:@"serato" status:SKP value:nil evidence:nil notes:@"Serato not opened"];
        k.scratch[@"serato_tried"] = @NO;
        return;
    }
    NSString *ver = [run[@"version"] length] ? run[@"version"] : @"(version not known)";
    if (![ver isEqual:@"2.5.5"]) {
        NSString *why = [NSString stringWithFormat:@"Serato DJ Pro %@ was opened, not 2.5.5", ver];
        for (NSString *q in @[ @"SERATO-01", @"HS-07", @"SERATO-03" ]) [k part:q name:@"serato" status:SKP value:nil evidence:nil notes:why];
        k.scratch[@"serato_tried"] = @NO;
        return;
    }
    k.scratch[@"serato_tried"] = @YES;
    NSString *who = [NSString stringWithFormat:@"Serato DJ Pro 2.5.5 at %@", kit_tilde(run[@"path"])];
    double opened = [k.be now];
    /* Serato's deck numbering (kit_serato_numbering), with four decks; with two, nothing to choose. A tester's answers about
       Serato's decks are read through it. */
    kit_serato_numbering(k, @"serato.numbering", channels(k), NO, @"two channels");
    NSString *offer = [k ask:@"serato.offer" en:@"Did Serato offer to install a driver for the mixer?" es:@"¿Ha ofrecido Serato instalar un driver para el mezclador?" kind:KitAskYesNo];
    [k part:@"SERATO-01" name:@"no_install_offer" status:offer ? ANS : SKP value:@{ @"offered_install": offer ? @([offer isEqual:@"y"]) : [NSNull null] } evidence:nil notes:who];
    if (k.model->bit == KM64) {
        __block double accepted = -1;
        NSString *a = [k ask:@"serato.accept" en:@"Press Return when Serato shows the mixer as connected (its controls working), or type x if it hasn't after a minute."
                          es:@"Pulsa Retorno cuando Serato muestre el mezclador conectado (sus controles funcionando), o escribe x si no lo ha hecho en un minuto." kind:KitAskDo];
        if (a) accepted = [k.be now] - opened;
        NSString *faders = a ? [k ask:@"serato.faders64" en:@"Do the mixer's faders move Serato's?" es:@"¿Mueven los faders del mezclador los de Serato?" kind:KitAskYesNo] : nil;
        NSArray *answers = sysexes(midi_messages([k reportsFrom:t0 to:[k.be now]]));
        NSMutableArray *hs = [NSMutableArray array];
        for (NSDictionary *s in answers) if ([s[@"bytes"] length] >= 4 && ((const uint8_t *)[s[@"bytes"] bytes])[1] == 0x00) [hs addObject:@{ @"t_from_open_s": num([s[@"t"] doubleValue] - opened), @"length": @([s[@"bytes"] length]) }];
        [k part:@"HS-07" name:@"serato" status:a ? ANS : FLD
          value:@{ @"accepted_after_s": num(accepted), @"faders_follow": faders ? @([faders isEqual:@"y"]) : [NSNull null], @"mixer_sysex_seen": hs } evidence:nil
          notes:@"the mixer's answers to Serato's requests, as the kit read them (their contents aren't kept)"];
        NSString *decks = [k ask:@"serato.decks64" en:@"Does each Serato deck play through the mixer?" es:@"¿Suena cada deck de Serato a través del mezclador?" kind:KitAskYesNo];
        NSDictionary *d = [k.be audioDeviceInfo];
        NSString *why;
        NSString *counts = serato_counts(k, t0, &why);
        [k part:@"SERATO-03" name:@"audio_device" status:decks ? counts : SKP
          value:@{ @"decks_play": decks ? @([decks isEqual:@"y"]) : [NSNull null], @"mixer_device_name": d[@"name"] ?: [NSNull null], @"other_audio_devices": d[@"other_devices"] ?: @0 }
       evidence:nil notes:[NSString stringWithFormat:@"%@the Mac's other audio devices are counted, never named", decks && why ? [why stringByAppendingString:@"; "] : @""]];
    }
}

static BOOL serato_tried(KitRun *k) { return [k.scratch[@"serato_tried"] boolValue]; }

static void step_serato_dvs(KitRun *k) {
    if (!serato_tried(k)) { [k part:@"SERATO-02" name:@"decks" status:SKP value:nil evidence:nil notes:@"Serato not tried"];
                            [k part:@"API-01" name:@"serato" status:SKP value:nil evidence:nil notes:@"Serato not tried"]; return; }
    NSMutableDictionary *v = [NSMutableDictionary dictionary];
    int yes = 0, asked = 0;
    for (int d = 1; d <= channels(k); d++) {
        NSString *a = [k ask:[NSString stringWithFormat:@"serato.dvs%d", d]
                          en:te(k, d, @"Play timecode into an input of {ch}, with {ch.source} on that input ({ch.source.analogue}); keep {phones.level} down. "
                                "Does the Serato deck it feeds follow the record or CD?")
                          es:ts(k, d, @"Reproduce timecode en una entrada de {ch}, con {ch.source} en esa entrada ({ch.source.analogue}); deja {phones.level} abajo. "
                                "¿Sigue al disco o al CD el deck de Serato que alimenta?") kind:KitAskYesNo];
        v[channel_key(d)] = a ? @([a isEqual:@"y"]) : @"skipped";
        if (a) asked++;
        if ([a isEqual:@"y"]) yes++;
    }
    /* A run carried on later has another clock: Serato's stream is then judged by whether one is running. */
    NSString *why;
    double opened = [k.scratch[@"serato_t0"] doubleValue];
    NSString *counts = serato_counts(k, opened <= [k.be now] ? opened : [k.be now], &why);
    [k part:@"SERATO-02" name:@"decks" status:!asked ? SKP : why ? counts : asked == channels(k) ? ANS : PAR value:v evidence:nil notes:asked ? why : nil];
    /* Serato passes the 0x37 challenge before it runs DVS: decks that follow answer API-01. */
    [k part:@"API-01" name:@"serato" status:!asked ? SKP : why ? counts : yes ? ANS : FLD value:@{ @"dvs_ran": @((BOOL)(yes > 0)) } evidence:nil
      notes:asked && why ? why : @"Serato checks the mixer's answer to its challenge against its own XXTEA result, so DVS running means the answer is right"];
    [k part:@"API-01" name:@"sixtyapitest" status:NAK value:nil evidence:nil notes:NOT_SENT(@"0x37 from the kit")];
}

static void step_serato_controls(KitRun *k) {
    if (!serato_tried(k)) {
        for (NSString *q in @[ @"SERATO-04", @"MIDI-08" ]) [k part:q name:@"serato" status:SKP value:nil evidence:nil notes:@"Serato not tried"];
        if (k.model->bit & KM62S) [k part:@"SERATO-05" name:@"port_b" status:SKP value:nil evidence:nil notes:@"Serato not tried"];
        return;
    }
    NSString *f = ask_t(k, @"serato.faders", 1, @"Move {ch1.fader}: does Serato's fader move with it?", @"Mueve {ch1.fader}: ¿se mueve con él el fader de Serato?", KitAskYesNo);
    NSString *s = ask_t(k, @"serato.selector", 1, @"Turn {ch1.source} between {ch1.source.usb} and its input ({ch1.source.analogue}): does Serato follow?",
                        @"Gira {ch1.source} entre {ch1.source.usb} y su entrada ({ch1.source.analogue}): ¿lo sigue Serato?", KitAskYesNo);
    [k part:@"SERATO-04" name:@"controls" status:f && s ? ANS : f || s ? PAR : SKP
      value:@{ @"faders_follow": f ? @([f isEqual:@"y"]) : [NSNull null], @"input_selector_follows": s ? @([s isEqual:@"y"]) : [NSNull null] } evidence:nil notes:nil];
    NSString *l = ask_t(k, @"serato.lamps", 1, @"Do the mixer's lamps follow Serato (a {q:ch.flexfx} button, a cue button)? Type which lamps light, or \"none\".",
                        @"¿Siguen los pilotos del mezclador a Serato (un botón {q:ch.flexfx}, un botón de cue)? Escribe qué pilotos se encienden, o \"none\".", KitAskText);
    [k part:@"MIDI-08" name:@"serato_lamps" status:l ? PAR : SKP value:@{ @"answer": l ?: [NSNull null] } evidence:nil
      notes:@"what Serato lights through this driver"];
    [k part:@"MIDI-08" name:@"each_lamp" status:NAK value:nil evidence:nil notes:NOT_SENT(@"lamp notes from the kit")];
    if (k.model->bit & KM62S) {
        __weak KitRun *w = k;
        BOOL onB = [k waitFor:@"serato.portb" en:te(k, 1, @"Move the USB cable to {rear.usb_b} on the back of the mixer (if it isn't there), and wait for Serato to find the mixer. Or type x.")
                           es:ts(k, 1, @"Pasa el cable USB a {rear.usb_b} de la parte trasera del mezclador (si no está ya), y espera a que Serato encuentre el mezclador. O escribe x.")
                        until:^BOOL { RaneStatusPacket st; return [w statusNow:&st] && st.connected && st.port_a == 2; } timeout:KIT_WAIT_PERSON];
        NSString *b = onB ? ask_t(k, @"serato.portb.selector", 1, @"Turn {ch1.source} between {ch1.source.usb} and its input ({ch1.source.analogue}): does Serato follow?",
                                  @"Gira {ch1.source} entre {ch1.source.usb} y su entrada ({ch1.source.analogue}): ¿lo sigue Serato?", KitAskYesNo) : nil;
        [k part:@"SERATO-05" name:@"port_b" status:b ? ANS : SKP value:@{ @"follows_on_b": b ? @([b isEqual:@"y"]) : [NSNull null] } evidence:nil notes:nil];
    }
}

/* The mixer's BPM, from the last BPM sysex in msgs: F0 17 54, eight data bytes, F7 (docs/SIXTY-MIDI.md, "The BPM sysex").
   The BPM x 100 is the low nibbles of bytes 5 to 8 [measured: #12, #13]; byte 4 is its source, 0 manual and 1 Serato, and
   byte 10 the beat multiplier [inferred], so they are recorded as they came. nil if there was none. */
static NSDictionary *mixer_bpm(NSArray<NSDictionary *> *msgs) {
    NSDictionary *out = nil;
    for (NSDictionary *s in sysexes(msgs)) {
        NSData *d = s[@"bytes"];
        const uint8_t *b = d.bytes;
        if (d.length != 12 || b[1] != 0x17 || b[2] != 0x54) continue;
        int v = 0;
        for (int i = 5; i <= 8; i++) v = v << 4 | (b[i] & 15);
        out = @{ @"bpm": @(v / 100.0), @"source_byte": @(b[4]), @"multiplier_byte": @(b[10]), @"sysex": hexd(d) };
    }
    return out;
}
/* Ask the mixer for its state, and take the BPM from what comes. */
static id bpm_now(KitRun *k) {
    double t0 = [k.be now];
    ask_state(k, t0);
    return mixer_bpm(midi_messages([k reportsFrom:t0 to:INFINITY])) ?: [NSNull null];
}
/* The first number in what the tester typed, with a point or a comma; 0 if there is none. */
static double typed_number(NSString *a) {
    NSRange r = a ? [a rangeOfString:@"[0-9]+([.,][0-9]+)?" options:NSRegularExpressionSearch] : NSMakeRange(NSNotFound, 0);
    return r.location == NSNotFound ? 0 : [[a substringWithRange:r] stringByReplacingOccurrencesOfString:@"," withString:@"."].doubleValue;
}
/* The mixer shows 120.00 on source S with no BPM from Serato [inferred: #12 and #13 both gave it with Serato closed], so a
   track within KIT_BPM_CLEAR of it proves nothing. KIT_BPM_TOLERANCE allows for the pitch moving between the tester's
   reading and the mixer's answer, and for rounding. */
#define KIT_BPM_OWN 120.0
#define KIT_BPM_CLEAR 1.0
#define KIT_BPM_TOLERANCE 0.5

/* The mixer's BPM follows Serato's (SERATO-07). It follows only once it is told to, by a FLEXFX button or, on the Sixty-Two
   and Sixty-Four, by choosing source S; so the kit gets it there first, then compares the BPM Serato shows, which the
   tester types, with the one the mixer sends. */
static void step_serato_bpm(KitRun *k) {
    if (!serato_tried(k)) { [k part:@"SERATO-07" name:@"bpm" status:SKP value:nil evidence:nil notes:@"Serato not tried"]; return; }
    BOOL letters = k.model->bit != KM68;   /* the Sixty-Eight shows no source letter, only a flashing asterisk */
    NSMutableDictionary *v = [NSMutableDictionary dictionary];
    v[@"mixer_before"] = bpm_now(k);
    /* A track whose BPM can't be the mixer's own 120.00. */
    NSString *a = ask_t(k, @"serato.bpm", 1, @"Play a track with a BPM in Serato, with {phones.level} down, and leave it playing. Type the BPM Serato shows for it.",
                        @"Reproduce en Serato un tema con BPM, con {phones.level} abajo, y déjalo sonando. Escribe el BPM que muestra Serato.", KitAskText);
    if (a && fabs(typed_number(a) - KIT_BPM_OWN) <= KIT_BPM_CLEAR)
        a = ask_t(k, @"serato.bpm.other", 1, @"The mixer can show 120 by itself, so play a track with another BPM, and leave it playing. Type the BPM Serato shows for it.",
                  @"El mezclador puede mostrar 120 por sí solo, así que reproduce un tema con otro BPM y déjalo sonando. Escribe el BPM que muestra Serato.", KitAskText);
    double track = typed_number(a);
    v[@"serato_bpm"] = track > 0 ? @(track) : [NSNull null];
    if (track <= 0 || fabs(track - KIT_BPM_OWN) <= KIT_BPM_CLEAR) {
        v[@"result"] = @"not compared";
        [k part:@"SERATO-07" name:@"bpm" status:a ? PAR : SKP value:v evidence:nil
          notes:!a ? @"no track played" : track > 0 ? @"the track's BPM is within 1 of 120, which the mixer shows by itself" : @"no BPM typed"];
        return;
    }
    /* Get the mixer to follow: as it is, then the FLEXFX button, then TAP and BEAT. */
    NSString *flexEn = @"With no other {q:ch.flexfx} button on, press the one on the channel the track plays on (if it is on already, press it off and on again). Press Return.";
    NSString *flexEs = @"Sin ningún otro botón {q:ch.flexfx} encendido, pulsa el del canal en el que suena el tema (si ya está encendido, apágalo y enciéndelo otra vez). Pulsa Retorno.";
    BOOL on = NO, flex = NO;
    NSMutableArray *shown = [NSMutableArray array];
    if (letters) {
        NSString *askEn = @"Which character does {fx.display} show just after the BPM: *, S, A or B? Type it.";
        NSString *askEs = @"¿Qué carácter muestra {fx.display} justo después del BPM: *, S, A o B? Escríbelo.";
        for (int way = 0; way < 3 && !on; way++) {
            if (way == 1 && !(flex = ask_t(k, @"serato.bpm.flexfx", 1, flexEn, flexEs, KitAskDo) != nil)) continue;
            if (way == 2 && !ask_t(k, @"serato.bpm.tap", 1, @"Hold {fx.tap} and push {fx.beat} until {fx.display} shows S after the BPM (if the word BPM flashes, press the joystick in once first). Press Return.",
                                   @"Mantén pulsado {fx.tap} y empuja {fx.beat} hasta que {fx.display} muestre S después del BPM (si la palabra BPM parpadea, pulsa antes el joystick una vez). Pulsa Retorno.", KitAskDo)) continue;
            NSString *c = ask_t(k, way ? [NSString stringWithFormat:@"serato.bpm.source%d", way + 1] : @"serato.bpm.source", 1, askEn, askEs, KitAskText);
            [shown addObject:@{ @"after": way == 0 ? @"nothing" : way == 1 ? @"the FLEXFX button" : @"TAP and BEAT", @"shows": c ?: [NSNull null], @"mixer": bpm_now(k) }];
            on = [c.uppercaseString hasPrefix:@"S"];
        }
    } else if ((flex = ask_t(k, @"serato.bpm.flexfx", 1, flexEn, flexEs, KitAskDo) != nil)) {
        NSString *c = ask_t(k, @"serato.bpm.star", 1, @"Does an asterisk (*) flash by the BPM on {fx.display}?", @"¿Parpadea un asterisco (*) junto al BPM en {fx.display}?", KitAskYesNo);
        [shown addObject:@{ @"after": @"the FLEXFX button", @"shows": [c isEqual:@"y"] ? @"* flashing" : [c isEqual:@"n"] ? @"no flashing *" : [NSNull null], @"mixer": bpm_now(k) }];
        on = [c isEqual:@"y"];
    }
    v[@"display_source"] = shown;
    /* The two BPMs at the same moment. */
    double now = on ? typed_number(ask_t(k, @"serato.bpm.now", 1, @"With the track still playing, type the BPM Serato shows for it now.",
                                         @"Con el tema todavía sonando, escribe el BPM que muestra Serato ahora.", KitAskText)) : 0;
    id after = bpm_now(k);
    double mixer = after == [NSNull null] ? 0 : [after[@"bpm"] doubleValue];
    v[@"serato_bpm_now"] = now > 0 ? @(now) : [NSNull null];
    v[@"mixer_after"] = after;
    /* 120.00 never counts as a match, as the pitch may have brought the track to it. */
    BOOL compared = on && now > 0 && mixer > 0 && fabs(now - KIT_BPM_OWN) > KIT_BPM_CLEAR;
    BOOL matched = compared && fabs(now - mixer) <= KIT_BPM_TOLERANCE;
    v[@"result"] = matched ? @"matched" : !on ? (letters ? @"never reached S" : @"the asterisk never flashed")
                 : compared ? (letters ? @"on S but not matched" : @"the asterisk flashed but not matched") : @"not compared";
    if (compared) v[@"difference_bpm"] = @(round(fabs(now - mixer) * 100) / 100);
    /* The buttons pressed since Serato opened, FLEXFX and TAP among them, and the mixer's own BPM messages. */
    double opened = [k.scratch[@"serato_t0"] doubleValue];
    NSArray *msgs = midi_messages([k reportsFrom:opened <= [k.be now] ? opened : 0 to:[k.be now]]);
    NSMutableArray *notes = [NSMutableArray array], *sx = [NSMutableArray array];
    for (NSDictionary *m in msgs) {
        const uint8_t *b = [m[@"bytes"] bytes];
        if (![m[@"sysex"] boolValue] && [m[@"bytes"] length] == 3 && (b[0] & 0xF0) == 0x90 && b[2] && notes.count < 60)
            [notes addObject:@{ @"t": num([m[@"t"] doubleValue]), @"channel": @((b[0] & 15) + 1), @"note": @(b[1]) }];
        else if ([m[@"sysex"] boolValue] && [m[@"bytes"] length] == 12 && b[2] == 0x54 && ![sx containsObject:hexd(m[@"bytes"])] && sx.count < 20)
            [sx addObject:hexd(m[@"bytes"])];
    }
    v[@"buttons_pressed"] = notes;
    v[@"sysex_from_mixer"] = sx;
    if (flex) ask_t(k, @"serato.bpm.off", 1, @"Press that {q:ch.flexfx} button again, so it is off. Press Return.", @"Pulsa otra vez ese botón {q:ch.flexfx}, para apagarlo. Pulsa Retorno.", KitAskDo);
    [k part:@"SERATO-07" name:@"bpm" status:matched ? ANS : PAR value:v evidence:nil
      notes:[NSString stringWithFormat:@"%@: the BPM Serato showed against the mixer's own BPM message, within %.1f; what Serato sends the mixer goes through the MIDI driver, which the kit can't see",
             v[@"result"], KIT_BPM_TOLERANCE]];
}

/* Serato quits before the steps at the mixer, on every model: nothing else may talk to the mixer while the kit does.
   That includes a version other than 2.5.5 that the tester opened at serato.open. */
static void step_serato_quit(KitRun *k) {
    if (!serato_tried(k) && ![k.be seratoRunning]) { [k resultLine:@"SKIP" text:kit_l(@"Serato DJ Pro wasn't opened", @"Serato DJ Pro no se abrió")]; return; }
    ask_serato_quit(k, @"serato.quit", @"Quit Serato DJ Pro now. Press Return.", @"Cierra ahora Serato DJ Pro. Pulsa Retorno.");
}

/* ============================================================================
 * 8. After: a reinstall, the diagnostic, the whole run's reports, uninstall
 * ============================================================================ */

/* Whether the driver's log has the MIDI driver's line about lost 'sixq' notifications (tp_backstop in
   midi/transport_hal.c), from this driver. The log can reach back to before an install, and 0.1.3 and earlier log the
   line for a beat-clock report that was only waiting: a line counts only while the version that last said it started
   in MIDIServer is the installed one. Lines before the first such start count only if there is none: with the
   notifications really lost, each later start logs the line again. */
static BOOL safety_net_logged(KitRun *k, NSString *log) {
    NSString *mine = [NSString stringWithFormat:@"SixtyMidiDriver %@ started", [k.be installed][@"driver_version"] ?: @(SIXTY_VERSION)];
    BOOL counts = ![log containsString:@" started (interface version"];
    for (NSString *line in [log componentsSeparatedByString:@"\n"]) {
        if ([line containsString:@" started (interface version"]) counts = [line containsString:mine];
        else if (counts && [line containsString:@"safety-net read"]) return YES;
    }
    return NO;
}

static void step_reinstall(KitRun *k) {
    double t0 = [k.be now];
    if (![k ask:@"sys.reinstall" en:@"Optional: run Install.command again now; it restarts the Mac's audio and MIDI. Press Return when it has finished, or type x."
              es:@"Opcional: ejecuta otra vez Instalar.command; reinicia el audio y el MIDI del Mac. Pulsa Retorno cuando termine, o escribe x." kind:KitAskDo]) {
        [k part:@"SYS-03" name:@"after_restart" status:SKP value:nil evidence:nil notes:nil];
        return;
    }
    /* coreaudiod and MIDIServer have restarted: wait for the device, and listen to CoreMIDI afresh. */
    double until = [k.be now] + 60;
    while ([k.be now] < until && ![k.be driverDevice:NULL]) [k.be sleep:0.5];
    [k.be midiClose];
    [k reopenMidi];
    until = [k.be now] + 20;
    while ([k.be now] < until && [[k.be midiInfo][@"offline"] boolValue]) [k.be sleep:0.5];
    double ts = [k.be now];
    [k midiSend:state_request()];
    NSDictionary *m = wait_midi(k, ts, 1.0, is_message);
    NSString *log = [k.be driverLogSince:t0];
    BOOL net = safety_net_logged(k, log);
    [k part:@"SYS-03" name:@"after_restart" status:ANS
      value:@{ @"coremidi_answered": @((BOOL)(m != nil)), @"safety_net_log_line": net || ![log containsString:KIT_LOG_UNREAD] ? @(net) : [NSNull null] } evidence:nil
      notes:@"a safety-net line means the MIDI driver's 'sixq' listener didn't survive the coreaudiod restart"];
}

/* USB-06: whether the mixer's USB connection held over the run, by the driver's log, and by the counts macOS keeps for the USB ports to it, at the
   start (step_usb_registry) and now: a connection that dropped in between shows, and on which port. */
static void step_end_usb(KitRun *k) {
    NSArray *(^lines)(NSString *) = ^NSArray *(NSString *s) {
        return [[s componentsSeparatedByString:@"\n"] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"length > 0"]];
    };
    NSArray *start = lines(k.scratch[@"usb_ports_start"] ?: @""), *end = lines([k.be usbPorts] ?: @"");
    if (![start.firstObject hasPrefix:@"port of "])
        [k part:@"USB-06" name:@"ports" status:SKP value:nil evidence:nil
          notes:start.count ? [@"no counts at the start: " stringByAppendingString:start[0]] : @"no counts at the start"];
    else
        [k part:@"USB-06" name:@"ports" status:ANS value:@{ @"start": start, @"end": end, @"same": @([start isEqual:end]) } evidence:nil
          notes:@"macOS's own counts for each USB port to the mixer; each replug a step asks for is a connection more"];
    /* Where the driver's log has more disconnects than the steps account for, the tester is asked once whether they did it:
       only they can tell a pulled cable from a poor one. Those of a session a safety stop ended count too. */
    int n = k.noDriver ? -1 : disconnects_since(k, k.usbSince), expected = k.unplugsExpected;
    if (n < 0) {
        [k part:@"USB-06" name:@"unplugged" status:SKP value:nil evidence:nil
          notes:k.noDriver ? @"not known: the driver had no device for the mixer" : @"not known: the driver's log couldn't be read"];
        return;
    }
    n += [k.scratch[@"usb_disconnects"] intValue];
    expected += [k.scratch[@"usb_disconnects_expected"] intValue];
    NSMutableDictionary *v = [@{ @"disconnects": @(n), @"expected": @(expected) } mutableCopy];
    if (n <= expected) {
        [k part:@"USB-06" name:@"unplugged" status:ANS value:v evidence:nil notes:@"no disconnect that no step asked for"];
        return;
    }
    /* Nobody to ask, or a run that has stopped, which must still write its zip: the counts alone. */
    if (k.stopped) {
        k.scratch[@"usb_disconnects"] = @(n);
        k.scratch[@"usb_disconnects_expected"] = @(expected);
    }
    NSString *a = k.stopped || k.nobody ? nil
        : [k ask:@"end.unplugged" en:@"Did you unplug the mixer? It was disconnected during the test."
              es:@"¿Has desconectado el mezclador? Se desconectó durante la prueba." kind:KitAskYesNo];
    v[@"tester_unplugged_it"] = [a isEqual:@"y"] ? @YES : [a isEqual:@"n"] ? @NO : [NSNull null];
    [k part:@"USB-06" name:@"unplugged" status:a ? ANS : PAR value:v evidence:nil
      notes:k.stopped ? @"disconnected when no step asked for it; not asked about: the kit had stopped"
          : k.nobody ? @"disconnected when no step asked for it; not asked about: nobody at the mixer"
          : a ? @"disconnected when no step asked for it" : @"disconnected when no step asked for it; no answer"];
}

/* FMT-03 from the driver's log, over every capture stream of the run. The driver checks in every build that the
   mixer's capture samples are finite, and at each stream's stop, only if any weren't, logs one error line
   (cap_log_assumptions in plugin/SixtyDevice.m):
       capture: assumption broken: <n> of <m> samples were NaN or infinite (replaced with silence)
   Every stream captures [read: the driver streams both ways at once], so each such line gives a stream's n and m,
   and no line across the run's streams means none had a non-finite sample. The log covers the run when it shows a
   stream start for each stream the kit started, and a stop after the last one; and only a driver of the kit's own
   version is known to log the line. */
static void step_nonfinite(KitRun *k) {
    NSString *log = [k scrub:[k.be driverLogSince:k.runStart]];
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"capture: assumption broken: ([0-9]+) of ([0-9]+) samples were NaN or infinite"
                                                                        options:0 error:nil];
    NSMutableArray *found = [NSMutableArray array], *streamLines = [NSMutableArray array];
    NSUInteger starts = 0;
    unsigned long long bad = 0, seen = 0;
    BOOL lastStopped = NO;
    /* Each stream's start and stop, and each assumption line, in order. */
    for (NSString *line in [log componentsSeparatedByString:@"\n"]) {
        NSTextCheckingResult *m = [re firstMatchInString:line options:0 range:NSMakeRange(0, line.length)];
        if (m) {
            bad += strtoull([line substringWithRange:[m rangeAtIndex:1]].UTF8String, NULL, 10);
            seen += strtoull([line substringWithRange:[m rangeAtIndex:2]].UTF8String, NULL, 10);
            [found addObject:line];
        } else if ([line containsString:@"Streaming started"]) {
            starts++;
            lastStopped = NO;
        } else if ([line containsString:@"Streaming stopped"]) {
            lastStopped = YES;
        } else {
            continue;
        }
        [streamLines addObject:line];
    }
    /* Whether the log covers the run, and if not, why. */
    int ran = [k.scratch[@"streams_run"] intValue];
    NSMutableArray *gaps = [NSMutableArray array];
    if (!log.length || [log containsString:KIT_LOG_UNREAD]) [gaps addObject:@"the driver's log couldn't be read"];
    else if (starts < (NSUInteger)ran)
        [gaps addObject:[NSString stringWithFormat:@"the driver's log from the run's start shows %lu stream starts, fewer than the %d streams the kit started: it doesn't cover the run",
                         (unsigned long)starts, ran]];
    else if (!lastStopped) [gaps addObject:@"the driver's log has no stop after the last stream's start, so that stream's line may be missing"];
    if (![k.config[@"driver_version"] isEqual:k.config[@"kit_version"]])
        [gaps addObject:[NSString stringWithFormat:@"the driver (%@) isn't the kit's version (%@): whether it logs the line isn't known",
                         k.config[@"driver_version"], k.config[@"kit_version"]]];
    /* The evidence: the stream lines and the assumption lines, or a note that there were none. */
    NSString *none = [NSString stringWithFormat:@"# No \"capture: assumption broken\" line in the %lu streams the log shows.\n", (unsigned long)starts];
    NSString *ev = [k writeText:[NSString stringWithFormat:@"# The driver's log from the run's start (FMT-03): each stream's start and stop, and each "
                                 "\"capture: assumption broken\" line, which the driver logs at a stream's stop only if a capture sample wasn't finite.\n%@%@%@",
                                 found.count ? @"" : none, [streamLines componentsJoinedByString:@"\n"], streamLines.count ? @"\n" : @""]
                           name:@"captures/driver-log-capture.txt"];
    NSString *what = found.count ? [NSString stringWithFormat:@"%lu of %lu streams had non-finite samples, made silence by the driver: %llu of the %llu samples those streams captured",
                                    (unsigned long)found.count, (unsigned long)starts, bad, seen]
                                 : [NSString stringWithFormat:@"no non-finite sample in the %lu capture streams: the driver logs a line at a stream's stop only if it had one",
                                    (unsigned long)starts];
    [gaps addObject:what];
    [k part:@"FMT-03" name:@"driver_log" status:gaps.count == 1 ? ANS : PAR
      value:@{ @"streams": @(starts), @"streams_the_kit_started": @(ran), @"streams_with_nonfinite": @(found.count), @"nonfinite_samples": @(bad),
               @"samples_seen": found.count ? @(seen) : [NSNull null], @"lines": found }
   evidence:@[ ev ] notes:[gaps componentsJoinedByString:@"; "]];
}

/* SYS-08 from a diagnostic taken before installing, with Rane's driver still there, on Apple silicon. */
static void step_pre_install(KitRun *k) {
    for (NSString *d in [k.be diagnostics]) {
        NSRange r = [d rangeOfString:@"== Rane's MIDI plug-ins (SYS-08)"];
        if (r.location == NSNotFound) continue;
        NSString *block = [d substringFromIndex:r.location];
        NSRange end = [block rangeOfString:@"\n==" options:0 range:NSMakeRange(3, block.length - 3)];
        if (end.location != NSNotFound) block = [block substringToIndex:end.location];
        BOOL before = [d containsString:@"driver_installed: no"], present = [block containsString:@"MidiDriver.plugin: "];
        if (!before || !present) continue;
        NSString *ev = [k writeText:block name:@"captures/pre-install-diagnostic-sys08.txt"];
        BOOL listed = [block containsString:@"coremidi_lists_rane_device: yes"] || [block containsString:@"coremidi_lists_rane_device: no"];
        [k part:@"SYS-08" name:@"pre_install" status:listed ? ANS : PAR
          value:@{ @"apple_silicon": @([d containsString:@"arch: Apple silicon"]) } evidence:@[ ev ]
          notes:@"from the diagnostic run before installing, with Rane's driver installed"];
        return;
    }
    [k part:@"SYS-08" name:@"pre_install" status:SKP value:nil evidence:nil
      notes:@"no diagnostic taken before installing, with Rane's driver still installed, was on the Desktop"];
}

/* The whole run's reports: what they say about the mixer's MIDI (HID-03, MIDI-02, MIDI-04, MIDI-07,
   MIDI-09, HS-05, SYS-01), and the driver's log. */
static NSArray *reports_from_file(KitRun *k) {
    NSString *text = [NSString stringWithContentsOfFile:[k.outDir stringByAppendingPathComponent:[k capture:@"hid-reports.txt"]] encoding:NSUTF8StringEncoding error:nil];
    NSMutableArray *out = [NSMutableArray array];
    int session = 0;
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if ([line hasPrefix:@"# session"]) { session++; continue; }
        if (![line hasPrefix:@"t="]) continue;
        NSArray *f = [line componentsSeparatedByString:@" "];
        NSMutableData *d = [NSMutableData data];
        for (NSUInteger i = 1; i < f.count; i++) { uint8_t b = (uint8_t)strtoul([f[i] UTF8String], NULL, 16); [d appendBytes:&b length:1]; }
        if (d.length == KIT_REPORT_LEN) [out addObject:@{ @"t": @([[f[0] substringFromIndex:2] doubleValue] + session * 1e6), @"bytes": d }];
    }
    return out;
}

static void step_end_analysis(KitRun *k) {
    NSArray *reps = reports_from_file(k);
    /* HID-03: bytes 1-4 of every report. */
    NSCountedSet *tags = [NSCountedSet set];
    for (NSDictionary *r in reps) [tags addObject:hexs((const uint8_t *)[r[@"bytes"] bytes] + 1, 4)];
    NSMutableDictionary *tv = [NSMutableDictionary dictionary];
    for (NSString *t in tags) tv[t] = @([tags countForObject:t]);
    NSString *expect = [NSString stringWithFormat:@"1c c5 00 %02x", k.sm->pid & 0xFF];
    [k part:@"HID-03" name:@"report_bytes_1_4" status:reps.count ? ANS : FLD value:@{ @"counts": tv, @"expected": expect, @"all_expected": @((BOOL)(tags.count == 1 && [tags containsObject:expect])) }
   evidence:@[ [k capture:@"hid-reports.txt"] ] notes:nil];
    NSArray *msgs = midi_messages(reps);
    /* MIDI-02: the channels of channel messages as the mixer sends them. */
    if (k.model->bit & (KM61 | KM68)) {
        NSCountedSet *ch = [NSCountedSet set];
        for (NSDictionary *m in msgs) { const uint8_t *b = [m[@"bytes"] bytes]; if (b[0] >= 0x80 && b[0] < 0xF0) [ch addObject:@((b[0] & 0x0F) + 1)]; }
        NSMutableDictionary *cv = [NSMutableDictionary dictionary];
        for (NSNumber *c in ch) cv[c.stringValue] = @([ch countForObject:c]);
        [k part:@"MIDI-02" name:@"raw_channels" status:ch.count ? ANS : FLD value:cv evidence:@[ [k capture:@"hid-reports.txt"] ] notes:@"messages per channel, before the MIDI driver's channel setting"];
    }
    /* MIDI-04: running status, over the messages it can apply to: not the beat clock. */
    NSArray *said = [msgs filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"realtime != YES"]];
    NSUInteger run = [[msgs filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"running == YES"]] count];
    NSUInteger orphan = [[msgs filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"orphan == YES"]] count];
    [k part:@"MIDI-04" name:@"running_status" status:said.count ? ANS : FLD value:@{ @"messages": @(said.count), @"running_status": @(run), @"data_with_no_status": @(orphan) }
   evidence:@[ [k capture:@"hid-reports.txt"] ] notes:nil];
    /* MIDI-07: sysex across reports; MIDI-09: real-time bytes. */
    NSArray *sx = sysexes(msgs);
    NSArray *span = [sx filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"spans == YES"]];
    NSUInteger longest = 0;
    for (NSDictionary *s in sx) longest = MAX(longest, [s[@"bytes"] length]);
    [k part:@"MIDI-07" name:@"from_mixer" status:ANS value:@{ @"sysex": @(sx.count), @"spanning_reports": @(span.count), @"longest": @(longest) }
   evidence:@[ [k capture:@"hid-reports.txt"] ] notes:nil];
    NSArray *rt = [msgs filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"realtime == YES"]];
    NSUInteger f8 = 0;
    double t0 = INFINITY, t1 = -INFINITY;
    for (NSDictionary *m in rt) if (((const uint8_t *)[m[@"bytes"] bytes])[0] == 0xF8) { f8++; t0 = fmin(t0, [m[@"t"] doubleValue]); t1 = fmax(t1, [m[@"t"] doubleValue]); }
    [k part:@"MIDI-09" name:@"to_host" status:ANS value:@{ @"f8_bytes": @(f8), @"f8_per_second": num(f8 > 1 && t1 > t0 ? (f8 - 1) / (t1 - t0) : 0), @"realtime_bytes": @(rt.count) }
   evidence:@[ [k capture:@"hid-reports.txt"] ] notes:@"the raw reports, before the MIDI driver's beat-clock setting"];
    [k part:@"MIDI-09" name:@"from_host" status:NAK value:nil evidence:nil notes:NOT_SENT(@"beat clock to the mixer")];
    if (k.model->bit == KM64) {
        NSMutableArray *other = [NSMutableArray array];
        for (NSDictionary *s in sx) { const uint8_t *b = [s[@"bytes"] bytes]; if ([s[@"bytes"] length] > 2 && !(b[1] == 0x00 && b[2] == 0x20)) [other addObject:hexs(b, MIN([s[@"bytes"] length], (NSUInteger)8))]; }
        [k part:@"HS-05" name:@"whole_run" status:ANS value:@{ @"other_sysex": other } evidence:@[ [k capture:@"hid-reports.txt"] ] notes:@"sysex from the mixer that isn't a handshake answer, over the whole run"];
    }
    /* The driver's log: this subsystem only, scrubbed; SYS-01's safety-net line. */
    NSString *log = [k.be driverLogSince:-1800];
    NSString *ev = [k writeText:log name:@"driver-log.txt"];
    BOOL net = safety_net_logged(k, log), unread = [log containsString:KIT_LOG_UNREAD];
    [k part:@"SYS-01" name:@"no_safety_net" status:net ? FLD : unread ? PAR : ANS value:@{ @"safety_net_line": net || !unread ? @(net) : [NSNull null] } evidence:@[ ev ]
      notes:!net && unread ? @"not known: the system log couldn't be read" : net ? @"the 250 ms safety-net read found reports that no 'sixq' notification followed: the notifications may not reach MIDIServer"
                : @"no line from the 250 ms safety-net read means the 'sixq' notifications reach MIDIServer"];
}

static void step_uninstall(KitRun *k) {
    if (![k ask:@"end.uninstall" en:@"Last, if you want to: run Uninstall.command now, and press Return when it has finished. Or type x to keep the driver."
              es:@"Por último, si quieres: ejecuta ahora Desinstalar.command y pulsa Retorno cuando termine. O escribe x para conservar el driver." kind:KitAskDo]) {
        [k check:@"uninstall: nothing of the driver left" result:@"skip" detail:@"kept installed"];
        return;
    }
    NSDictionary *paths = [k.be installed][@"kit_paths"];
    NSMutableArray *left = [NSMutableArray array];
    for (NSString *p in paths) if ([paths[p] boolValue]) [left addObject:p];
    [k check:@"uninstall: nothing of the driver left" result:left.count ? @"fail" : @"pass"
      detail:left.count ? [left componentsJoinedByString:@", "] : [NSString stringWithFormat:@"%lu paths checked", (unsigned long)paths.count]];
}

/* The diagnostic, taken now with the driver installed, in the results folder: the zip then holds everything an issue
   needs, and no separate diagnostic is asked for. */
static void step_diagnostic(KitRun *k) {
    NSString *d = [k.be diagnosticNow];
    if (!d.length) {
        [k check:@"the diagnostic, in the results" result:@"fail"
          detail:[NSString stringWithFormat:@"%@ --stdout gave nothing", @(k.box->diag).lastPathComponent]];
        return;
    }
    NSString *file = [k writeText:d name:@"diagnostic.txt"];
    [k check:@"the diagnostic, in the results" result:@"pass" detail:file];
    /* A question its row says the diagnostic answers (an SL box's reports the driver doesn't know, which its log holds). */
    for (NSString *q in k.step ? [@(k.step->ids) componentsSeparatedByString:@","] : @[])
        if (q.length) [k part:q name:@"diagnostic" status:ANS value:nil evidence:@[ file ] notes:@"in diagnostic.txt: the driver's log of what the box sent that it doesn't know"];
}

/* ============================================================================
 * The tables
 * ============================================================================ */

/* The steps a box's rows run with their facts in the row (the SL boxes'). */
#include "steps_box.inc.m"

/* Every box's table (tools/kit/boxes/<box>.json, made a header by tools/kit/gen-boxes.py): its models, questions and
   steps, each step a row naming the function above that runs it. */
#include "KitBoxes.h"
