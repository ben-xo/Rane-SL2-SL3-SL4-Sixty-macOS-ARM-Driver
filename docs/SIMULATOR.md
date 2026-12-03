# The simulated mixer

A debug build of the driver can stand in for a Sixty-series mixer with **no USB device**, so the driver and
everything that uses it can be run on a Mac with no mixer: Audio MIDI Setup, the Sixty Control Panel and
`sixtypanel`, the MIDI driver and CoreMIDI, the Api frameworks, the latency tools and the test kit. It is a
permanent development harness, for the project's developers. It is never in a release, and nothing it shows is
a test result.

**Nothing the simulator shows was measured on a mixer.** It answers from canned facts (below), many of them
guesses; `sixtysim facts` lists which. What it can never show is listed under "What it can't show".

## What it is

- **The simulator** (`plugin/SixtySim.m`) is part of the driver in a debug build only (`make plugin DEBUG=1`,
  and the run-through package). It replaces the mixer's USB pipe and nothing above it:
  - **Commands.** `hid_cmd`'s commands are answered by the simulator instead of the HID pipe, from the facts:
    the version (`0x01`, Rane's last firmware for the model and an obviously fake build stamp), the port speed
    (`0x0a`), the boot device (`0x13`), the port status (`0x45`), the reports' enable (`0x36`), a dummy `0x37`
    answer (the fixed bytes `SIM-FAKE`: the Api frameworks' paths run, and Serato rejects it, as it should),
    `0xFF` for an opcode the mixer lacks, and `0xFE` for a bridge packet (`0x42`) with nobody on the other
    port. The ⚠ commands (`0x14`, `0x16`, `0x17`, `0x1a`, `0x1b`) are refused (`0xFE`), each with a log line.
  - **The mixer's MIDI.** A Hidi message from the host (`0x41`) is answered `0x41`. `F0 17 04 F7` brings the
    state dump: every control's current value, one message a report, and on the Sixty-Eight its active port.
    On the Sixty-Four, Serato's handshake request gets a dummy answer of the right shape: the request's 9-byte
    header, 16 fixed nibbles (`F A C E` four times), `F7`. It holds no key and is never a real answer. The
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

Each event is one report from the mixer. With the mixer's reports off (in the half second after
`sixtysim on` while it "finishes starting up", or after a client sends `0x36` with anything but 1), it is dropped,
as the mixer drops it, and `sixtysim` says so. Each command is one call of `command()` in `sixtysim.m`, so a
script of commands is a list of argument lines.

## The facts

Every canned fact comes from one place: the model table, `plugin/SixtyModels.h` (product IDs, channels and their
names, device names, USB ports, Rane's last firmware), and one data file, **`tools/sim/simdata.json`**:

- the replies to the queries, the reports' timing, the state dump's spacing, the handshake and `0x37` dummies,
  the bridge refusal, the bit-0 copy, the loopback, the test tones, the MIDI channel;
- **the control map**: each control's name, class (`fader`, `xfader`, `knob`, `switch`, `button`), CC or note
  number, MIDI channel and value at start. A name with `{n}` is one control per channel of the model, `n` = 1 for
  the leftmost (`fader{n}` is `fader1` to `fader4`). The numbers are Serato DJ Pro 2.5.5's mappings, as
  `docs/OPEN-QUESTIONS.md` MIDI-01 and MIDI-03 give them; where no mapping is recorded (the cue and `FLEXFX`
  buttons on most models, which value of an input selector means USB) the value is a stand-in. The names are
  this project's, for typing; each control also names its entry in the panel (below), which is how the kit and
  `sixtysim controls` show it;
- **the panel**: the text printed on each model's panel, read from Rane's owner's-manual drawings, each label
  with its page ("Rane's Sixty-Four owner's manual, p. 31"): each channel's heading, fader, `SOURCE` selector and
  its positions as printed (which USB position plays which USB pair, from which port), `LEVEL`, the EQ,
  `FILTER`, `CUE`, `FLEXFX`, the crossfader, the main and headphone levels, the mic's on button, the FlexFX
  section's USB insert and on buttons, `SHIFT`, the USB jacks; `<USB>` stands for Rane's printed USB symbol (no
  selector prints the word USB). A label no drawing shows (the front panels: the headphone jacks, the Sixty-Two's
  fader REVERSE, the Sixty-Eight's FlexFX mix level) is `?`, with the manual's own name for it and the
  `docs/OPEN-QUESTIONS.md` PANEL question that asks a tester to read it. Beside the labels, the panel's
  procedures: what a step asks of the tester on each model, built from the labels (the record source menu, the
  USB insert, turning the mic off), or why the model has no such step. The Sixty-Two Z uses the Sixty-Two's
  (Rane's Sixty-Two Z data sheet, pp. 1-2). The test kit's prompts are built from these, never typed per
  prompt, so a correction is one edit here.

Each fact carries its **evidence tag** and the `docs/OPEN-QUESTIONS.md` questions it stands for (a panel label
carries `read`, `inferred` or `unknown`, and its page):

| Tag | Means |
|---|---|
| `read` | From Rane's or Serato's binaries, descriptors or firmware: not yet seen on a mixer |
| `inferred` | Reasoned from what was read, or taken from the SL 4: **a guess** until a mixer shows it |
| `measured` | Seen on a mixer: its `what` names the test configuration. None yet |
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

## What it can't show

The simulator stands in at the USB pipe, so it shows the driver's own code and its clients, never the mixer:

- **real USB timing, glitches and latency**: no isochronous transfers, no completion delays, no packet sizes,
  no early read (the status's early-read judgement stays "not judged"), and only the simulator's own latency;
- **the real float format and channel order**: the tones and the loopback are the simulator's, in the order
  the model table names;
- **the mixer's real MIDI** beyond the guesses here: which messages it sends, on which channel, with running
  status or not, and what the state dump really holds;
- **its real firmware and port behaviour**: the versions are Rane's last, the build stamp is fake, the port
  answers are the facts', and nothing of a firmware update is simulated (its commands are refused);
- **the handshake's real answer**, which only the Sixty-Four's firmware can give, and Serato DJ Pro's acceptance
  of anything;
- **sleep and replug**: `sixtysim off` and `on` stand in for an unplug and replug, but not the mixer's own
  behaviour at either, nor a Mac's sleep.

## Release safety

- The simulator compiles only under `SIXTY_DEBUG`; a release build has none of it.
- Everything in it is named `sim_` or `g_sim_`, and it carries the marker string "SIXTY-SIMULATOR 'sixS'".
  `tools/check-sim.sh absent|present` checks a binary for either, on every slice.
- `make package`'s `tools/check-package.sh` fails if any Mach-O file in the package holds any of it, if
  `sixtysim` is in it, or if its pages carry the run-through marking.
- `make sixstest` builds the same source as a release and checks it has none of it.
- `tools/hwtest.sh` fails and stops if the status says simulated: its tests are for a mixer.
- `sixtysim` is built only for the run-through package; `make package` never builds it.
- The test kit stamps a run against the simulator SIMULATED in every file and record, `ingest.py` refuses its
  zip, and the issue forms ask the tester to tick "These results are from a real mixer, not the simulator."

## The run-through package

`make package-sim` (`Installer/build-pkg.sh --sim`) builds the same payload with the **debug** driver and
`/usr/local/bin/sixtysim`, into `build/sim/`:
- its installer title and Welcome pages, in English and Spanish, say **"DEBUG / SIMULATOR BUILD: not for
  testers"**;
- its zip is `Rane-Sixty-DEBUG-SIMULATOR-not-for-testers.zip`;
- `tools/check-package.sh --sim` checks it: the release checks, with the simulator in the driver alone,
  `sixtysim` there, and the marking in the title and both Welcome pages.

The same uninstaller removes it, `sixtysim` included, and installing the release package over it removes
`sixtysim` too. Never publish it, and never give it to a tester.

## Tests

- `make sixstest` (`tools/tests/sixstest.m`): the driver's source with `SIXTY_DEBUG` and a stub host. It switches
  the simulator on through `'sixS'` and checks the device's listing, name and status; every query against the
  facts; the refusals; an injected fader move reaching `'sixq'` as a `0x40` report, and dropped with the
  reports off; the state dump; the other port's reports; the audio clock (the zero timestamp, the tones' levels
  and frequencies, the bit-0 copy, the loopback through the fader); a model switch; and off. Then a release
  build of the same source must have no `sim_` symbol and no marker.
- `make kittest` runs `sixtykit --simulate sixty-eight --driver-simulator`, the kit's simulation standing in for
  the driver's simulator, and checks the SIMULATED stamping and that `ingest.py` refuses the zip.
- `make package-sim` and `make package` check both packages, each against its own rules.

## Run-through walkthrough

A whole run-through on a Mac with no mixer: install, every model's view, the kit end to end, uninstall. Installing
restarts coreaudiod and MIDIServer, which stops audio and MIDI in every app for a moment.

1. **Build and install.** `make package-sim`, then install `build/sim/RaneSixty-macOS-Universal.pkg` (or run
   `Instalar-Rane-Sixty.command` from the unzipped `Rane-Sixty-DEBUG-SIMULATOR-not-for-testers.zip`). Check the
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
   - `sixtysim port B`: the device goes and comes back, and the panel shows port B. `sixtysim port A` to go
     back.
   - Set a MIDI channel in the panel: `sixtypanel midi` shows it.
4. **Each model.** `sixtysim on 61`, `on 62`, `on 62z`, `on 64` in turn, and `on 68` again: each time the device
   goes and comes back as the model, and the panel shows its view: its channels (8 or 10 out), its firmware,
   one USB port on the Sixty-One, the MIDI channels on the Sixty-One and Sixty-Eight, the beat clock on the
   Sixty-Two and Sixty-Four. `sixtysim controls` lists each model's controls.
5. **The kit, end to end.** With `sixtysim on 68` (or any model), run `sixtykit` (or `Pruebas-Rane-Sixty.command`).
   It says the run is SIMULATED and names its folder so, and prints its plan: every step it will ask for, by
   group, with times and waits. Press ENTER at `start.quit`; the automatic checks then run on their own. At
   each group's gate (`mac.gate`, `mixer.gate`, `phys.gate`) press ENTER, or `touch` the ready file it names.
   Answer its prompts from a second Terminal:
   - *at the Mac* (`serato.open`): `x` (Serato is never run against the simulator), which skips the rest of
     the group;
   The kit names each control by the text printed on the Sixty-Eight (`sixtysim controls 68` lists them, with
   the `sixtysim` name to type for each):
   - *at the mixer*, first *the loopback* (`loop.setup`): the fader labelled 'PGM 1' up, `sixtysim fader 1 127`,
     then ENTER. The loopback's measurements then run on their own, and measure the simulator's own latency; at
     `loop.done`, ENTER;
   - *the mixer's controls* (`midi.controls`): the crossfader, `sixtysim xfader 0`, `xfader 127`, `xfader 64`;
     the fader 'PGM 2', `fader 2 127`, `fader 2 0`; the 'HIGH' knob of 'PGM 1', `knob eq-hi1 0`, `knob eq-hi1 127`,
     `knob eq-hi1 64`; its 'FILTER', `knob filter1 0`, `knob filter1 64`; its 'CUE' twice, `button cue1`; its
     'FLEXFX' twice, `button fx1`; each 'PGM n SOURCE' selector,
     `switch input<n> 2`, `switch input<n> 1`; on the Sixty-Eight, every channel's 'FLEXFX', `button fx1` to
     `button fx4`. Press ENTER in the kit after each;
   - *the labels no drawing shows* (`panel.labels`): type what the panel data guesses ('HEADPHONES' for the
     Sixty-Eight's headphone jacks, 'FLEXFX MIX LEVEL' for its FlexFX level knob), or `x`;
   - *audio out and in* (`out.pairs`, `out.aux_insert`, `in.channels`, `in.settings`, `in.clip`): the kit plays
     tones and asks what a meter shows; every input pair already carries its own tone, so answer as the panel's
     meters show, or type `x` to skip;
   - *the physical steps*, *unplug and replug* (`phys.replug`, `phys.replug_stream`): `sixtysim off` for the
     unplug, `sixtysim on 68` for the replug;
   - *the USB jacks A and B* (`phys.ports`): at each "unplug", `sixtysim off`; at the replug into jack A,
     `sixtysim on 68 A`, and into jack B, `sixtysim on 68 B`; *a computer on the other port*
     (`phys.other_computer`): `sixtysim other-port on`, then `off`;
   - *sleep*, *a USB 1.1 hub*, *two Macs*, *another model*, *an SL box*, *install again*: `x` (the simulator
     can't stand in for them).

   Some of its checks of what is built fail against the simulator, as they should: the early capture read is
   never judged (there is no USB), and the steps skipped above leave their questions open. At the end, check the
   zip: `rane-sixty-results-SIMULATED-sixty-eight-<date>.zip`, every file in it named and headed SIMULATED, and
   `python3 -I tools/kit/ingest.py <zip>` refusing it.
6. **Uninstall.** `sixtysim off`, then `Desinstalar-Rane-Sixty.command`: the driver, the tools and `sixtysim`
   go; Audio MIDI Setup lists no Sixty device.

## SL-family shape

The simulator stands in at the HID boundary that the SL 2, SL 3 and SL 4 drivers share with this one: the same
report layout, `hid_cmd`, `hid_report` and `unsol_push`, and the same IO entry points. In the unified build
(`PLAN.md`, section 7) the same simulator could serve the SL boxes, with their own facts files. It isn't built for
them now.
