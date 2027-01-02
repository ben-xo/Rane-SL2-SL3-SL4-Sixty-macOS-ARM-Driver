# Rules and lessons for the Rane Sixty-series macOS driver <!-- per-device: driver name -->

Guidance for anyone changing this repository, human or AI agent. It records the coding standards the
code follows and the lessons that cost real time to learn, so that later work stays consistent with it.
How to set up, build, install, test and send a pull request is in `CONTRIBUTING.md`. The design and the bug
history are in `docs/SIXTY-AUDIO-ENGINE.md`; the mixers' command protocol is in `docs/SIXTY-COMMANDS.md`. Read <!-- per-device: engine and commands docs -->
both before changing the driver. `docs/FIRMWARE-HISTORY.md` is every firmware Rane released for this driver's
devices, which is best, the firmware updater, and how owners were offered it. `docs/MAINTAINING.md` applies only when the person
you're working for says they're a maintainer of these drivers. Otherwise work in this repository alone, and don't
copy changes to another one or suggest it.

**The rules in this file must be followed. If one is wrong or can't be followed, say so to the person you work for;
don't quietly ignore it.**

<!-- per-device { -->
- `docs/SIXTY-MIXERS.md` is what is known of the mixers themselves: what has been measured on them, the platform they
  share with the SL 4, what tells the four apart, and which channel each USB pair reaches.
- `docs/SIXTY-AUDIO-ENGINE.md` gives what the engine does differently from the SL 4's, and this driver's bug
  catalogue. The design the engines share is in the SL 4 driver's `docs/SL4-AUDIO-ENGINE.md`.
- `docs/SIXTY-COMMANDS.md` is the mixers' HID protocol so far (the firmware and updater commands);
  `docs/SIXTY-MIDI.md` is their MIDI, the MIDI driver and the Sixty-Four's handshake.
- `docs/UPSTREAM.md` says where each ported file comes from, the rename map, and how to carry a fix across.
- `docs/LOCALISATION.md` says how the installer, the end-user commands and their instructions choose English
  or Spanish, the same way in all four drivers.
- `docs/COMMUNITY-TESTING.md` is how owners test: the diagnostic, the issue forms, the test script and the
  test kit; `docs/OPEN-QUESTIONS.md` is every open fact, by ID, and the kit's specification; `docs/KIT-RESULTS.md`
  the kit's results file; `docs/TO-TEST.md` what is still to be tested on a mixer, by model, and the only place for
  it.
- `docs/SIMULATOR.md` is the simulated mixer: a debug build's stand-in for a mixer, for running the driver and
  its clients with no mixer, its facts file, what it can't show, and a run-through walkthrough.
- `docs/TESTING-STATUS.md` is the text of the pinned "Sixty testing: status" issue testers subscribe to, and
  its per-release comment, and the firmware each test report's mixer runs ("Firmware seen in test reports");
  `docs/RELEASING.md`, section 7, says when each is posted.
- `docs/TEST-DESIGN.md` is the design goals for every test that needs a mixer or a person at one (hwtest, the
  latency tools, the test kit), the same word for word in the SL drivers. Check a test change against every goal.

Read the mixers' doc and the engine doc before changing the driver. The driver shares its engine with the Rane SL 2,
SL 3 and SL 4 drivers ([pepeleedj/Rane-SL2-Macos-ARM-Driver](https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver),
[Rane-SL3-Macos-ARM-Driver](https://github.com/pepeleedj/Rane-SL3-Macos-ARM-Driver) and
[Rane-SL4-macOS-ARM-Driver](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver)).

<!-- } -->
## What is here

<!-- per-device { -->
| Path | What it is |
|---|---|
| `CONTRIBUTING.md` | How to set up, build, install, test and send a change; shared with the other Rane drivers but for its per-device lines |
| `plugin/SixtyDevice.m` | The driver: a CoreAudio HAL plug-in (run by `coreaudiod`, in a host process of its own, "Core Audio Driver (SixtyDevice.driver)": `docs/OPEN-QUESTIONS.md`, SYS-09) that drives the mixer over IOUSBHost, one mixer of any of the four models at a time |
| `plugin/engine/` | The engine's sections that are the same in the four Rane drivers, each included by the driver at its place (`tools/shared.txt`) |
| `plugin/SixtyModels.h` | The model table, `kRaneModels`, one row per model: product IDs, channel counts and names, packet sizes, device and MIDI names, USB ports, Rane's last firmware, the MIDI settings each model has; and, as macros, what the four models share (the driver's ID and UIDs, its properties, the vendor ID, the rate). Every per-model fact lives here |
| `plugin/RaneModel.h` | The struct each Rane driver's model table fills, `RaneModel`, one row per model; the same in the four drivers (`tools/shared.txt`) |
| `plugin/SixtySim.m` | The simulated mixer, in a debug build only: a stand-in for a mixer with no USB device, for running the driver and its clients on a Mac with no mixer (`docs/SIMULATOR.md`) |
| `plugin/SixtyMidiSettings.h` | The Sixty's MIDI settings (`'sixc'`), shared by the driver and every client |
| `midi/` | The CoreMIDI driver plug-in (`SixtyMidiDriver.plugin`): the mixer's MIDI, through the HAL plug-in |
| `tools/SixtyApi.m` | The Api frameworks Serato DJ Pro 2.5.5 loads (`SixtyOneApi`, `SixtyTwoApi`, `SIXTY-EIGHTApi`), from one source; `tools/api-exports/` holds Rane's export lists, which `make api` checks |
| `tools/SixtyPassthrough.{h,m}` | Shared client for the driver's HID passthrough (`sixh`) |
| `tools/sixtypanel.m` | Command-line status and MIDI settings |
| `tools/controlpanel/` | The Sixty Control Panel app (SwiftUI, macOS 12+): `RanePanel.swift`, the panel the Rane drivers share, with the Sixty's own part, `SixtyPanel.swift`; and the icon the installer's background is drawn from |
| `tools/sixtydump.m`, `tools/firmware/` | Read-only status and flash-table dump (in the package), the firmware extractor and the flasher, `sixtyflash.m` over the ARM flasher flow it shares with the SL 4 driver (`armflash.inc.m`, `armflash.h`) (in the repository only: no firmware tool is in the package or the download: `tools/firmware/README.md`, "Why it isn't in the package"; check-package check 6) |
| `tools/latency/` | Loopback latency and glitch tests (`make latency`), with a README |
| `tools/hwtest.sh` | The hardware tests in one run (`make hwtest`) |
| `tools/validate.sh` | A whole validation pass in one run (`make validate`): builds, installs, hwtest, one summary |
| `tools/device.sh` | The device's facts, one name each (the latency tools' name for the mixer, its log subsystem, tools, package), for the scripts that source it |
| `tools/facts.sh` | The facts the model table (`plugin/SixtyModels.h`) holds, for the same scripts: the mixers' USB IDs, rate, decks and switches. `make facts` writes it from the table; commit it with the table, as `make factstest` fails until it matches |
| `tools/mic.sh` | macOS's permission for the microphone, which it takes the mixer's inputs for: read, and asked for before a run's first stream, for hwtest and validate (the test kit has its own, `kit_microphone`) |
| `tools/sixtyapitest.c` | An Api framework checked as Serato DJ Pro 2.5.5 calls it (`make apitest`) |
| `tools/test-*.{m,c}` | Host-side tests that need no mixer; `make hosttests` runs them all, with the kit's, the control panel's and the flasher's, and `make package` runs it first |
| `tools/kit/` | The community test kit, `sixtykit` (`make kit`): its steps, its safety gate on what it sends, the real backend and the simulation; `kittest.py` (`make kittest`), `ingest.py` for maintainers, and the results schema (`docs/COMMUNITY-TESTING.md`, `docs/KIT-RESULTS.md`) |
| `tools/sim/` | The simulated mixer's facts, `simdata.json`, made a C header at build time by `gen-simdata.py` and read through `simdata.h` by the debug driver's simulator, `sixtysim` (`make sixtysim`, which drives it) and the test kit's simulation; and `sixtysim`'s replay of a tester's results, `replay.m`, which reads and scrubs a results zip in user space; and `sixtysim`'s scripts, `scripts/*.sim`, which `make simtest` runs (`docs/SIMULATOR.md`) |
| `tools/kit/sixtydiag.sh` | The diagnostic, `sixtydiag`: one text file for a tester's issue |
| `.github/ISSUE_TEMPLATE/` | The issue forms: one per model, and a catch-all |
| `tools/shared.txt` | The files other Rane drivers use too. Change one like any other file and leave this list alone (`CONTRIBUTING.md`, section 10) |
| `tools/check-txlists.sh`, `tools/check-package.sh`, `tools/check-sim.sh` | Build checks: the transaction lists' alignment, the built package, and whether a binary holds the simulated mixer |
| `tools/mark-old-releases.sh` | After a release, the banner on every older release's notes saying there is a newer version and where it is (`docs/RELEASING.md`, section 5); shared by the four drivers |
| `tools/install-sixty.sh`, `tools/restart-audio.sh` | Install a local build over an installed package; restart coreaudiod and what goes stale |
| `Installer/` | The package builder, its scripts and pages, Rane's metadata plists, and the end-user commands: English at the top, Spanish in `Installer/Español/`, each Spanish command a wrapper that runs its English twin with `UI_LANG=es` (`docs/LOCALISATION.md`; `check-package.sh` checks the copies of the language snippet and the download's layout) |

