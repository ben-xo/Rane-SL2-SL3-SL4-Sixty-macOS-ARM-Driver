// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * simdata.h — the simulated mixer's facts (tools/sim/simdata.json, generated into build/gen/SixtySimData.h),
 * read the same way by the debug driver's simulator (plugin/SixtySim.m), sixtysim (tools/sim/sixtysim.m) and
 * the test kit's simulation (tools/kit/backend_sim.m): the controls a model has, and what each sends. The test
 * kit's prompts and sixtysim also read the panel from it: the text printed on each model's panel, by which a
 * tester is told each control (docs/TEST-DESIGN.md, goal 5).
 *
 * A control whose name holds {n} is one per channel of the mixer, n = 1 for the leftmost: "fader{n}" gives
 * fader1 (the leftmost channel's fader) to fader4. A model has as many channels as "Deck n Out" output pairs
 * (plugin/SixtyModels.h): two on the Sixty-One and Sixty-Two, four on the Sixty-Four and Sixty-Eight. Which
 * pair a channel plays is set by its selector (the panel's usb positions).
 */
#ifndef SIXTY_SIMDATA_READ_H
#define SIXTY_SIMDATA_READ_H
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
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

/* The model's channels: as many as its "Deck n Out L" outputs. */
static inline int simdata_channels(const RaneModel *m) {
    int n = 0;
    for (int i = 0; i < m->nch_out; i++)
        if (!strncmp(m->out_names[i], "Deck ", 5) && strstr(m->out_names[i], " Out L")) n++;
    return n;
}

static inline bool simdata_on_model(const SimdataControl *c, const RaneModel *m) {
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
static inline int simdata_controls(const RaneModel *m, SimdataCtl *out, int max) {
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
static inline bool simdata_find(const RaneModel *m, const char *name, SimdataCtl *out) {
    SimdataCtl all[64];
    int n = simdata_controls(m, all, 64);
    for (int i = 0; i < n; i++)
        if (!strcmp(all[i].name, name)) { *out = all[i]; return true; }
    return false;
}

/* ---- The panel ---- */

/* Control id ("channel1.fader") of the model with this uid (the model table's: the Sixty-Two Z is a "sixty-two"), or
   NULL if the data has no such control. A label of NULL means the model has none (desc_en says why). */
static inline const SimdataLabel *panel_label(const char *uid, const char *id) {
    for (int i = 0; i < SIMDATA_NPANEL; i++)
        if (!strcmp(kSimdataPanel[i].model, uid) && !strcmp(kSimdataPanel[i].id, id)) return &kSimdataPanel[i];
    return NULL;
}

/* The value the CC of control id, a selector, sends at the position printed pos ("<USB> A"); -1 if the position isn't one
   of its own or what it sends isn't known. */
static inline int panel_sends(const SimdataLabel *l, const char *pos) {
    if (!l || !l->sends[0]) return -1;
    size_t n = strlen(pos);
    for (const char *p = l->positions, *v = l->sends; p && v; p = strchr(p, '|'), v = strchr(v, '|')) {
        if (*p == '|') p++;
        if (*v == '|') v++;
        if (!strncmp(p, pos, n) && (p[n] == '|' || !p[n])) return atoi(v);
    }
    return -1;
}

/* What step id asks of the tester on the model, or NULL. */
static inline const SimdataProcedure *panel_procedure(const char *uid, const char *id) {
    for (int i = 0; i < SIMDATA_NPROCEDURES; i++)
        if (!strcmp(kSimdataProcedures[i].model, uid) && !strcmp(kSimdataProcedures[i].id, id)) return &kSimdataProcedures[i];
    return NULL;
}

/* A label as plain text, the USB symbol written "USB-symbol": "'USB-symbol 5 INSERT'". */
static inline void panel_quote(const char *label, char *buf, size_t n) {
    if (!strncmp(label, "<USB> ", 6)) snprintf(buf, n, "USB-symbol '%s'", label + 6);
    else snprintf(buf, n, "'%s'", label);
}

/* What is printed for a control, for a list (sixtysim controls): "'DECK 3'", "'LEVEL' in 'PHONES'", "nothing printed,
   under 'CUE / DECK 1'", a selector's positions, a crossfader's ends. */
static inline void panel_text(const SimdataLabel *l, char *buf, size_t n) {
    char q[64];
    size_t k = 0;
#define PANEL_ADD(...) do { if (k < n) k += (size_t)snprintf(buf + k, n - k, __VA_ARGS__); } while (0)
    buf[0] = 0;
    if (!l) { PANEL_ADD("-"); return; }
    if (!l->label) { PANEL_ADD("none: %s", l->desc_en); return; }
    if (!strcmp(l->label, "?")) PANEL_ADD("no drawing shows it ('%s'?)", l->guess);
    else if (!l->label[0]) {
        PANEL_ADD("nothing printed");
        if (l->by[0]) { panel_quote(l->by, q, sizeof q); PANEL_ADD(", %s %s", l->rel, q); }
    } else {
        panel_quote(l->label, q, sizeof q);
        PANEL_ADD("%s", q);
        if (l->under[0]) { panel_quote(l->under, q, sizeof q); PANEL_ADD(" under %s", q); }
        if (l->section[0]) { panel_quote(l->section, q, sizeof q); PANEL_ADD(" in %s", q); }
    }
    if (l->positions[0]) {
        bool ends = !strcmp(l->kind, "crossfader") || !strcmp(l->kind, "slider");
        PANEL_ADD("; %s", ends ? "its ends" : "positions");
        for (const char *p = l->positions; *p;) {
            const char *e = strchr(p, '|');
            size_t len = e ? (size_t)(e - p) : strlen(p);
            char one[48];
            snprintf(one, sizeof one, "%.*s", (int)len, p);
            panel_quote(one, q, sizeof q);
            PANEL_ADD(" %s", q);
            p += len + (e ? 1 : 0);
        }
    }
#undef PANEL_ADD
}

#endif
