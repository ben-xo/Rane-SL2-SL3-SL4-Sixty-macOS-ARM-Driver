# Contributing to the Rane Sixty-series macOS driver

Guidance for anyone changing this repository, human or AI agent. It records the coding standards the code
follows and the lessons that cost real time to learn, so that later work stays consistent with it.

- `PLAN.md` is the plan: the mixers, the architecture, the phases, the decisions, and the facts that still
  need a mixer.
- `docs/SIXTY-AUDIO-ENGINE.md` gives what the engine does differently from the SL 4's, and this driver's bug
  catalogue. The design the engines share is in the SL 4 driver's `docs/SL4-AUDIO-ENGINE.md`.
- `docs/SIXTY-COMMANDS.md` is the mixers' HID protocol so far (the firmware and updater commands);
  `docs/SIXTY-MIDI.md` is their MIDI, the MIDI driver and the Sixty-Four's handshake.
- `docs/UPSTREAM.md` says where each ported file comes from, the rename map, and how to carry a fix across.
- `docs/LOCALISATION.md` says how the installer, the end-user commands and their instructions choose English
  or Spanish, the same way in all four drivers.
- `docs/COMMUNITY-TESTING.md` is how owners test: the diagnostic, the issue forms, the test script and the
  test kit; `docs/OPEN-QUESTIONS.md` is every open fact, by ID, and the kit's specification; `docs/KIT-RESULTS.md`
  the kit's results file; `docs/FIELD-FIRMWARE.md` the firmware each test report's mixer runs.
- `docs/SIMULATOR.md` is the simulated mixer: a debug build's stand-in for a mixer, for running the driver and
  its clients with no mixer, its facts file, what it can't show, and a run-through walkthrough.
- `docs/TESTING-STATUS.md` is the draft of the pinned "Sixty testing: status" issue testers subscribe to, and
  its per-release comment; `docs/RELEASING.md`, section 7, says when each is posted.
- `docs/RELEASE-0.1.0.md` is what the first test build will and won't claim, what testers should expect, and
  what is left before it, each with its source.
- `docs/TEST-DESIGN.md` is the design goals for every test that needs a mixer or a person at one (hwtest, the
  latency tools, the test kit), the same word for word in the SL drivers. Check a test change against every goal.

