# The testing status issue

The draft of the first post of "Sixty testing: status", a pinned, locked GitHub issue that testers subscribe to
for one short comment per test build (Ben, 2026-12-04). It is created on 0.1.0's release day, with this text
shown to the maintainers first, then pinned and locked (`docs/RELEASING.md`, section 7). Each release after that
adds one comment, from the template at the end. Testers read the post, so it stays plain: no file paths but
the download's, no question IDs.

---

**Title:** Sixty testing: status

**Subscribe to this issue** (the Subscribe button on the right) for one short comment per test build: what
changed, and what to test. Only the maintainers post here. Your own issue is where we talk about your mixer:
we answer there, and say there when a build fixes what you found.

The newest test build is always at the top of https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases

**What 0.1.0 is.** The first test build of a new Mac driver for the Rane Sixty-One, Sixty-Two (and Sixty-Two Z),
Sixty-Four and Sixty-Eight, for Apple Silicon and Intel Macs on macOS 12 (Monterey) or later. Nobody working on
it has a Sixty-series mixer, so it has never been run on one, and it may not work at all. What it knows about
the mixers comes from Rane's own drivers and firmware, and from Serato DJ Pro 2.5.5.

**What to test.**
1. Download `Rane-Sixty-Installer-Mac-M1-M2-M3-M4.zip` from the release, unzip it, and read `README.txt` (in
   Spanish: the `Español` folder, `LEEME.txt`).
2. Run `Install.command`. The first time, macOS blocks it: `README.txt`, "IF MACOS BLOCKS IT", says what to do.
3. Plug in your mixer and run `Test-Kit.command`. Keep the mixer's master, booth and headphone levels low. It
   is guided: about 18 min on a Sixty-Four; not yet timed on the other models (without the optional steps). It
   plays only quiet tones, asks you to do a few things at the mixer and a few questions, and never touches the
   mixer's firmware.
4. Open a new issue with your model's test report form, and attach the zip it writes on your Desktop.

Run `Diagnostic-Capture.command` for when something's wrong: no questions, one text file on your Desktop to
attach to a Bug report. Never test before a gig. `Uninstall.command` removes the driver.

**What we most want to know first:** whether your Mac sees the mixer and plays through it, and which firmware
your mixer runs (the test kit and the diagnostic record it).

**You need:** a Mac on macOS 12 (Monterey) or later, Apple Silicon or Intel; the mixer and its USB cable; and
Serato DJ Pro 2.5.5 if you want to test DVS (later versions don't support these mixers for DVS).

**Known problems in 0.1.0:**
- never tried on any of the four mixers, on any Mac;
- Serato DJ Pro 2.5.5 finding the mixer, and playing with timecode (DVS): never tried;
- the Sixty-Four with Serato: part of how Serato checks it's talking to a Sixty-Four is our best guess;
- the Sixty-Two Z should look like a Sixty-Two to your Mac, but nobody has checked;
- a second computer on the mixer's other USB port at the same time, and Intel Macs: never tried;
- not there, on purpose: no volume control on the Mac (use the mixer's faders and master level), 48 kHz only,
  and no firmware updates (keep the firmware your mixer has);
- installing it removes Rane's own driver for these mixers. Uninstalling removes this one, and you can then put
  Rane's back if your Mac can run it.

Other ways to hear about new builds: Watch → Custom → Releases on the project's page, or the feed,
https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases.atom

---

**Each later release's comment** (one per release, `docs/RELEASING.md`, section 7):

> **X.Y.Z is out** (link to the release). Fixed: one line each, with the issue it fixes (#N). What to test: the
> one or two things this build most needs a mixer for, by model. Still known: what is still open from the list
> above, or "as before". If you tested an earlier build, please run Test-Kit.command again and attach the new
> zip to your own issue.
