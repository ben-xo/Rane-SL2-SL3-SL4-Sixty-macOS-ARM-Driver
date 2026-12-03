// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * simreplay.h — how sixtysim hands a replay to the debug driver's simulator (docs/SIMULATOR.md, "Replay"):
 * the limits both sides keep, and the layout of a report as 'sixS' replay-events carries it. Read by the
 * simulator (plugin/SixtySim.m) and by sixtysim's replay loader (tools/sim/replay.m).
 */
#ifndef SIXTY_SIMREPLAY_H
#define SIXTY_SIMREPLAY_H

enum {
    SIMREPLAY_EVENTS_MAX   = 100000,              /* reports a replay holds: 7.2 MB in the driver */
    SIMREPLAY_AUDIO_MAX    = 5 * 48000,           /* capture frames: 5 s, 11.5 MB of 12 channels */
    SIMREPLAY_DUMP_MAX     = 64,                  /* messages of the tester's state dump */
    SIMREPLAY_REPLY_MAX_MS = 100,                 /* the longest time to answer a command a replay may set */
    SIMREPLAY_EVENT_BYTES  = 8 + 64,              /* one report: its time in µs since the first report
                                                     (little-endian), then its 64 bytes */
    SIMREPLAY_LOOP_GAP_MS  = 1000,                /* from the last report to the first again, with --loop */
    SIMREPLAY_SESSION_GAP_MS = 1000,              /* between the kit's sessions, whose clocks are their own */
};

#endif
