<!-- per-device { -->
# Testing the Sixty-series driver: how you can help

If you have a Sixty-One, Sixty-Two, Sixty-Two Z, Sixty-Four or Sixty-Eight, the test kit in the download checks the
driver on yours and asks you a few short questions. You send back one zip file. Every answer settles a question in
`docs/OPEN-QUESTIONS.md`; `docs/TO-TEST.md` lists what is still to be tested, by model.

The download is the zip of the newest test build, at the top of
<https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases>.

Sections 1 to 6 are for you, the tester. Sections 7 and 8 are for the maintainers: how the results are read, and how
the test kit is built and kept safe.
<!-- } -->

**Never test before a gig.** Keep the mixer's master, booth and headphone levels low. The kit plays quiet
tones.

## 1. What we want to find out, and why

<!-- per-device { -->
The numbers are the steps of the test report form. The kit does them in an order of its own: first everything that
needs nobody, then the steps for you.

| Step | We want to know | Why it matters | Who can answer |
|---|---|---|---|
| 1 | Does the driver find your mixer, and show its model, its firmware and its USB port? | Everything else depends on it, and each Mac, macOS, USB port and hub adds a setup the driver is known to work on | everyone (automatic) |
| 2 | Does the mixer's MIDI reach the Mac, and do its faders, knobs and buttons send messages? | Serato DJ Pro follows the mixer's controls by MIDI | everyone |
| 3 | Does each pair of USB channels from the Mac play on the mixer channel it should? | A deck has to come out where you expect it. It differs by model | everyone |
| 4 | Does a source on each mixer channel arrive on the right pair of USB channels? | Timecode and recording depend on it | everyone with a turntable, a CD player or another source |
| 5 | Is the sound clean all the way through the mixer and back, and how long does that take? | It finds clicks and gaps, and measures the latency | everyone (no cable, only the mixer's settings) |
| 6 | Does the mixer come back after the Mac sleeps, and after you unplug it? | It should come back by itself each time | everyone |
| 7 | Does Serato DJ Pro 2.5.5 find the mixer without offering Rane's driver, and do timecode and the mixer's controls work? On the Sixty-Four, does Serato accept the mixer within a minute? | Serato connects to each model in its own way | Serato DJ Pro 2.5.5 users |
| 7 | On a Sixty-Two or Sixty-Four, can two DJs change over on one mixer, each with a Mac? On a Sixty-Eight, do you hear both Macs? | That's what the second USB port is for | two Macs, and one of those mixers |
| 8 | Does uninstalling take everything away again? | You should be able to go back | everyone (optional) |

What we don't ask of testers, and why:
- **Firmware updates.** The kit never writes to the mixer's firmware, and never runs a firmware tool. Only a
  maintainer will try an update, on a mixer we're prepared to risk.
- **Anything that could upset the mixer.** Apart from the tones, the kit only reads the mixer's status, and sends it
  the MIDI that Serato DJ Pro 2.5.5 sends every time it connects.
- **Loud tones.** Every test tone is quiet.
- **Typing commands in Terminal, or a special build.** Only installing and uninstalling need your approval as the
  Mac's administrator.
<!-- } -->

## 2. Before you start

You need:
<!-- per-device { -->
- the mixer (a Sixty-One, Sixty-Two, Sixty-Two Z, Sixty-Four or Sixty-Eight), connected to the Mac by USB;
- the driver installed from the same download (`Install.command`, or `Español/Instalar.command`);
- headphones or speakers on the mixer, turned down;
- Serato DJ Pro 2.5.5, only if you use it. The kit opens it for that step, and never closes it.
- for the Serato step, a turntable or CD player with Serato timecode.

**Installing and uninstalling a test build safely.**
- Don't install a test build on a Mac you can't afford to have misbehave. Installing restarts
  macOS's audio and MIDI services, which interrupts every app using sound.
- The installer removes Rane's own Sixty driver. On Apple silicon that driver never worked. On an Intel Mac
  that still runs it, keep Rane's installer, to put it back.
- `Uninstall.command` (`Español/Desinstalar.command`) removes everything the package installed. The diagnostic
  confirms it afterwards.
<!-- } -->

## 3. Running the test kit

<!-- per-device { -->
1. Open the download's `Rane-Sixty-Installer` folder and double-click **`Test-Kit.command`** (in Spanish,
   **`Español/Pruebas.command`**). If macOS blocks it, step 3 of `README.md`'s "Install" (in
   Spanish, "Instalar") says what to do.
2. A Terminal window opens. The kit speaks English, or Spanish when run from `Español/Pruebas.command`.
3. First it checks things by itself. You don't need to do anything yet.
4. Then it asks you short questions, one at a time. Each starts with `>>>`, and the line under it says how
   long it waits. Type your answer and press Return. **Type x and press Return to skip a question or a step.**
   A question you skip, or don't answer in time, is marked SKIP: that's fine.
   A step that waits for something you do at the mixer (an unplug, a control moved) ends by itself once it sees it.
5. At the end it writes **one zip on your Desktop**, named `rane-sixty-results-<model>-<date>.zip`, and opens a Finder
   window with the zip selected.

If you close the window or press Control-C, the kit stops. Run `Test-Kit.command` again and it carries on from the
step it stopped in, and writes the zip at the end.

If you skipped something, the kit names it at the end. To do only that later, run `Test-Kit.command` again and answer
**y** when it asks. It writes a second zip, to attach to the same issue.
<!-- } -->

## 4. What each step asks, and what to expect

