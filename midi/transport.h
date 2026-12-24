// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * transport.h — how the MIDI driver reaches the mixer (docs/SIXTY-MIDI.md, "Transport"). The HAL
 * plug-in (plugin/SixtyDevice.m) owns the mixer's HID interface, so the MIDI driver goes through it:
 * midi/transport_hal.c, as a CoreAudio client of the plug-in's custom properties. This interface is all
 * the driver sees of it, so another transport can take its place without touching the driver.
 */
#ifndef SIXTY_MIDI_TRANSPORT_H
#define SIXTY_MIDI_TRANSPORT_H
#include <stdbool.h>
#include <stdint.h>
#include "RaneStatus.h"
#include "SixtyMidiSettings.h"

/* What the transport tells the driver. Every call comes on the transport's own serial queue, in order. */
typedef struct {
    /* The mixer with this product ID is now reachable (present) or not. One mixer at a time is. simulated:
       its status's simulated, not 0 while a debug driver's simulator stands in for it (RANE_SIMULATED, or
       RANE_SIMULATED_REPLAY while it replays a tester's results; docs/SIMULATOR.md). */
    void (*present)(int pid, bool present, uint32_t simulated);
    /* A Hidi message from it: the bytes of one 0x40 report ([5] is len, [6..] the bytes), with the
       host time it was read at. */
    void (*hidi)(int pid, const uint8_t *data, uint8_t len, uint64_t host_time);
    /* Its MIDI settings ('sixc'), when it becomes present and whenever they change. */
    void (*settings)(int pid, const SixtyMidiSettings *s);
} TpCallbacks;

/* Start watching for the mixer and passing on what it sends; stop again. tp_stop returns once no
   callback is running or will run. */
void tp_start(const TpCallbacks *cb);
void tp_stop(void);

/* Send one Hidi message (1-58 bytes) to the mixer with this product ID, as a 0x41 report. Blocks until
   the mixer has answered or the HAL plug-in has given up (it waits up to 150 ms), so call it from a
   queue of its own, never from CoreMIDI's real-time thread. False if it couldn't be sent. */
bool tp_send_hidi(int pid, const uint8_t *msg, uint8_t len);

#endif
