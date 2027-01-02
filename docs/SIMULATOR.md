# The simulated mixer

A debug build of the driver can stand in for a Sixty-series mixer with **no USB device**, so the driver and
everything that uses it can be run on a Mac with no mixer: Audio MIDI Setup, the Sixty Control Panel and
`sixtypanel`, the MIDI driver and CoreMIDI, the Api frameworks, the latency tools and the test kit. It is a
permanent development harness, for the project's developers. It is never in a release, and nothing it shows is
a test result. The project keeps it for good, because Ben may never own a Sixty-series mixer (Ben, 2026-12-03).

**Nothing the simulator shows was measured on a mixer.** It answers from canned facts (below), many of them
guesses; `sixtysim facts` lists which. What it can never show is listed under "What it can't show".

## What it is

- **The simulator** (`plugin/SixtySim.m`) is part of the driver in a debug build only (`make plugin DEBUG=1`,
  and the run-through package). It replaces the mixer's USB pipe and nothing above it:
  - **Commands.** `hid_cmd`'s commands are answered by the simulator instead of the HID pipe, from the facts:
    the version (`0x01`, Rane's last firmware for the model and an obviously fake build stamp), the port speed
    (`0x0a`), the boot device (`0x13`), the port status (`0x45`), the reports' enable (`0x36`), a dummy `0x37`
    answer (the fixed bytes `SIM-FAKE`: the Api frameworks' paths run, and Serato rejects it, as it should),
    `0xFF` for an opcode the mixer lacks. A bridge packet (`0x42`) is kept while a computer is on the other port; with
    nobody there the Sixty-Two refuses it (`0xFE`) and the Sixty-Eight drops it. The ⚠ commands (`0x14`, `0x16`, `0x17`, `0x1a`, `0x1b`) are refused (`0xFE`), each with a log line.
  - **The mixer's MIDI.** A Hidi message from the host (`0x41`) is answered `0x41`. `F0 17 04 F7` brings the
    state dump: every control's current value, one message a report, and on the Sixty-Eight its active port.
    On the Sixty-Four, Serato's handshake request gets a dummy answer of the right shape: the request's 8-byte
    header, ending `02` where the request's ends `01` [measured: #8], its random byte, 16 fixed nibbles (`F A C E`
    four times), `F7`. It holds no key and is never a real answer. The
    Sixty-Four also sends its beat clock all the time its reports are on, an `F8` every 27 ms [measured: #8]; it isn't
    counted in `sixtysim status`'s reports sent, and a replay of a tester's reports has their own instead. The
    model's other `init_midi_string` messages are taken and do nothing.
  - **The mixer's reports.** What `sixtysim` injects, the state dump and the handshake answer go through the
    driver's `hid_report`, as a report read from the HID pipe does: so to `'sixq'`, its listeners, the MIDI
    driver's Hidi-to-MIDI conversion (with its channel rules, MIDI-03) and CoreMIDI. Like the mixer [inferred],
    the simulator sends reports only while `0x36` has them on, and turns them off again as it "finishes
    starting up"; the driver's settle check turns them on 2 s after the connect, as with a mixer.
  - **Audio.** A stream of its own on a 0.5 ms timer, on the driver's clock line at exactly 48 kHz, so
    `GetZeroTimeStamp` gives its usual period (16384 frames). Capture is a quiet test tone (-36 dBFS) on each
    input pair, at a frequency of its own (220, 330, 440, 550, 660, 770 Hz, in the model's order), with the
    DSP's copy of bit 0 (FMT-04), except Record In, which carries the playback looped back: the Deck output
    pairs, each through its channel's fader (`sixtysim fader 1 127` opens the leftmost), summed. It comes back
    the latency the driver reports later (plus the facts' `loop_extra_frames`, 0), so the latency tools and the
    kit measure the simulator's own latency, which is all they can measure here. The HAL's IO calls go to the
    simulator's IO while its stream runs; the USB engine is never used.
  - **The rest is the driver's own code**, run as with a mixer: its connect queries, the status, `'sixh'`,
    `'sixq'`, `'sixc'`, the device's properties and the clock.
- **The switch** is the plug-in object's custom property `'sixS'`, which only a debug build declares. It isn't
  kept: a restart of coreaudiod starts the driver with the simulator off. It never stands in beside a real
  mixer: with one attached it won't switch on, and one plugged in while it is on is left alone until it goes
  off, then taken as if it had just arrived.
- **`sixtysim`** (`tools/sim/sixtysim.m`, `make sixtysim`) writes `'sixS'`. Only the run-through package installs
  it.
- **The marking.** While it is on, the device is named "*model* (SIMULATED)" (Audio MIDI Setup and every app
  show it), the MIDI device "*Rane's name* (SIMULATED)", the status packet's `simulated` is 1, the control panel
  and `sixtypanel status` show a "SIMULATED MIXER" banner (and nothing else differs), and the test kit stamps
  its whole run SIMULATED (`docs/KIT-RESULTS.md`). Serato DJ Pro matches Rane's MIDI names exactly, and
  rejects the dummy challenge answer, so it never takes the simulator for a mixer.

## sixtysim

| Command | What it does |
|---|---|
| `sixtysim on 61\|62\|62z\|64\|68 [A\|B]` | Switch it on as that model, on USB port A (or B): the device "*model* (SIMULATED)" appears. Another model replaces the one on, as a mixer unplugged and another plugged in. `62z` is a Sixty-Two to the driver (the same product ID [inferred]), shown as a Z |
| `sixtysim off` | Switch it off: the device goes, as when a mixer is unplugged |
| `sixtysim status` | On or off, as what, on which port; whether its reports are on; whether it streams; the reports sent and dropped; the unsafe commands refused |
| `sixtysim facts` | Every fact, by evidence: still guesses, stand-ins, read, measured; and the model table's |
| `sixtysim controls [61\|62\|64\|68]` | The model's controls, what each sends, and the text printed for each on the mixer, with its page in Rane's owner's manual |
| `sixtysim fader <channel> <0-127>` | The fader of a channel, 1 = the leftmost (CC 83-86), whatever its label ('DECK 3' on the Sixty-Four, 'PGM 1' on the Sixty-Eight) |
| `sixtysim xfader <0-127>` | The crossfader (CC 0) |
| `sixtysim knob <name> <0-127>` | `eq-hi<n>`, `eq-mid<n>`, `eq-low<n>`, `filter<n>` |
| `sixtysim switch <name> <0-127>` | `input<n>` (the channel's source selector), `xfassign<n>` (the Sixty-Eight's crossfader assign) |
| `sixtysim button <name>` | `cue<n>` (the channel's cue button), `fx<n>` (the channel's 'FLEXFX'; on the Sixty-Eight on MIDI channel 2), `insert` (the FlexFX section's button printed with the USB symbol and 'INSERT'): pressed, then released 100 ms later |
| `sixtysim midi <hex bytes>` | Any MIDI from the mixer, 1-58 bytes, as one Hidi report: `sixtysim midi b0 53 7f` |
| `sixtysim port A\|B` | Move the simulated cable to the other USB port: the device goes and comes back on it |
| `sixtysim other-port on\|off` | A computer connects to the mixer's other USB port, or leaves it (the `0x49` and `0x46` reports) |
| `sixtysim other-port packet <hex bytes>` | That computer sends this one a bridge packet (the `0x43` report; the Sixty-Two and Sixty-Eight only): up to 59 bytes, the rest 0. `sixtysim status` shows how many packets this Mac has sent it, and the last. Serato's own are in `docs/SIXTY-COMMANDS.md`, "Two computers on one mixer" |
| `sixtysim replay <zip> [--speed x] [--loop] [--audio <clip>\|all\|none]` | Play a tester's results back as their mixer (below, "Replay"): the device becomes "*model* (SIMULATED REPLAY)" |
| `sixtysim replay status` | The replay's source (their config, scrubbed), which facts are theirs and which the facts file's, what was scrubbed or not kept, and how far it has played |
| `sixtysim replay off` | Back to the plain simulator, as the same model on port A; the replay's cache is removed |
| `sixtysim script <file>` | Run a script of these commands, one per line, with checks between them (below, "Scripts") |

Each event is one report from the mixer. With the mixer's reports off (in the half second after
`sixtysim on` while it "finishes starting up", or after a client sends `0x36` with anything but 1), it is dropped,
as the mixer drops it, and `sixtysim` says so. Each command is one call of `command()` in `sixtysim.m`, so a
script of commands is a list of argument lines.

## Scripts

A script is a text file of `sixtysim` commands, one per line, as their arguments: `sixtysim script FILE` runs
them in order, prints each line as it runs it, and stops at the first that fails, naming its line. Blank lines
and lines starting with `#` are skipped; arguments are split on spaces, so a path in a script can't hold one.
Besides the commands, a script has:

| Line | What it does |
|---|---|
| `wait <ms>` | Pause, up to 60000 ms: past the driver's settle check, for one (the mixer's reports come on again 2 s after the connect) |
| `expect <key> <value>` | Within 5 s, the simulator's state (`'sixS'`, which `sixtysim status` reads) holds `key` = `value`: `true` or `false`, a number, or text. Keys: `on`, `pid` (decimal: 17 Sixty-One, 9 Sixty-Two, 23 Sixty-Four, 4 Sixty-Eight), `z`, `port` (0 A, 1 B), `other`, `reports`, `streaming`, `injected`, `dropped`, `refused`, `replay` |
| `expect-change <key> <n> <command…>` | Run the command; the counter `key` goes up by exactly `n` (`expect-change injected 2 button cue1`: pressed and released) |
| `expect-sixq <n> [<opcode>]` | The device's `'sixq'` has queued exactly `n` of the mixer's reports (of that opcode, hex: `40` MIDI, `49` and `46` the other port) for this process since the last `expect-sixq` or `forget-sixq`, or the script's start: what a client of the driver receives |
| `forget-sixq` | Take what `'sixq'` holds until nothing more comes for 200 ms: the state dump the driver asks for at connect, for one |
| `! <command…>` | The command fails (exits 1): a refusal the script expects (`! port B` on the one-port Sixty-One) |

Exit status: 0, every line passed; 1, a line failed; 2, the script can't be read, a line is malformed, or it tries
to run another script.

The scripts in **`tools/sim/scripts/`** (the run-through zip carries them) switch each model on and off, move
every kind of control and check that each reaches `'sixq'` as the mixer's report, connect and disconnect a
computer on the other port, move the cable to port B, and check the refusals. On a Mac with the debug run-through
package installed, `sixtysim script tools/sim/scripts/20-sixty-eight.sim` runs one against the installed driver;
`make simtest` runs them all with nothing installed (below, "Tests"). They test the simulator and the driver's
paths, never a mixer.

## The facts

Every canned fact comes from one place: the model table, `plugin/SixtyModels.h` (product IDs, channels and their
names, device names, USB ports, Rane's last firmware), and one data file, **`tools/sim/simdata.json`**:

- the replies to the queries, the reports' timing, the state dump's spacing, the handshake and `0x37` dummies,
  the bridge refusal, the bit-0 copy, the loopback, the test tones, the MIDI channel;
- **the control map**: each control's name, class (`fader`, `xfader`, `knob`, `switch`, `button`), CC or note
  number, MIDI channel and value at start. A name with `{n}` is one control per channel of the model, `n` = 1 for
  the leftmost (`fader{n}` is `fader1` to `fader4`). The numbers are Serato DJ Pro 2.5.5's mappings, as
  `docs/OPEN-QUESTIONS.md` MIDI-01 and MIDI-03 give them; where no mapping is recorded (the cue and `FLEXFX`
  buttons on most models, which value of an input selector means USB, on the Sixty-One and Sixty-Eight) the value is a stand-in. The names are
  this project's, for typing; each control also names its entry in the panel (below), which is how the kit and
  `sixtysim controls` show it;
- **the panel**: the text printed on each model's panel, read from Rane's owner's-manual drawings, each label
  with its page ("Rane's Sixty-Four owner's manual, p. 31"): each channel's heading, fader, `SOURCE` selector and
  its positions as printed (which USB position plays which USB pair, from which port, and in `sends`, where a mixer has shown them, the numbers its positions send), `LEVEL`, the EQ,
  `FILTER`, `CUE`, `FLEXFX`, the crossfader, the main and headphone levels, the mic's on button, the FlexFX
  section's USB insert and on buttons, `SHIFT`, the USB jacks; `<USB>` stands for Rane's printed USB symbol (no
  selector prints the word USB). A label no drawing shows, and that the kit asks a tester to read (the front panels: the Sixty-One's and Sixty-Eight's headphone jacks, the
  Sixty-Eight's FlexFX mix level) is `?`, with the manual's own name for it and the
  `docs/OPEN-QUESTIONS.md` PANEL question that asks a tester to read it. Beside the labels, the panel's
  procedures: what a step asks of the tester on each model, built from the labels (the record source menu, the
  USB insert, turning the mic off), or why the model has no such step. The Sixty-Two Z uses the Sixty-Two's
  (Rane's Sixty-Two Z data sheet, pp. 1-2). The test kit's prompts are built from these, never typed per
  prompt, so a correction is one edit here.

Each fact carries its **evidence tag** and the `docs/OPEN-QUESTIONS.md` questions it stands for (a panel label
carries `read`, `inferred`, `unknown` or `measured`, and its page):

| Tag | Means |
|---|---|
| `read` | From Rane's or Serato's binaries, descriptors or firmware: not yet seen on a mixer |
| `inferred` | Reasoned from what was read, or taken from the SL 4: **a guess** until a mixer shows it |
| `measured` | Seen on a mixer: its `what` names the test configuration. A fact or a control that several models share keeps its older tag while one model has shown it, and its `what` says what each measured model showed (a Sixty-Four, #8; two Sixty-Twos, #12 and #13); so far these carry this tag: the Sixty-Four's beat clock and its headphone jacks' label, and the Sixty-Two's headphone jacks' and fader REVERSE labels |
| `sim` | **The simulator's own stand-in**, not a claim about the mixer: an obviously fake value (the build stamp, the handshake's nibbles, the `0x37` answer) or a choice that makes the simulation usable (the tones, the loopback's extra delay) |

`sixtysim facts` lists them by tag, and the driver's log lists the guesses and stand-ins each time the simulator
switches on (`log stream --predicate 'subsystem == "com.rane.sixty"'`, lines starting `SIMULATOR`).

**One source.** `tools/sim/gen-simdata.py` checks the JSON strictly (every fact it knows, of its type, with a tag
and question IDs; nothing it doesn't know; every panel label with its tag and page, one per channel, and every
procedure naming only labels the model has) and writes `build/gen/SixtySimData.h` at build time; nothing parses
JSON in coreaudiod. `tools/sim/simdata.h` reads it. The debug driver's simulator, `sixtysim` and the test kit's own
simulation (`sixtykit --simulate`, `make kittest`) are all built from it.

**When testers' results answer a question**, change the fact's value in `simdata.json`, tag it `measured` and say
on what in its `what` (as `docs/OPEN-QUESTIONS.md` asks of a [measured] fact), then rebuild: the driver's
simulator, `sixtysim` and the kit's simulation all follow. A tester's reading of a `?` label goes into its
`label`, tagged `measured`, and every prompt naming it follows. A new kind of fact needs a line in
`gen-simdata.py`'s `FACTS` and the code that uses it.

## Replay: a tester's results, as their mixer

`sixtysim replay` loads a tester's results zip (`docs/KIT-RESULTS.md`) and switches the simulator on as that
tester's mixer, so a reported problem can be looked at without the mixer (Ben, 2026-12-03). For example:

```bash
sixtysim replay rane-sixty-results-sixty-four-2026-12-01.zip            # their reports at their times, once
sixtysim replay rane-sixty-results-sixty-four-2026-12-01.zip --speed 10 --loop --audio in-channel2
sixtysim replay status
sixtysim replay off
```

**What it presents.** Each fact the results give lies over the facts file's; each they don't give stays the
facts file's (or the simulator's own default), and `sixtysim replay status` and the driver's log say which is
which:

| Fact | From the results | Otherwise |
|---|---|---|
| The model (and a Sixty-Two Z) | `config.model_key`, which must agree with `config.product_id` | — (always theirs) |
| `0x01`: the firmware version and build stamp | `config.firmware`, `config.firmware_build_stamp` | Rane's last firmware for the model; the fake stamp |
| `0x45`: this Mac's port, and a computer on the other port at the start | `config.usb_port`; PORT-01's `start_port` | port A; no computer |
| `0x0a`: the port speed | `config.usb_link` (or USB-05's `0x0a`) | `port_speed` |
| `0x13`: the boot device | FW-02's `boot_device` | `boot_device` |
| The hub depth, in the status | `config.hub_depth` | 0 |
| The time to answer a command | HID-02's median round trip of `0x01`, at most 100 ms (an upper bound: it includes the driver's own path) | `reply_ms` |
| The state dump (`F0 17 04 F7`) | `captures/state-dump.txt`'s messages at their times, as captured: their controls then, not where the replayed moves leave them | every control's value, from the control map |
| The mixer's reports | `captures/hid-reports.txt`: every `0x40`, `0x43`, `0x46` and `0x49` report, at its time | none (only what `sixtysim` sends) |
| The capture | their clips (`captures/*.wav`) | the tones and the loopback |
| The USB serial, the `0x37` answer, the Sixty-Four's handshake answer, the control map | never | always the facts file's: a tester's serial is never taken, and a replay never answers a challenge as a mixer would |

- **The reports** go through `hid_report` as the simulator's own do, so to `'sixq'`, the MIDI driver and CoreMIDI,
  with their original timing: times count from the first report, the kit's sessions follow one another 1 s apart,
  and `--speed x` divides the times by x (0.01 to 1000). They start once the driver has finished connecting (its
  settle check, 2 s after the mixer arrives); like the mixer's, one raised while the reports are off (`0x36`) is
  dropped, and counted. `--loop` starts them again 1 s after the last. A `0x49` or `0x46` also sets what `0x45`
  answers. A zip with no `hid-reports.txt` gives its `coremidi-in.txt` MIDI as Hidi reports instead. At most
  100,000 reports are kept.
- **The audio.** A clip is used if it is the kit's: 32-bit float, 48 kHz, the model's 12 capture channels; any
  other is named in `replay status` with the reason it can't be used. `--audio` picks one clip by name
  (`in-channel1`, `loopback-levels`, ...), `all` (the default: every usable clip in name order, one after another,
  at most 5 s) or `none`. The clips replace the tones **and** the loopback on every channel, frame for frame
  from each stream's start, with the tester's own bits (no bit-0 copy is added); without `--loop` they play once
  and then the capture is silent. While they play, the latency tools and the kit's loopback steps measure nothing.
- **What it can't reproduce**: everything under "What it can't show" below, still; the tester's USB timing and
  glitches (the results hold their measurements, not their USB traffic); what the tester's host sent and how
  the mixer answered it (`sent.txt` isn't replayed, and the replay answers commands from the facts, as above); a
  state dump after the replayed moves; and anything the kit didn't capture.

**How it gets there.** `sixtysim` does every file and JSON step in user space (`tools/sim/replay.m`), and hands the
driver only numbers, timed 64-byte reports and samples, in parts, through `'sixS'` (`replay-begin`,
`replay-events`, `replay-audio`, `replay-start`, `replay-off`; the limits both keep are in
`tools/sim/simreplay.h`). The driver checks each part again: only reports the mixer sends, in time order, within
the limits. Nothing in coreaudiod reads a file or parses JSON.

**Personal data.** The kit never writes any (`docs/COMMUNITY-TESTING.md`, section 6), and the replay doesn't trust
that:
- the zip is unpacked only into the replay's cache, `~/Library/Caches/io.github.ben-xo.sixtysim/replay` (mode
  0700), which `sixtysim replay off` removes, as do `sixtysim on` and `sixtysim off`. Once read, the unpacked zip is
  deleted, and only the replay's summary (`replay.plist`) stays; a refused zip leaves nothing;
- **refused**: a zip whose `results.json` doesn't match `tools/kit/results.schema.json` (built into `sixtysim`);
  one with an absolute or `..` path, a link, more than one folder, or over 512 MB or 2,000 files; one that holds
  a serial number other than the mixers' shared `RH.01.00`, a Mac's serial number or hardware UUID, or a MIDI
  unique ID; and a replay's own results;
- **scrubbed or not kept**: the replay keeps no free text from the zip. Of the config it keeps only the keys the
  kit writes, each only in the form the kit writes it (a firmware version, a Mac model identifier, ...); a value
  in any other form becomes `<scrubbed>`, and another key isn't kept. A home path, a host name or a computer's
  name found anywhere in the zip is noted, by file, as not kept. Of the rest it keeps only numbers from known
  records, the reports' bytes and times, the state dump's bytes and the clips' samples.

**Marked.** A replay is still the simulator, and marked REPLAY as well: the audio device is named "*model*
(SIMULATED REPLAY)", and so is the MIDI device ("*Rane's name* (SIMULATED REPLAY)"); the status's `simulated` is
`RANE_SIMULATED_REPLAY` (2, where the plain simulator's is 1), so every client that shows the simulator's banner
shows it (`sixtypanel status`'s says it is a replay, the control panel's reads "SIMULATED MIXER: REPLAY"), and
`tools/hwtest.sh` refuses it; `sixtysim status` says it is a replay. The test kit stamps a run against it SIMULATED
REPLAY in every file name, file and record (`docs/KIT-RESULTS.md`), and `ingest.py` refuses its zip even with
`--allow-simulated`: a replay's results are never a tester's.

## What it can't show

The simulator stands in at the USB pipe, so it shows the driver's own code and its clients, never the mixer:

- **real USB timing, glitches and latency**: no isochronous transfers, no completion delays, no packet sizes,
  no early read (the status's early-read judgement stays "not judged"), no input missed or damaged (the status's Input Missed
  and Input Damaged stay none: no capture request is ever missed, and `sixtydbg lose` has no capture requests to act on), and only the
  simulator's own latency;
- **the real float format and channel order**: the tones and the loopback are the simulator's, in the order
  the model table names;
- **the mixer's real MIDI** beyond the guesses here: which messages it sends, on which channel, with running
  status or not, and what the state dump really holds;
- **its real firmware and port behaviour**: the versions are Rane's last, the build stamp is fake, the port
  answers are the facts', and nothing of a firmware update is simulated (its commands are refused);
- **Serato's changeover between two computers**: Serato opens a Sixty-Eight only once it has answered its `0x37` check, which
  the simulator's fake answer fails, as it should. Its packets test the driver and the Api framework only;
- **the handshake's real answer**, which only the Sixty-Four's firmware can give, and Serato DJ Pro's acceptance
  of anything;
- **sleep and replug**: `sixtysim off` and `on` stand in for an unplug and replug, but not the mixer's own
  behaviour at either, nor a Mac's sleep;
- **the Api frameworks' "gone"**: they tell their clients `{0, 0}` only when IOKit removes the mixer's USB device, which
  the simulator hasn't got. `sixtysim off` tells them nothing; each session has a USB registry entry ID of its own in
  the status (`dev_regid`, with its top bit set), so the next `sixtysim on` brings `{0, 0}` for the old one, then the
  new one's port status.

## Release safety

- The simulator compiles only under `SIXTY_DEBUG`; a release build has none of it.
- Everything in it is named `sim_` or `g_sim_`, and it carries the marker string "SIXTY-SIMULATOR 'sixS'".
  `tools/check-sim.sh absent|present` checks a binary for either, on every slice.
- `make package`'s `tools/check-package.sh` fails if any Mach-O file in the package holds any of it, if
  `sixtysim` is in it, or if its pages carry the run-through marking.
- `make sixstest` builds the same source as a release and checks it has none of it.
- `tools/hwtest.sh` stops before any test (exit 2, not run) if the status says simulated: its tests are for a mixer.
- `sixtysim` is built only for the run-through package; `make package` never builds it.
- The test kit stamps a run against the simulator SIMULATED in every file and record (SIMULATED REPLAY against a
  replay), `ingest.py` refuses its zip (a replay's always), and the issue forms ask the tester to tick "These
  results are from a real mixer, not the simulator."

## The run-through package

`make package-sim` (`Installer/build-pkg.sh --sim`) builds the same payload with the **debug** driver and
`/usr/local/bin/sixtysim`, into `build/sim/`:
- its installer title and Welcome pages, in English and Spanish, say **"DEBUG / SIMULATOR BUILD: not for
  testers"**;
- its zip is `Rane-Sixty-DEBUG-SIMULATOR-not-for-testers.zip`;
- its zip also holds `tools/sim/scripts`, the simulator's scripts (above, "Scripts"), which the release zip never
  does;
- `tools/check-package.sh --sim` checks it: the release checks, with the simulator in the driver alone,
  `sixtysim` there, the zip's scripts the committed ones, and the marking in the title and both Welcome pages.

The same uninstaller removes it, `sixtysim` included, and installing the release package over it removes
`sixtysim` too. Never publish it, and never give it to a tester.

## Tests

- `make sixstest` (`tools/test-sixs.m`): the driver's source with `SIXTY_DEBUG` and a stub host. It switches
  the simulator on through `'sixS'` and checks the device's listing, name and status; every query against the
  facts; the refusals; an injected fader move reaching `'sixq'` as a `0x40` report, and dropped with the
  reports off; the state dump; the other port's reports; the Sixty-Four's beat clock; the audio clock (the zero timestamp, the tones' levels
  and frequencies, the bit-0 copy, the loopback through the fader); a model switch; and off. Then a replay:
  the kit's simulated results zips (`sixtykit --simulate`), the Sixty-Eight's with its facts changed, loaded by
  `sixtysim`'s loader into a temporary cache and handed over as `sixtysim` does. It checks the zip's model and
  facts in the status and the answers, the summary's account of which facts are the results', the SIMULATED
  REPLAY marking, every report reaching `'sixq'` in order, at most 1% of them more than 25 ms off their relative
  times (at 40x; one stall of a busy machine moves a few, a player that coalesces its waits moves many), the capture
  frame for frame from the clips, a zip with a planted home path and names scrubbed, zips with a planted serial
  number, MIDI unique ID or link, a schema break, or a run against a replay refused, the kit's own config kept
  whole, and replay off bringing back the facts file's facts and removing the cache. Then a release build of the same source must have no `sim_` symbol and no marker.
- `make kittest` runs `sixtykit --simulate sixty-eight --driver-simulator`, the kit's simulation standing in for
  the driver's simulator, and checks the SIMULATED stamping and that `ingest.py` refuses the zip; then
  `--driver-replay`, standing in for a replay, and checks the SIMULATED REPLAY stamping and that `ingest.py`
  refuses that zip even with `--allow-simulated`.
- `make simtest` (`tools/test-sim.m`): every script in `tools/sim/scripts`, end to end with no mixer, no
  install and no coreaudiod. Each goes through `sixtysim`'s own command code (`tools/sim/sixtysim.m`, built with
  `SIXTYSIM_EMBED`) to the debug driver's source in the same process, through a transport that reads and writes
  `'sixS'` and `'sixq'` as CoreAudio would for a client, with a stand-in host. First it checks that the runner
  fails: a wrong `expect`, a `!` command that succeeds, a wrong `expect-sixq`, a malformed line and a script that
  runs another. A new behaviour of the simulator, or a fixed bug in it, gets a script line here.
- `make package-sim` and `make package` check both packages, each against its own rules.

## Run-through walkthrough

`make runthrough` (`tools/runthrough.sh`) does all of this in one window, with one sudo prompt, and the release
package's install and uninstall after it (`docs/TEST-DESIGN.md`, goal 1a): only the kit's control moves are typed in a
second window. By hand:

A whole run-through on a Mac with no mixer: install, every model's view, the kit end to end, uninstall. Installing
restarts coreaudiod and MIDIServer, which stops audio and MIDI in every app for a moment.

1. **Build and install.** `make package-sim`, then install `build/sim/RaneSixty-macOS-Universal.pkg` (or run
   `Install.command` from the unzipped `Rane-Sixty-DEBUG-SIMULATOR-not-for-testers.zip`). Check the
   installer's title and Welcome page say "DEBUG / SIMULATOR BUILD: not for testers".
2. **Switch it on.** In Terminal: `sixtysim on 68`, then `sixtysim status`. Audio MIDI Setup shows the audio
   device "SIXTY-EIGHT (SIMULATED)" (10 out, 12 in, 48 kHz) and, in its MIDI window, "SIXTY-EIGHT (SIMULATED)"
   online. `sixtysim facts` lists what is canned and what is a guess.
3. **The panel.** Open the Sixty Control Panel: the red "SIMULATED MIXER" banner, then the usual view: firmware
   1.40, serial `RH.01.00`, port A, the MIDI channels. `sixtypanel status` shows the same with its banner.
   - Play anything to the device (or `tools/latency/bin/chtone mixer 10 1 2`, a tone on the leftmost
     channel's pair): the output meters move, and with
     `sixtysim fader 1 127` the leftmost channel's pair comes back on Record In; the other input meters show
     the tones.
   - `sixtysim other-port on`, then `off`: the panel says a computer connected to the other port, and left.
   - `sixtysim port B`: the device goes and comes back, and the panel shows This Mac on Port B. `sixtysim port A` to go
     back.
   - Set a MIDI channel in the panel: `sixtypanel midi` shows it.
4. **Each model.** `sixtysim on 61`, `on 62`, `on 62z`, `on 64` in turn, and `on 68` again: each time the device
   goes and comes back as the model, and the panel shows its view: its channels (8 or 10 out), its firmware,
   no Port A and Port B rows on the Sixty-One (one port), the MIDI channels on the Sixty-One and Sixty-Eight, the beat clock on the
   Sixty-Two and Sixty-Four. `sixtysim controls` lists each model's controls.
5. **The kit, end to end.** With `sixtysim on 68` (or any model), run the run-through zip's `Test-Kit.command` (or
   `tools/kit/sixtykit` in it, or `./sixtykit` in a checkout).
   It says what to expect against the simulated mixer and what to do, and names its folder SIMULATED; it prints no
   list of steps (`sixtykit --plan 68` does, for reading beforehand). Press Return at `start.quit`: that is the
   one prompt. In `make runthrough` it waits up to 900 s, its own questions' limit, then the run goes on as if x
   was typed (`SIXTYKIT_ASK_WAIT`, which the kit honours only against the driver's simulator; a run with a mixer
   always waits for the person). The automatic checks run on their own, then what the driver can carry, which the kit acts out
   itself with `sixtysim`, with no prompt: each control's line gives what the kit sent and what came back
   ("crossfader: sent xfader 0; xfader 127; xfader 0; got CC 0 ch 1, 0-127, x3"):
   - *the loopback* (`loop.setup`): `sixtysim fader 1 127`, the leftmost fader up. The loopback's measurements
     then run, and measure the simulator's own latency;
   - *the mixer's controls* (`midi.controls`): the crossfader, `xfader 0`, `127`, `0`; the second fader,
     `fader 2 127`, `0`; the leftmost channel's high EQ and filter knobs, `knob eq-hi1` and `knob filter1` at
     `0`, `127`, `64`; its cue and FX buttons twice, `button cue1`, `button fx1`; each channel's selector,
     `switch input<n> 127`, `0`; on the Sixty-Eight, every channel's FX button, `button fx1` to `button fx4`.
     The record source, set in a menu, isn't run. Each control's capture is what the driver passed on.

   Everything else is skipped, each saying why: Serato DJ Pro (it finds a mixer by its USB device, which the
   simulator doesn't have), every physical step (no cable, and nothing for the Mac's sleep to suspend), the
   steps that read the panel, watch the meters, listen or plug into a socket, and the kit's own reinstall and
   uninstall (they would replace the debug driver). At the end, check the zip: `rane-sixty-results-SIMULATED-sixty-eight-<date>.zip`, every file in it
   named and headed SIMULATED, and `python3 -I tools/kit/ingest.py <zip>` refusing it.
6. **Uninstall.** `sixtysim off`, then `Uninstall.command`: the driver, the tools and `sixtysim`
   go; Audio MIDI Setup lists no Sixty device.

## SL-family shape

The simulator stands in at the HID boundary that the SL 2, SL 3 and SL 4 drivers share with this one: the same
report layout, `hid_cmd`, `hid_report` and `unsol_push`, and the same IO entry points. So in one
repository for all four drivers (`docs/UPSTREAM.md`, "One build for the four drivers") the same simulator could serve the
SL boxes, with facts files of their own. That isn't built.