<!-- per-device { -->
The whole run takes about 18 min on a Sixty-Four, without the optional steps.

- **Automatic checks.** "Automatic checks: nothing to do yet (about 2 min)": no cables, MIDI, a stream starting, the
  diagnostic taken before installing. You can walk away.
  - What's normal: each step ends with one line: `PASS`, `FAIL`, `SKIP` or `DONE`. A `FAIL` line says what went wrong.
- **At the Mac: Serato DJ Pro 2.5.5** (only if it's installed). Quit Serato if it's open; the kit then opens 2.5.5 (open
  it yourself if macOS doesn't within a minute). Type your answers, then quit Serato:
  - whether it offers a driver;
  - which deck numbering you use (Sixty-Four and Sixty-Eight);
  - whether timecode works on each deck (not asked on the Sixty-Four);
  - whether the controls work;
  - the BPM Serato shows for a track, and whether the mixer follows it (not asked on the Sixty-One).
  - What's normal: Serato finds the mixer without offering Rane's driver.
- **At the mixer.**
  - Set up the loopback: the leftmost channel's selector on the position that plays USB 1-2 from the Mac (the kit names
    it on your mixer), its fader up, to the record bus (no cable). The kit measures through it by itself, then asks you
    to set the channel back.
  - If the mixer says a control isn't where a step needs it, the kit names that control and waits until it is.
  - Then read off the mixer any label the kit asks about, move each control, say which channel shows each tone, and play
    a source into each channel.
  - What's normal: a control step ends by itself once the control has moved and then been still for 3 s.
- **The physical steps.**
  - Unplug and replug the mixer, idle and while a stream runs (on the Sixty-Four once more, for its handshake).
  - Sleep and wake the Mac.
  - On a mixer with two USB ports (not the Sixty-One), move the cable between USB jacks A and B.
  - Then the optional steps, for testers with more gear.
  - What's normal: the mixer comes back each time.
- **To finish.** An optional reinstall; the kit then reads the whole run's log and MIDI and takes the diagnostic by
  itself; then an optional uninstall.
  - **"Where did you hear about this project?"** Optional: press Return to skip it. Your answer goes in the zip.
  - **"Did you unplug the mixer?"** Only if it was disconnected during the test when no step asked for it. Type **y** if
    you unplugged it, **n** if not.
  - What's normal: you aren't asked that.

Every control and jack is named by the text printed on your mixer, and a channel by its place from the left and its
labels.
<!-- } -->

## 5. Sending the results

<!-- per-device { -->
1. Open a new issue on GitHub: <https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose>
   and choose your model's test report: **Sixty-One**, **Sixty-Two / Sixty-Two Z**, **Sixty-Four**
   or **Sixty-Eight test report**. (You need a free GitHub account.)
<!-- } -->
2. Fill in the short form: your setup, and anything you noticed.
3. Drag the zip from your Desktop into the form's box for it, and submit.

<!-- per-device { -->
Double-click **`Diagnostic-Capture.command`** (English only) for when something's wrong: no questions, one text
file on your Desktop to attach to a Bug report. It writes `rane-sixty-diagnostic-<date>-<time>.txt` and opens a Finder
window with it selected. Open a **Bug report** issue, say what happened, and attach that file.

The test report form also asks how each step of section 1's table went: Pass, Fail or Didn't try. "Didn't try" is fine.
If the kit couldn't test the mixer, it saves the diagnostic instead of a zip, and its last lines say so: attach that
file to the test report. The forms are in English only.
<!-- } -->

## 6. What the zip holds, and what it never holds

<!-- per-device { -->
The zip holds:
- `results.json`: one record per question ID, the checks and the test configuration;
  `summary.txt`, the same for you to read; the raw captures (the mixer's reports and MIDI with their times, everything
  the kit sent, short WAV clips, the registry and device dumps); and the driver's log (`driver-log.txt`), scrubbed;
- the times, in `results.json` and `summary.txt`: how long each step took, and the whole run and the steps for you;
- the diagnostic (`diagnostic.txt`): the mixer's firmware, which of the driver's and Rane's files are installed, the
  mixer's USB details, `sixtypanel`'s status, the USB hubs between it and the Mac (by their IDs), how often macOS says
  each of those ports has connected or failed, the process that runs the driver, Serato DJ Pro's version, the driver's
  log and that process's errors during the run, and how long the diagnostic took.

It never holds your name, your Mac's name, its serial number, anything from your home folder (a path there
becomes `~`), the mixer's serial number (only "RH.01.00", which every Sixty-series mixer has, or "other"), other
devices' names, or network details. Read the files before you attach them: they are plain text, but for the WAV clips
(`captures/*.wav`: a quarter of a second of every input channel), which are sound.

The file `Diagnostic-Capture.command` writes holds the same as the zip's `diagnostic.txt`, and never any of that
either.
<!-- } -->

## 7. For maintainers: reading results

<!-- per-device { -->
**How results flow back.**
- A maintainer reads each report and turns it into facts, recorded where the code or docs need them:
  - `docs/SIXTY-*.md`;
  - the channel names in `plugin/SixtyModels.h`;
  - `docs/SIXTY-MIXERS.md`, "Measured so far", and the question's row in `docs/OPEN-QUESTIONS.md`.
- Each fact is tagged [measured], with the test configuration: the model, firmware, macOS, Apple silicon
  or Intel, the USB port and hub depth, and the driver build. Never the tester's name, handle, or
  anything about their setup beyond that. This is the rule the SL drivers already follow.
- Each change cites the issue number. Testers are credited by GitHub name in
  `CREDITS.md`, unless they say they'd rather not be (`docs/MAINTAINING.md`, section 9).
- `tools/kit/ingest.py` reads a results zip and lists each answer with its "Used in" places and a draft of
  its tag (section 8); the maintainer makes each change by hand.
- The firmware each report's mixer runs goes in `docs/TESTING-STATUS.md`, "Firmware seen in test reports".

**The issue forms.** One GitHub issue form per model (`Sixty-One`, `Sixty-Two` / `Sixty-Two Z`, `Sixty-Four`,
`Sixty-Eight`), in `.github/ISSUE_TEMPLATE`. Each has the model's own test steps (section 1's table; section 8 has
the whole script) as pass / fail / didn't try, and asks for:
- the USB connection: direct or through a hub (a dock, or an adapter with more than one port, counts as one, as it
  has a hub inside), or not sure, and port A or B on the two-port models. The answer is only a hint: the kit's file
  and the diagnostic record the actual USB path from the registry;