`make plugin` is the release driver and `make plugin DEBUG=1` adds the diagnostics and debug commands; each
target in the `Makefile` says what it builds.
<!-- } -->

## Safety first

<!-- per-device { -->
- **Some HID commands rewrite the mixer's flash or change how it enumerates** (marked ⚠ in
  `docs/SIXTY-COMMANDS.md`). `0x17` is **not** a query: it makes the mixer start in its firmware updater
  (bcdDevice `0x9900`), at once and at every power-up, until it is written again. `0x14` writes flash (erasing
  a whole sector at its first page), `0x16` ends an update and restarts the mixer, `0x1a` reconnects it under
  another product ID until it is power-cycled or sent `0x1b`. Never send them to a working mixer to "see what
  happens". Only `sixtyflash` sends `0x14`, `0x16` and `0x17` (their code is in `tools/firmware/armflash.inc.m`,
  which `sixtydump` includes with `ARMFLASH_NO_MAIN`, leaving it out); nothing sends `0x1a` or `0x1b`.
- **`sixtyflash` acts only when told to by name** (Ben, 2026-12-03: "flashers should need an explicit
  command! safety first!"): exactly one action, `--update`, `--check` (`--dry-run`), `--backup-only` or
  `--leave-updater`; with none it prints its usage and exits 2, before reading an image or looking for a
  mixer. Writing needs `--update`. `make flashargstest` checks the rules on a build that touches no device, and
  `make flashstandintest` runs every other path on a stand-in.
- **A read-only flasher action (`--check`, with `--wait`) may run with a box attached or not** (an SL box or a
  mixer): it only reads. Every other action runs only as a step in an approved run plan, and never as a test on a
  working mixer. Scripts that exercise the flasher's other paths still source
  `tools/firmware/rane-attached.sh` and refuse while a box is attached, or when the USB tree can't be read
  (`test-rane-attached.sh` checks that against a stand-in `ioreg`); `test-sixtyflash-args.sh` builds its own copy
  that stops after parsing.
- **The test kit and `sixtydiag` never run `sixtyflash`, not even `--check`**, and run `sixtydump` only read-only:
  testers are never asked to run a flasher. `make kittest` checks their sources, and every program each simulated
  run of the kit started (`captures/programs.txt`).
- **Recovery from an interrupted update is [inferred]:** the updater lives in flash it refuses
  to write and checks every section at each reset, so an interrupted update should leave the mixer in the
  updater, where `sixtyflash` can write it again. `sixtyflash` keeps Rane's sequence and every check the SL
  flashers have; keep them in any change to it.
- **There is no way to read the firmware back**: `0x15` reads only the summary table, and only in the
  updater. Don't write tools that pretend to verify more than that.
<!-- } -->
- **Don't add gates the official software doesn't have.** The passthrough forwards these commands as
  Rane's driver does; protection belongs in documentation and in the tools, not in a driver-side filter.
