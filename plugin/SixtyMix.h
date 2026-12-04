/* SixtyMix.h: what the driver does to the clients' mix before it goes to the mixer, kept apart from
   SixtyDevice.m so a host test (tools/test-mix.c, make mixtest) can check it without a mixer. Ported from the
   SL 4's SL4Mix.h (its 625c48e, in 1.4.1).
   - mix_mute_non_audio: a channel's samples in one IO buffer are silenced if any of them isn't audio.
   - mix_to_mixer: one float sample as the mixer takes it: clipped to [-1, 1], a NaN as silence. The mixers
     take 32-bit floats [read: the AS descriptors' bmFormats 0x4; Rane's clipOutputSamples clamps and stores
     the float], where the SL 4 converts to 32-bit integers (its mix_to_s32). */
#pragma once
#include <math.h>
#include <stddef.h>
#include <stdint.h>

/* The largest sample magnitude taken as audio: +24 dBFS. Overs up to it are a client's real audio,
   clipped to full scale by mix_to_mixer as before. Beyond it, or not a number at all, is data that isn't
   audio: on the SL 4, Serato DJ Pro 2.5.5, left running across a sample rate change, wrote values around
   1e34, which clipping turns into a full-scale buzz [measured on an SL 4]. The mixers run at 48 kHz only,
   but a client can send such data for other reasons. */
#define MIX_MAX_AUDIO 16.0f

/* Silence each channel of an interleaved buffer (frames x nch) in which any sample is not finite or
   beyond MIX_MAX_AUDIO, for this buffer. The whole channel, not just the bad samples: data that isn't
   audio has values of every size, and the ones under the limit would still crackle. Returns the number
   of samples that weren't audio (0 = the buffer is untouched). */
static inline uint32_t mix_mute_non_audio(float *buf, uint32_t frames, int nch) {
    uint32_t bad_total = 0;
    for (int c = 0; c < nch; c++) {
        uint32_t bad = 0;
        for (uint32_t f = 0; f < frames; f++)
            if (!(fabsf(buf[(size_t)f * nch + c]) <= MIX_MAX_AUDIO)) bad++;   /* NaN fails <= too */
        if (bad) {
            for (uint32_t f = 0; f < frames; f++) buf[(size_t)f * nch + c] = 0.0f;
            bad_total += bad;
        }
    }
    return bad_total;
}

/* One sample as the mixer takes it: clipped to [-1, 1], as Rane's driver does [read: clipOutputSamples,
   SIXTY-EIGHT.10.9.kext]; a NaN, which the clip lets through, as silence. */
static inline float mix_to_mixer(float v) {
    if (v > 1.0f) return 1.0f;
    if (v < -1.0f) return -1.0f;
    if (isnan(v)) return 0.0f;
    return v;
}