- what went wrong, in the tester's words, naming a channel by its place from the left and its label;
- how the test kit ended, by its last lines (done, done without the driver, stopped early, the diagnostic saved
  instead, or it didn't end);
- one file, required: the one the kit's last lines named, its results zip (which holds the diagnostic) or, if it
  couldn't test the mixer, the diagnostic it saved (section 8); with a box ticked to say they have read it, and
  another, required, to say the results are from a real mixer, not the simulator (`docs/SIMULATOR.md`).

Each form starts by saying that the tester's GitHub name goes in the project's credits, unless they say in the report
that they'd rather not be listed.

Each form gives its issue labels. GitHub leaves off, without saying so, a label that doesn't exist in the repository
[read: GitHub's issue template docs], so a new form's labels are made there first.

A separate form, "Bug report", takes everything that doesn't fit. Blank issues are off. The forms are
English only: maintainers read them (`docs/LOCALISATION.md`, section 4).

**The diagnostic: one command, one file.** A tester double-clicks `Diagnostic-Capture.command` (the diagnostic,
for when something's wrong: no questions, one text file on your Desktop to attach to a Bug report; English only,
`docs/LOCALISATION.md`) in the download, which runs the download's copy, so it
works before the driver is installed. It is `tools/kit/sixtydiag.sh`, beside the test kit, which runs it too; the
package doesn't install either (Ben, 2026-12-24). It needs no `sudo`, sends nothing to the mixer except the read-only queries `sixtydump` already makes, and
writes one plain-text file to the Desktop: `rane-sixty-diagnostic-<date>-<time>.txt`. It then says to drag it
into the GitHub issue, and `Diagnostic-Capture.command` opens a Finder window with the file selected, as the test
kit does with its zip. It is the SL drivers' diagnostic, one body for the four (`tools/shared.txt`), with the
Sixty-series' sections in its device block: the firmware first, and before the logs `sixtypanel channels`,
`sixtydump`, the driver's devices and SYS-08's.

What it collects:
- first, the firmware: the mixer's model, whether it runs its firmware or its updater (bcdDevice), and the
  version and build stamp it answers to `0x01` (through `sixtydump`, so only with the driver installed), with
  Rane's last for the model (`docs/OPEN-QUESTIONS.md`, FW, "Firmware in the field");
- macOS version and build, Apple silicon or Intel, and the Mac's model identifier (e.g. `Mac14,2`);
- this driver's installed version, and which of Rane's own Sixty components are still installed;
- for the Sixty-series USB devices only (vendor `0x1cc5`, a Sixty product ID): product ID, bcdDevice
  (firmware or updater), strings, link speed, and the interfaces the USB registry lists (the endpoints'
  own descriptors aren't in the registry, and reading them would mean opening the device);
- the USB path to the mixer, from the registry: direct or through hubs, each hub by its vendor and product ID
  (never its name) and speed, the location IDs, and the Mac's USB controller by its driver's class;
- `sixtypanel`'s version, `sixtypanel status` and `sixtypanel channels`, and `sixtydump`'s firmware version;
- this driver's CoreAudio device (name, rate, channels, latency and safety offsets) and CoreMIDI device
  (name, endpoints, online state);
- the process that hosts the driver (its own, "Core Audio Driver (SixtyDevice.driver)": SYS-09), with other
  drivers' hosts only counted;
- the driver's own log for the last 24 hours, or since `--since TIME` (subsystem `com.rane.sixty` only, its last
  3000 lines), and what its host process logged beyond it in that time: errors and faults, lines about USB and IOKit, and the sandbox's refusals
  of anything it asked;
- whether Serato DJ Pro is installed, and its version number;
- for SYS-08: Rane's own MIDI plug-ins and MIDIServer's architectures, whether CoreMIDI lists a Rane
  device (with the test kit beside it), and MIDIServer's log lines that name a Rane plug-in, over the same time.
- last, how long the report took to collect (`== Run time`, to the hundredth of a second), for the times the
  texts give (`docs/PHRASES.md`, section 2).

What it never collects:
- user names, the computer's name, or anything else from the home folder: home paths are replaced with `~`;
- serial numbers, the Mac's or any USB device's;
- other audio or MIDI devices' names, or other drivers': only a count; a hub only by its vendor and product ID;
- network details;
- Serato's library, crates, history or logs, or any other app's files.

**Test builds** are GitHub **pre-releases** (`docs/RELEASING.md`). Their notes say, first, that it is a test
build, and link to the test page. That `Uninstall.command` leaves the Mac as it was, was checked on a Mac
with no mixer on 2026-12-03, with a package built before 0.1.0 [measured: macOS 27.0.1, Apple silicon]. The receipt
listed exactly the payload, and the driver, the frameworks, the MIDI plug-in and the tools worked as far as they can
without a mixer.

**macOS blocks the first command a tester opens**, because the download isn't notarized. Unzipping a
downloaded zip passes its quarantine to every file in it, and Gatekeeper rejects each command ("no usable
signature") and the pkg [measured: a quarantined copy of the zip, `ditto -x -k`, `spctl -a`, macOS 27.0.1].
On macOS 15 and later the right-click → Open override is gone [read: Apple's Mac User Guide for macOS 15,
"Open a Mac app from an unknown developer"]. What the tester sees [measured: a quarantined copy of the
download's `Diagnostic-Capture.command`, macOS 27, British English, 2026-12-04]: a dialog, "“…command” Not
Opened", with "Done" and "Move to Bin" ("Move to Trash" in US English); then, in System Settings → Privacy &
Security, "Open Anyway"; then a second dialog, "Open “…command”?", with "Move to Bin", "Open Anyway" and
"Done"; "Open Anyway" runs it in Terminal. No password was asked that time, so the steps say "may ask" or "if asked". Only
the first command needs it: `Install.command` clears the quarantine from the whole folder (`xattr -cr`),
leaving none [measured: the same copy], and a Spanish twin runs its English command through `/bin/bash`,
which Gatekeeper doesn't check [inferred]. The Spanish names ("Ajustes del Sistema", "Privacidad y
seguridad", "Abrir igualmente") are [inferred] until a person has seen them, so the Spanish names no dialog
button but "Abrir igualmente". `README.md` ("Install", step 3, and "Instalar") and the release notes give the steps.

**Decisions.** Ben approved this design on 2026-12-03, with these answers to its questions:

1. **Issue forms:** one per model, plus a catch-all ("The issue forms", above).
2. **Packaged tests:** the download carries a double-click test kit, `Test-Kit.command` (`Español/Pruebas.command`), which runs
   the download's `sixtykit` (`tools/kit/`), the loopback test among its steps (section 8): no tester builds anything.
3. **Language:** everything the diagnostic and the test kit tell and ask the user is in English or Spanish,
   by the command the tester opens: the English one at the top of the download or its twin in `Español/`
   (`docs/LOCALISATION.md`); the files they write stay English, and so do the issue
   forms.
4. **Debug builds:** always the release build and the diagnostic; a debug build only when a maintainer asks
   for one. The kit never asks, so the questions that need one stay open.
5. **First version:** the first pre-release is `0.1.0`.
6. **Credits** (a later decision): by GitHub name, in `CREDITS.md`, unless the tester says they'd rather not be listed
   (the forms say so).

## 8. The test kit

`sixtykit` (`tools/kit/`), run by double-clicking `Test-Kit.command` (in Spanish, `Español/Pruebas.command`) or from Terminal.
What it has measured is in `docs/SIXTY-MIXERS.md`, "Measured so far", and what is left to test, by model, in `docs/TO-TEST.md`.

**The test script, per model.** One page per model, in this order, so that each step needs only what the ones before
it did. Every step says what it proves. The test kit runs these steps, with the questions of
`docs/OPEN-QUESTIONS.md` each answers placed in them, in its own order: every automatic part first, then the
steps that need the tester, grouped by where the tester is.

1. **Install and plug in, nothing else cabled.** The control panel and `sixtypanel status` show the model,
   its firmware version, the USB port, and "running firmware". This proves the driver finds the mixer,
   talks HID to it, and reads its version and port.
2. **MIDI, still no audio cables.** In Audio MIDI Setup's MIDI Studio, the mixer's MIDI device appears under
   Rane's name, online. In a MIDI monitor app, faders, knobs and buttons send messages. This proves the
   mixer-to-host MIDI path and the device's name, which Serato needs.
3. **Audio out.** Faders down, headphones or monitors at a low level, each channel's selector on the
   position that plays from the Mac: it differs by model (on the Sixty-One and Sixty-Eight the selector picks
   the USB pair, on the Sixty-Two it is the port's letter, on the Sixty-Four each channel has its own pair:
   `docs/SIXTY-MIXERS.md`, "Which channel each USB pair reaches"). Play the test tone to each output pair in turn (`chtone`, or Audio MIDI Setup's
   "Configure Speakers"), and note which channel (by its place from the left, and its label as printed) or bus
   plays it. This proves playback, the float sample format, and the output channel order, which is
   [read] from Rane's manuals and seen on a mixer on the Sixty-Four, from port A [measured: #8], and on the
   Sixty-Two, from port A [measured: #12] and port B [measured: #13] (CH-01, CH-02).
4. **Audio in.** Feed one channel at a time a source (a turntable or a CD player), naming the channel by its
   place from the left and its label; watch the control panel's meters, and note which input pair moves. This
   proves capture and the input channel order.
5. **The loopback test** (optional: no cable, only the mixer's settings, as the test page shows). It runs
   the driver's own tests through the mixer: glitches, levels, latency. This proves the engine on the real
   clock, and measures latency.
6. **Sleep, wake and replug.** The mixer comes back each time. This proves the hot-plug and power paths.
7. **Serato DJ Pro 2.5.5.**
   - Serato finds the mixer without offering to install Rane's driver.
   - Timecode control works on the Serato deck each channel feeds. Serato numbers four decks as the user
     sets it: (a) 1-2 on the leftmost pair of channels and 3-4 on the rightmost, or (b) 1-2 on the centre pair
     and 3-4 on the outer pair. So the tests name a channel by its place and label, and record which
     numbering the tester uses.
   - The mixer's controls work (its `FLEXFX` buttons, cue, the FlexFX bus's USB insert).
   - On the Sixty-Four, Serato accepts the mixer within a minute (its MIDI handshake).
   - With two Macs only: which Mac is heard (PORT-05, on the Sixty-Two, Sixty-Four and Sixty-Eight); and on the
     Sixty-Two and Sixty-Four, two DJs changing over by a channel's source knob (SERATO-08), which isn't asked on the
     Sixty-Eight. The kit's steps run on the first DJ's Mac, after the other steps at the mixer, and are optional.

   This proves the Api frameworks, the stub kexts, the MIDI mappings, and the handshake.
8. **Uninstall.** The diagnostic then reports that nothing of the driver is installed. This proves a
   clean uninstall.

**What can and can't be asked of a tester.**

Safe to ask for:
- installing and uninstalling;
- plugging and unplugging the mixer, and sleeping the Mac;
- the control panel, `sixtypanel` (status, channels, MIDI settings), `sixtydump`, the diagnostic and the
  test kit;
- a MIDI monitor;
- playing and recording audio at a low level;
- the loopback test;
- Serato DJ Pro 2.5.5.

Never asked, in any test page, issue reply or script:
- `sixtyflash` in any form, not even its read-only `--check`, or any firmware update: a tester is never asked to run
  a flasher (`AGENTS.md`, "Safety first"), and one writes to a mixer only as a step in an approved run plan, which
  only a maintainer makes;
- any command marked ⚠ (`0x14`, `0x16`, `0x17`, `0x1a`, `0x1b`), sent by any tool;
- MIDI to the mixer other than what Serato DJ Pro 2.5.5 sends it on every connect (the model's
  `init_midi_string`, and on the Sixty-Four the handshake request): no sysex, note or controller of unknown
  effect;
- debug builds or debug commands;
- `sudo` for anything but the installer and uninstaller;
- full-scale test tones through speakers.

A firmware update, and recovery from an interrupted one, will be tried only by a maintainer, on a mixer
we're prepared to risk.

**Two roles in one run.**
- **It checks what is built**, step by step, as `make hwtest` does: the driver's status, the read-only
  queries, the audio and MIDI devices, the state request, the Api framework Serato loads, a stream starting,
  the early capture read, stale audio at stream start, a 30 s glitch test, every click found at each buffer
  size, the replugs and the sleep, and the uninstall. Each check is a pass, fail or skip in the results.
- **It gathers what is still open**: every `auto:` and `guided:` question in `docs/OPEN-QUESTIONS.md` has a
  step that answers it, placed where it belongs in the test script's order (the "Kit step" column there names
  it). Every `unsafe:` and `none:` question is recorded "not asked", with the reason, and stays open.

**How it runs** (`docs/TEST-DESIGN.md`, goals 2, 3 and 7: physical test steps respect the tester's time).
- **What to expect, what you need, what to do; no list.** The kit says first what to expect: its time, from
  the steps' times for the model as `sixtykit --plan` adds them up, on the model the run timed (on any other,
  the timed model's time, with the model named), the automatic checks first, the last
  steps optional. Each step's time is what it took in #8's run [measured: a Sixty-Four, kit
  0.1.1; 18 minutes in all, 1079 s from its first report to its last, with the optional steps skipped, so
  their times are for skipping them]; a step that run didn't have is untimed (the Api framework and timecode
  steps, `midi.api` and `serato.dvs`, on the other three models), and `sixtykit --plan` names them; what the tester will need (the mixer connected, a turntable or CD player
  with Serato timecode for the Serato part); and what to do (follow each `>>>` line, keep the main and
  headphone levels down, named as the model prints them, x to skip, Ctrl-C to stop). Against the driver's
  simulated mixer it says only what to expect (what the one timed run-through took: 2 min 36 s for the
  simulated Sixty-Eight, Ben's of 2026-12-04 at `08dfa78`) and to press Return at the first prompt. It ends with what to do now. It prints no list of steps to
  read before acting: the steps come one at a time. It finds the mixer and asks for the model only where the
  product ID can't tell (a Sixty-Two or a Z; their steps are the same). For a maintainer, `sixtykit --plan
  MODEL` prints every step by group, with its key, its time in #8's run (or "untimed") and its wait: 22
  guided steps and about 15 minutes of the tester's time for the Sixty-One, 26 steps and about 17 minutes for
  the other three, with about 1 minute of automatic checks; the Sixty-One, Sixty-Two and Sixty-Eight each
  have two steps untimed.
- **At the start, at the Mac:** quit Serato DJ Pro and any other app using the mixer. Nothing else is
  asked until the automatic checks are done. Here and when Serato's steps end, the kit checks that Serato DJ
  Pro has quit (by its process, `Serato DJ Pro` in every version [read: its `Info.plist`]), and while it still
  runs, says so and asks again; a tester who can't quit it types x, and the run goes on with a warning.
- **The automatic checks: nothing to do** ("Automatic checks: nothing to do yet (about 2 min)"): no
  cables, MIDI, a stream starting, the diagnostic taken before installing (for SYS-08). The tester can walk
  away.
- **Then the guided steps, in three groups, by where the tester is.** There is no gate: a group's first
  prompt is one. If it watches for a change (the physical steps' first unplug), it waits up to
  `SIXTYKIT_GATE_WAIT` (default 900 s) for the tester to get there; a typed answer waits until it is given.
  If nothing comes, every guided step from there on is skipped, not failed, with "nobody at the mixer" in
  their records; the run still finishes and writes its zip.
  1. **At the Mac:** Serato DJ Pro 2.5.5, which the kit opens (the tester, only if macOS doesn't within a minute), with
     typed answers: does it offer a driver, its deck numbering,
     timecode on each deck, the controls (on the Sixty-Two, then moving the USB cable to jack B), the BPM;
     then quit Serato.
  2. **At the mixer:** first the loopback's set-up (the leftmost channel's selector on the position that
     plays USB 1-2 from this Mac, its fader up, to the record bus: no cable), and straight after it the
     measurements that need it, automatic (levels, stale audio, a 30 s glitch test, latency: 75 s in #8), then setting the channel back; then reading off the mixer the labels no drawing of Rane's shows
     (the front panel's: `docs/OPEN-QUESTIONS.md`, PANEL; none is left on the Sixty-Two and Sixty-Four), the controls, the output pairs' tones, the USB aux
     and the FlexFX bus's USB insert, a source into each channel, the channel's settings, a channel at its
     loudest.
  3. **The physical steps:** unplug and replug, idle and while streaming (and on the Sixty-Four once more
     for its handshake), sleep and wake, the USB jacks A and B, and the optional steps for testers with
     more gear (a USB 1.1 hub, a second computer or Mac, a second model, an SL box).
- **To finish, at the Mac:** an optional reinstall; then, automatic, since each needs the whole run: macOS's
  counts for the USB ports to the mixer, against those at the start, and one question if the driver's log has a
  disconnect that no step asked for, "Did you unplug the mixer?" (USB-06); the capture streams' non-finite
  samples, from the driver's log (FMT-03), and the whole run's MIDI; the diagnostic, taken with the driver still
  installed and saved in the results (`diagnostic.txt`), so an issue needs only the zip; and an optional
  uninstall.
- A guided step asks one short thing at a time, and **names every control by the text printed on the mixer**
  (`docs/TEST-DESIGN.md`, goal 5), quoted exactly and never translated: "move the fader labelled 'DECK 1' (for the second
  channel from the left) all the way up and down" on a Sixty-Four, "press the button labelled 'FLEXFX' of the
  leftmost channel (labelled 'PGM 1' under its fader)" on a Sixty-Eight, "a quiet tone is playing on the Mac's
  USB output channels 3-4: which of the mixer's channels shows it on its meter? (its place from the left and
  its label)". A selector position printed with Rane's USB symbol is "the position marked with the USB symbol
  and '1'": no selector prints the word USB. The labels, each with its page in the model's owner's manual,
  are the panel data in `tools/sim/simdata.json` (`docs/SIMULATOR.md`, "The facts"), and the prompts are built
  from it, never typed per prompt. A label no drawing shows (the front panels') is given as the manual names
  it, marked unconfirmed, "the headphone jacks on the front (labelled 'PHONES'?)", and the kit asks the tester
  to read it off the mixer (`docs/OPEN-QUESTIONS.md`, PANEL). Every prompt is two lines in the format the kit shares with `hwtest`
  (`AGENTS.md`, "Testing"; `docs/TEST-DESIGN.md`, goals 5 and 6): the instruction first, `>>> <instruction>`,
  then, never translated, `    (waits up to <n> s for the change; <id>)`, or `    (waits for your answer;
  <id>)` for a typed answer, which waits without limit and whose keys end the instruction. A step that waits
  for the tester to do something gives them 300 s (900 s as its group's first prompt), or 600 s where an
  optional step may mean fetching another device. A control step (each control, each channel's selector) ends
  by itself once the control has moved and then been still for 3 s, with nothing to press (a fader or a knob has moved
  once its number has changed by 16 of its 127 steps, so another one that wobbles by itself doesn't end it); the record source,
  set in a menu that may send nothing, ends with Return. Every step ends with one result line: `PASS`, `FAIL`
  or `SKIP` for a check, or one that sums the step up, `DONE` with its checks counted and the questions it
  answered by status (`FAIL` if one failed, `SKIP` and the reason if it ran nothing); steps not run one after
  another for the same reason are given once, by their keys. The driver's log is streamed to the results folder for the
  whole run, synced to disk every 5 s, and the zip gets it scrubbed (`driver-log.txt`). A channel is always named by its place
  from the left and its labels, never by a Serato deck number; the kit asks which deck numbering the
  tester's Serato uses (four decks: 1-2 on the leftmost pair of channels, or on the centre pair) and
  records it.
- **The mixer set as a step needs it.** Before a step that depends on settings the mixer reports, the kit asks for its
  state (Serato's request, which every control answers), and for each setting that is wrong asks for that one alone,
  under a key of its own (`loop.setup.fader1.up`), and waits until the mixer reports it right. A fader's prompt also
  covers a REVERSE switch left on. What the mixer reports right, or doesn't report, isn't asked for, and with x the step
  goes on as it is. Only what the step needs:
  - the loopback: the leftmost channel's selector on this Mac's USB 1-2, its fader up (reported at 64
    or more of 127), its `FILTER` and, on the two-channel mixers, the crossfader away from their ends (16 to 111), the
    other channels' faders down (8 or less). If the tone still doesn't come
    back, the kit asks once to check the settings a mixer can't report as well, and plays it again;
  - a tone to each output pair: each channel's selector on that pair. The USB aux: its `LEVEL` at 10 or more;
  - a source into a channel: the selector on an analogue input. The channel's settings: its fader up, then down.
  A selector is judged only where the numbers its positions send are known: the Sixty-Two and Sixty-Four (`sends` in
  `tools/sim/simdata.json`).
- **A step that needs a source hears one, or answers nothing.** If what it recorded holds no source (nothing above
  -45 dBFS, or -20 dBFS where a loud one is asked for), it asks once more; with none still, its questions are skipped,
  not answered with the level of silence.
- **The microphone.** macOS asks whether Terminal, the app running the kit, may use the microphone when the first
  stream starts, and holds the stream until it is answered. Left unanswered, the start fails minutes later with
  `0x10004003`, no reply in time [measured: the kit run with nobody to answer, 2026-12-04; macOS's log had the question and no
  answer]; #13's first start failed so, after 180 s, probably for that reason [inferred]. So where macOS hasn't been told yet,
  the first step says to click Allow, starts a silent stream to have it ask, and waits up to 900 s for the answer
  (`start.microphone`). Not answered, nothing that needs a stream is run, and the kit says so and how to put it right. A
  first start that fails all the same is tried once more, and START-01's record has both, with the time each took.
  From then on macOS gives an app it refused silence, whatever the mixer sends. A silent capture never
  passes a check or answers a question: each step that measures a recording (its table row's `capture`) is skipped,
  saying macOS refused the microphone, once the kit sees it refused (AVFoundation's authorization status for audio,
  which only reads it and raises no prompt); a step during which it is refused has what it recorded set aside, and
  isn't followed by a request to check the set-up. The first time, the kit says how to allow it (turn on Terminal in
  System Settings → Privacy & Security → Microphone, quit Terminal, run the kit again: the run carries on with the
  skipped steps), and the results' config and a failed check, "macOS lets the kit record", say so. Where silence
  itself would pass, the glitch test and the stale-audio check also fail when the tone they measure didn't come
  back at all.
- Every step can be skipped ("x": I can't do this), and the skip is recorded. A step that fails or is
  skipped never stops the run. It took 18 minutes on #8's Sixty-Four, the optional steps skipped. A run stopped at any point carries on from
  there when the kit is run again, at the step it stopped in.
- **A finished run names what the tester skipped, and the next run offers to do only that** (`start.left`; `steps_left`,
  `tools/kit/kit.m`). It is a run of its own, with its own folder and zip, so its clock, its logs and its USB counts are
  one session's. The steps that need no tester run again, in about a minute, and Serato is opened and quit round its
  own steps. It is offered only with the same version of the kit, from the newest run in the folder.
- **Ending early still leaves the zip.** Ctrl-C, or closing the window, ends the step under way undone; the kit then
  takes the diagnostic and the driver's log and makes the zip, as after a safety stop (below). Ctrl-C once more ends it
  at once, without the zip. However it ends, the `log stream` it started ends with it.
- **Every run leaves one file to attach, and its last lines name it** (Ben, 2026-12-07: "simple and foolproof").
  Before the run, with no mixer connected, the kit asks for it and waits (`start.plug`, 300 s); with both of a
  mixer's USB ports or two mixers connected, it asks for one to be unplugged (`start.one`); under the alternate USB
  identity, for the mixer to be switched off and on (`start.power`). If that never comes right, or the mixer is in its
  firmware updater, it saves the diagnostic instead (`rane-sixty-diagnostic-<date>-<time>.txt`), says to attach it,
  and opens a Finder window on it (`kit_preflight`, `tools/kit/kit.m`). Once a mixer is there:
  - if the driver has no device for it, the kit waits up to a minute, then runs only the steps that need no driver
    (the start, the USB registry, the name lookup, the pre-install diagnostic, the diagnostic), asks the tester
    nothing more, and writes the zip with the driver's log; the failed check "the driver has a device for the mixer"
    says why;
  - after a safety stop (below), it runs the diagnostic, writes the zip with the driver's log, says to attach it,
    and carries on from where it stopped when run again, rewriting the zip at the end.

**What it writes.** One folder on the Desktop, zipped beside it: `rane-sixty-results-<model>-<date>.zip`,
with `results.json` (one record per question ID, the test configuration, the checks), `summary.txt`, the raw
captures (the mixer's reports and MIDI with their times, everything the kit sent, short WAV clips, the
registry and device dumps) and the driver's log. The layout, versioned, is `docs/KIT-RESULTS.md`. The tester
reads `summary.txt` before attaching the zip to the model's issue form.

**The safety rules it enforces** (`tools/kit/kit.m` checks every send; anything else stops the kit):
- to the mixer, only the read-only queries `sixtydump` and `sixtypanel` make (`0x01`, `0x0a`, `0x13`,
  `0x45`) and, over `0x41` or CoreMIDI, only the MIDI Serato DJ Pro 2.5.5 sends on every connect: the model's
  `init_midi_string` (whole, a message at a time, or the state request cut in two) and, on the Sixty-Four,
  the handshake request's format with a random challenge. It never sends a ⚠ command, a firmware write,
  `0x37`, `0x42`, `0x4A`, a lamp note, beat clock or any message of unknown effect, and never runs
  `sixtyflash` (`AGENTS.md`, "Safety first"): every program it starts goes through one function, which records it first
  (`captures/programs.txt`), and `make kittest` checks the kit's sources and that record (section 8, "For
  maintainers");
- the handshake's answers are kept for a maintainer to check offline: the kit holds no key and checks
  nothing of them;
- test tones at -30 dBFS (`--level`, -60 to -20); never full scale;
- a safety stop, with nothing more sent, when no Sixty-series mixer is connected, more than one is, or one
  is in its firmware updater or under its alternate USB identity; the zip is still written, and the failed check
  "a Sixty-series mixer, running its firmware, alone on USB" says why;
- no `sudo`, and no debug build;
- section 6's privacy rules: home paths become `~`; no user or host name, serial number, unique ID or other
  device's name.

**What it can't answer** with those rules, and so leaves open in the record's notes: the parts of a
question that need a debug build (START-05's packet sizes, PLAY-01 under load, LAT-02's margin; CAP-01
whole), a send the kit doesn't make (HID-01's and FMT-05's `0x4A`, MIDI-08's lamp notes, MIDI-09's clock to
the mixer, PORT-04's `0x42`, API-01's and API-02's `0x37`, which Serato's own challenge answers when DVS runs),
and the endpoints' own descriptors (USB-01).

**For maintainers.**
- `sixtykit --simulate MODEL` runs the whole kit against a simulation of the mixer, the driver, CoreAudio,
  CoreMIDI and the tester, opening no device. Its mixer answers and sends what the simulator's facts say
  (`tools/sim/simdata.json`, which the debug driver's simulator uses too: `docs/SIMULATOR.md`). `make kittest`
  runs it for each model, non-interactively, and
  checks every question's record against `docs/OPEN-QUESTIONS.md` (it fails when the document gains a
  question the kit doesn't handle), the schema, the privacy rules and every send, and that what the tester
  reads (every prompt, hint and plan line) names no channel or control by a Serato endpoint name or deck
  number, and every control by the panel data: each quoted label is one the model prints, no word in
  capitals is left unquoted, a label no drawing shows comes asked, and none of this project's own names for a
  control ("gain", "clip", "input selector", "FX on", "monitors") appears. It also runs the Sixty-Four with its beat
  clock going and no state dump, where each check that waits for an answer must fail.
- `sixtykit --list-ids [BOX]` gives each question and the steps that answer it; `--self-test` checks the safety
  gate; `--check-loopback`, for `make hwtest`, asks the mixer for its controls' state and prints the first setting the
  loopback needs that is wrong, with what to do, or nothing.
- **The kit's tables.** The kit's engine is the one for every Rane box (Ben, 2026-12-23), the SL 2's, SL 3's and
  SL 4's as well as the Sixty-series': each box is a table, `tools/kit/boxes/<box>.json`, which
  `tools/kit/gen-boxes.py` makes a C header at build time (its docstring gives the layout). A table has the box's
  models, its questions as its own `docs/OPEN-QUESTIONS.md` gives them, its steps as rows in the order a run takes
  them (each with its key, phase, time, wait, the questions it answers, whether it measures the capture, and its
  own facts, `args`, for a step that serves several boxes), its USB and driver facts, its panel's labels as printed,
  and every text that names the box; the engine names no box. `KIT_DEFAULT_BOX` (the `Makefile`) is the box a real
  run tests: `sixty` here.
  - The Sixty-series' rows run `tools/kit/steps.m`'s steps, unchanged.
  - The SL boxes' rows are their own kits' steps, with their keys and the times those give (the 10 s silent stream,
    Serato's track of about a minute, the diagnostic); every other step is untimed. They run
    `tools/kit/steps_box.inc.m`'s steps, which reach the box only through its panel's read-only commands
    (`status`, `stream`, `watch`, `--version`: KitRun's `panel:` stops the kit on any other), the USB registry, the
    driver's log and the Mac. An SL box has no record bus, so its tone is listened for at the DJ mixer it is cabled
    to (`guided.tone`); with the loopback cable in (`--leave-out FILE`, a line `listening`, as an SL driver's
    validation writes it), the same row measures the tone through the cable instead.
  - Serato's deck numbering is one engine step for every box (`kit_serato_numbering`, in `tools/kit/kit.m`), in its
    Serato step, before any prompt that names Serato's decks. It is asked only where Serato DJ Pro 2.5.5 offers it,
    with four decks: the Sixty-Four, the Sixty-Eight and the SL 4 [read: Serato DJ Pro 2.5.5's device descriptions,
    `num_decks` and `allow_channel_setup`]. The SL 4's channels are those of the tester's mixer, so its prompts
    about Serato's decks say where each pair is among them by the answer ("Deck 3 then Deck 4 (on the outer pair of
    your mixer's channels)"), and its record says the same. The Sixty-One, Sixty-Two and SL 2 (two decks) and the
    SL 3 (three: the AUX is Deck 3) record why there is nothing to ask (`docs/KIT-RESULTS.md`,
    `serato_deck_numbering`).
  - An SL box's results are `rane-<box>-results-<box>-<date>.zip`, in the layout `docs/KIT-RESULTS.md` gives, with the
    SL box's own question IDs.
  - `make kittest` runs every SL table simulated (`sixtykit --simulate sl2`, from the table's `sim`), in English,
    in Spanish, with the loopback cable in and with the microphone refused, against its own questions, the schema,
    the shared prompt format and its panel's labels. The SL boxes' real runs haven't been tried: the SL drivers'
    own kits stay theirs until they take this one.
  - What the kit checks of what is built stays its own copy of `make hwtest`'s checks (stale audio, the glitch test,
    the IO sizes, the restarts, the early read, the replugs, the sleep): hwtest has no entry point that runs one
    check and prints its result, and it isn't in the package. For the kit to call it, hwtest would need a
    `--check <name>` that runs one test from the installed tools and prints one PASS, FAIL or SKIP line, shipped in
    the package.
- `make kittest` runs the diagnostic whole for each model, with stand-ins for the USB registry, the system log, the
  processes and the tools, and checks its sections and its scrubbing (`tools/kit/kittest.py`, its section 5).
- `make kittest` also checks that the kit and the diagnostic never run a flasher (`AGENTS.md`, "Safety first"):
  in the kit's sources,
  `sixtyflash` is named only on the installed-payload presence list's line; the diagnostic names no flasher, and
  globs the installed tools only in its presence loop, which tests that each exists; programs start only through
  the kit's one recording function, and `sixtydump` takes only read-only arguments; in each simulated run's
  `captures/programs.txt`, no program is or names a flasher. Each check is first seen to fail on broken copies.
- Against a debug driver's simulated mixer (`sixtysim`, `docs/SIMULATOR.md`) the kit runs as with a mixer, and
  stamps everything it writes SIMULATED (`docs/KIT-RESULTS.md`); `ingest.py` refuses such a zip, and `make kittest`
  checks the stamping with `sixtykit --simulate sixty-eight --driver-simulator`.
- Against that simulator replaying another run's results (`sixtysim replay`, which a maintainer uses to look at a
  tester's reported problem without the mixer), it stamps everything SIMULATED REPLAY; `ingest.py` refuses such a
  zip even with `--allow-simulated`, and `make kittest` checks it with `--driver-replay`. The replay reads a
  tester's zip only into a cache in the maintainer's own Library, refuses one holding an identifier, and scrubs
  the rest (`docs/SIMULATOR.md`, "Replay").
- `python3 -I tools/kit/ingest.py <zip> --issue N` shows a tester's results by question, where each goes
  ("Used in"), and a draft of its [measured] tag (section 7). It changes nothing.
<!-- } -->