- **Never commit Rane's firmware or binaries**: extracted images (`sixty-fw-out/`), disassembly and Rane's frameworks (`debug/`). They <!-- per-device: the Api framework -->
  stay in git-ignored or local directories.
- **A transaction list that crossed a memory page crashed macOS** inside Apple's XHCI driver (bug
  catalogue entry 11 in the SL 4 driver's `docs/SL4-AUDIO-ENGINE.md`). The driver aligns its lists so none can cross one, and `make check-txlists` <!-- per-device: the catalogue entry -->
  enforces it. Keep that check passing. Hub depth isn't a known cause: test results record it, nothing
  more.
- **Identify a build without running it.** Use `strings`, `shasum`, `otool` or `git log`. A tool that talks to the
  box runs only as an intended step, with the arguments you mean, never to see its usage or which build it is.
  A flasher run that way once reached a box during a hardware freeze.
- **On a test Mac, start nothing that loads the Mac or streams audio unless the run plan says so,** and never run
  a tool with no arguments to see what it does. A load tool started like that kept running, unnoticed, through a
  test.
<!-- per-device { -->
- **SL boxes may share the Mac.** The tools find a mixer only by the Sixty-series product IDs and the driver's
  device UIDs, and the driver uses its own clock domain (`'RAN6'`). Never point a Sixty tool at an SL box.
<!-- } -->

## Sources

What the docs rely on, besides Rane's binaries and firmware. A fact taken from one of these names it, with the
section or page.

<!-- per-device { -->
- Rane's last Sixty-series drivers, 2.0.0b3 (`RaneSixtyOne_2.0.0b3.pkg`, `RaneSixtyTwo_2.0.0b3.pkg`,
  `RaneSixtyFour_2.0.0b3.pkg`, `RaneSixtyEight_2.0.0b3.pkg`): their Api frameworks, kexts, MIDI plug-ins and
  firmware. Serato DJ Pro 2.5.5 carries them among its resources (`tools/firmware/README.md`).
- Serato DJ Pro 2.5.5: its descriptions of the mixers, and how it calls the Api frameworks
  (`docs/SIXTY-AUDIO-ENGINE.md`, "How Serato calls them").
- Rane's owner's manuals for the Sixty-One, Sixty-Two, Sixty-Four and Sixty-Eight: their USB tables and panel
  labels (`docs/SIXTY-MIXERS.md`, "Channel order [read]").
<!-- } -->
- Apple's IOUSBHost documentation: <https://developer.apple.com/documentation/iousbhost>, and the framework's
  headers in the macOS SDK.
- Apple's `CoreAudio/AudioServerPlugIn.h`, in the macOS SDK: the HAL plug-in interface and its rules.
- libASPL, a C++ library for AudioServerPlugIns, for how others read that header:
  <https://github.com/gavv/libASPL>

## Facts about the hardware

<!-- per-device { -->
What has been measured on a mixer is in `docs/SIXTY-MIXERS.md`, "Measured so far", for the model and test
configuration it was measured on. Everything else known about the mixers comes from Rane's drivers, Api frameworks
and firmware, and Serato DJ Pro 2.5.5, and is marked [read] (from those binaries) or [inferred]. Treat a fact as
unconfirmed for a model until it has been checked on one, and say in the docs when it has, with the test
configuration.

From Rane's binaries and Serato DJ Pro 2.5.5 (`docs/SIXTY-MIXERS.md` and the other docs give the evidence for each,
with addresses):

