# Latency and glitch test tools

<!-- per-device { -->
These tools measure what a DJ feels: the round trip from the mixer, through the computer, back to the mixer,
and whether that audio ever breaks up. They come from the Rane SL 2 and SL 4 drivers, whose engine this
driver shares (`docs/SIXTY-AUDIO-ENGINE.md`), adapted to the Sixty-series mixers.

The test kit sends its own clicks and tones over the same loopback: on a Sixty-Four and a Sixty-Two the route below
works [measured: #8, #13], and on the other models it is [inferred]. The pass criteria are the SL drivers'. Please report what the tools give
(an issue with the output of `make hwtest` helps most).

`[measured: #8]` here is a Sixty-Four, firmware 1.11, on USB port A through one hub, with macOS 27.2.1 on Apple
silicon, and the driver and test kit 0.1.1. `[measured: #13]` is a Sixty-Two, firmware 2.53, on USB port B, connected
directly, with macOS 26.6.2 on Apple silicon, and the driver and test kit 0.2.0.
<!-- } -->

Most of them are the same in the four drivers (`tools/shared.txt`), and the measurement tools work with any
CoreAudio device.

<!-- per-device { -->
The scripts read the driver's log subsystem and its tag from `tools/device.sh`, and the device's name too: `mixer`, by
which the tools find whichever of the four models is attached, with its name and channels from its row of
`plugin/SixtyModels.h`.
`dptest.sh` and `restartcheck.sh` take the loopback from `SL_LOOP_OUT` and `SL_LOOP_IN`, the output played into and the
input it comes back on, which hwtest sets, or `SL_LOOP_CH`, one channel for both. By themselves they use the loop
through the record bus: out on channel 1, `Deck 1 Out L`, and back on 11, `Record In L`.

Give the measurement tools `mixer` for the attached Sixty-series mixer (whichever model: they find the driver's device
by its UID, from `plugin/SixtyModels.h`), or a device name. A channel's name on the device is the model's name for it
(`sixtypanel channels` lists them). For example:

```bash
SL_LOOP_OUT="Deck 1 Out L" SL_LOOP_IN="Record In L" tools/latency/restartcheck.sh
```

## The mixers' rate and channels

- **The rate is 48 kHz, always.** The mixers' clock is fixed, they have no rate command, and the driver
  lists 48 kHz alone ([read]: `docs/SIXTY-MIXERS.md`, "How they differ from the SL 4"). `setrate` only shows the rate, and checks that the
  driver refuses another.
- **The channels**, per model ([read] in Rane's owner's manuals' USB tables; Serato DJ Pro 2.5.5's endpoint order agrees: `docs/SIXTY-MIXERS.md`, "Channel order"):

  | | Out (to the mixer) | In (from the mixer) |
  |---|---|---|
  | Sixty-One, Sixty-Two | 1–2 Deck 1, 3–4 Deck 2, 5–6 Aux, 7–8 USB Insert | 1–2 PGM 1, 3–4 PGM 2, 5–6 Deck 1, 7–8 Deck 2, 9–10 USB Insert, 11–12 Record |
  | Sixty-Four, Sixty-Eight | 1–8 Decks 1–4, 9–10 USB Insert | 1–8 Decks 1–4, 9–10 USB Insert, 11–12 Record |

  "Deck *n*", Serato's name for a pair of USB channels each way, is a name, not a place and not a label on the
  mixer, and not a Serato deck number either (those are the user's setting in Serato). Which channel a playback
  pair reaches is set on the mixer, differently per model (`docs/SIXTY-MIXERS.md`, "Which channel each
  USB pair reaches", from Rane's owner's manuals):

  | USB playback pair | Sixty-One | Sixty-Two | Sixty-Four | Sixty-Eight |
  |---|---|---|---|---|
  | 1-2 (`Deck 1 Out`) | the channel whose `SOURCE` is on the USB symbol with `1` | `DECK 1`, `SOURCE` on the USB symbol with `A` or `B` (the Mac's port) | the leftmost (`DECK 3`), on the USB symbol with `3A` or `3B` | `PGM 1` or `PGM 2`, its `PGM n SOURCE` on the USB symbol with `1` |
  | 3-4 (`Deck 2 Out`) | the channel whose `SOURCE` is on the USB symbol with `2` | `DECK 2`, on `A` or `B` | the second (`DECK 1`), on `1A` or `1B` | `PGM 1` or `PGM 2`, on the USB symbol with `2` |
  | 5-6 | the USB `AUX` section (`Aux Out`) | the USB `AUX` section | the third (`DECK 2`), on `2A` or `2B` | `PGM 3` or `PGM 4`, on the USB symbol with `3` |
  | 7-8 | the FlexFX insert return | the FlexFX insert return | the rightmost (`DECK 4`), on `4A` or `4B` | `PGM 3` or `PGM 4`, on the USB symbol with `4` |

  [read] from the manuals; on a Sixty-Four, each pair reached the channel given, at port A's positions [measured: #8],
  and on a Sixty-Two pairs 1-2 to 5-6 did, at port B's [measured: #13]; the rest of the table is [read]. A tester names a channel by its place from the left and
  its labels as printed, never by a Serato deck number alone.

### The loopback, through the mixer

The tools need the audio they play to come back to them. On the SL boxes a cable from a deck's output jack
to its input jack does that. On a Sixty-series mixer the loopback goes **through the mixer** instead, with
no cable:

```text
USB out "Deck 1 Out L" (channel 1) → the leftmost channel, its selector on the position that plays USB 1-2
    → the main mix → the record bus → USB in "Record In L" (channel 11)
```

Rane's manuals give record pair 11-12 as the main mix (or a mic, as set) and the positions above [read]. On a
Sixty-Four the route carries the tone, at +1.65 dB [measured: #8], and on a Sixty-Two at +0.94 dB [measured: #13]; on the Sixty-One
and Sixty-Eight that it does is [inferred]. To set it up, and on those two to confirm it and report:

1. Set the mixer's **leftmost channel** to play USB playback 1-2 (`Deck 1 Out`), with its channel fader up, its
   `HIGH`, `MID`, `LOW` and `FILTER` centred and its `FLEXFX` off. Its selector and the crossfader, by mixer:
   - **Sixty-One:** `SOURCE` on the position marked with the USB symbol and `1`; the crossfader in the middle, and the
     channel fader's `REVERSE` off.
   - **Sixty-Two:** `SOURCE` on `DECK 1` on the position marked with the USB symbol and `A` or `B`, by the Mac's port;
     the crossfader in the middle, and the channel fader's `REVERSE` off.
   - **Sixty-Four:** the selector of the channel labelled `DECK 3` on the position marked with the USB symbol and `3A` or
     `3B`, by the Mac's port; the channel's `CROSSFADER` switch on `POST`.
   - **Sixty-Eight:** `PGM 1 SOURCE` on the position marked with the USB symbol and `1`; the channel's `CROSSFADER`
     switch on `POST`.
2. Bring every other channel down and the microphone off, so the record bus carries that channel alone.
   If the tests then find no signal, play a tone to `Deck 1 Out` (`bin/chtone mixer 5 1 2`) and report which
   channel plays it, by its place from the left and its label as printed.
3. Run `sixtypanel channels` to see the model's channel numbers. The defaults, `Deck 1 Out L` and
   `Record In L`, are on every model; set `SL_LOOP_OUT` and `SL_LOOP_IN` (names or numbers) for another
   route.

What the route means for the results:

- **The round trip includes the mixer's own path** from a channel to the record bus, through its DSP, so
  it isn't the same figure as the SL boxes' jack-to-jack one.
- **The level comes back as the mixer sets it** (channel gain, fader, record level). The tools find clicks
  and glitches relative to the signal, and `hwtest` only asks the record input to be above -30 dB.
- **Capture isn't bit-exact.** On every other frame the mixer's DSP copies bit 0 of channel 2k into channel
  2k+1 (`docs/SIXTY-AUDIO-ENGINE.md`, "Capture samples", [read]). So a captured sample can differ from the
  one played in its lowest mantissa bit, and a silent channel can arrive as the smallest denormal instead
  of 0. Any comparison of captured samples must allow that (`same_but_lsb` and `is_silence` in
  `common.h`); the tools that use thresholds are far above it.
- **No feedback loop:** the mixers have no thru, so nothing has to be unplugged afterwards, and hwtest's
  steps at the mixer leave the loopback as it is. Set the mixer channel back to its usual input when you
  have finished testing.
<!-- } -->

## Setup

1. Build the tools: `make latency` (into `tools/latency/bin/`).
<!-- per-device { -->
2. Set up the loopback through the mixer, as above.
3. Install the driver build under test: `make install` (add `DEBUG=1` for the driver's counters and
   `sixtydbg`), which builds it and runs `sudo tools/install-sixty.sh`. The script replaces the binary
   inside the installed driver, so the release package (`RaneSixty-macOS-Universal.pkg`) must be installed
   first. It restarts coreaudiod, which stops every audio device on the Mac for a moment. Its other
   options: `--api` also installs the built Api frameworks (`make api`), saving the previous ones;
   `--restore-api` puts those back; `--midi` also installs the built MIDI driver (`make midi`) and restarts
   MIDIServer.
<!-- } -->

## Running everything

<!-- per-device { -->
`make hwtest` runs the Sixty-series' hardware tests in one go (`tools/hwtest.sh`) and ends with a PASS / FAIL /
SKIP summary; the full output goes to a log file it names. It runs them in the order that needs the
fewest physical steps:

1. before anything else: the installed driver's transaction lists, none of which may cross a memory page. If one
   can, or with no mixer attached, one in its firmware updater, or the debug driver's simulated mixer on, it
   stops there, says so, and exits 2;
2. with only the mixer attached: the driver's status (the model, its USB port, and that it is not in its
   firmware updater), the firmware (`sixtyflash --check`, which only reads the mixer, has nothing to do: the
   mixer runs the version of the installed images; SKIP with none installed), the model's Api framework as
   Serato DJ Pro 2.5.5 calls it (`sixtyapitest`, both slices; the Sixty-Four has none), the device's channels
   the model's and a capture stream delivering them all, 48 kHz, each MIDI setting the model has, the input
   safety offset setting, and the early capture read working;
3. with `ARGS="--loopback"`, which says the loopback is set up (the tests play clicks and a loud tone into
   it): first its set-up, asked for and waited for where it isn't right (what the mixer reports wrong of the
   channel's fader, selector, crossfader and filter, and the other channels' faders, from `sixtykit --check-loopback`;
   then the tone's level); then the loopback's gain (a tone through the mixer, read on the driver's meters: no signal, or a weak one,
   fails it; "loopback channels" is SKIP, as the loop is taken as one channel), `restartcheck.sh`, `startcheck` (no stale audio at stream start), a 30 s glitch test (with no 0x37
   heartbeat sent), IO buffer sizes, the level meters, and with a debug build `dptest.sh`, the capture
   packet sizes and the `sixtydbg` fault hooks (a USB stall, errored capture packets). Then, with a debug
   build, with or without the loopback: streams stopped under stress (`stopstress.sh`);
4. steps for someone at the mixer: sleeping and waking the Mac, and unplugging and replugging while idle
   (a MIDI setting must survive it) and while a (silent) stream runs. They all come last, and the loopback
   stays as it is. There is no separate gate: the first step waits up to `HWTEST_GATE_WAIT` (default 900 s)
   for someone to walk to the mixer, and if nobody does it, every step at the mixer is skipped. Each later
   step waits up to `HWTEST_WAIT` (default 300 s) until it sees the change, so nothing needs typing. A step
   nobody does is reported as SKIP with the reason, not as a failure; the unplug and replug are seen in the
   USB registry, so only what the driver does with them can fail. While the mixer is unplugged for the idle
   replug, `sixtyflash --check` must find no mixer; it runs only behind the attached-device guard
   (`tools/firmware/rane-attached.sh`), so with another Rane device on USB, or no images installed, it is
   SKIP. After the last step hwtest says ">>> That's all the steps at the mixer.", and then, with nobody
   needed, 1000 live reads through the driver (`sixtydump`'s read-only queries) must each be answered, with
   the driver's host the same as after the idle replug. `ARGS="--no-physical"` leaves out the steps at the mixer,
   and `--only-<section>` or `--no-<section>` chooses any part (`docs/TEST-DESIGN.md`, "Sections").
   A test that fails keeps its whole output beside the timings, and names the file; a glitch's has its time.
   Each instruction is two lines: the instruction first, `>>> <text>`, then
   `    (waits up to <n> s for the change; <id>)`. It's the format the SL and Sixty test scripts and the test
   kit share (`docs/TEST-DESIGN.md`, goal 5), so a watcher can grep for `>>>`. The summary at the end gives
   the counts, each failure with its reason, what wasn't tested and why, and the test configuration (model,
   firmware, rate, link, USB port, hubs, build, macOS). The driver's log streams to a file beside hwtest's
   own for the whole run, synced to disk every second; both are named at the end.

`tools/hwtest.sh --help` describes every step.
<!-- } -->

Run it in a Terminal window, so the steps show as they come up. A release build skips the tests that
need the debug build's counters and hooks; run it again with a debug build to cover those.
<!-- per-device { -->

`dptest.sh` (and so `--loopback` with a debug build) loads the memory system, with a thread on every CPU core, for about
a minute.
<!-- } -->

## Tools

Each tool takes the device, its channels and its rate once, at the start. A channel is its number, from 1, or its name as the
device gives it (`run.h`'s `channel_arg`); a tool without the device's rate stops rather than assume one. `rtlat`, `sinetest`, `startcheck`,
`meters`, `chtone`, `chancheck` and `chrec` stop, saying so (exit status 3), if the device goes away (the box unplugged, the
driver reloaded) or its rate changes while they run, rather than report what they measured after it: run the
tool again. `chrec` with `-` for the WAV only holds a stream open, so it runs on through a rate change and
stops only if the device goes away. `run.h` has this, the same in all four drivers.

A stream that doesn't start is said, with CoreAudio's error, and is exit status 1: `run.h`'s `start_stream`.
<!-- per-device { -->

On a mixer, this is [inferred]. `chancheck` isn't for a mixer: the loop through it is taken as one channel, so hwtest
skips its test, and the driver has no output volume to set.
<!-- } -->

They also report as they go: their output is line-buffered, so a pipe gets each line as it's printed;
`sinetest`, `rtlat`, `chrec` and `chtone` say how far they've got on stderr every 10 s in a terminal; and
Ctrl-C (or SIGTERM) ends a run early, with the results so far marked "cut short" rather than nothing. A
second Ctrl-C quits at once.

| Tool | What it does | Pass |
|---|---|---|
| `bin/rtlat <device> <out-ch> <in-ch> [clicks] [buffer]` | Round-trip latency. Plays clicks, finds them in the input, and reports the latency the HAL's timestamps don't account for ("hidden") and the estimated DVS round trip | every click found; hidden latency close to the driver's reported total |
| `bin/sinetest <device> <out-ch> <in-ch> <seconds> [buffer] [samples-file]` | Glitch test. Plays a continuous 997 Hz sine and checks every captured sample against the sine recurrence: any dropout, repeat, skip or click breaks it. Analysis starts after the first second. Each glitch is given with the Mac's time, a "FOUND:" line sums them up, and `[samples-file]` gets the samples around each of the first 10. A tone that doesn't come back is "RESULT: FAILED", as silence has no glitches | "0 glitches, 0 level drops" |
| `bin/chancheck <device> <out-L> <out-R> <in-count>` | Which input each of two looped-back outputs comes back on: a different tone on each for 2 s, then each one's level in every input, in dB against what was played. The output volume has to be at 0 dB. hwtest judges it ("loopback channels"): a silent, swapped or misplaced channel | about 0 on its own input, -80 or lower elsewhere |
| `dptest.sh <seconds> [keep]` | `sinetest` idle, then under `memload`, plus the driver's counters from its log (debug build) and the load `memload` applied. Its last line says what each half found, and when; with `[keep]`, the samples around each glitch go to `<keep>-idle-samples.txt` and `<keep>-loaded-samples.txt` | prints PASS |
| `bin/memload [-t threads] [-m MB-per-thread] [-s seconds]` | A memory-bandwidth load: one thread per core, each copying over buffers far larger than the cache, so the memory system is loaded, not only the cores. At most a quarter of the Mac's memory, and 8 GB, so it never swaps. Runs until stopped (or for the seconds given) and prints the load it applied: "memload: N threads x M MB: X GB/s for S s" | — |
| `stopstress.sh [streams]` | Streams stopped while the early capture read runs: 50 (or the number given) 1 s capture streams, each with a 20 ms USB stall from the debug build's hook just before it ends. Every stream must record, and the driver's host process must survive them all. Debug build only; "not run" (exit 2) on a release build or with no device. hwtest runs it as "stops under stress" | prints PASS |
| `restartcheck.sh` | Three streams in a row: each must start cleanly and find all its clicks, and the driver's host process must survive them (`SL_DRIVER_BUNDLE`, default `SixtyDevice.driver`). What each stop left behind must pass `tools/stoplog.sh`, the rule `make validate` uses. It reads the device and its rate once, at the start. With no device or no driver host it says "not run" (exit 2) | prints PASS | <!-- per-device: the driver bundle -->
| `driver-host.sh <bundle>` | Prints the pid of the process CoreAudio runs a HAL driver in, "Core Audio Driver (<bundle>)", e.g. `driver-host.sh SixtyDevice.driver`. A crash in the driver restarts that process, not coreaudiod, so the survival checks (`hwtest.sh`, `restartcheck.sh`) watch it. Exits 1 if the driver has no host (it isn't loaded) | a pid | <!-- per-device: the driver bundle -->
| `bin/startcheck <device> <out-ch> <in-ch> [runs]` | Stale audio at stream start: a stream that plays a tone on output <out-ch>, then a silent one recorded on input <in-ch> through the loopback; any signal in the silent one is the earlier stream's audio sent again when capture restarted. It fails, saying why, if a channel isn't one of the device's, IO doesn't start, the silent stream records too little, or the tone doesn't reach the input (no loopback between those channels) | "0 of N" |
| `bin/sixtydbg stall <ms> \| errpkts <n> \| lose <ms> \| capdepth <n> \| caplead <n> \| playdepth <n> \| noearly 1\|0 \| reserve <n> \| oldclock 1\|0 \| fault \| relist` | Debug build only: test hooks (debug commands `0xF0`-`0xFC` through the driver's `sixh` property, never sent to the mixer) that stall the driver's USB queue, error capture packets, lose input, or switch the early capture read off; `fault` closes the mixer as after an exception in a USB call, and the next use opens it again; `relist` sets the device up again, as a new safety offset does. (The input safety offset is a setting in every build: `sixtypanel safety <ms>`.) | — | <!-- per-device: the debug hooks -->
| `bin/chtone <device> <seconds> <ch...>` | A 440 Hz tone on chosen output channels, the way Audio MIDI Setup's test tone plays it | heard on each channel |
| `bin/chrec <device> <seconds> <out.wav \| ->` | Starts IO from cold and records every input channel, reporting when signal first appears and any dropouts (32 or more silent frames in a row); with `-` for the WAV it only holds a stream open, counting the frames and keeping none | no dropouts |
| `envelope.py <wav>` | Peak level of channel 1 of a `chrec` recording in 100 ms windows | — |
| `bin/devlist [uid-prefix]` | Every CoreAudio device, or those whose UID starts with the prefix: "<UID>, tab, <name>", one a line. `tools/lifecycle.sh` counts a driver's devices with it | — |
| `bin/listencheck <device> <status-fourcc> <queue-fourcc> [seconds]` | A client that listens to the driver's status and report queue instead of polling them, and follows the device through changes of the device list: one line per notification, timed. `tools/lifecycle.sh`'s listen step runs it | — |
| `bin/devprobe <device>` | Dumps the HAL properties that output-device pickers check: each stream's channels, the stereo pair and the channel layout | — |
| `bin/setrate <device> [rate \| try <rate>]` | Prints a device's sample rate and the rates it lists, or sets one of those (a Sixty-series mixer has only 48 kHz); `try` asks for a rate the device doesn't list, and passes if the rate stays | — | <!-- per-device: the box's rates -->
| `bin/meters <device> [seconds] [every]` | Reads the driver's level meters (`sixm`, what the control panel shows: the model's inputs, then its outputs, as many as the device has each way) for a while and prints each channel's highest peak in dB, once at the end, or with `[every]` a line per that many seconds, with its time. Meter data of another length is an error, not silence. They move only while an app is streaming | — | <!-- per-device: the meters property -->
| `logq.sh [minutes] [lines]` | The driver's log, with coreaudiod's and Audio MIDI Setup's relevant lines | — |

<!-- per-device { -->
Also in `tools/`: `install-sixty.sh` installs a driver build and restarts coreaudiod and the processes that
go stale when it restarts; `restart-audio.sh` does the restart alone.
<!-- } -->

## Expected results

<!-- per-device { -->
None from these tools yet. Through the same loopback, the test kit measured a round trip of 7.6 ms at a 32-frame
buffer, 9.0 ms at 64, 11.6 ms at 128 and 27.6 ms at 512, with 2.8 ms of it hidden from the HAL's timestamps
[measured: #8], and on a Sixty-Two 7.3, 8.6, 11.3 and 27.3 ms, with 2.4 to 2.5 ms hidden [measured: #13]. Each result goes here with its test configuration: the model, its firmware, the USB port, the Mac and
the driver build. For what the same engine gives on the SL boxes, jack to jack, see the SL 4 driver's `tools/latency/README.md`
([pepeleedj/Rane-SL4-macOS-ARM-Driver](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver)).
<!-- } -->
