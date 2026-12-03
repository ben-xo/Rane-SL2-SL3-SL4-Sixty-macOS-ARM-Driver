// SPDX-License-Identifier: GPL-3.0-or-later
/*
 * replay.h — sixtysim's replay of a tester's results (docs/SIMULATOR.md, "Replay"): read a results zip in
 * user space, check it, scrub it, turn it into facts, timed reports and capture frames, and hand those to the
 * debug driver's simulator through 'sixS'. Used by sixtysim (tools/sim/sixtysim.m) and make sixstest.
 */
#ifndef SIXTY_REPLAY_H
#define SIXTY_REPLAY_H
#import <Foundation/Foundation.h>
#import <CoreAudio/CoreAudio.h>

/* The replay's cache, under the user's own Library: ~/Library/Caches/io.github.ben-xo.sixtysim/replay. Nothing
   of a tester's results is written anywhere else, and replay off removes it. */
NSString *replay_cache_dir(void);

/* Read the results zip into a replay, using cache (made, 0700) to unpack it, and leave there only the
   replay's summary (replay.plist: the scrubbed config, which facts are the tester's, what was refused or not
   kept). audio: a clip's name (in-channel1, ...), "all" (every usable clip, in name order) or "none". Returns
   the replay to hand over (replay_hand_over), or nil with *why saying why the zip was refused. */
NSDictionary *replay_load(NSString *zip, NSString *cache, NSString *audio, NSString **why);

/* Hand the replay to the driver's simulator, in parts, and start it (write: one 'sixS' write). The first
   refused write's status, or 0. */
OSStatus replay_hand_over(NSDictionary *replay, double speed, BOOL loop, OSStatus (^write)(NSDictionary *cmd));

/* The summary replay_load left in cache, or nil if there is none. */
NSDictionary *replay_summary(NSString *cache);

/* Print the replay: its source (the scrubbed config), which facts are the tester's and which the facts
   file's, and from the driver's state (nil if not on) how far it has played. */
void replay_print(NSDictionary *summary, NSDictionary *state);

/* Remove the cache, and everything in it. False if it couldn't. */
BOOL replay_clean(NSString *cache);

#endif