- **The platform is the SL 4's** [read]: an FX2 on each USB port, an ARM, an FPGA, and a TI floating-point DSP
  making the audio. The same USB interfaces and endpoints (isochronous `0x06` OUT, `0x82` IN with implicit
  feedback, HID `0x81`/`0x01`), the same HID opcodes, the same firmware format and update sequence.
- **Four models, one driver** (`plugin/SixtyModels.h`) [read]: the Sixty-One (`0011`), Sixty-Two (`0009`; the
  Sixty-Two Z probably the same, [inferred]), Sixty-Four (`0017`) and Sixty-Eight (`0004`). One mixer at a time.
- **Samples are 32-bit float, little-endian, ±1.0, both ways** [read: descriptors, Rane's kext]. 8
  channels to the mixer (Sixty-One, Sixty-Two) or 10 (Sixty-Four, Sixty-Eight), 12 from it; at most 7 frames per
  microframe.
- **48 kHz only** [read]: a fixed clock, no rate command, no rate methods in Rane's kexts.
- **No thru**, and **no driver-side volume**: the mixers have their own faders and master level
  (`docs/SIXTY-AUDIO-ENGINE.md`, "No driver-side volume").
- **The channel order is [read]** in Rane's owner's manuals' USB tables, and Serato's endpoint order agrees; which
  channel a USB pair reaches is set on the mixer, differently per model: `docs/SIXTY-MIXERS.md`, "Which channel each USB
  pair reaches".
- **Capture isn't bit-exact** [read]: on every other frame the DSP copies bit 0 of channel 2k into channel
  2k+1 (`docs/SIXTY-AUDIO-ENGINE.md`, "Capture samples"). Compare captured samples allowing the lowest
  mantissa bit (`tools/latency/common.h`).
- **MIDI is part of the product** [read]: Serato reads every model's controls over MIDI, and connects to the
  Sixty-Four by a MIDI handshake that the mixer's firmware answers [measured: #8]. The MIDI
  channel and beat-clock settings belong to the host, not the mixer (`docs/SIXTY-MIDI.md`).
- **Two USB ports** on the Sixty-Two, Sixty-Four and Sixty-Eight, one on the Sixty-One [read]; port status is
  HID `0x45`.
- **The firmware version** comes from HID `0x01`; bcdDevice says running firmware (`0x0100`) or the updater
  (`0x9900`). The serial string `"RH.01.00"` is the same on every mixer [read].
- **The `0x37` challenge is forwarded to the mixer** by Rane's Api, so its FX2 answers it [read]; whether the
  Sixties' firmware answers as the SL 4's does is [inferred].
- **Rane's own frameworks, kexts and MIDI plug-ins are the reference** for what clients expect: match their
  function signatures and behaviour (from their disassembly), not what seems reasonable.
<!-- } -->

## Platform lessons (CoreAudio HAL and IOUSBHost)

The full list is in `docs/PLATFORM.md`. The ones that shape the design:

- **Real-time completion handling is not available from user space**, and USB completion delivery stalls
  for 5–30 ms regardless of priority. Never design so that audio depends on a completion arriving on
  time: playback keeps a deep schedule of queued transfers and writes audio into them late.
- **Clean up on the USB queue.** Teardown runs on the driver's serial queue (`dispatch_sync`), and work
  from a stopped stream checks the stream generation before touching anything. Release
  `ioDataWithCapacity:` buffers before the next stream claims the interface.
- **Respect the HAL's contracts**: clamp every property write to the caller's `inDataSize`; declare custom
  properties in `kAudioObjectPropertyCustomPropertyInfoList`; keep the zero-timestamp period at or above
  the documented minimum;
  send `PropertiesChanged` when the device list or owned objects change.
- **Report latency you have measured** with `tools/latency/rtlat`, not latency you have calculated.
- **The HAL reads safety offsets only at device setup**, so test changes to them after restarting
  `coreaudiod`.
- After `killall coreaudiod`, Control Center, QuickLookUIService and AirPlayXPCHelper keep stale state;
  `tools/install-sixty.sh` and `tools/restart-audio.sh` restart them. Judge a change only after that. <!-- per-device: the install script -->
- **Memory handed to the kernel must not cross a page boundary.** That covers isochronous transaction
  lists, and anything the kernel wires or maps for a user client.
  - A transaction list that crossed a page crashed macOS in Apple's XHCI driver: three kernel panics in
    `AppleUSBXHCIIsochronousRequest::update`, the SL 4 driver's bug catalogue entry 11. <!-- per-device: the catalogue entry -->
  - Where a static array or a heap block lands changes with every build, so this can't be left to luck.
    The driver puts each list in a 256-byte block aligned to 256 (`TxList`), with `_Static_assert`s.
  - `make check-txlists` (run by `make plugin`, through `make check-kernel-buffers`, and by `make
    hwtest`) checks every architecture slice: the x86_64 slice has 4 KiB pages, the arm64 slice 16 KiB.
  - **Every IO buffer comes from IOUSBHost's `ioDataWithCapacity:`**, never the heap or the stack. That
    covers isochronous data, interrupt IN and OUT, and control requests. Apple recommends it: kernel
    memory the controller uses without bouncing.
    - Allocate each buffer on the interface it's used with, and release it with that interface's
      pipes: capture and playback per stream, HID for the connection.
      `sixtyflash`'s buffers go with the updater's interface. <!-- per-device: the flasher -->
    - A buffer the IO thread reads is released only once that thread is out of it (`cap_release`
      waits for the early reader).
    - `make check-kernel-buffers` fails if `plugin/` or `tools/firmware/` makes an `NSMutableData`
      itself.
    - Read and write it only through `iobuf_map`'s mapping (`plugin/engine/io-buffer.inc.m`), never
      its `bytes` or `mutableBytes`: on macOS 12 to 14 those point at nothing once the box has gone,
      and touching them crashes the driver. Undo it with `iobuf_unmap` once nobody can be using it.
