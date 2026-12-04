# 0.1.0: what it will claim, and what is left to do

The first test build for owners of a Rane Sixty-One, Sixty-Two (and Z), Sixty-Four or Sixty-Eight. Nobody
working on it has a Sixty-series mixer, so nothing here has been run on one. Each point names where it comes
from; open them there for the detail. As of 2026-12-04, main at `db1fbee`.

## What 0.1.0 claims

- **That it builds, installs its files and passes its checks, with no mixer.** `make package` builds it, and
  `tools/check-package.sh` checks it: every binary in both architectures for macOS 12, signed in both slices, the
  payload as listed, the stub kexts passing Serato's version check, the installer's two languages, the end-user
  scripts (each parsing in macOS's own bash), the download's layout, and no firmware tool or image anywhere
  (`tools/check-package.sh`, checks 1 to 14; `make package` passes on main).
- **That the host-side tests pass:** the capture and playback paths, the MIDI conversion, the Api frameworks as
  Serato calls them, the test kit run against a simulation of every model, the debug driver's simulated mixer
  end to end (`AGENTS.md`, "Testing", lists them; all pass on main).
- **That the Intel slice runs, under Rosetta.** On an Apple silicon Mac, `arch -x86_64`: the three Api
  frameworks pass `sixtyapitest`, the test kit's simulation of each model gives the same results as the arm64
  slice, and the diagnostic and the kit's device probe give the same output [measured: macOS 27.0.1, Apple
  silicon, no mixer, 2026-12-04, main at `db1fbee`]. The driver's own x86_64 slice runs only in an Intel Mac's
  coreaudiod, so it isn't covered.
- **That it is a test build.** The release notes say "Not yet tested on hardware" and the release is published
  as a pre-release, until a release has been tested on a mixer (`docs/RELEASING.md`, section 5). The README,
  the installer's Welcome pages and both instruction files say the same (`README.md`'s first lines;
  `Installer/package/resources/*/Welcome.html`; `Installer/README.txt`,
  `Installer/Español/LEEME.txt`).

## What 0.1.0 doesn't claim

- **That it works with any mixer.** What it knows about the mixers comes from Rane's drivers, Api frameworks
  and firmware, and from Serato DJ Pro 2.5.5's files, marked [read] or [inferred]; nothing is [measured] on a
  mixer (`CHANGELOG.md`, `[Unreleased]`; `PLAN.md`, section 9, lists the facts that need one).
- **That Serato DJ Pro 2.5.5 finds the mixer or plays timecode.** Its Api frameworks are checked only the way
  Serato calls them, with no mixer (`make apitest`; `CHANGELOG.md`, "Known gaps").
- **Any latency or glitch figure.** The latency tools and `hwtest` are ready but have never run on a mixer
  (`tools/latency/README.md`; `make validate`'s round-trip reference says "not measured yet",
  `tools/validate.sh`).
- **That it runs on an Intel Mac**, beyond the Rosetta runs above: none has been tried.
- **Any firmware update.** The package and the download hold no firmware tool (`PLAN.md`, decision 5;
  `tools/check-package.sh` check 6 fails if one is there); `sixtyflash` stays in the repository, never used on a
  mixer (`tools/firmware/README.md`).

## What a tester should expect

The list a tester reads first is `CHANGELOG.md`'s "Known gaps: read this first", which becomes the release
notes, and opens both instruction files in English and Spanish. In short:
- it may not work at all, on any of the four mixers;
- Serato, timecode, a second computer on the mixer's other USB port and Intel Macs have never been tried;
- the Sixty-Four's link with Serato rests partly on a guess, and the Sixty-Two Z is expected to look like a
  Sixty-Two, unchecked (`PLAN.md`: the Sixty-Four's handshake, "one link inferred"; the Sixty-Two Z's PID,
  [inferred]);
- there's no volume, thru or rate control on the Mac; 48 kHz only; macOS 12 or later; Serato after 2.5.5
  doesn't support these mixers for DVS;
- installing it removes Rane's own driver for these mixers;
- if they try it: the quick start that opens `README.txt`, `Español/LEEME.txt` and the release notes: install,
  plug in, the test kit (`Test-Kit.command`), its zip dragged into their mixer's test report form
  (`docs/COMMUNITY-TESTING.md`);
- macOS blocks the first command they open, as the download isn't notarized: on macOS 15 and later they allow it
  with "Open Anyway" in System Settings → Privacy & Security, and `Install.command` then unblocks the rest
  (`docs/COMMUNITY-TESTING.md`, section 4).

## What is left before 0.1.0

From `PLAN.md`'s readiness checklist (phase 8) and `docs/RELEASING.md`. Items 1 and 2 are one run: `make
runthrough` (`tools/runthrough.sh`) builds both packages, does the run-through, then the release package's
install and uninstall, and prints one summary, in one window with one sudo prompt; the kit's control moves are
typed in a second window.

1. **Ben's run-through, with the simulated mixer** (`PLAN.md`, readiness item 1): the debug run-through package,
   and `docs/SIMULATOR.md`, "Run-through walkthrough" (install, the panel, each model, the test kit end to end,
   uninstall). `make runthrough` builds both packages from the checkout itself. Ben ran it once, on 2026-12-04;
   what it showed (output hard to follow, coreaudiod and AirPlay's helper slow to settle after the restart) is
   fixed on main since, and the download's layout has changed, so it runs again from main. It needs `sudo` and
   restarts coreaudiod and MIDIServer, so it waits for a time when no other driver's test is running.
2. **One install and uninstall of the release package, on a Mac with no mixer** (readiness item 5;
   `docs/RELEASING.md`, sections 4 and 6): the receipt and the installed files against the payload, the log's
   `SixtyDevice 0.1.0 (release) AudioServerPlugIn Initialized` and `SixtyMidiDriver 0.1.0 started`, then
   `Uninstall.command` leaving nothing behind. Done once, from an early package (2026-12-03); the
   control panel, `sixtypanel`, the kit and the diagnostic have joined it since. `make validate` doesn't cover
   this: it needs a mixer.
3. **Read the known gaps** (readiness item 3): `CHANGELOG.md`'s section, as drafted, and its two copies in the
   instruction files.
4. **The release itself** (`docs/RELEASING.md`): `VERSION` to 0.1.0 and the CHANGELOG's `[Unreleased]` closed as
   `[0.1.0]` (section 2), the installers built and checked (section 3), the PR, the signed tag and the
   pre-release (sections 4 and 5), then the testers told (section 7): the pinned, locked "Sixty testing: status"
   issue created from `docs/TESTING-STATUS.md`, its text shown to the maintainers first.
5. **Decide on branch protection** for `main`, as every change becomes a PR from 0.1.0 on (readiness item 6:
   `main` has none today).
6. **The issue forms' labels**: the forms add "test report", "triage" and one label per model, and none of them
   exists on GitHub yet [measured: `gh label list`, 2026-12-04]; a form's label that doesn't exist isn't added
   to the issue [read: GitHub's issue template docs]. Creating them is a repository setting, Ben's call.
7. **The Gatekeeper steps, seen once** (`docs/COMMUNITY-TESTING.md`, section 4): open a quarantined copy of the
   download's `Diagnostic-Capture.command` on macOS 15 or later, and check the dialog's buttons and the "Open
   Anyway" steps as `README.txt` gives them; on a Mac set to Spanish too, if one is at hand, for `LEEME.txt`'s
   names. About 5 minutes, no install.

Nothing else blocks it. The test kit, the diagnostic and the issue forms are done as far as they can be without
a mixer (readiness item 2); the model swap's driver-host check (SYS-06) is the one part no simulation runs.