Read the plan and the engine doc before changing the driver. The driver shares its engine with the Rane SL 2,
SL 3 and SL 4 drivers ([pepeleedj/Rane-SL2-Macos-ARM-Driver](https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver),
[Rane-SL3-Macos-ARM-Driver](https://github.com/pepeleedj/Rane-SL3-Macos-ARM-Driver) and
[Rane-SL4-macOS-ARM-Driver](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver)): keep the shared code the
same as theirs where the hardware allows, so they can later share one code base.

**The driver has never been run on a mixer.** No Sixty-series mixer has been available. Everything known about
the mixers comes from Rane's drivers, Api frameworks and firmware, and Serato DJ Pro 2.5.5, and is marked
[read] (from those binaries) or [inferred]; nothing is [measured]. Treat every fact as unconfirmed until it has
been checked on a mixer, and say in the docs when it has, with the test configuration.

## What is here

| Path | What it is |
|---|---|
| `plugin/SixtyDevice.m` | The driver: a CoreAudio HAL plug-in (run by `coreaudiod`, in a host process of its own, "Core Audio Driver (SixtyDevice.driver)", on macOS 27: `docs/OPEN-QUESTIONS.md`, SYS-09) that drives the mixer over IOUSBHost, one mixer of any of the four models at a time |
| `plugin/SixtyModels.h` | The model table: product IDs, channel counts and names, packet sizes, device and MIDI names, USB ports, Rane's last firmware, the MIDI settings each model has. Every per-model fact lives here |
| `plugin/SixtySim.m` | The simulated mixer, in a debug build only: a stand-in for a mixer with no USB device, for running the driver and its clients on a Mac with no mixer (`docs/SIMULATOR.md`) |
| `plugin/SixtyStatus.h` | The driver's status packet (`'sixs'`) and MIDI settings (`'sixc'`), shared by the driver and every client |
| `midi/` | The CoreMIDI driver plug-in (`SixtyMidiDriver.plugin`): the mixer's MIDI, through the HAL plug-in |
| `tools/SixtyApi.m` | The Api frameworks Serato DJ Pro 2.5.5 loads (`SixtyOneApi`, `SixtyTwoApi`, `SIXTY-EIGHTApi`), from one source; `tools/api-exports/` holds Rane's export lists, which `make api` checks |
| `tools/SixtyPassthrough.{h,m}` | Shared client for the driver's HID passthrough (`sixh`) |
| `tools/sixtypanel.m` | Command-line status and MIDI settings |
| `tools/controlpanel/` | The Sixty Control Panel app (SwiftUI, macOS 12+), and the icon the installer's background is drawn from |
| `tools/sixtydump.m`, `tools/firmware/` | Read-only status and flash-table dump (in the package), the firmware extractor and the flasher (in the repository only: no firmware tool is in the package or the download, `PLAN.md` decision 5, check-package check 6) |
| `tools/latency/` | Loopback latency and glitch tests (`make latency`), with a README |
| `tools/hwtest.sh` | The hardware tests in one run (`make hwtest`) |
| `tools/sixtyapitest.c` | An Api framework checked as Serato DJ Pro 2.5.5 calls it (`make apitest`) |
| `tools/tests/` | Host-side tests that need no mixer (`make captest`, `sixctest`, `apisettest`, `miditest`, `midipushtest`, `sixstest`, `simtest`, `mixtest`, `usbmatchtest`) |
| `tools/kit/` | The community test kit, `sixtykit` (`make kit`): its steps, its safety gate on what it sends, the real backend and the simulation; `kittest.py` (`make kittest`), `ingest.py` for maintainers, and the results schema (`docs/COMMUNITY-TESTING.md`, `docs/KIT-RESULTS.md`) |
| `tools/sim/` | The simulated mixer's facts, `simdata.json`, made a C header at build time by `gen-simdata.py` and read through `simdata.h` by the debug driver's simulator, `sixtysim` (`make sixtysim`, which drives it) and the test kit's simulation; and `sixtysim`'s replay of a tester's results, `replay.m`, which reads and scrubs a results zip in user space; and `sixtysim`'s scripts, `scripts/*.sim`, which `make simtest` runs (`docs/SIMULATOR.md`) |
| `tools/sixtydiag.sh` | The diagnostic, `sixtydiag`: one text file for a tester's issue |
| `.github/ISSUE_TEMPLATE/` | The issue forms: one per model, and a catch-all |
| `tools/check-txlists.sh`, `tools/check-package.sh`, `tools/check-sim.sh` | Build checks: the transaction lists' alignment, the built package, and whether a binary holds the simulated mixer |
| `tools/mark-old-releases.sh` | After a release, the banner on every older release's notes saying where the newest test build is (`docs/RELEASING.md`, section 5) |
| `tools/install-sixty.sh`, `tools/restart-audio.sh` | Install a local build over an installed package; restart coreaudiod and what goes stale |
| `Installer/` | The package builder, its scripts and pages, Rane's metadata plists, and the end-user commands and instructions: English at the top, Spanish in `Installer/Español/`, each Spanish command a wrapper that runs its English twin with `UI_LANG=es` (`docs/LOCALISATION.md`; `check-package.sh` checks the copies of the language snippet and the download's layout) |

`make plugin` is the release driver and `make plugin DEBUG=1` adds the diagnostics and debug commands; each
target in the `Makefile` says what it builds.

## Safety first

- **Some HID commands rewrite the mixer's flash or change how it enumerates** (marked ⚠ in
  `docs/SIXTY-COMMANDS.md`). `0x17` is **not** a query: it makes the mixer start in its firmware updater
  (bcdDevice `0x9900`), at once and at every power-up, until it is written again. `0x14` writes flash (erasing
  a whole sector at its first page), `0x16` ends an update and restarts the mixer, `0x1a` reconnects it under
  another product ID until it is power-cycled or sent `0x1b`. Never send them to a working mixer to "see what
  happens". Only `sixtyflash` sends `0x14`, `0x16` and `0x17`; nothing sends `0x1a` or `0x1b`.