<!-- per-device { -->
- **MIDIServer runs MIDI driver plug-ins in its own sandbox.** Reading the HAL's devices from there works
  [measured: a probe plug-in, no mixer], and so do custom properties and notifications from there [measured: #8,
  SYS-01]. The MIDI driver reaches the HAL through one file, `midi/transport_hal.c`, so a fallback can replace it.
- **The mixer's MIDI comes by push**: the engine calls `PropertiesChanged` for `'sixq'` as reports arrive,
  from a queue of its own, never the USB queue or the IO thread. A poll would add its period to every fader
  move.
<!-- } -->

## Coding standards

**Structure**
- Group code by subsystem with a prefix: `clk_` (timeline clock), `cap_` (capture), `dp_` (playback deep
  schedule), `usb_`, `hid_`, `dbg_`. Globals start with `g_`.
  These and the function names stay the SL 4's, so a diff against `SL4Device.m` shows only what the <!-- per-device: the engine's source -->
  hardware needs. <!-- per-device: the engine's source -->
- Name protocol values: `SIXTY_CMD_*`, `HID_REPORT_LEN` and friends, each with a comment <!-- per-device: the code prefix -->
  giving the request and reply layout. No bare command numbers in code.
<!-- per-device { -->
- **Every per-model fact lives in `plugin/SixtyModels.h`.** Clients read channel counts and names from the
  table or from the device, never from a constant of their own.
<!-- } -->
- Debug-only code goes behind `ENGINE_DEBUG` (`DBG_LOG`, `DBG_DO`, the `dbg_` block). The release build must
  stay quiet: log connect, disconnect, stream start and stop,
  retries, refusals and errors, nothing per-cycle. The release build refuses debug commands (`0xF0` and above).
- Code that is replaced is removed from the tip in its own commit, so it stays findable in history. Don't
  leave dead paths or switches for old behaviour in the tip.
- Shared helpers live in one place (`SixtyPassthrough`, `tools/latency/common.h`); don't copy them. <!-- per-device: the passthrough -->
- **When you see multiple variations on one idea:** assess whether the differences are essential or just drift, present
  the findings, ask for the common code path for the idea to be implemented, and hook in the essential differences.
- **Work toward the best available firmware:** "Build the drivers and control panels to work toward the best
  available firmware. The desired action is not to accommodate firmware bugs in older firmware, but rather to push
  the user to update the firmware to the best available. That's why the control panels highlight when you are not
  using the best available firmware, and present you with the upgrade option." (Ben)

**Comments**
- Describe what the code does now and why. No code archaeology: not "the original code used…", "used to",
  "an early version…". Where a contrast helps, use a neutral cross-reference
  ("c.f. the SL 4, which has a rate switch"). <!-- per-device: another box's example -->
  Commit messages are where the history goes.
- Write for a first-time reader who wasn't part of the debugging: no "your box", no references to our own
  failed experiments, standard terms ("bootloader mode", "EP1 interrupt").
- In any function that reads as a procedure, put a one-line comment before each step saying what the next
  lines do. Lookup tables (the property switch statements) get one separator per section, not per case.
<!-- per-device { -->
- Facts about the mixers carry their evidence: [read] with the binary and address, or [inferred].
<!-- } -->
- Keep comments and docs true when the code changes; a stale comment is a bug.
- **Everything has a reason you can explain**: every setting, idiom, constant and configuration line. If you
  don't know why something is there, find out (Apple's headers and docs, a measurement, the bug catalogue, the
  git log) before adding, copying or keeping it, and write the reason down. "Another driver has it" explains a
  copy, not the thing.
- **Before you remove or change a guard, a delay or a correction, find out why it's there**: its bug catalogue
  entry and the commit that added it. It may be the fix for an older bug.

<!-- per-device { -->
**Names**
- Identifiers use `SIXTY_`, `kSixtyProp…`, `'six?'` where the SL 4 uses `SL4_`, `kSL4Prop…`, `'sl4?'`; the
  full map is in `docs/UPSTREAM.md`. The model table's struct and array have the four drivers' names, `RaneModel`
  and `kRaneModels` (`plugin/RaneModel.h`).
- Rane's names stay where Serato or users see them: the framework paths and prefixes, the stub kext paths, and
  the audio and MIDI device names.
- Nothing shipped, printed or shown names the SL 4 except as a cross-reference.

<!-- } -->
**Docs**
- `docs/SIXTY-AUDIO-ENGINE.md` is the design record. A fix to the audio engine, connect/status handling or <!-- per-device: engine doc -->
  the client interfaces adds an entry to its bug catalogue (symptom → cause → fix → test).
