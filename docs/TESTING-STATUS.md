# The testing status issue

<!-- per-device { -->
The text of the first post of "Sixty testing: status" (#4), a pinned, locked GitHub issue that testers subscribe to
for one short comment per release.
It opened with the first test build, 0.1.0 (Ben, 2026-12-04).
<!-- } -->

That release writes its number here (`docs/RELEASING.md`, section 5). A change to the post is shown to the maintainers
first, then made here and there. Each release adds one comment, from the template at the end. Testers read the post,
so it stays plain: no file paths but the download's, no question IDs. The post is the text between the two rules,
without its Title line.
<!-- per-device { -->

What is left to test, by model, is `docs/TO-TEST.md`, which the post links to; when each comment is posted is
`docs/RELEASING.md`, section 7. After the template, for the maintainers, is the firmware each test report's mixer runs
("Firmware seen in test reports").
<!-- } -->

---

<!-- per-device { -->
**Title:** Sixty testing: status

**Subscribe to this issue** (the Subscribe button on the right) for one short comment per release: what changed,
and what to test. Only the maintainers post here. Your own issue is where we talk about your mixer: we answer there,
and say there when a release fixes what you found.

The newest test build is always at the top of https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases

**What this is.** Test builds of a new Mac driver for the Rane Sixty-One, Sixty-Two (and Sixty-Two Z), Sixty-Four
and Sixty-Eight, for macOS 12 (Monterey) or later. It is built from what Rane's own drivers and firmware, and Serato DJ
Pro 2.5.5, do with these mixers, and owners test it with theirs.

**Test reports:**

| Mixer | Result |
|---|---|
| Sixty-Two | **Works**, in two testers' runs (#12, #13): driver 0.2.0, firmware 2.53, USB ports A and B, Apple silicon Macs on macOS 26.6.2 and 26.7.1 |
| Sixty-Four | **Works**, in one tester's run (#8): driver 0.1.1, firmware 1.11, USB port A, an Apple silicon Mac on macOS 27.2.1 |
| Sixty-Eight | **Works**, in one tester's report (#11): driver 0.2.0, an Apple silicon Mac on macOS 27.2.1, through a USB hub, with Ableton Live 12 |

On the Sixty-Twos, audio played and recorded through the mixer with no glitches in a 30-second test, and a round trip of
7.3 ms at a 32-frame buffer. MIDI worked, its controls sent what Rane's manual says, and the mixer came back after an
unplug and after the Mac slept. Serato DJ Pro 2.5.5 accepted it and followed its controls on both USB ports. Timecode
control hasn't been tested yet.

On that Sixty-Four, audio played and recorded through the mixer with no glitches in a 30-second test, and a round
trip of 7.6 ms at a 32-frame buffer. MIDI worked, the mixer came back after an unplug and after the Mac slept, and
Serato DJ Pro 2.5.5 accepted it and played through it.

On that Sixty-Eight, with 0.2.0, Ableton Live 12 found it with its 12 inputs and 10 outputs, and it played cleanly at a
32-sample buffer with 7.04 ms of overall latency, as Live reports it. The analogue channels and Booth Out worked. That
report came without the test kit, so its firmware and the mixer's MIDI aren't known.
<!-- } -->

**What to test.**
<!-- per-device { -->
1. Download `Rane-Sixty-Installer-macOS-Universal.zip` from the release, unzip it, and read `README.md`
   (its second half is in Spanish).
2. Run `Install.command`. The first time, macOS blocks it: `README.md` says what to do.
3. Plug in your mixer, keep its master, booth and headphone levels down, and run `Test-Kit.command`. It is
   guided: about 18 min on a Sixty-Four, without the optional steps. It plays only quiet tones, asks you to do a
   few things at the mixer and a few questions, and never touches the mixer's firmware.
4. Open a new issue with your model's test report form, and attach the file the kit's last lines name: the zip it
   left on your Desktop.
<!-- } -->

`Diagnostic-Capture.command` is for when something's wrong: no questions, one text file on your Desktop to attach
to a Bug report. Never test before a gig. `Uninstall.command` removes the driver.

<!-- per-device { -->
**What we most want to know:** how the driver runs on a Sixty-One or Sixty-Two Z, what the test kit finds on a Sixty-Eight,
timecode control on a Sixty-Two, and which firmware your mixer runs (the test kit and the diagnostic record
it). Everything left to test, by model:
https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/blob/main/docs/TO-TEST.md

**You need:** a Mac on macOS 12 (Monterey) or later, Apple silicon or Intel; the mixer and its USB cable; and Serato DJ
Pro 2.5.5 if you want to test DVS (later versions don't support these mixers for DVS).

**Good to know:**
- not there, on purpose: no volume control on the Mac (use the mixer's faders and master level), and 48 kHz
  only;
- installing it removes Rane's own driver for these mixers: its kernel extension, control panel, settings service, Api
  framework and MIDI driver. Uninstalling removes this one, and you can then put Rane's back if your Mac can run it;
- on an older Mac with USB 2 only (no USB 3 ports, such as a 2010 MacBook Air), heavy background work can cause brief
  input dropouts, which Serato in REL hears as a dropout and a small slip. Close other apps while you play. The driver
  already gives the input more time there; on a Rane SL 2, a longer delay didn't help.

Other ways to hear about new releases: Watch → Custom → Releases on the project's page, or the feed,
https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases.atom
<!-- } -->

---

**Each later release's comment** (one per release, `docs/RELEASING.md`):

<!-- per-device { -->
> **X.Y.Z is out** (link to the release). Fixed: one line each, with the issue it fixes (#N). What to test: the
> one or two things this release most needs a mixer for, by model, from `docs/TO-TEST.md`. Still known: the
> known gaps in the release notes that are still open, or "as before". If you tested an earlier release, please run
> Test-Kit.command again and attach the new zip to your own issue.

## Firmware seen in test reports

The firmware each tester's mixer runs, one row per report, so the reports show which firmware the driver has met
and whether owners run Rane's last. "Rane's last" is the firmware in Rane's last driver package for the model,
2.0.0b3 (`plugin/SixtyModels.h`, `fw_maj` and `fw_min` [read]). A row says where its version came from: the
mixer's own answer to `0x01` (in the kit's `config.firmware` or the diagnostic's firmware section), or what the
tester typed on the issue form. Testers aren't named here.

| Model | Firmware | Where it came from | Rane's last? | Report |
|---|---|---|---|---|
| Sixty-Four | 1.11 | the tester, on the form; the diagnostic read bcdDevice `0x0100` (running firmware) but no `0x01` answer, as the driver had no device for the mixer | yes (1.11) | [#5](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/5) |
| Sixty-Four | 1.11, build stamp `559af20d` | the mixer's own `0x01` answer (the kit's `config.firmware`), running firmware (bcdDevice `0x0100`), driver 0.1.1 | yes (1.11) | [#8](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/8) |
| Sixty-Two | 2.53, build stamp `558ca6c4` | the mixer's own `0x01` answer (the kit's `config.firmware`), running firmware (bcdDevice `0x0100`), driver 0.2.0 | yes (2.53) | [#12](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/12) |
| Sixty-Two | 2.53, build stamp `558ca6c4` | the mixer's own `0x01` answer (the kit's `config.firmware`), running firmware (bcdDevice `0x0100`), driver 0.2.0 | yes (2.53) | [#13](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/13) |

Add a row for each report that gives a firmware version, from its zip's `config.firmware` where there is one
(`tools/kit/ingest.py` shows it), and update a row when a later report from the same mixer gives the mixer's own
answer.

Every firmware Rane released for each model, which is best, and how owners were offered it: `docs/FIRMWARE-HISTORY.md`.
<!-- } -->
