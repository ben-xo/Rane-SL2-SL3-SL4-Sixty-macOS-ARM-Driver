// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * captest: host-side checks of the capture path, with no mixer attached (make captest).
 *
 * It builds the driver's own source and checks, for every model:
 *   - every sample of the capture fill template reaches the input ring as silence (0), never as a NaN
 *     (the template's samples are NaNs: "Early read" in plugin/SixtyDevice.m);
 *   - a sample the mixer sends that isn't finite (NaN or infinity) becomes silence too;
 *   - a packet slot still holding only the template counts as 0 bytes written;
 *   - a slot holding n frames of finite samples, then the template, counts as exactly n frames, whatever
 *     the samples (0, -0, +-1, denormals, random values);
 *   - a NaN the mixer sends itself (quiet, either sign, as an FPU makes, or a signalling one with
 *     another payload than the fill mark's) in the written data is never taken for the end of it: in
 *     the middle the count is exact, and as the last sample written it never gives a wrong whole-frame
 *     count (the early reader leaves a count off a frame boundary to the completion); and it converts
 *     to silence;
 *   - the fill mark's limit, documented rather than failed: a last sample exactly equal to the mark is
 *     still never a wrong whole-frame count, and only a whole last frame of marks is counted a frame
 *     short (Early read in plugin/SixtyDevice.m: [inferred impossible] from the mixer);
 *   - non-finite samples are counted (g_cap_nonfinite of g_cap_samples, as cap_complete adds them up), and at
 *     stream stop exactly one error line gives the counts in the drivers' shared template; a stream of finite
 *     samples only logs nothing (review lens 39).
 * The two converters it checks, cap_frame_to_float and cap_frame_to_float_live, are the only way bytes
 * from the mixer reach the input ring; everything else written there is silence (cap_fill_silence), and
 * ReadInput hands the HAL silence for any position the ring doesn't hold.
 * Prints PASS or FAIL and exits 0 or 1.
 */
/* The driver's error lines, read here: the count and the last one (cap_log_assumptions). */
#include <stdarg.h>
#include <stdio.h>
static int g_err_lines;
static char g_err_last[256];
static void err_line(const char *fmt, ...) {
    va_list a;
    va_start(a, fmt); vsnprintf(g_err_last, sizeof g_err_last, fmt, a); va_end(a);
    g_err_lines++;
}
#define LOG_ERR(fmt, ...) err_line(fmt, ##__VA_ARGS__)
#include "../../plugin/SixtyDevice.m"
#include <stdlib.h>

static int g_fails;
#define CHECK(cond, ...) do { if (!(cond)) { if (g_fails++ < 20) { printf("FAIL: " __VA_ARGS__); printf("\n"); } } } while (0)

/* A finite sample, including the edge cases. */
static float finite_sample(void) {
    switch (arc4random_uniform(8)) {
        case 0: return 0.0f;
        case 1: return -0.0f;
        case 2: return 1.0f;
        case 3: return -1.0f;
        case 4: {   /* a denormal, either sign */
            uint32_t u = arc4random() & 0x807FFFFFu;
            float v; memcpy(&v, &u, sizeof v); return v;
        }
        default: return (float)arc4random() / (float)UINT32_MAX * 2.0f - 1.0f;
    }
}

/* Both converters give silence for this frame. */
static void check_silence(const uint8_t *q, int nch, const char *what, const char *model, int at) {
    float fr[SIXTY_NCH_IN_MAX], fl[SIXTY_NCH_IN_MAX];
    cap_frame_to_float(q, fr, nch);
    cap_frame_to_float_live(q, fl, nch);
    for (int c = 0; c < nch; c++) {
        CHECK(fr[c] == 0.0f && fl[c] == 0.0f, "%s, %s frame %d channel %d: %g / %g, not silence",
              model, what, at, c, fr[c], fl[c]);
    }
}

int main(void) {
    for (size_t mi = 0; mi < SIXTY_NMODELS; mi++) {
        const SixtyModel *m = &kSixtyModels[mi];
        usb_set_model(m);
        cap_fill_init();
        const int pb = m->pkt_in, fb = m->frame_in, nch = m->nch_in;

        /* Every template frame converts to silence. */
        for (int s = 0; s < CAP_PKTS * pb / fb; s++) check_silence(g_cap_fill + s * fb, nch, "template", m->name, s);

        /* Non-finite samples from the mixer convert to silence. */
        const uint32_t bad[] = { 0x7F800000u, 0xFF800000u, 0x7FC00000u, 0xFFC00000u, 0x7F800001u, 0xFFFFFFFFu };
        for (size_t b = 0; b < sizeof bad / sizeof bad[0]; b++) {
            uint8_t fr[4 * SIXTY_NCH_IN_MAX];
            for (int c = 0; c < nch; c++) memcpy(fr + 4 * c, &bad[b], 4);
            check_silence(fr, nch, "non-finite", m->name, (int)b);
        }

        /* A slot of only the template has nothing written. */
        for (int k = 0; k < CAP_PKTS; k++)
            CHECK(cap_written_bytes(g_cap_fill + k * pb, g_cap_fill + k * pb, pb) == 0,
                  "%s: an unwritten packet %d counts as written", m->name, k);

        /* n frames of finite samples, then the template: exactly n frames, and finite after conversion. */
        uint8_t pkt[SIXTY_PKT_IN_MAX];
        for (int t = 0; t < 20000; t++) {
            int k = (int)arc4random_uniform(CAP_PKTS), n = (int)arc4random_uniform(pb / fb + 1);
            memcpy(pkt, g_cap_fill + k * pb, pb);
            for (int i = 0; i < n * nch; i++) { float v = finite_sample(); memcpy(pkt + 4 * i, &v, 4); }
            int got = cap_written_bytes(pkt, g_cap_fill + k * pb, pb);
            CHECK(got == n * fb, "%s: packet %d with %d frames counts %d bytes, not %d", m->name, k, n, got, n * fb);
            for (int i = 0; i < n; i++) {
                float fr[SIXTY_NCH_IN_MAX];
                cap_frame_to_float(pkt + i * fb, fr, nch);
                for (int c = 0; c < nch; c++) CHECK(isfinite(fr[c]), "%s: a finite sample came out as %g", m->name, fr[c]);
            }
        }

        /* A quiet NaN from the mixer, in the middle of the written frames and as the last sample. */
        const uint32_t qnan[] = { 0x7FC00000u, 0xFFC00000u, 0x7FC12345u, 0xFFFFFFFFu,
                                  0x7F800001u, 0xFFA5A5A4u, 0x7FA5A5A5u, 0xFF812345u };   /* the last four signalling */
        for (int t = 0; t < 8000; t++) {
            int k = (int)arc4random_uniform(CAP_PKTS), n = 1 + (int)arc4random_uniform(pb / fb);
            memcpy(pkt, g_cap_fill + k * pb, pb);
            for (int i = 0; i < n * nch; i++) { float v = finite_sample(); memcpy(pkt + 4 * i, &v, 4); }
            uint32_t q = qnan[arc4random_uniform(8)];
            int at = arc4random_uniform(2) ? n * nch - 1 : (int)arc4random_uniform((uint32_t)(n * nch));
            memcpy(pkt + 4 * at, &q, 4);
            int got = cap_written_bytes(pkt, g_cap_fill + k * pb, pb);
            if (at < n * nch - 1)
                CHECK(got == n * fb, "%s: a mixer NaN %08x mid-packet: %d bytes counted, not %d", m->name, q, got, n * fb);
            else
                CHECK(got == n * fb || got % fb != 0, "%s: a mixer NaN %08x as the last sample: %d bytes counted, "
                      "a whole-frame miscount", m->name, q, got);
            float fr[SIXTY_NCH_IN_MAX], fl[SIXTY_NCH_IN_MAX];
            cap_frame_to_float(pkt + (at / nch) * fb, fr, nch);
            cap_frame_to_float_live(pkt + (at / nch) * fb, fl, nch);
            CHECK(fr[at % nch] == 0.0f && fl[at % nch] == 0.0f, "%s: a mixer NaN %08x didn't become silence", m->name, q);
        }

        /* The mark's limit: the mixer sending exactly CAP_FILL_MARK. */
        for (int n = 1; n <= pb / fb; n++) {
            int k = (int)arc4random_uniform(CAP_PKTS);
            uint32_t mark = CAP_FILL_MARK;
            memcpy(pkt, g_cap_fill + k * pb, pb);
            for (int i = 0; i < n * nch; i++) { float v = finite_sample(); memcpy(pkt + 4 * i, &v, 4); }
            memcpy(pkt + 4 * (n * nch - 1), &mark, 4);                   /* the last sample only */
            int got = cap_written_bytes(pkt, g_cap_fill + k * pb, pb);
            CHECK(got % fb != 0 && got / fb == n - 1, "%s: a last sample equal to the mark gave %d bytes, a whole-frame count", m->name, got);
            for (int c = 0; c < nch; c++) memcpy(pkt + 4 * ((n - 1) * nch + c), &mark, 4);   /* the whole last frame */
            got = cap_written_bytes(pkt, g_cap_fill + k * pb, pb);
            CHECK(got == (n - 1) * fb, "%s: a last frame of marks gave %d bytes, not the documented %d", m->name, got, (n - 1) * fb);
        }
    }
    printf("captest: note: a whole last frame of samples equal to the fill mark is counted a frame short; "
           "the mixer can't send one [inferred]\n");
    /* The count of non-finite samples, and the one line at stop. */
    {
        const SixtyModel *m = &kSixtyModels[3];
        const int nch = m->nch_in, frames = 1000;
        uint8_t fr[4 * SIXTY_NCH_IN_MAX];
        float out[SIXTY_NCH_IN_MAX];
        const uint32_t bad[] = { 0x7FC00000u, 0xFF800000u, 0x7F800000u, 0xFFA5A5A5u };
        /* Finite samples only: counted, and nothing logged. */
        g_cap_samples = g_cap_nonfinite = 0; g_err_lines = 0;
        for (int f = 0; f < frames; f++) {
            for (int c = 0; c < nch; c++) { float v = finite_sample(); memcpy(fr + 4 * c, &v, 4); }
            g_cap_samples += (uint64_t)nch;
            g_cap_nonfinite += (uint64_t)cap_frame_to_float(fr, out, nch);
        }
        cap_log_assumptions();
        CHECK(g_cap_nonfinite == 0 && g_cap_samples == (uint64_t)frames * nch && g_err_lines == 0,
              "finite samples only: %llu non-finite, %d error lines", g_cap_nonfinite, g_err_lines);
        /* Some non-finite: counted exactly, and one line. */
        g_cap_samples = g_cap_nonfinite = 0; g_err_lines = 0;
        uint64_t want = 0;
        for (int f = 0; f < frames; f++) {
            for (int c = 0; c < nch; c++) {
                if ((f * nch + c) % 97 == 0) { uint32_t u = bad[(f + c) % 4]; memcpy(fr + 4 * c, &u, 4); want++; }
                else { float v = finite_sample(); memcpy(fr + 4 * c, &v, 4); }
            }
            g_cap_samples += (uint64_t)nch;
            g_cap_nonfinite += (uint64_t)cap_frame_to_float(fr, out, nch);
        }
        cap_log_assumptions();
        char expect[256];
        snprintf(expect, sizeof expect, "capture: assumption broken: %llu of %llu samples were NaN or infinite (replaced with silence)",
                 (unsigned long long)want, (unsigned long long)frames * nch);
        CHECK(g_cap_nonfinite == want, "non-finite counted %llu, not %llu", g_cap_nonfinite, want);
        CHECK(g_err_lines == 1 && !strcmp(g_err_last, expect), "stop logged %d lines, last \"%s\", not one \"%s\"",
              g_err_lines, g_err_last, expect);
    }

    printf(g_fails ? "captest: FAIL (%d)\n" : "captest: PASS (%d failures)\n", g_fails);
    return g_fails ? 1 : 0;
}
