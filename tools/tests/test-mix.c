// test-mix.c: plugin/SixtyMix.h on the host, no mixer needed (make mixtest). Ported from the SL 4's (its
// 625c48e, in 1.4.1), for the mixers' float samples and their 8 or 10 output channels. Prints PASS or FAIL
// for each case, then the summary; exit status 0 = every case passed.
#include <math.h>
#include <stdio.h>
#include <string.h>
#include "SixtyMix.h"

#define NCH_MAX 10
#define FRAMES 192
static int fails;

static void check(int ok, const char *what) {
    printf("%s  %s\n", ok ? "PASS" : "FAIL", what);
    if (!ok) fails++;
}

// A buffer with a quiet sine on every channel, so a channel that was silenced is told apart.
static void fill(float *b, int nch) {
    for (int f = 0; f < FRAMES; f++)
        for (int c = 0; c < nch; c++) b[f * nch + c] = 0.5f * sinf(0.05f * (float)f + (float)c);
}
static int same(const float *a, const float *b, int c, int nch) {
    for (int f = 0; f < FRAMES; f++) if (a[f * nch + c] != b[f * nch + c]) return 0;
    return 1;
}
static int silent(const float *b, int c, int nch) {
    for (int f = 0; f < FRAMES; f++) if (b[f * nch + c] != 0.0f) return 0;
    return 1;
}

// The mute, on a buffer of nch channels: 10 (the Sixty-Four and Sixty-Eight) and 8 (the Sixty-One and Sixty-Two).
static void mute_cases(int nch) {
    float ref[FRAMES * NCH_MAX], b[FRAMES * NCH_MAX], keep[FRAMES * NCH_MAX];
    char what[160];
    size_t sz = (size_t)FRAMES * nch * sizeof(float);
    fill(ref, nch);

    // Audio, overs up to +24 dBFS included, is untouched.
    memcpy(b, ref, sz);
    b[5 * nch + 2] = 1.5f; b[6 * nch + 3] = -16.0f; b[7 * nch + 4] = 16.0f;
    memcpy(keep, b, sz);
    uint32_t n = mix_mute_non_audio(b, FRAMES, nch);
    int all = 1; for (int c = 0; c < nch; c++) all &= same(b, keep, c, nch);
    snprintf(what, sizeof what, "%d channels: audio with overs up to 16.0 is untouched", nch);
    check(n == 0 && all, what);

    // One NaN on channel 3: that channel silenced for the buffer, the others untouched.
    memcpy(b, ref, sz);
    b[10 * nch + 3] = NAN;
    n = mix_mute_non_audio(b, FRAMES, nch);
    all = 1; for (int c = 0; c < nch; c++) if (c != 3) all &= same(b, ref, c, nch);
    snprintf(what, sizeof what, "%d channels: a NaN silences its channel only (count 1)", nch);
    check(n == 1 && silent(b, 3, nch) && all, what);

    // Infinity, and just over the limit, on the first, the last and a middle channel.
    memcpy(b, ref, sz);
    b[0 * nch + 0] = INFINITY; b[1 * nch + (nch - 1)] = -INFINITY; b[2 * nch + 5] = 16.0001f;
    n = mix_mute_non_audio(b, FRAMES, nch);
    snprintf(what, sizeof what, "%d channels: +-Inf and 16.0001 silence their channels (count 3)", nch);
    check(n == 3 && silent(b, 0, nch) && silent(b, nch - 1, nch) && silent(b, 5, nch) && same(b, ref, 1, nch), what);

    // What Serato DJ Pro 2.5.5 wrote on an SL 4: values around 1e34 on outputs 1-6, mixed with small ones.
    memcpy(b, ref, sz);
    for (int f = 0; f < FRAMES; f++) for (int c = 0; c < 6; c++) b[f * nch + c] = (f % 3) ? 3e34f : 0.25f;
    n = mix_mute_non_audio(b, FRAMES, nch);
    all = 1; for (int c = 0; c < 6; c++) all &= silent(b, c, nch);
    for (int c = 6; c < nch; c++) all &= same(b, ref, c, nch);
    snprintf(what, sizeof what, "%d channels: 1e34 garbage on outputs 1-6: those channels silent, the rest untouched", nch);
    check(n == 6 * (FRAMES - FRAMES / 3) && all, what);
}

int main(void) {
    mute_cases(10);
    mute_cases(8);

    // The sample as the mixer takes it: clipped to full scale, NaN as silence, anything else as it is.
    check(mix_to_mixer(0.0f) == 0.0f && mix_to_mixer(0.25f) == 0.25f && mix_to_mixer(-0.75f) == -0.75f, "mix_to_mixer passes audio as it is");
    check(mix_to_mixer(1.0f) == 1.0f && mix_to_mixer(5.0f) == 1.0f && mix_to_mixer(INFINITY) == 1.0f, "mix_to_mixer clips 1, 5 and +Inf to full scale");
    check(mix_to_mixer(-1.0f) == -1.0f && mix_to_mixer(-INFINITY) == -1.0f, "mix_to_mixer clips -1 and -Inf to full scale");
    check(mix_to_mixer(NAN) == 0.0f && mix_to_mixer(-NAN) == 0.0f, "mix_to_mixer(NaN) = 0");

    if (fails) { printf("test-mix: FAIL (%d)\n", fails); return 1; }
    printf("test-mix: PASS\n");
    return 0;
}
