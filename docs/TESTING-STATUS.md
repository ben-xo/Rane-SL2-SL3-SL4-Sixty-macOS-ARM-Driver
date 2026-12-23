# The testing status issue

The text of the first post of "Sixty testing: status" (#4), a pinned, locked GitHub issue that testers subscribe to
for one short comment per test build (Ben, 2026-12-04; `docs/RELEASING.md`, section 7). A change to the post is
shown to the maintainers first, then made here and there. Each release adds one comment, from the template at the
end. Testers read the post, so it stays plain: no file paths but
the download's, no question IDs.

---

**Title:** Sixty testing: status

**Subscribe to this issue** (the Subscribe button on the right) for one short comment per test build: what
changed, and what to test. Only the maintainers post here. Your own issue is where we talk about your mixer:
we answer there, and say there when a build fixes what you found.

The newest test build is always at the top of https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases

**What this is.** Test builds of a new Mac driver for the Rane Sixty-One, Sixty-Two (and Sixty-Two Z), Sixty-Four
and Sixty-Eight, for macOS 12 (Monterey) or later. Nobody working on it has a Sixty-series mixer, so we rely on
owners to test it. What we haven't tested comes from Rane's own drivers and firmware, and from Serato DJ Pro 2.5.5.

**What has been tested so far:**

| Mixer | Result |
|---|---|
| Sixty-Four | **Works**, in one tester's run (#8): driver 0.1.1, firmware 1.11, USB port A, an Apple silicon Mac on macOS 27.2.1 |
| Sixty-One | Never tried |
| Sixty-Two, Sixty-Two Z | Never tried |
| Sixty-Eight | **Works**, in one tester's report (#11): driver 0.2.0, an Apple silicon Mac on macOS 27.2.1, through a USB hub, with Ableton Live 12 |

On that Sixty-Four, audio played and recorded through the mixer with no glitches in a 30-second test, and a round
trip of 7.6 ms at a 32-frame buffer. MIDI worked, the mixer came back after an unplug and after the Mac slept, and
Serato DJ Pro 2.5.5 accepted it and played through it.

On that Sixty-Eight, with 0.2.0, Ableton Live 12 found it with its 12 inputs and 10 outputs, and it played cleanly at a
32-sample buffer with 7.04 ms of overall latency, as Live reports it. The analogue channels and Booth Out worked. That
report came without the test kit, so its firmware and the mixer's MIDI aren't known.

**What to test.**
1. Download `Rane-Sixty-Installer-macOS-Universal.zip` from the release, unzip it, and read `README.txt` (in
   Spanish: the `Español` folder, `LEEME.txt`).
2. Run `Install.command`. The first time, macOS blocks it: `README.txt`, "IF MACOS BLOCKS IT", says what to do.
3. Plug in your mixer, keep its master, booth and headphone levels down, and run `Test-Kit.command`. It is
   guided: about 18 min on a Sixty-Four; not yet timed on the other models. That's without the optional steps. It
   plays only quiet tones, asks you to do a few things at the mixer and a few questions, and never touches the
   mixer's firmware.
4. Open a new issue with your model's test report form, and attach the file the kit's last lines name: the zip it
   left on your Desktop.

`Diagnostic-Capture.command` is for when something's wrong: no questions, one text file on your Desktop to attach
to a Bug report. Never test before a gig. `Uninstall.command` removes the driver.

**What we most want to know:** whether the Sixty-One, Sixty-Two and Sixty-Two Z work at all, and which
firmware your mixer runs (the test kit and the diagnostic record it).

**You need:** a Mac on macOS 12 (Monterey) or later, Apple silicon or Intel; the mixer and its USB cable; and Serato DJ
Pro 2.5.5 if you want to test DVS (later versions don't support these mixers for DVS).

**Known problems:**
- no mixer has been tried on macOS 12 to 15, or on an Intel Mac. Since 0.2.0 the driver should work on both, with the
  fixes the Rane SL 2 driver's testers use there;
- the Sixty-One and Sixty-Two have never been tried, so on those it may not work at all;
- the Sixty-Two Z should look like a Sixty-Two to your Mac, but nobody has checked;
- playing with timecode (DVS) in Serato DJ Pro 2.5.5: never tried, on any mixer;
- a second computer on the mixer's other USB port at the same time: never tried;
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
