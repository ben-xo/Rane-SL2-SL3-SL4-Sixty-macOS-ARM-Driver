// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * test-panel-peaks.m — sixtypanel against the shared stream test (tools/test-panel-peaks.inc.m, which says what it
 * covers; make paneltest), for every model in plugin/SixtyModels.h. The stand-in's status names one model at a time,
 * and the panel picks its input pairs from it, as its main does. Each model's pair names are worked out here from the
 * model table, apart from the panel's own code: each pair's left channel's name, less its " L".
 */
#import <CoreAudio/CoreAudio.h>
#include <unistd.h>
#include "RaneStatus.h"
#include "SixtyModels.h"

static size_t g_model;   /* the model the stand-in's status names: its row in kSixtyModels */

/* The driver's status ('sixs') with the model's product ID; -1 for every other property, which the stand-in answers. */
static OSStatus model_status(AudioObjectID o, const AudioObjectPropertyAddress *a, UInt32 qs, const void *q, UInt32 *sz, void *d) {
    (void)o; (void)qs; (void)q;
    if (a->mSelector != 'sixs' || *sz < sizeof(CFDataRef)) return -1;
    RaneStatusPacket s = { .connected = 1, .sample_rate = 48000, .status_layout = RANE_STATUS_LAYOUT,
                           .model_pid = kSixtyModels[g_model].pid };
    *(CFDataRef *)d = CFDataCreate(NULL, (const UInt8 *)&s, sizeof s);
    *sz = sizeof(CFDataRef);
    return noErr;
}
#define PANEL_GET_HOOK model_status
#define PANEL_LAYOUTS
#define PANEL_SOURCE "sixtypanel.m"
/* One line, from the model the panel reads from the status (none: the test fails). The stream's 20 ms waits are made
   none and it runs for 1 ms, so the 3,000 cases take seconds, not a minute and a half. */
#define usleep(us) ((void)(us))
#define STREAM_ONCE() stream(1, attached_model(1, NULL), 0.001, -1)
#include "test-panel-peaks.inc.m"

/* Model i made the stand-in's, and its input pairs' names as stream prints them; 0 past the last model. */
static int layout(int i, const char *const **names) {
    static char text[SIXTY_NCH_IN_MAX / 2][32];
    static const char *list[SIXTY_NCH_IN_MAX / 2];
    if (i < 0 || (size_t)i >= SIXTY_NMODELS) return 0;
    g_model = (size_t)i;
    const SixtyModel *m = &kSixtyModels[i];
    printf("model %d, the %s: input pairs", i, m->name);
    for (int p = 0; p < m->nch_in / 2; p++) {
        /* The pair's name: what its left and right channels' names share, before " L" and " R". */
        const char *l = m->in_names[2 * p], *r = m->in_names[2 * p + 1], *cut = strrchr(l, ' ');
        int stem = cut ? (int)(cut - l) : -1;
        if (stem <= 0 || strcmp(cut, " L") || strncmp(r, l, (size_t)stem) || strcmp(r + stem, " R")) {
            printf("\nFAIL  the %s's input channels %d and %d, \"%s\" and \"%s\", aren't a pair's L and R\n", m->name, 2 * p + 1, 2 * p + 2, l, r);
            exit(1);
        }
        snprintf(text[p], sizeof text[p], "%.*s", stem, l);
        list[p] = text[p];
        printf("%s %s", p ? "," : "", text[p]);
    }
    printf("\n");
    *names = list;
    return m->nch_in / 2;
}