- When moving content between documents, move it verbatim and check nothing was lost.
- **Every .md file must read well as plain text,** as people open them in a text editor too: lines wrapped, links as
  `[text][name]` with the addresses at the end of the file, no raw HTML in the text, and a table only where its
  cells are short, except the question tables in `docs/OPEN-QUESTIONS.md`, and `docs/UPSTREAM.md` in the
  Sixty-series driver. The per-device comments and the CHANGELOG's one-line entries stay as they are. It applies to
  text as it's written or changed: don't reformat a doc only for this.
- A reference to another file, in a doc or a comment, names the file and a marker in it that a search finds (a
  heading, a bug catalogue entry, a function or key name, a quoted string), never a line number, which goes
  stale. Commit messages and pull request descriptions keep theirs. `make package` checks it (check 17).
- Each CHANGELOG entry is one line, never hard-wrapped, including one ported from another driver;
  sub-bullets are one line each too. `grep -n '^  [^ -]' CHANGELOG.md` must print nothing.
- **No testing status outside the to-test list.** Don't write how far something has been tested, or that it
  hasn't been, in READMEs, main docs, this file, source comments, installer texts, the test kit, test
  instructions, tools' output or the Control Panels. What still needs a test on hardware is one line in
  `docs/TO-TEST.md`, under its device. Such lines go stale fast, and read as low confidence in work we're
  confident in. `docs/PHRASES.md` retires the usual phrasings, and `make package` checks them (check 15).
- **Evidence tags are for developers.** `[read]`, `[measured]` and `[inferred]` stay in technical docs where no
  test has confirmed a fact. They never go in end-user text: README.md, installer
  pages, kit prompts, the Control Panels (check 18). State the advice plainly there.
- **Apps show the device, not the project.** The Control Panels and tools show the box's state and settings;
  what has been tested where belongs in the docs.
- **Change wording only where it matters to a reader:** it's wrong, misleading, missing, or tells owners
  different things. Not case, spacing or a synonym ("CD/PHONO" against "CD / Phono"). Immaterial edits cost
  review time and bring nothing.
- **Wording follows the box.** "Both decks" on the SL 2, "every deck" on the others; aligned texts may differ
  there.
- **Name a macOS version by name and number in anything owners read** (READMEs, the installer, the test kit, the
  Control Panels, testing guides, posts): "macOS Golden Gate (27)", never a bare "macOS 27". Developer docs and
  comments may use the number alone. For one newer than you know, ask.
