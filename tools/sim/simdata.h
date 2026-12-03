// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * simdata.h — the simulated mixer's facts (tools/sim/simdata.json, generated into build/gen/SixtySimData.h),
 * read the same way by the debug driver's simulator (plugin/SixtySim.m), sixtysim (tools/sim/sixtysim.m) and
 * the test kit's simulation (tools/kit/backend_sim.m): the controls a model has, and what each sends.
 *
 * A control whose name holds {n} is one per channel of the mixer, n = 1 for the leftmost: "fader{n}" gives
 * fader1 (the leftmost channel's fader) to fader4. A model's channels are its "Deck n Out" output pairs
 * (plugin/SixtyModels.h): two on the Sixty-One and Sixty-Two, four on the Sixty-Four and Sixty-Eight.
 */
#ifndef SIXTY_SIMDATA_READ_H
#define SIXTY_SIMDATA_READ_H
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include "SixtyModels.h"
#include "SixtySimData.h"

/* One control of a model: its entry in the data, its channel (1 = leftmost; 0 for one that isn't per
   channel), its name with the channel filled in, and the status byte (with the MIDI channel) and number it
   sends. */
typedef struct {
    const SimdataControl *c;
    int n;
    char name[24];
    uint8_t status, number;
} SimdataCtl;

/* The model's channels: its "Deck n Out L" outputs. */
static inline int simdata_channels(const SixtyModel *m) {
    int n = 0;
    for (int i = 0; i < m->nch_out; i++)
        if (!strncmp(m->out_names[i], "Deck ", 5) && strstr(m->out_names[i], " Out L")) n++;
    return n;
}

static inline bool simdata_on_model(const SimdataControl *c, const SixtyModel *m) {
    char key[40];
    snprintf(key, sizeof key, ",%s,", m->uid);
    return strstr(c->models, key) != NULL;
}

/* Control c on channel n (0 if c isn't per channel). */
static inline void simdata_fill(const SimdataControl *c, int n, SimdataCtl *out) {
    const char *at = strstr(c->name, "{n}");
    out->c = c;
    out->n = n;
    if (at) snprintf(out->name, sizeof out->name, "%.*s%d%s", (int)(at - c->name), c->name, n, at + 3);
    else snprintf(out->name, sizeof out->name, "%s", c->name);
    int ch = c->midi_channel ? c->midi_channel : SIMDATA_MIDI_CHANNEL;
    out->status = (uint8_t)(c->status | (ch - 1));
    out->number = (uint8_t)(c->number + (n > 1 ? (n - 1) * c->step : 0));
}

/* Every control the model has, in the data's order, each channel's in turn: up to max into out. Returns
   how many. */
static inline int simdata_controls(const SixtyModel *m, SimdataCtl *out, int max) {
    int k = 0, chans = simdata_channels(m);
    for (int i = 0; i < SIMDATA_NCONTROLS; i++) {
        const SimdataControl *c = &kSimdataControls[i];
        if (!simdata_on_model(c, m)) continue;
        bool per = strstr(c->name, "{n}") != NULL;
        for (int n = per ? 1 : 0; n <= (per ? chans : 0) && k < max; n++) simdata_fill(c, n, &out[k++]);
    }
    return k;
}

/* The model's control of this name ("fader2", "xfader"); false if it has none. */
static inline bool simdata_find(const SixtyModel *m, const char *name, SimdataCtl *out) {
    SimdataCtl all[64];
    int n = simdata_controls(m, all, 64);
    for (int i = 0; i < n; i++)
        if (!strcmp(all[i].name, name)) { *out = all[i]; return true; }
    return false;
}

#endif
