# Community testing: a proposal

**Status: a proposal for Ben, not built yet.** No Sixty-series mixer has been available, so owners will be the
first to run this driver on one. This is how to make their testing safe, quick, and useful to us. Open
questions are at the end.

What the testing has to answer, one question per ID, is in `docs/OPEN-QUESTIONS.md`, the test kit's specification.

## 1. The diagnostic: one command, one file

A tester runs one command, `sixtydiag`, or double-clicks `Diagnostic-Rane-Sixty.command` from the download.
It needs no `sudo`, sends nothing to the mixer except the read-only queries `sixtydump` already makes, and
writes one plain-text file to the Desktop: `rane-sixty-diagnostic-<date>-<time>.txt`. It then opens the
file and says: "read it, then drag it into your GitHub issue".

**What it collects:**
- macOS version, Apple silicon or Intel, and the Mac's model identifier (e.g. `Mac14,2`);
- this driver's installed version, and which of Rane's own Sixty components are still installed;
- for Rane USB devices only (vendor `0x1cc5`): product ID, bcdDevice (firmware or updater), link speed,
  hub depth, and the interface and endpoint descriptors;
- `sixtypanel status` and `sixtypanel channels`, and `sixtydump`'s firmware version;
- this driver's CoreAudio device (name, rate, channels, latency and safety offsets) and CoreMIDI device
  (name, endpoints, online state);
- the driver's own log for the last 30 minutes (subsystem `com.rane.sixty*` only);
- whether Serato DJ Pro is installed, and its version number.

**What it never collects:**
- user names, the computer's name, or anything else from the home folder: home paths are replaced with `~`;
- serial numbers, the Mac's or any USB device's;
- other audio or MIDI devices' names: only a count;
- network details;
- Serato's library, crates, history or logs, or any other app's files.

## 2. Issue templates

One GitHub issue form per model (`Sixty-One`, `Sixty-Two` / `Sixty-Two Z`, `Sixty-Four`, `Sixty-Eight`).
Each has the model's own test steps as checkboxes (pass / fail / didn't try), and asks for:
- the USB connection: direct or through a hub, and port A or B;
- what went wrong, in the tester's words;
- the diagnostic file, with a box ticked to say they have read it.

A separate "something else" form takes everything that doesn't fit.

## 3. The test script, per model

One page per model, in this order, so that each step needs only what the ones before it did. Every step
says what it proves.

1. **Install and plug in, nothing else cabled.** The control panel and `sixtypanel status` show the model,
   its firmware version, the USB port, and "running firmware". This proves the driver finds the mixer,
   talks HID to it, and reads its version and port.
2. **MIDI, still no audio cables.** In Audio MIDI Setup's MIDI Studio, the mixer's MIDI device appears under
   Rane's name, online. In a MIDI monitor app, faders, knobs and buttons send messages. This proves the
   mixer-to-host MIDI path and the device's name, which Serato needs.
3. **Audio out.** Faders down, headphones or monitors at a low level. Play the test tone to each output
   pair in turn (`chtone`, or Audio MIDI Setup's "Configure Speakers"), and note which channel (by its place
   from the left, and its label) or bus plays it. This proves playback, the float sample format, and the
   output channel order, which so far is [inferred] (CH-01, CH-02).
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
   - The mixer's controls work (FX, cue, the USB insert).
   - On the Sixty-Four, Serato accepts the mixer within a minute (its MIDI handshake).
   - With two Macs only: the USB A/B changeover.

   This proves the Api frameworks, the stub kexts, the MIDI mappings, and the handshake.
8. **Uninstall.** The diagnostic then reports that nothing of the driver is installed. This proves a
   clean uninstall.

## 4. Installing and uninstalling a pre-release safely

- Test builds are GitHub **pre-releases** (`docs/RELEASING.md`). Their notes say, first, that the build is
  untested, and link to the test page.
- **Never install one before a gig, or on a Mac you can't afford to have misbehave.** Installing restarts
  macOS's audio and MIDI services, which interrupts every app using sound.
- The installer removes Rane's own Sixty driver. On Apple silicon that driver never worked. On an Intel Mac
  that still runs it, the tester should keep Rane's installer, to put it back.
- `Desinstalar-Rane-Sixty.command` removes everything the package installed, which was checked on a Mac
  on 2026-12-03. The diagnostic confirms it afterwards.

## 5. How results flow back

- A maintainer reads each report and turns it into facts, recorded where the code or docs need them:
  - `docs/SIXTY-*.md`;
  - the channel names in `plugin/SixtyModels.h`;
  - PLAN.md's section 9.
- Each fact is tagged [measured], with the test configuration: the model, firmware, macOS, Apple silicon
  or Intel, the USB port and hub depth, and the driver build. Never the tester's name, handle, or
  anything about their setup beyond that. This is the rule the SL drivers already follow.
- Each change cites the issue number. Testers are credited by GitHub handle only if they ask to be.

## 6. What can and can't be asked of a tester

**Safe to ask for:**
- installing and uninstalling;
- plugging and unplugging the mixer, and sleeping the Mac;
- the control panel, `sixtypanel` (status, channels, MIDI settings), `sixtydump` and the diagnostic;
- a MIDI monitor;
- playing and recording audio at a low level;
- the loopback test;
- Serato DJ Pro 2.5.5.

**Never asked, in any test page, issue reply or script:**
- `sixtyflash` without `--check`, or any firmware update;
- any command marked ⚠ (`0x14`, `0x16`, `0x17`, `0x1a`, `0x1b`), sent by any tool;
- MIDI to the mixer other than what Serato DJ Pro 2.5.5 sends it on every connect (the model's
  `init_midi_string`, and on the Sixty-Four the handshake request): no sysex, note or controller of unknown
  effect;
- debug builds or debug commands;
- `sudo` for anything but the installer and uninstaller;
- full-scale test tones through speakers.

A firmware update, and recovery from an interrupted one, will be tried only by a maintainer, on a mixer
we're prepared to risk.

## 7. Open questions for Ben

1. **Issue forms:** four, one per model (as above), or one form with a model drop-down, which is easier to
   keep in step?
2. **Packaged tests:** the loopback test (step 5) runs from a source checkout today. Should the download
   carry a double-click `.command` that runs it with the installed tools, so testers needn't build
   anything?
3. **Language:** the installer, its commands and the instructions follow the OS language, in English and
   Spanish (Ben, 2026-12-03; `docs/LOCALISATION.md`), and so does everything the diagnostic and the test
   kit tell and ask the user. The files they write stay English, so every report reads the same. Should
   the test pages and the forms be in both too?
4. **Debug builds:** offer a debug build for testers whose first run fails, or always ask for the release
   build plus the diagnostic? Recommended: the release build; a debug build only when a maintainer asks.
5. **First version number** for the first pre-release, e.g. `0.1.0`.
6. **Credits:** is credit by GitHub handle, on request, the right default?