- **Settings locations read the same on every macOS:** "System Settings → Sound" ("Ajustes del Sistema →
  Sonido"); the Control Panel's link is "Sound Settings". Never special-case older macOS: "Preferences" and
  "Settings" mean the same, and nobody is confused.
- **Delete a doc once its job is done**, such as a past release's notes or a finished plan, rather than keep it
  beside the CHANGELOG and `docs/RELEASING.md`. A stale doc misleads by being there.
- **Every code block names its type, and the right one** (`bash` for commands, `text` for output).
- **A fact a maintainer gives with its source goes in with that source.** Don't drop it as unverified.

**Tools**
- Test scripts print a clear PASS or FAIL. Match log lines on text that can't also appear in a counter
  line.
- Tools that only read the box go through the driver's passthrough, so they work while the driver runs.

## Rules shared by the four drivers

1. **No past values in docs either, not only in comments.** Don't write "was 8 ms" or "before X" in docs.
   State the current value and why. History belongs only where a document's purpose is history: the engine
   doc's results table and bug catalogue, commit messages, PR bodies.
2. **Mark every fact as read, measured or inferred.** Read means taken from code, firmware or Rane's
   binaries. Measured means tested on a box; name which box configuration and build.
3. **Results name the test configuration, not the box.** Give firmware, USB port, rate, Mac and build. Leave
   out the condition or history of a particular unit (damage, teardown, why a port wasn't used).
4. **Serato after 2.5.5 is not supported for DVS:** that's the official stance. Don't claim or list Serato 4.x/5.x
   support or testing. Client testing is "Serato DJ Pro 2.5.5, which loads the model's Api framework" (the Sixty-Four: "which connects to it over MIDI"). <!-- per-device: the Api framework -->
5. **Don't cite related projects the repo doesn't link to,** such as another platform's driver, in docs,
   comments, commits or PRs. Never name a private project, or say what it does. A change one asked for is
   "reported by a client".
6. **Draft PRs, which the maintainer marks ready.** Stacked PRs are numbered higher than the PRs they depend on.
   Before the first push of each batch of work to a PR, check it's still a draft (`gh pr view <n> --json isDraft`):
   the maintainer may have marked it ready or be about to merge it, so say so before pushing to one that isn't.
7. **Before editing a PR description, fetch the live body and edit that.** Maintainers add screenshots on
   GitHub. Bodies edited on the web come back with CRLF line endings, so keep them, and diff to check that
   only your lines changed.
8. **A branch starts from an up-to-date main.**
9. **Prose spells the model with a space: "SL 2", "SL 3", "SL 4".** Identifiers keep `SL2`, `SL3`, `SL4`.
10. **Static analysis comes before asking for physical tests:** code, firmware, Rane's binaries. Ask for a
    tester's time only for what can't be settled that way.
11. **A driver behaviour change needs the analysis first:** recoverability, which stage causes the problem,
    what the official driver does, platform guidance, what the firmware intends.
12. **Tests with physical steps run in the person's own Terminal,** from one message with every command in
    order. The run asks for its own setup and for administrator approval once.
13. **Know what a command does to other audio devices before running it.**
    - `tools/install-sixty.sh`, `make install`, `restart-audio.sh` and the package restart `coreaudiod`, which <!-- per-device: the install script -->
      stops every audio device on the Mac.
    - The package and `tools/install-sixty.sh --midi` restart MIDIServer, which stops MIDI in every app. <!-- per-device: MIDIServer -->
    - `dptest.sh` (and so `make hwtest ARGS="--loopback"`) loads every CPU core for about 30 s.
    - hwtest's physical steps include sleeping the Mac.
    - `make lifecycle` asks for each attached box's USB cable to be unplugged and plugged in again while streams run, and
      its listen step restarts `coreaudiod` (`restart-audio.sh`, with administrator approval).

## Commits and pull requests

`CONTRIBUTING.md`, sections 8 and 9. Also:

- **A change does what it's for, and nothing else.** A performance fix doesn't change how something looks or
  behaves; a request to move a section doesn't restyle it. Ask before any visible change nobody asked for.
- **A change to a process updates `CONTRIBUTING.md` or `docs/RELEASING.md` in the same commit.** This file and
  private notes don't count: contributors read the human docs.
<!-- per-device { -->
- **Maintainers: a port lands with its adaptation**, in one commit (`docs/MAINTAINING.md`, section 5), never as a
  step that still names the source driver. `docs/UPSTREAM.md` records the file. Each push leaves `main` finished and
  coherent.
<!-- } -->

## Testing

How to install a build, read the driver's log and run a validation pass: `CONTRIBUTING.md`, sections 3, 4
and 6.

Write test results as N PASS, M FAIL (and SKIP if any), per build where there are two; never x/y unless it means x of
y passed.

Which tests each kind of change needs:

- Every hardware test (`hwtest`, the latency tools, a validation run) follows the design goals in
  `docs/TEST-DESIGN.md`, the same in all four drivers: one command in one window, automatic parts first,
  physical steps last with no separate gate, prompts that lead with the instruction, SKIP for a step nobody
  does, and one summary to paste.
- Build both `make plugin` and `make plugin DEBUG=1`; build every tool you touched.
<!-- per-device { -->
- **Without a mixer**, every change can still be built and checked: `make plugin` and `make plugin DEBUG=1`
  (each runs `check-txlists`), `make api midi panel dump flash controlpanel latency apitest`, the host-side
  tests, `make hosttests` (the Makefile's `hosttests` target names each), which `make package` runs first, and
  `make package` (which runs `tools/check-package.sh`). Build every slice: arm64 and x86_64, with no warnings.
- Flasher changes: `make flashargstest` (sixtyflash's argument rules, on a build that stops after parsing
  them: it reads no image and touches no device, so it's safe with a mixer attached), and `make flashstandintest`
  (every way out of sixtyflash on a stand-in mixer; it runs the writing paths, so it refuses while a Rane device is
  attached).
- **With no mixer, run the driver and its clients against the simulated mixer** (`docs/SIMULATOR.md`):
  `make package-sim` builds the debug run-through package, with `sixtysim`, marked "DEBUG / SIMULATOR BUILD: not
  for testers"; installing it needs the same care as any install. Never publish it or give it to a tester, and
  never take anything it shows for a mixer's behaviour. A fact the simulator uses changes in
  `tools/sim/simdata.json`, with its evidence tag.
- `make hwtest` runs the hardware tests in one go; read `tools/latency/README.md` for the setup. With no mixer
  it runs only the checks that need none and stops.
- `make validate` (`CONTRIBUTING.md`, section 6; the SL drivers' script, with the Sixty's device block) is not
  the testers' route (the test kit is), it doesn't check an install and uninstall on a Mac with no mixer (`make
  runthrough` does), and it doesn't run against the simulated mixer (hwtest refuses it).
- Audio changes: the loopback through the mixer (USB out to a channel, the channel to the record bus, the
  record bus back to USB in: `tools/latency/README.md`; measured on a Sixty-Four, [inferred] on the others). Then
  `tools/latency/dptest.sh` and `tools/latency/restartcheck.sh`, both PASS, and `rtlat` if latency could have
  changed. Use the debug hooks (`sixtydbg stall`, `sixtydbg errpkts`) to reproduce stalls and errors instead
  of waiting for them.
- Connect and status changes: unplug and replug while idle and while streaming; check Audio MIDI Setup,
  `sixtypanel` and the Sixty Control Panel.
- MIDI changes: `make miditest midipushtest`; on a mixer, the MIDI device in Audio MIDI Setup and a MIDI
  monitor, moving the mixer's controls.
- Client changes: `sixtyapitest 61|62|68` (both slices: `arch -x86_64` for the one Serato loads), and Serato DJ
  Pro 2.5.5 where possible, which loads the model's Api framework (or, for the Sixty-Four, connects over MIDI).
- **A step that needs a person, and its prompt, follow `docs/TEST-DESIGN.md`**: goals 2, 3 and 7 for the person's time,
  5 and 6 for the prompt. `make hwtest` and the test kit work this way (`docs/COMMUNITY-TESTING.md`,
  section 8). Beyond those goals, here:
  - The first physical step waits 900 s (`HWTEST_GATE_WAIT`, `SIXTYKIT_GATE_WAIT`), and a typed answer waits without
    limit. An unplug or a replug is seen in the USB registry, without the driver, so only what the driver does with it
    can fail.
  - The printed text that names a control, switch or port comes from Rane's manuals, never from this project's own names
    or Serato's endpoint names (Ben, 2026-12-03): the test kit builds its prompts from the panel data in
    `tools/sim/simdata.json`, each label with its page, and a label no drawing shows is given as the manual names it,
    marked unconfirmed, "(labelled 'PHONES'?)", and the tester's reading of it is recorded (`docs/OPEN-QUESTIONS.md`,
    PANEL).
  - A prompt's two lines come from one printf, before the tool blocks on input or on a condition. `<id>` is the step's
    stable key (`[a-z0-9._-]+`). The instruction is in the tester's language (English or Spanish,
    `docs/LOCALISATION.md`), and as the second line is never translated, one pattern finds every prompt in any language.
    Nothing else starts a line with `>>>`.
  - `tools/check-package.sh` (check 11) checks hwtest's prompts, and `make kittest` the kit's, in every simulated
    model's run; each check is first seen to fail on broken copies.
<!-- } -->
- **Ask for a box run only when it proves something, and say what:** what changed since the last passing run,
  and what this run shows. Don't test again what a change can't affect, and don't test a build nobody is
  shipping. Go as far as you can without a box first; the maintainer runs one sitting across the devices.
- **Fit the check to the change.** Docs and comments only: no box run and no `make package`, just the package
  check, whose text checks guard them, on a package already built:
  `tools/check-package.sh build/RaneSixty-macOS-Universal.pkg`. <!-- per-device: the package -->
  With no package in `build/`, or after a change to `README.md`, which the download has a copy of, build one first
  with `Installer/build-pkg.sh`, which runs no tests. Code, scripts, the Makefile, installer texts: the builds and
  `make package` too, and a box run once per batch. Before a batch is marked ready, and at a release: everything.
- **Don't watch a run.** Once the person has the command, don't follow its output or logs or relay what
  happens; read the results once, when they say it's finished. Only where watching is what's being tested.
  Live relays cost tokens and attention and add nothing.
- **The run asks for its own setup.** If it needs a cable or a switch set, its opening prompt asks for it, so
  the message to the person is the command alone.
<!-- per-device { -->
- **A loopback run has nothing else on the mixer's audio:** no speakers, listening or timecode in its steps.
  Anything that needs listening is a separate run. The loopback is a route through the mixer, no cable: the
  leftmost channel plays USB 1-2 to the record bus, which comes back as `Record In L`.
<!-- } -->
- **Prompts don't explain what's obvious.** Name a labelled control as printed and stop: no location, no "the
  pair of sockets marked 1", nothing about what a step doesn't need. Say where only when the label is ambiguous.
  Don't add a line to guard against a one-off slip. Testers are DJs.
- **Detect a step rather than ask for Return** wherever the tool can see it happen: a switch report, a USB
  change, a MIDI message.
- **Testers never get Terminal commands.** What a report lacks is built into the kit, the diagnostic or the
  driver's log and released, and the tester runs the same steps again. Every path through the kit leaves one file
  to attach, and says so.
- **Checks of the box go in hwtest.** validate owns the builds, installs, Serato, the log check and the summary.
- **An unrecognised message from the box is a FAIL.** That's how we learn what we've missed.
- **Don't loosen a test to make it pass.** A known failure stays a FAIL, with its reason, until it's fixed.
- **Every automatic test has a time limit.** A hang is a FAIL with its reason, never a stalled run.
- **A stand-in run fakes every tool that reaches the system**, so nothing touches the real `coreaudiod` or a box:
  grep the scripts under test for absolute tool paths and point each at a stand-in.
- **Keep what's needed later out of temporary folders.** Run folders, test builds, restore packages and research
  (scripts, notes, listings, dead ends, how to reproduce) go in a lasting, git-ignored place, never `/tmp` or a
  session scratchpad: a kernel panic wipes them.
- **Report only what ran.** "Passes", "merges cleanly" and "tested" come from a check that completed and whose
  output you read. A refused, timed-out or unread check gives no result. A run whose output shows a FAIL hasn't
  passed.

## Working with the person you work for (AI agents)

- **Look before you ask.** Search the docs, the bug catalogues and the git log for an earlier answer; what
  another of the four drivers already does is an answer. Settled questions stay settled.
- **Ask questions that stand alone.** Say what it's about in plain words, the options, what each changes, what's
  lost without it, and what you recommend; never a bare label ("D5", "the plan's questions"). Keep one list of
  open questions, add to it, and don't ask again what's been answered.
- **Answer the question asked, first.** If you don't know, say so and find out. Reason it through before
  recommending, and don't press for a change you can't explain.
- **A yes covers the next steps to the same goal.** Ask again only when the next step is different in kind.
- **Bring only what the person must decide or do.** Otherwise one line; no running commentary, no re-summary.
- **Give links for review:** a draft PR, a comment or a file on GitHub, which reads on a phone.
- **Keep commands simple:** one plain command per call. Put multi-step work in a script file, so nobody is asked
  to approve a command they can't read.
- **Work in your own git worktree**, under `.claude/worktrees/`, never in the person's checkout. Remove it once
  its branch is merged and its results are kept.
- **Copying the SL 2's shared text into `AGENTS.md` or `CONTRIBUTING.md` needs no new yes; new wording does.**