- **`sixtyflash` acts only when told to by name** (Ben, 2026-12-03: "flashers should need an explicit
  command! safety first!"): exactly one action, `--update`, `--check` (`--dry-run`), `--backup-only` or
  `--leave-updater`; with none it prints its usage and exits 2, before reading an image or looking for a
  mixer. Writing needs `--update`. `make flashargstest` checks the rules on a build that touches no device.
- **No flasher binary runs in any form while a box is attached** (an SL box or a mixer: review lens 40),
  outside a run plan Ben has approved. That includes `--help`, `--check` and usage errors. The kit and
  `sixtydiag` never run `sixtyflash`; `tools/firmware/check-firmware-tools.sh` refuses to run with a Rane USB
  device attached, or when it can't read the USB tree (`rane-attached.sh`, which fails closed; any new script
  that runs a flasher binary sources it; `test-rane-attached.sh` checks it against a stand-in `ioreg`);
  `test-sixtyflash-args.sh` builds its own copy that stops after parsing.
- **Recovery from an interrupted update is [inferred], never tried:** the updater lives in flash it refuses
  to write and checks every section at each reset, so an interrupted update should leave the mixer in the
  updater, where `sixtyflash` can write it again. `sixtyflash` keeps Rane's sequence and every check the SL
  flashers have; keep them in any change to it.
- **There is no way to read the firmware back**: `0x15` reads only the summary table, and only in the
  updater. Don't write tools that pretend to verify more than that.
- **No flasher runs while a mixer is attached** (review lens 40, Ben, 2026-12-03): not `sixtyflash` in any form,
  not even `--check` or to read its version, and no dump tool's write mode, unless it is a step in an approved run
  plan. Identify a build with `strings` or `otool`, or the build log. The test kit and `sixtydiag` never run
  `sixtyflash` and run `sixtydump` only read-only; `make kittest` checks their sources, and every program each
  simulated run of the kit started (`captures/programs.txt`).
- **Don't add gates the official software doesn't have.** The passthrough forwards these commands as Rane's
  driver does; protection belongs in documentation and in the tools, not in a driver-side filter.
- **Never commit Rane's firmware or binaries**: extracted images, disassembly, Rane's frameworks. They stay in
  git-ignored or local directories (`debug/`, `sixty-fw-out/`).
- **A transaction list that crossed a memory page crashed macOS** inside Apple's XHCI driver (the SL 4 engine
  doc's bug catalogue, entry 11). The driver aligns its lists so none can cross one, and `make check-txlists`
  (run by `make plugin`, through `make check-kernel-buffers`, and by `make hwtest`) enforces it on both
  slices. Keep it passing.
- **Know what a command does to the rest of the Mac before running it.** `make install`,
  `tools/install-sixty.sh`, `tools/restart-audio.sh` and the package restart coreaudiod, which stops every
  audio device; the package and `install-sixty.sh --midi` restart MIDIServer, which stops MIDI in every app;
  `dptest.sh` loads every core; `hwtest`'s physical steps sleep the Mac.
- **SL boxes may share the Mac.** The tools find a mixer only by the Sixty-series product IDs and the driver's
  device UIDs, and the driver uses its own clock domain (`'RAN6'`). Never point a Sixty tool at an SL box.

## Facts about the mixers

From Rane's binaries and Serato DJ Pro 2.5.5 (`PLAN.md` and the docs give the evidence for each, with
addresses). None is [measured].

- **The platform is the SL 4's** [read]: an FX2 on each USB port, an ARM, an FPGA, and a TI floating-point DSP
  making the audio. The same USB interfaces and endpoints (isochronous `0x06` OUT, `0x82` IN with implicit
  feedback, HID `0x81`/`0x01`), the same HID opcodes, the same firmware format and update sequence.
- **Four models, one driver** (`plugin/SixtyModels.h`) [read]: the Sixty-One (`0011`), Sixty-Two (`0009`; the
  Sixty-Two Z probably the same, [inferred]), Sixty-Four (`0017`) and Sixty-Eight (`0004`). One mixer at a time.
- **Samples are 32-bit float, little-endian, ±1.0, both ways** [read: descriptors, Rane's kext]. 8 or 10
  channels to the mixer, 12 from it; at most 7 frames per microframe.
- **48 kHz only** [read]: a fixed clock, no rate command, no rate methods in Rane's kexts.
- **No thru**, and **no driver-side volume**: the mixers have their own faders and master level (`PLAN.md`,
  decision 6).
- **The channel order is [read]** in Rane's owner's manuals' USB tables, and Serato's endpoint order agrees; which
  channel a USB pair reaches is set on the mixer, differently per model: `PLAN.md`, section 2.
- **Capture isn't bit-exact** [read]: on every other frame the DSP copies bit 0 of channel 2k into channel
  2k+1 (`docs/SIXTY-AUDIO-ENGINE.md`, "Capture samples"). Compare captured samples allowing the lowest
  mantissa bit (`tools/latency/common.h`).
- **MIDI is part of the product** [read]: Serato reads every model's controls over MIDI, and connects to the
  Sixty-Four by a MIDI handshake that the mixer's firmware answers ([inferred] for the last link). The MIDI
  channel and beat-clock settings belong to the host, not the mixer (`docs/SIXTY-MIDI.md`).
- **Two USB ports** on the Sixty-Two, Sixty-Four and Sixty-Eight, one on the Sixty-One [read]; port status is
  HID `0x45`.
- **The firmware version** comes from HID `0x01`; bcdDevice says running firmware (`0x0100`) or the updater
  (`0x9900`). The serial string `"RH.01.00"` is the same on every mixer [read].
- **The `0x37` challenge is forwarded to the mixer** by Rane's Api, so its FX2 answers it [read]; whether the
  Sixties' firmware answers as the SL 4's does is [inferred].
- **Rane's own frameworks, kexts and MIDI plug-ins are the reference** for what clients expect: match their
  function signatures and behaviour (from their disassembly), not what seems reasonable.

## Platform lessons (CoreAudio HAL, IOUSBHost and CoreMIDI)

The full list is under "Platform facts worth knowing" in the SL 4 driver's `docs/SL4-AUDIO-ENGINE.md`. The ones
that shape the design:

- **Real-time completion handling is not available from user space**, and USB completion delivery stalls for
  5–30 ms regardless of priority. Never design so that audio depends on a completion arriving on time:
  playback keeps a deep schedule of queued transfers and writes audio into them late.
- **Clean up on the USB queue.** Teardown runs on the driver's serial queue (`dispatch_sync`), and work from a
  stopped stream checks the stream generation before touching anything. Release `ioDataWithCapacity:` buffers
  before the next stream claims the interface.
- **Respect the HAL's contracts**: clamp every property write to the caller's `inDataSize`; declare custom
  properties in `kAudioObjectPropertyCustomPropertyInfoList`; keep the zero-timestamp period at or above the
  documented minimum; send `PropertiesChanged` when the device list or owned objects change.
- **Report latency you have measured** with `tools/latency/rtlat`, not latency you have calculated.
- **The HAL reads safety offsets only at device setup**, so test changes to them after restarting coreaudiod.
- After `killall coreaudiod`, Control Center, QuickLookUIService and AirPlayXPCHelper keep stale state;
  `tools/install-sixty.sh` and `tools/restart-audio.sh` restart them. Judge a change only after that.
- **Memory handed to the kernel must not cross a page boundary**: isochronous transaction lists, and anything
  the kernel wires or maps for a user client. The driver puts each list in a 256-byte block aligned to 256
  (`TxList`), with `_Static_assert`s, and `make check-txlists` checks every slice (x86_64 has 4 KiB pages,
  arm64 16 KiB).
  - **Every IO buffer comes from IOUSBHost's `ioDataWithCapacity:`**, never the heap or the stack. That
    covers isochronous data, interrupt IN and OUT, and control requests. Apple recommends it: kernel memory
    the controller uses without bouncing (the SL 4's 1.4.1, its #8).
    - Allocate each buffer on the interface it's used with, and release it with that interface's pipes:
      capture and playback per stream, HID for the connection, `sixtyflash`'s with the updater's interface.
    - A buffer the IO thread reads is released only once that thread is out of it (`cap_release` waits
      for the early reader).
    - `make check-kernel-buffers` (run by `make plugin`) fails if `plugin/` or `tools/firmware/` makes an
      `NSMutableData` itself.
- **MIDIServer runs MIDI driver plug-ins in its own sandbox.** Reading the HAL's devices from there works
  [measured: a probe plug-in, no mixer]; custom properties and notifications from there are [inferred]. The
  MIDI driver reaches the HAL through one file, `midi/transport_hal.c`, so a fallback can replace it.
- **The mixer's MIDI comes by push**: the engine calls `PropertiesChanged` for `'sixq'` as reports arrive,
  from a queue of its own, never the USB queue or the IO thread. A poll would add its period to every fader
  move.

## Coding standards

**Structure**
- Group code by subsystem with a prefix: `clk_` (timeline clock), `cap_` (capture), `dp_` (playback deep
  schedule), `usb_`, `hid_`, `dbg_`. Globals start with `g_`. These and the function names stay the SL 4's,
  so a diff against `SL4Device.m` shows only what the hardware needs.
- Name protocol values: `SIXTY_CMD_*`, `HID_REPORT_LEN` and friends, each with a comment giving the request and
  reply layout. No bare command numbers in code.
- **Every per-model fact lives in `plugin/SixtyModels.h`.** Clients read channel counts and names from the
  table or from the device, never from a constant of their own.
- Debug-only code goes behind `SIXTY_DEBUG` (`DBG_LOG`, `DBG_DO`, the `dbg_` block). The release build must
  stay quiet: log connect, disconnect, stream start and stop, retries, refusals and errors, nothing per-cycle.
  The release build refuses debug commands (`0xF0` and above).
- Code that is replaced is removed from the tip in its own commit, so it stays findable in history. Don't
  leave dead paths or switches for old behaviour in the tip.
- Shared helpers live in one place (`SixtyPassthrough`, `tools/latency/common.h`); don't copy them.

**Comments**
- Describe what the code does now and why. No code archaeology: not "the original code used…", "used to",
  "an early version…". Where a contrast helps, use a neutral cross-reference ("c.f. the SL 4, which has a
  rate switch"). Commit messages are where the history goes.
- Write for a first-time reader who wasn't part of the debugging: no "your mixer", no references to our own
  failed experiments, standard terms ("bootloader mode", "EP1 interrupt").
- In any function that reads as a procedure, put a one-line comment before each step saying what the next
  lines do. Lookup tables (the property switch statements) get one separator per section, not per case.
- Facts about the mixers carry their evidence: [read] with the binary and address, or [inferred].
- Keep comments and docs true when the code changes; a stale comment is a bug.

**Names**
- Identifiers use `SIXTY_`, `kSixtyProp…`, `'six?'` where the SL 4 uses `SL4_`, `kSL4Prop…`, `'sl4?'`; the
  full map is in `docs/UPSTREAM.md`.
- Rane's names stay where Serato or users see them: the framework paths and prefixes, the stub kext paths, and
  the audio and MIDI device names.
- Nothing shipped, printed or shown names the SL 4 except as a cross-reference.

**Docs**
- `docs/SIXTY-AUDIO-ENGINE.md` is the design record. A fix to the audio engine, connect/status handling or the
  client interfaces adds an entry to its bug catalogue (symptom → cause → fix → test → commit). A fix to the
  engine the SL drivers share belongs in those drivers too: `docs/UPSTREAM.md` lists what is pending each way.
- When moving content between documents, move it verbatim and check nothing was lost.
- Each CHANGELOG entry is one line, never hard-wrapped, including one ported from another driver;
  sub-bullets are one line each too. `grep -n '^  [^ -]' CHANGELOG.md` must print nothing.

**Tools**
- Test scripts print a clear PASS or FAIL. Match log lines on text that can't also appear in a counter line.
- Tools that only read the mixer go through the driver's passthrough, so they work while the driver runs.
- A tool that has never run on a mixer says so in its `--help` and its docs.

## Rules shared with the SL 2, SL 3 and SL 4 drivers

This section is the same, word for word, in the SL 2, SL 3 and SL 4 drivers' `AGENTS.md`. Where it says "the
three drivers", read the SL drivers and this one: the same rules hold here.

1. **No past values in docs either, not only in comments.** Don't write "was 8 ms" or "before X" in docs.
   State the current value and why. History belongs only where a document's purpose is history: the engine
   doc's results table and bug catalogue, commit messages, PR bodies.
2. **Mark every fact as read, measured or inferred.** Read means taken from code, firmware or Rane's
   binaries. Measured means tested on a box; name which box configuration and build.
3. **Results name the test configuration, not the box.** Give firmware, USB port, rate, Mac and build. Leave
   out the condition or history of a particular unit (damage, teardown, why a port wasn't used).
4. **Serato after 2.5.5 is not supported for DVS:** that's the official stance. Don't claim or list Serato
   4.x/5.x support or testing.
5. **Don't cite related projects the repo doesn't link to,** such as another platform's driver, in docs,
   comments, commits or PRs. Never name private projects at all.
6. **Port fixes between the drivers as they are.** Keep the same names, structure, comments and commit split,
   and adapt only what the hardware needs. A fix to the shared engine goes into all three drivers.
7. **Don't refactor except to bring the three drivers' structure into line.** Other refactors wait for the
   merge.
8. **Draft PRs, which the maintainer marks ready.** Stacked PRs are numbered higher than the PRs they depend
   on.
9. **Before editing a PR description, fetch the live body and edit that.** Maintainers add screenshots on
   GitHub. Bodies edited on the web come back with CRLF line endings, so keep them, and diff to check that
   only your lines changed.
10. **A branch starts from an up-to-date main.**
11. **Prose spells the model with a space: "SL 2", "SL 3", "SL 4".** Identifiers keep `SL2`, `SL3`, `SL4`.
12. **Static analysis comes before asking for physical tests:** code, firmware, Rane's binaries. Ask for a
    tester's time only for what can't be settled that way.
13. **A driver behaviour change needs the analysis first:** recoverability, which stage causes the problem,
    what the official driver does, platform guidance, what the firmware intends.
14. **Interactive tests run in the tester's own Terminal.** Commands that need `sudo` are given to the tester
    one at a time. Work that needs no `sudo` is batched.
15. **Know what a command does to other audio devices before running it.**
    - `install-slx.sh`, `make install`, `restart-audio.sh` and the package restart `coreaudiod`, which stops
      every audio device on the Mac.
    - `dptest.sh` (and so `make hwtest --loopback`) loads every CPU core for about 30 s.
    - hwtest's physical steps include sleeping the Mac.

## Commits and pull requests

- **Until the first release, work is committed straight to `main`; from then on, every change is a PR** (draft,
  which the maintainer marks ready), and users get released versions (`PLAN.md`, section 8). Either way, each
  push leaves `main` finished and coherent: a port lands with its adaptation, never as a step that still
  names the source driver.
- **Port first, then adapt.** A file from the SL 4 goes through `docs/UPSTREAM.md`'s rename map and is
  committed as the port, with nothing else; each adaptation follows in a commit of its own, and
  `docs/UPSTREAM.md` records the file.
- **One topic per commit.** The message gives what changed and why, how it was found and how to test it
  again; while no mixer has been tried, it ends by saying the change wasn't tested on hardware. The history
  is used for regression hunting and as the guide for porting fixes between this driver and the SL drivers.
- **Sign every commit** (GPG). History rewrites with `git filter-branch` drop signatures; after any rewrite,
  check `git log --format=%G? main..HEAD` shows `G` for every commit.
- AI-assisted commits keep a `Co-Authored-By:` line but no session links.
- Stage explicit paths, not `git add -A`; local debug material must not slip in.
- Finish locally (code, comments, build, diff review) before pushing. Once something is pushed, add follow-up
  commits rather than force-pushing.
- Keep PRs focused. README restructures go in their own PR. Don't rebuild the release artefacts or change the
  version outside a release (`docs/RELEASING.md`).
- A PR description says what was tested on hardware, on what, and what was **not** tested.

## Testing

- **Without a mixer**, every change can still be built and checked: `make plugin` and `make plugin DEBUG=1`
  (each runs `check-txlists`), `make api midi panel dump flash controlpanel latency apitest`, the host-side
  tests `make captest sixctest apisettest miditest midipushtest kittest sixstest simtest mixtest flashargstest usbmatchtest` (`kittest` builds `make kit`), and
  `make package` (which runs `tools/check-package.sh`). Build every slice: arm64 and x86_64, with no warnings.
- **With no mixer, run the driver and its clients against the simulated mixer** (`docs/SIMULATOR.md`):
  `make package-sim` builds the debug run-through package, with `sixtysim`, marked "DEBUG / SIMULATOR BUILD: not
  for testers"; installing it needs the same care as any install. Never publish it or give it to a tester, and
  never take anything it shows for a mixer's behaviour. A fact the simulator uses changes in
  `tools/sim/simdata.json`, with its evidence tag.
- Install with `tools/install-sixty.sh` or `make install` (needs `sudo`, and restarts coreaudiod).
- **During hardware runs, stream the driver's log to a file on disk.** A kernel panic loses the log held in
  memory, and with it the last seconds before the panic. For example, in one terminal:
  `script -q -F sixty.log /usr/bin/log stream --level debug --predicate 'subsystem == "com.rane.sixty"'`, and
  in another, `while true; do sync; sleep 1; done`. After a panic, read the panic report's process list
  (`processByPid`: what was running, its parent, its age) as well as the backtrace.
- `make hwtest` runs the hardware tests in one go; read `tools/latency/README.md` for the setup. With no mixer
  it runs only the checks that need none and stops.
- **A maintainer's validation run with a mixer is one command:** `make validate` (`tools/validate.sh`, the SL
  drivers' script: only its device block is the Sixty's), with the loopback set up and the package installed
  once before. It captures the driver's log with a periodic sync itself, installs the debug build and then the
  release package (one sudo prompt), runs hwtest, `stopstress.sh` and the package checks, ends with the steps at
  the mixer, and prints one summary to paste. With no Sixty-series mixer on USB it says "not run" and stops
  before asking for anything; it has never run on a mixer, as none has been available. It is not the testers'
  route (the test kit is), it doesn't check an install and uninstall on a Mac with no mixer (`docs/RELEASING.md`
  does), and it doesn't run against the simulated mixer (hwtest refuses it).
- Audio changes: the loopback through the mixer (USB out to a channel, the channel to the record bus, the
  record bus back to USB in: `tools/latency/README.md`, [inferred] until checked). Then
  `tools/latency/dptest.sh` and `tools/latency/restartcheck.sh`, both PASS, and `rtlat` if latency could have
  changed. Use the debug hooks (`sixtydbg stall`, `sixtydbg errpkts`) to reproduce stalls and errors instead
  of waiting for them.
- Connect and status changes: unplug and replug while idle and while streaming; check Audio MIDI Setup,
  `sixtypanel` and the Sixty Control Panel.
- MIDI changes: `make miditest midipushtest`; on a mixer, the MIDI device in Audio MIDI Setup and a MIDI
  monitor, moving the mixer's controls.
- Client changes: `sixtyapitest 61|62|68` (both slices: `arch -x86_64` for the one Serato loads), and Serato DJ
  Pro 2.5.5 where possible, which loads the model's Api framework (or, for the Sixty-Four, connects over MIDI).
- **Physical test steps respect the tester's time** (review lens 36; `docs/TEST-DESIGN.md`). Run every automatic
  part first, and call the person only when the physical part begins. There is no up-front list and no Enter
  gate: the first physical step's own wait is the gate (`HWTEST_GATE_WAIT`, `SIXTYKIT_GATE_WAIT`, 900 s), and
  if nobody does it, every step for the person is skipped, not failed, with that reason. Nothing that needs a
  person to move waits less than 300 s; a typed answer waits without limit. A step nobody does is SKIP, not
  FAIL; an unplug or a replug is seen in the USB registry, without the driver, so only what the driver does
  with it can fail. `make hwtest` and the test kit work this way (`docs/COMMUNITY-TESTING.md`, section 8).
- **Every control, switch and port a prompt names is named by the text printed on the mixer** (review lens 36,
  Ben, 2026-12-03), from Rane's manuals, never by this project's own names or Serato's endpoint names: the
  test kit builds its prompts from the panel data in `tools/sim/simdata.json`, each label with its page, and a
  label no drawing shows is given as the manual names it, marked unconfirmed, "(labelled 'PHONES'?)", and the
  tester's reading of it is recorded (`docs/OPEN-QUESTIONS.md`, PANEL).
- **The shared prompt format** (`docs/TEST-DESIGN.md`, goals 5 and 6), the same in the test kit and every
  `hwtest` of the four drivers, as the SL 2's reference (its `190876d`) gives it. Every instruction that waits
  on a person is two lines from one printf, each newline-terminated and flushed at once, before the tool
  blocks on input or on a condition: the instruction first, then what it waits for and its step id:

  ```
  >>> Unplug the SIXTY-EIGHT's USB cable.
      (waits up to 300 s for the change; phys.replug.idle.unplug)
  ```

  The test kit's typed answers end their instruction with the keys to press, and their second line is
  `    (waits for your answer; <id>)`. `<id>` is the step's stable key (`[a-z0-9._-]+`). The instruction is in
  the tester's language (English or Spanish, `docs/LOCALISATION.md`); the second line is never translated,
  so one pattern finds every prompt in any language. Nothing else starts a line with `>>>`.
  `tools/check-package.sh` (check 11) checks hwtest's prompts, and `make kittest` the kit's, in every
  simulated model's run; each check is first seen to fail on broken copies.
