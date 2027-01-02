# Changelog

All notable changes to the Rane Sixty-series macOS driver are documented in this file.

## [Unreleased]

On any Mac, the driver keeps the mixer's input and output going through busy moments of up to about 250 ms, and apps no longer go silent when the mixer restarts while streaming; the Sixty Control Panel says when the Mac missed input from the mixer, and a double-click install ends with it open.

### Known gaps: read this first

**Not there, on purpose:**
- no volume control on the Mac: use the mixer's faders and master level;
- 48 kHz only.

**DVS needs Serato DJ Pro 2.5.5:** Serato DJ Pro 2.5.5 is the last official version to support the Sixty-One, Sixty-Two, Sixty-Four and Sixty-Eight.

**If Rane's original driver is installed, the installer removes it: this driver replaces it.** Uninstalling removes this one, and you can then put Rane's back if your Mac can run it.

### Added
- `make hwtest` and `make validate` say when macOS is about to ask about the microphone, which it takes the mixer's inputs for, and wait for the answer; if it's refused, they stop and say how to allow it.
- The test kit asks, once and optionally, where you heard about the project.
- The test kit names what you skipped at the end of a run, and the next run offers to do only that, in a zip of its own.
- The test kit reads the mixer's settings before each step that depends on them, and asks for any that is wrong, that one alone, until the mixer reports it right: before the loopback, the left channel's input selector and fader, its `FILTER`, the crossfader and the other faders; and the selectors, the fader and the USB aux's `LEVEL` where the later steps need them. A Sixty-Two's loopback had come back silent with the channel's fader down, and the kit hadn't said why (#12).
- The diagnostic gives the counts macOS keeps for each USB port between the Mac and the mixer (connections, failed enumerations, failed addresses and overcurrents), where macOS has them, and the test kit compares them at its start and end (USB-06): a poor cable, plug or port shows there.
- If the mixer was disconnected during the test kit when no step asked for it, the kit asks once, at the end, whether you unplugged it.
- `sixtyflash` and `sixtydump` answer `--version`, and `sixtydump --help` gives each option and the exit statuses, both without looking for a mixer; `sixtydump` names what is wrong with its arguments (an unknown option, or `--image` or `--save-table` without a file).
- `CREDITS.md` names the project's contributors and testers, the projects we learned from, and related projects. The README links to it, the installer's last page thanks them by name, and the test report forms say that whoever sends one is added unless they'd rather not be.
- The Sixty Control Panel's About box shows the app's version and links to the project's page on GitHub.
- The Sixty Control Panel says when the Mac missed input from the mixer, how often since it was connected and when last, with what to try. A longer input safety offset doesn't help there, so it isn't counted as late input. `sixtypanel status` shows it ("Input Missed"), the status carries it (`in_lost`, `in_lost_at`), and the test kit records it for its 30 s glitch test (LAT-02).
- `sixtypanel stream [seconds] [pair]`, as the SL drivers' panels have it: it plays silence, or a quiet tone (440 Hz, -30 dBFS) on one USB playback pair (1 is channels 1-2), and prints each input pair's peak every second by the model's names for them ("   1 s  inputs (dBFS):  Deck 1 In -20.0  ...  Record In silent"); it stops and says so if the mixer goes away (exit status 3). `sixtypanel --help` gives it and the exit statuses.

### Changed
- The Control Panel is more compact, has the same layout on every version of macOS, and fits on a 13-inch MacBook Air's screen. It shows the USB ports as Port A and Port B.
- Input that goes wrong is counted by its cause, at most once a second each: late (it came after it was needed), missed (the Mac didn't collect it) or damaged on the way (a poor cable, plug, port or hub). The Sixty Control Panel's "Input dropped out" is now "Input late", `sixtypanel status` says "Input Late" in place of "Input Dropouts", and missed or damaged input no longer adds to it, so no warning hides another. The driver logs any damaged packets when a stream stops. The test kit's results give `input_late` in place of `input_dropouts`.
- The Sixty Control Panel says when input from the mixer was damaged on the way, how often since it was connected and when last, with what to try. `sixtypanel status` shows it ("Input Damaged"), the status carries it (`in_damaged`, `in_damaged_at`), and the test kit's results give it for the glitch test (`input_damaged`).
- The Sixty Control Panel gives each warning in one short line, with a button that opens what it means and what to do about it over the window, which no longer grows with it.
- `sixtypanel` checks the whole command line before it looks for a mixer, as the SL drivers' panels do: wrong usage exits 2 with or without a mixer attached (`status` or `channels` with a word after them, a `midi` setting it doesn't know, `--version` with anything after it), and `sixtypanel safety` takes 0.5 to 20 ms, as the driver does, giving the usage for any other value.
- The instructions and the testing status no longer list firmware updates among what the driver leaves out on purpose.
- The Sixty Control Panel shows its USB ports only on a mixer with two: the Sixty-One's view no longer has a row for its one port.
- A double-click install ends with the Sixty Control Panel open (`Install.command`, or the package opened in Installer); an install from the command line, or a managed one, opens nothing.
- The download's instructions are the project's own README.md, English and then Spanish, in place of README.txt and Español/LEEME.txt: one text to read and to keep right. Its lines are wrapped and its links' addresses are at the end, so it reads well as plain text too.
- The driver reads the mixer's replies and reports by the rules the four Rane drivers share: a report of the mixer's own is told from a late reply by Rane's vendor ID or a zero tag, so one with a zero tag is now logged once as a report of a type the driver doesn't know.
- What the driver reads from a mixer it has just opened (version, USB link, serial, USB ports, reports) is one shared code path with the SL 2, SL 3 and SL 4 drivers; its log line for a mixer on a full-speed USB link names the model, not "The mixer".
- Install.command, Uninstall.command and Control-Panel.command are one template shared by the four Rane drivers: each reads the driver's names from tools/device.sh, now beside it in the download, and keeps only what is the Sixty-series' own in its device block. Install lists the Control Panel app and the Terminal tools it installed.
- The package's install scripts and Distribution.xml are shared by the four Rane drivers, with the names from tools/device.sh; the package installs and removes the same files as before, and now clears the quarantine flag on the empty kexts too.
- Diagnostic-Capture opens a Finder window with its file selected, as the test kit does with its zip, not the file in TextEdit; it no longer says to read the file before attaching it; it, the test kit and the instructions say to run one of the two, not both, as the kit's zip has the diagnostic in it.
- The README advises users of older USB 2 Macs: heavy background work can cause brief input dropouts, so close other apps while playing.
- The instructions in the download, the installer's pages and Install.command say it is a test build and how to help, without a count of the mixers it has been tested on or a list of what has never been tried, which go out of date.
- The instructions, the installer, the test kit, the issue forms and the tools no longer say what hasn't been tested yet, and the user texts give no evidence tags or where a measurement was made; docs/TO-TEST.md lists what's left to test, by model.
- The credits in the download, the installer's pages, the commands and the README name both authors of the SL drivers this one is built on, pepelee and Ben XO, with Instagram @benxo beside @pepeleedj.
- When a USB device is removed, the driver tells whether it was the mixer it has open by the device's registry entry ID, as the SL 3 driver does, rather than by asking for the open device under the driver's lock: a removal is no longer held up while the HAL is using the mixer (bug catalogue entry 29).
- The Api frameworks (SixtyOneApi, SixtyTwoApi, SIXTY-EIGHTApi) no longer poll the driver every 15 ms: they learn of the mixer arriving and going from macOS's USB notifications, as Rane's did, and of its reports, its connection and its MIDI settings from the driver, which now says when they change. Serato and other clients hear "unplugged" only when the mixer is, not when the driver reopens it, coreaudiod restarts or one read fails, and a command at connect that gets no reply is asked again (bug catalogue entry 47).
- The diagnostic and the test kit run from the download (its tools/kit folder, which Diagnostic-Capture.command and Test-Kit.command run them from), as the SL drivers' do: the package installs only the sixtypanel and sixtydump tools, and an install or an uninstall removes a sixtydiag or sixtykit an earlier package left in /usr/local/bin. Keep the download, to run them.
- The diagnostic is the SL drivers' diagnostic with the Sixty-series' own sections: its report gains `--since TIME` (the logs from then, not the last 24 hours), the macOS build and sixtypanel's version, and keeps more of the driver's log (its last 3000 lines); it still says to drag the file into your GitHub issue, and Diagnostic-Capture.command opens the Finder window on it.
- The Sixty Control Panel shows firmware older than the newest Rane released and the newest version as two pieces of text, with a wider gap between them, as the SL drivers' panels do.
- The Sixty Control Panel's link to Audio MIDI Setup is in the Outputs section's note, as in the SL drivers' panels, in place of an Open button in the Audio section, and it finds the app wherever macOS keeps it.
- The Sixty Control Panel's level meters use the SL drivers' panels' scale, from -64 dB to 0 dB on their volume slider's curve, not even steps of dB from -60 dB: quiet signals take less of a meter (-40 dB 14%, -20 dB 47%), yellow starts two-thirds along (-12 dB) and red at 91% (-3 dB).
- The Sixty Control Panel's notice for a mixer the driver has no device for says to unplug it and plug it in again, as the SL drivers' panels do, no longer "or switch it off and on".
- The Sixty Control Panel is the panel the SL drivers share, with the Sixty-series' own MIDI section: its simulated-mixer banner names the model ("SIMULATED SIXTY-FOUR", or "SIMULATED SIXTY-FOUR: REPLAY") and no tool; with no mixer it says "No Sixty connected", and with no driver "Sixty driver not loaded" ("The Sixty-Two is connected, …" where one is on USB); the Audio section lists Channels after the latencies; the MIDI section is always there, its note ending "Which signal each input carries is chosen on the mixer.", with one row, "Settings —", where the driver has no settings for the model; a mixer that has only just started in its firmware updater shows as not ready until the driver lists it; a MIDI setting changed in another app shows when the driver announces it.
- `Install.command` says which version it replaces and with which, and the installed version at the end, and says the installation failed if the driver on the Mac isn't the package's; the installer's log (`/var/log/install.log`) has the versions too.

### Fixed
- On macOS Monterey (12), Ventura (13) and Sonoma (14), the driver could crash if the mixer was unplugged or lost its connection while in use, and the sound stopped until macOS started the driver again. It no longer does (bug catalogue entry 55).
- On macOS 12 to 15, an app's audio could fail to start if the Mac was very busy at that moment. The driver now keeps trying for up to half a second (bug catalogue entry 57).
- On macOS 12 to 14, `sixtyflash` and `sixtydump` no longer crash if the mixer is unplugged while they have it open in its firmware updater. They end with an error, and `sixtyflash --update` says to run it again.
- With two mixers of different models attached to one Mac, unplugging the one in use could bring noise, or stop the Mac's audio for a moment, as the driver moved to the other one. The driver now waits half a second before it does (bug catalogue entry 56).
- After macOS's audio system restarted with the mixer attached, its faders, knobs and buttons could reach apps late and in clumps until it was replugged. They no longer do (bug catalogue entry 54).
- On a Mac with USB 2, a fault that could make playback go silent for a moment, just after it starts, is fixed (bug catalogue entry 53).
- `sixtypanel stream` gives CoreAudio's error when a stream can't start.
- The glitch test (`make hwtest`, `make validate`) fails when its tone doesn't come back at all; it passed on silence.
- The test kit asks about the main meter too when it asks where a tone shows, plays the USB insert's tone while it asks, and lets you put an answer right before the step ends (#13).
- The test kit no longer records an answer it doesn't have: the USB insert with neither an answer nor a signal, or full speed through a hub whose link stayed at high speed (#13).
- The test kit records the input the driver counted as late, missed or damaged before it asks you to unplug the mixer from a stream, apart from what the unplug made (#13).
- The test kit gets the mixer to follow Serato's BPM before it asks whether it does, by a `FLEXFX` button or, on the Sixty-Two and Sixty-Four, `TAP` and `BEAT`, and compares the BPM Serato shows with the one the mixer sends, recording both. It asked only whether the display followed, so a mixer still on its manual BPM looked like one that ignores Serato (#13).
- The test kit has macOS ask about the microphone in its first step and waits for your answer, where the first test that played audio could wait three minutes on it and fail (#13); a start that fails is tried again, with the reason in words.
- The test kit counts the answers about Serato's decks only if Serato had a stream on the mixer: without one, whatever played or followed wasn't through it.
- The diagnostic and the test kit say so when the driver is installed but macOS isn't running it; they, and the hardware tests' check that the driver survived, could take coreaudiod for the driver's process and find nothing wrong.
- The test kit makes its results zip when you end it early, with Ctrl-C or by closing its window, and can still be carried on later; it had left only an unzipped folder (#12). Ctrl-C a second time ends it at once, without the zip.
- The test kit always stops the log it streams when it ends; ended early, it had left `log stream` running on the Mac (#12).
- A control step of the test kit no longer ends because another fader or knob wobbled by itself: only a real move counts, and the results keep the wobble apart (`also_sent`) (#12).
- The test kit no longer counts its source questions (CH-03, CH-04, FMT-02) as answered when no source was playing: it asks once more, then skips them (#12).
- The test kit doesn't ask a Sixty-Two's owner to read the labels of its headphone jacks (`HEADPHONES`) and its fader switches (`REVERSE`): #12's tester read them, and the prompts now name them so.
- When a stream can't start because the playback or the capture interface's streaming setting is refused, the driver's log says which one and why; it said only "Failed to open Isoch pipes". Found by DJTTN (bug catalogue entry 49).
- A USB call refused while the driver opens the mixer now ends that try, with a line in the log, and the next try starts from scratch: the driver had carried on, and could take a mixer for connected that would never answer. Found by DJTTN, in a patch for the SL 4 driver (bug catalogue entry 48).
- The Sixty Control Panel says that the signal on each input is chosen on the mixer only on the Sixty-Two and Sixty-Four, whose menus choose it: on the Sixty-One and Sixty-Eight only Rane's own control panel sets it, and this driver has no such setting.
- `sixtypanel status` exits 1 when it can't read the driver's status, as its help says and the SL drivers' panels do; it had exited 0 after its error line.
- The Sixty Control Panel and `sixtypanel status` follow a computer that came to or went from the mixer's other USB port while the mixer wasn't sending its reports: the driver asks the mixer again a few seconds after connecting and after the Mac wakes; they had shown what the mixer said at connect until it was connected again (bug catalogue entry 46).
- With a mixer attached that the driver can't open (macOS refuses it, or another app holds it), the Api frameworks wait the 2 s for it once for each time it is plugged in, not on every call: a client such as Serato DJ Pro 2.5.5 had stalled 2 s a call (bug catalogue entry 45).
- The Api frameworks (SixtyOneApi, SixtyTwoApi, SIXTY-EIGHTApi) call none of a handle's callbacks once its close has returned: one closed while another handle's callback ran could still have had its own called after, which a client freeing what its callback uses on close (on quitting, say) would crash on (bug catalogue entry 44).
- A mixer that restarts is connected again even when a USB error closed its old device before that device was gone; it had stayed closed, its MIDI not taken, until an app started audio or sent it a command (bug catalogue entry 43).
- A mixer that restarts no longer has the driver's check a while after connecting, or after a wake, send commands to its old device in the moment before that device is gone, which delayed the new device's open by each command's timeout (bug catalogue entry 42).
- A command a client sends the mixer (`sixtyflash`'s version check as an update ends, say) in the moment before the driver has handled the mixer's arrival no longer opens the mixer early: that mixer had never been listed, nor any mixer after it until coreaudiod restarted (bug catalogue entry 40).
- A mixer of the model in use that is neither running its firmware nor in its firmware updater (another bcdDevice, or none readable) is now logged and left alone; it had been listed as a mixer that then failed to open ten times. An SL box or any other Rane device beside the mixer is left alone and not logged (bug catalogue entry 38).
- When macOS has refused the microphone to the app running the test kit (Terminal), the kit says so and how to allow it, and skips the steps that measure a recording, saying why, rather than recording silence as answers or failing the loopback set-up and asking to check it again.
- With one mixer in its firmware updater and another of the same model running its firmware attached, the status keeps saying boot mode after the second arrives, until the first is unplugged; it had said no (bug catalogue entry 37).
- After a replug, the driver no longer compares the input safety offset the Mac read for the previous connection with its choice for the new one, which could set the device up again for nothing when the mixer moved between a USB 2 and a USB 3 port (bug catalogue entry 36).
- A mixer that restarts while streaming (a power glitch, a firmware reset) no longer leaves its apps on a silent stream: the driver sets the device up again, so they start again on it; and the old device, still open as the new one arrives, is sent nothing meant for the new one (bug catalogue entry 35).
- The driver tells the Mac of the mixer's MIDI reports only while its device is listed, not as it arrives, while it is set up again or as it goes, when the Mac doesn't know the device and can log "the object is not valid" for it (bug catalogue entry 34).
- The mixer's device appears in the Mac's device list once the driver has opened the mixer (or tried for a second and failed), not before: the Mac no longer sets it up with the last connection's input safety offset when the first open is refused, and no longer sees the device before the mixer answers (bug catalogue entry 33).
- A stream can no longer start on a mixer that is being unplugged, or when none is attached: StartIO is refused, and the unplug marks the mixer gone under the driver's lock (bug catalogue entry 32).
- After a quick unplug and replug, the first connection's retries and settle check no longer run against the second, and a settle check no longer opens a mixer that isn't open (bug catalogue entry 31).
- An open of the mixer that failed part way (a buffer not allocated, after the pipes were open) is finished by the next one; it had been taken for open, and the mixer then answered no command until it was unplugged (bug catalogue entry 30).
- The Sixty Control Panel's level meters are green up to -12 dB, yellow up to -3 dB and red above, each part in its own colour, as in 0.1.x; in 0.2.0 the whole bar took the colour of its level.
- The test kit says how to skip each step that waits for something to change, such as connecting the mixer (x and Return), and, when it can't find a mixer, that it is taking the diagnostic instead, which takes up to about 2 minutes, where it was silent.
- On macOS 12, the Sixty Control Panel's meters line up in one column, as on macOS 13: each started where its channel's name ended.
- On a Mac with a USB 2 controller, the Sixty Control Panel warns when the input safety offset is under the driver's own (a setting kept from 0.1.x, say), and `sixtypanel status` marks an offset that is a setting and no longer says it allows for the missing early read when it doesn't (bug catalogue entry 27).
- On a Mac with a USB 2 controller, the driver keeps 256 ms of capture and playback queued, as on USB 3, so a busy moment up to about 250 ms no longer breaks the mixer's output there either (bug catalogue entry 23).
- On a Mac with a USB 2 controller, a stream's start no longer counts as late input: a start of an app's audio could add one, and the Sixty Control Panel then advised a longer input safety offset, which doesn't help (bug catalogue entry 51).
- On a Mac with a USB 2 controller, input is read as soon as macOS has each packet, not when it tells the driver, so a brief busy moment no longer makes a gap in it. On an SL 2, just having its control panel open made one about every 5.5 s (bug catalogue entry 52).
- Installing this version over a newer one installs it: the installer would report success and leave no driver on the Mac. 0.2.0 and earlier still do that, so to go back to one, run `Uninstall.command` first.
- What the download's commands and the test kit print fits a Terminal window of 80 columns, in English and Spanish: longer lines were cut in the middle of a word.
- On a Mac with a USB 2 controller, the driver no longer logs "Capture enqueue refused" as a stream stops: it was the stop's own abort, not a limit of the controller, and hwtest's restarts failed on it (bug catalogue entry 22).
- On a Mac with a USB 3 controller, a busy moment up to about 250 ms no longer breaks the mixer's output either: the driver keeps 256 ms of playback queued, not 128. On an SL 2, a longer one had left Serato in REL playing late for the rest of the set (bug catalogue entry 21).
- On a Mac with a USB 3 controller, a busy moment no longer loses the mixer's input ("N ms not captured"): the driver keeps 256 ms of capture requests queued, not 64, so a stall in the Mac's USB completions up to about 250 ms loses nothing (bug catalogue entry 20).
- The test kit's results say it isn't known whether a Sixty-Two is a Sixty-Two Z when the tester doesn't answer that question; they had given it as a plain Sixty-Two.
- The test kit says why a DJ changeover wasn't tested: no answer about the first Mac's track is no longer recorded as a track that wasn't heard, nor a "no" to the step, or no answer to it, as having no second Mac.
- The test kit's SL 4 run records "no answer" in its SAMPLE RATE step in Serato DJ Pro 2.5.5 when nobody says whether a track is playing, where it recorded "no track playing", and skips the Serato step when none of its questions is answered. The first was found and fixed by DJTTN in the SL 4's own kit.
- The test kit no longer stops with a crash where it can't open the file it keeps the driver's log in (or, for another Rane box, its panel's output): it goes on without it, as it does where the log stream can't start.
- The diagnostic no longer can say `coremidi_lists_rane_device: no` when CoreMIDI does list the mixer: under `set -o pipefail`, a `grep -q` that stopped at the line could make the test kit's `--probe`, still writing, fail the check.

### Changed and fixed, for people working on the driver
- `make hwtest ARGS="--loopback"`, and `make validate` before the round trip, ask for what the mixer reports wrong for the loopback (a fader, the selector, the crossfader or a filter), or for a loopback that gives no signal, before each group of loopback tests, and wait until it's right, instead of failing the tests. What the mixer reports comes from `sixtykit --check-loopback`.
- `make controlpaneltest` runs the Control Panel on a stand-in driver and mixer, as the SL drivers' panel test does: its own functions take the place of CoreAudio's and the USB registry's, so the app reads them through its own refresh and draws what it read. It also checks the notice the panel shows with no mixer (no driver, a mixer the driver doesn't list, one in its firmware updater) and that each model the driver lists is shown, with its MIDI settings.
- `make apicoretest` (in `make hosttests`) runs SixtyApi on the Api core test the SL 2 and SL 4 drivers share (`tools/test-api-core.inc.m`), for each model, against a stand-in for the driver and the mixer, with no CoreAudio linked: handles and their callbacks (counted from 1, as Rane's, and none given twice), the port status at connect and asked, reports to each handle, Rane's return codes, closing, the wait for a mixer the driver hasn't opened, and the 0x13 and 0x45 answers and refusals at connect.
- `sixtyflash` runs on the flasher flow it shares with the SL 4 driver (`tools/firmware/armflash.inc.m`, with `armflash.h`), with the Sixty-series mixers' words, model rows and passthrough in `sixtyflash.m`: the same actions, checks and update sequence; its `--help` is the shared text, lines under 110 columns, and says what `--check` asks a running mixer (0x01, 0x13, 0x45 and 0x0a); its answer for an image of the version the mixer runs ends on its verdict; and `make flashstandintest` also answers its question by typing, runs the recovery from an interrupted update, run by run, and checks that a mixer that comes back after 0x17 only under its alternate product ID, only as another model, or only under its old registry entry, isn't taken for the mixer in its updater.
- A mixer unplugged within the half second the driver takes to set its device up again no longer has the HAL told a second time that the device left, nor the log say "Device set up again" for it (bug catalogue entry 41).
- `make apisettest` runs SixtyTwoApi against a stand-in for the driver, as the SL 2's Api test does: nothing it does reaches the Mac's audio system (coreaudiod), so a mixer attached can't change its result, and the build doesn't link CoreAudio.
- `make faulttest` builds and runs its test twice, release and debug: the debug build also checks that `sixtydbg`'s capture depth, playback depth and playback reserve take effect from the next stream, and the release build that it refuses them.
- The latency tools: `sinetest` stops with "no sample rate" where it can't read the device's rate rather than assume 48 kHz, and Ctrl-C ends its run early with the results so far, marked "cut short"; `startcheck`'s output is line-buffered; `dptest.sh` takes the device, the log subsystem and its tag from `tools/device.sh`, and the loop's output from hwtest's device block; `channel_arg` is in `run.h`, the same in all four drivers.
- `make flashstandintest` runs every way out of `sixtyflash` on a build whose mixer is a stand-in, with made-up images and flash: each refusal, `--check`'s answers, `--backup-only`, `--leave-updater` and `--update`, what each sends to the mixer, in order, and each way an update can fail; it refuses while a Rane device is attached, and keeps what it prints in `build/flashstandintest-<date>-<time>.txt`.
- `make flashargstest` no longer runs `--check`'s answers on a stand-in mixer: `make flashstandintest` runs them, with every other way out of `sixtyflash`.
- `make hosttests`, and so `make package`, runs `make flashstandintest` too: with a Rane device attached, or the USB devices unread, it says it wasn't run and why (`not_run_here`, in `tools/firmware/rane-attached.sh`), and `check-package`'s last line names it, `check-package: PASS (not run: flashstandintest: ...)`, never a plain PASS; `make package-sim`, which runs no host tests, names none.
- Every compiler warning stops the build (`-Wall -Wextra -Werror`, unused parameters aside, as each is one a fixed signature gives, in the Makefile's every C and Objective-C build, the driver, its debug build, the Api frameworks, the MIDI driver, the tools, the kit, `sixtysim`, the latency tools, `sixtyapitest` and every host test; and in the flasher's argument and stand-in tests and the dump tool's argument test), and the Swift builds, the control panel's, its test's and the installer background's icon (`-warnings-as-errors`), so a warning can't pass unread behind a PASS line.
- The debug build logs each settle check after a connect or a wake ("<why>: settle check, connection <n>") and each HID command the mixer leaves without a reply within 150 ms ("HID command 0x<cmd>: no reply within 150 ms"), so a check at the mixer can count them; the release build logs neither.
- `sixtydbg fault` closes the mixer as after an exception in a USB call, the next use opening it again, and `sixtydbg relist` sets the driver's device up again, as a new input safety offset does (debug build only: commands `0xFA` and `0xFB`).
- The driver tells the HAL when its status (`'sixs'`) changes whether the mixer is open or in its firmware updater, as it tells it of new reports (`'sixq'`), so a client can listen instead of polling: `prop_notify`, which the four drivers share, takes over the MIDI push's notifications with the same queue of its own, one call per burst and the same latency (`make midipushtest`); `make faulttest` checks it.
- The driver's status (`'sixs'`) is the packet the four Rane drivers share, `RaneStatusPacket` (`plugin/RaneStatus.h`): its fields past the SL 2's block move to their shared places, with the shared layout's mark, the mixers' rate as `box_rate` and the USB registry entry ID of the mixer the driver has open (`dev_regid`); the channel counts leave it (clients take them from the model table). The driver, the Api frameworks, the MIDI driver, `sixtypanel`, the Sixty Control Panel and the test kit change together; the MIDI driver reads the model only from a status with the mark.
- The driver tells the HAL of a client's change to the MIDI settings (`'sixc'`) through `prop_notify`, as it tells of the report queue and the status: from a queue of its own, writes made before the HAL is told sharing one call, and none while the device is out of the HAL's list. A listener reads the settings' set counts to see each write.
- `make lifecycle` (`tools/lifecycle.sh`, shared by the four Rane drivers) runs, for the maintainers, what only someone at the mixer can test of its life on USB, for this checkout's mixer and each other checkout's box given, all attached at once: a cold plug with Audio MIDI Setup open, a restart idle and while streaming, a replug within 2 s, StartIO during an unplug, and a client that listens to the driver (`tools/latency/listencheck`) hearing each change. It counts each driver's devices by UID (`tools/latency/devlist`), names each mixer by its device and, on a mixer with two USB ports, the socket its cable goes back into; `make package` checks its prompts (check 11). It has never run on a mixer.
- `make lifecycletest` (in `make hosttests`; `tools/test-lifecycle.sh`, shared by the four Rane drivers) runs `tools/lifecycle.sh`'s whole run, every step, on stand-ins for the mixer, its driver and the person at it, with no mixer, nothing installed and coreaudiod left alone; `WITH="<checkout>..."` adds each other checkout's box at once. It prints each step's PASS, FAIL and SKIP counts and keeps lifecycle.sh's output in `build/`. With several boxes, `make lifecycle`'s plug prompts give each box's USB socket against that box ("(the Sixty-Four's to its USB A socket)"), not after all the cables; one box's prompt is unchanged.
- `make hwtesttest` (in `make hosttests`; `tools/test-hwtest.sh`, shared by the four Rane drivers but for its device block) runs `tools/hwtest.sh` itself, case by case, on stand-ins for the mixer, its driver, the latency tools and the person at it, with no mixer and nothing installed: a whole run, a release build's, nothing looped, nobody at the mixer, faults each test must catch, and the Sixty's own cases (no MIDI settings, a stuck clock setting, the firmware updater, the simulated mixer); about 2 minutes. `CASES="<case>..."` runs only those.
- `make controlpaneltest` runs the checks the four Rane drivers share from `tools/controlpanel/test-panel-core.swift` (shared whole) and the Sixty's own from `test-control-panel.swift`: the shared ones add the firmware update view, the simulator's banner and another model in place of the first; the meters' CPU check measures the whole window.
- Where something holds the Mac awake (a PreventSystemSleep assertion) that no program's assertion in `pmset -g assertions` names, hwtest's sleep test SKIP and validate's and validate-together's opening line say "something that pmset -g assertions doesn't name", where they had left the cause blank ("the Mac can't sleep: )").
- `make validate-together` tells a Rane box's audio device by its UID (`tools/latency/devlist`), not by the latency tools' name for it: a Sixty-series mixer as the Mac's sound output, its device named for the model, wasn't seen, so the spoken call would have gone to it.
- The status's `simulated` values are the four drivers' shared `RANE_SIMULATED` and `RANE_SIMULATED_REPLAY` (`plugin/RaneStatus.h`), and `plugin/SixtyStatus.h` is `plugin/SixtyMidiSettings.h`, holding only the MIDI settings (`'sixc'`).
- The driver's Info.plist (`plugin/Device-Info.plist`) and the Sixty Control Panel's (`tools/controlpanel/Info.plist`) are shared by the four Rane drivers but for their lines marked per-device: the binary, the bundle ID, the names, and the driver's factory UUID and function. The built and installed bundles' Info.plist are as before: the build stamps the version with `plutil`, which writes them without comments.
- The latency tools `rtlat`, `chtone`, `setrate` and `meters` are the ones the four Rane drivers share, and `chancheck` is built here too: `rtlat` and `chtone` stop with "no sample rate" where they can't read the device's rate rather than assume 48 kHz, and Ctrl-C ends their run early with the results so far; `meters` takes `[every]`, a line per that many seconds with its time, Ctrl-C ends it with what it read, and meter data of another length is an error, not silence; `setrate` asks for a rate the device lists (on a mixer, 48 kHz, which it is already at). `make hwtest`'s "loopback channels" (`chancheck`) stays SKIP, as the loop is taken as one channel.
- `make paneltest` also runs each of `sixtypanel`'s other commands, for every model, on the panel's own code with CoreAudio's and IOKit's calls replaced by a stand-in driver and mixer (`tools/test-panel-commands.m`, on the running and counting of cases the four Rane drivers share, `tools/test-panel-commands.inc.m`): each status line from the driver's status (the model, firmware, USB link, port, and the other port on a two-port model only, the MIDI settings the model offers, the simulated mixer's banner, the firmware updater), the model's channels, `midi` reading `'sixc'` and a set writing only the field named with the model's product ID, `safety` set when idle and refused while streaming, the paths with no mixer, no driver or no status and their exit statuses, and wrong usage exiting 2 before a mixer is looked for.
- `make paneltest` (in `make hosttests`) runs `sixtypanel stream` on the stream test the four Rane drivers share (`tools/test-panel-peaks.inc.m`), for every model, on the panel's own code with CoreAudio's calls replaced: a NaN at each frame of each input channel shows as its pair's NaN and only there, by the model's pair names, with the model picked from the driver's status.
- `make hwtest`'s "input peaks" runs on a Sixty-series mixer (`PANEL_STREAM=yes`): `sixtypanel stream 5 1` plays its quiet tone (-30 dBFS) on USB playback 1-2 (`Deck 1 Out`) for 5 s, and the tone must come back on `Record In` above -45 dBFS in every second after the first, with no NaN on any input. The hwtest the four Rane drivers share takes the input pair the loop comes back on (`LOOP_PAIR_IN`, set in the device block's `loop_describe`) apart from the pair it plays on, and where a driver turns the check off its SKIP says "PANEL_STREAM is no in this driver's device block". It has never run on a mixer.
- `make package`'s checks read each `grep`'s input to its end: under `set -o pipefail`, a `grep -q` that stopped at its first match could make the command feeding it fail, giving a false FAIL or hiding a hit.
- `make analyze` runs the Clang static analyzer over everything built from C and Objective-C, each with its build's flags, in each slice: the driver (release and debug), the MIDI driver, the Api frameworks, the tools, the latency tools, the kit, `sixtysim`, and the host tests that build the driver's, the Api frameworks', the MIDI driver's or a tool's own source (`faulttest`, release and debug, and the flasher's and the dump tool's argument builds among them); any finding fails it, and a false alarm is told so in the code with its reason. `make package` runs it (check-package, check 21). Its first findings are fixed: the test kit's crash where it couldn't open a background program's output file, and `sinetest` and `memload`, which now free their buffers and check their allocations.
- `tools/hwtest.sh`'s output volume test is a function of its own, `volume_check`, which sets no level where the loop's output is given by a channel's name (in the SL drivers it set the main volume there); it doesn't run here, where the mixers have no driver volume (`VOLUME=no`).
- hwtest's "fault hook: errored capture packets" accepts sent − captured within ±2 frames of the 2 the driver keeps in reserve, not of 0, so a good stream that ends at 3 no longer fails it.
- shellcheck finds nothing in any tracked shell script (a shell shebang or a `.sh` name, the sourced ones too), run as `shellcheck -x --source-path=SCRIPTDIR --source-path=. --source-path=tools` from the repository's top; `make package` runs it (check-package, check 22), and fails where shellcheck isn't installed (`brew install shellcheck`, in CONTRIBUTING.md's setup). Each finding meant is told so at its line, with its reason. The commands read Return with `read -r`; `A && B || C` used as if-then-else is an `if`; single values are quoted; `sec_of` passes one of tools/sections.sh's lists of section names to `sec_list`, the one place that splits them.
- The model table is on the struct the four Rane drivers share, `RaneModel` (`plugin/RaneModel.h`): `plugin/SixtyModels.h`'s rows are `kRaneModels`, each with its title and the facts every model has the same way (48 kHz, set by nothing; no thru; nothing more reported), and the driver's ID, UIDs, custom properties, vendor ID and rate are macros there, read by the driver; `make uidtest` (in `make hosttests`) checks each model's device and model UID against 0.2.0's, as users' settings are kept under them. The driver does the same as before.
- The driver's tools read the model table and the driver's facts from `plugin/SixtyModels.h`, their own copies gone: the Api frameworks (product ID, embedded firmware, device UID, vendor ID, properties), the passthrough, `sixtypanel` (which names a model by its row's title), `sixtydbg`, the MIDI driver, the test kit and `sixtysim`; `sixtyflash` checks its rows' names against the table's titles too. What each does is the same as before.
- The Sixty Control Panel takes each model's name from its row's title, and the driver's vendor ID and device UIDs from `plugin/SixtyModels.h`, not copies of its own; its window is the same as before.
- The Sixty Control Panel's notices with no mixer to show (no driver, no mixer, a mixer the driver doesn't list, one in its firmware updater) are drawn by the SL drivers' shared panel's Message view, which can also carry buttons and a narrower text; on screen only the title moves, by under a pixel.
- The Sixty Control Panel's source uses the SL drivers' shared panel's names (Driver, BoxModel, BoxState, PanelState.noBox) and helpers (property codes from one prefix, each CFData property read where it is used, rateName, windowVisible, a section's title init); it reads the mixer's reports only on a model with two USB ports, as the shared panel does. The window is the same.
- `make validate` and `make validate-together` take whether a box has a power supply step from `tools/facts.sh`'s `REPORTS_POWER`, `""` here as no Sixty-series mixer reports one, and validate-together each box's Serato DJ Pro step from its `validate.sh`'s device block, read as validate reads it, not from a search of the status tool's or validate's source; validate-together refuses a checkout with no `tools/facts.sh`.
- The stand-in mixer and driver `make hwtesttest` runs on are one file, `tools/standin-box.sh` (shared by the four Rane drivers), for the other tests that need one; its status tool gives a power supply's line only where the box reports one, its latency tools each run a stream as the real ones do, and a stream ends when the mixer leaves USB.
- `make togethertest WITH="<checkout>..."` (`tools/test-together.sh`, shared by the four Rane drivers; not in `make hosttests`, as it takes about 20 minutes) runs `make validate-together`'s whole run for this checkout's mixer and each other checkout's box, on stand-ins for the boxes, their drivers, the Mac and the person at them: validate-together, validate, hwtest and dptest themselves, with only the system log's path, Serato DJ Pro's folders and `device.sh`'s `DRIVER_PATH` pointed at the stand-in Mac, which it checks. Case by case (a whole run, nobody at the boxes, no steps there, a failing box, a failed install, a crash, a stuck install, a box not on USB, a skipped turn, the power supply's cases, the Mac's sound on a box, one section, all but one, ^C, no approval), it checks each box's verdict and what the run says, and from the Mac's events that nothing streams during an install, installs come one at a time, loaded tests and sleeps run alone, Serato DJ Pro runs with only its box on USB and there is one approval, dropped at the end, and from validate-together's own decisions that each turn goes to one box at a time; a case a box needs a power supply step or a Serato step for is a SKIP where there is none, with the reason, and the last line counts the PASSes, FAILs and SKIPs. CONTRIBUTING names it for changes to validate, validate-together, together.sh or hwtest. validate-together takes its wait for the boxes after an install from `TOGETHER_BACK_WAIT` (60 s by default).
- The Control Panel is `tools/controlpanel/RanePanel.swift`, the panel the four Rane drivers share whole, with the Sixty's part in `SixtyPanel.swift` (its four models from the driver's rows, its MIDI section on `'sixc'`) and its bridging header `SixtyPanel-Bridging.h`; `make controlpaneltest` also checks each model's meter count against the driver's, a model with more channels in place of one with fewer while the window is open and back, the MIDI section each model draws and its note, a setting's write and its refusal, and the re-read on the driver's notice of a change.
- The stand-in driver in `tools/standin-box.sh` (`make hwtesttest`, `make togethertest`) ends a stream it is told to stop under the stream's own name, whichever of its functions it is in when told; a stop that came while it was checking whether to go on ended the stream with no name, so `make togethertest` could find a stream still open at a sleep.
- `make controlpaneltest` also checks the Control Panel's BoxModel against what the driver says of the mixer (`tools/controlpanel/driver-facts.m`, built with the driver's source and run on the host, with the first model attached), `tools/device.sh` and the plug-in's Info.plist: the names, the device's UID, the custom properties' prefix, the vendor and product IDs, the decks, the meters, the rates, the app's name, the driver's path and the plug-in's bundle ID, so the panel's copies of the driver's names and IDs can't drift from them; a difference FAILs, showing it. `make analyze` covers the new file.
- The model rows (`RaneModel`, `plugin/RaneModel.h`, shared by the four Rane drivers) no longer have `thru_base` and `thru_stride`, as the shared Control Panel switches an SL box's decks through its driver's thru property, not a note of its own; `make controlpaneltest`'s facts check (`tools/controlpanel/driver-facts.m`) has no thru notes line, 13 facts, and the Sixty Control Panel's window is the same.
- The test tools and the download's diagnostic take the mixers' facts that the model table holds (their USB IDs, rate, decks and switches, and that none reports a power supply) from `tools/facts.sh`, which `make facts` writes from `plugin/SixtyModels.h`, instead of keeping copies in `tools/device.sh` and hwtest's device block; `make factstest` (first in `make hosttests`) fails where the committed file isn't what `make facts` writes, the download carries it beside `tools/device.sh`, and `make package` no longer compares `tools/device.sh`'s USB IDs with the table, nor its `REPORTS_POWER` with the rows (check 23).
- The test kit's tables for the SL 2 and SL 3 (`tools/kit/boxes/sl2.json`, `sl3.json`) list each box's alternate USB ID (`0x0014`, `0x0003`), as their drivers' model tables do, so the kit recognises either box at it.
- `make format` lays out the Swift, to the settings in `.swift-format`; the C and Objective-C are still laid out by hand.
- `make runthrough` takes the version it expects of the release package from `VERSION` in the environment, as `make validate` does, else from the file: a test package built with its own version (`make package VERSION=x.y.z`) failed its receipt and log checks.

## [0.2.0] — 2026-12-17

A test build: the driver should now play and record on macOS 12 to 15 and open the mixer on Intel Macs, as the SL drivers' 1.5.0 does, and the test kit can check a DJ changeover between two Macs.

### Known gaps: read this first

**This build's driver changes haven't been tried on a mixer.** They are the Rane SL 2 driver's, which its testers have used on macOS 12.7.6 and on Intel Macs; the mixers share its audio engine. One tester has used an earlier build, 0.1.1, with a Sixty-Four, where audio, MIDI and Serato DJ Pro 2.5.5 worked. Nobody has used any build with the other models yet, so on those it may not work at all.

**Never tried yet:**
- the Sixty-One, Sixty-Two and Sixty-Eight, on any Mac;
- any mixer on macOS 12 to 15, or on an Intel Mac;
- playing with timecode (DVS) in Serato DJ Pro 2.5.5, on any mixer;
- the Sixty-Two Z: it should look like a Sixty-Two to your Mac, but nobody has checked;
- a second computer on the mixer's other USB port at the same time.

**Not there, on purpose:**
- no volume control on the Mac: use the mixer's faders and master level;
- 48 kHz only;
- no firmware updates: keep the firmware your mixer has (the test kit records its version).

**Installing it removes Rane's own driver** for these mixers. Uninstalling removes this one, and you can then put Rane's back if your Mac can run it.

**If you try it:** plug in your mixer and run the test kit, `Test-Kit.command` (in Spanish, `Español/Pruebas.command`). It plays only quiet tones and never touches the mixer's firmware. Whatever happens, it leaves one file on your Desktop and its last lines name it, usually a zip with the diagnostic in it: attach it to a new issue for your mixer at <https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose>. `Uninstall.command` removes the driver.

### Added

- The test kit opens Serato DJ Pro 2.5.5 itself for its Serato steps, and asks you to open it only if macOS doesn't within a minute.
- **The test kit can check a DJ changeover on a Sixty-Two or Sixty-Four**, with a second Mac: an optional step near the end, with Serato DJ Pro 2.5.5 and this driver on both Macs.
- The driver logs a report from the mixer of a type it doesn't know, once each time the mixer connects. None has been seen. The test kit's results and the diagnostic have the driver's log, so one would show there. `make reporttest` tests it on a stand-in. Not tried on a mixer.
- On an older Mac whose USB controller is USB 2 only, the driver chooses a 6 ms input safety offset by itself, as it can't read the input early there. Every other Mac keeps 1.5 ms (bug catalogue entry 16).

### Fixed

- **The driver plays and records on macOS 12 to 15**, where every version so far gave no sound: those don't have the USB call its timing came from. On those it finds the start of each USB frame from an older call (bug catalogue entry 11). Nothing changes on macOS 26 and later.
- An unexpected failure in a USB call no longer leaves the driver stuck until the audio system restarts: it is logged, the mixer is closed, and the next use opens it again (bug catalogue entry 12).
- **The driver opens the mixer on Intel Macs**, where it looked for the mixer's older USB entry, which macOS doesn't let it open. `sixtypanel`, the Api frameworks and `sixtyflash` look for the same entry as the driver (bug catalogue entry 13).
- On macOS 12 the sound no longer has a gap about every 46 ms: the driver could give the audio system two times for the same moment (bug catalogue entry 14). Seen on an SL 2; nobody has used a mixer on macOS 12 yet.
- Playback no longer stays silent after the Mac's USB has been held up for more than about an eighth of a second, which could happen on any macOS as an app starts playing (bug catalogue entry 15). Seen on an SL 2, not on a mixer.
- On a Mac with a USB 2 controller, the driver's count of input dropouts no longer grows by one with every stream's start, which isn't late input (bug catalogue entry 18).
- The Sixty Control Panel marks the input safety offset the driver chose for this Mac as the default, 6 ms on an older Mac's USB 2 controller, from the moment the mixer connects. It marked 1.5 ms until a stream had run, and choosing that kept 1.5 ms.
- The Sixty Control Panel looks as it should on macOS 12: each section in its own box, the beat-clock settings as switches, and its Sound Settings link opens System Preferences' Sound pane there.
- The Sixty Control Panel's level meters update 20 times a second, each one colour for its level, and are drawn without the rest of the window: with its panel open, the SL 2's and its window took about three quarters of a core on an old Mac, enough to delay the input. The window is also drawn again only when something in it changes, a climbing count of input dropouts at most every 5 s.
- On a Mac with a USB 2 controller, the input safety offset the driver chooses (6 ms) is the one macOS uses, also when the audio system starts with the mixer already plugged in, after an install or a restart; it could keep 1.5 ms then (bug catalogue entry 19).
- The audio should no longer slip by one sample in a stream's first seconds when another Rane device streams on the same USB bus: two samples more in reserve, which adds 0.04 ms of output latency (bug catalogue entry 17). Seen on an SL 2; never tried on a mixer.
- `sixtyapitest`, which `make hwtest` runs, no longer sends an empty packet to a computer on the mixer's other USB port: Serato DJ Pro there would have taken it for another Serato starting a DJ changeover.
- **The diagnostic takes seconds, not minutes, on a Mac whose audio has restarted often.** It searched every program's log messages for the driver's sandbox refusals; it now asks only the two that write them. It also no longer includes a line from another program that macOS gave the same process number later, which it promises never to do.
- **A system log that can't be read no longer looks like one with nothing in it.** The test kit says that what it looks for there isn't known, and the diagnostic says why it couldn't read it. `restartcheck.sh` fails.

### Changed and fixed, for people working on the driver

- `make hwtest` and `make validate` take `--only-<section>` and `--no-<section>`, to run any part by itself (`docs/TEST-DESIGN.md`, "Sections"); `--serato` is gone. A plain PASS means everything ran: otherwise the last line names what didn't.
- A test that fails in `make hwtest` keeps its whole output in a file and names it. A glitch has the Mac's time, and the samples around it (`sinetest`, `dptest.sh`).
- `make hwtest`'s "sample rate" test fails when the rate can't be read: it passed. "stops under stress" now also fails if a stream doesn't record.
- `make validate` fails if a step that had to run didn't, or if the driver it checks can't be read (`tools/check-txlists.sh`); it could say "not run" and pass.
- `make validate-together`, for the maintainers, tests several drivers' boxes on one Mac in one sitting (`docs/MAINTAINING.md`).
- `docs/SIXTY-COMMANDS.md` says how two DJs share each mixer, and what Serato DJ Pro 2.5.5 sends for a changeover on the Sixty-Eight. From reading only.
- The simulated mixer carries packets between two computers, both ways (`sixtysim other-port packet`), and its Sixty-Eight says which computer has its controls by the real message.
- `make faulttest`: the driver against a stand-in mixer whose USB calls fail in the worst way, and its USB clock on macOS 12 to 15.
- The builds stop at a system call that Apple's headers mark as newer than macOS 12, or that hasn't been found on it (`tools/check-macos-calls.sh`, `tools/macos12-calls.txt`).
- `sixtyapitest` and the latency tools are built for Intel and Apple silicon from macOS 12, as the driver is, and checked for calls macOS 12 lacks, so `make hwtest`'s tools run on an Intel Mac or an older macOS.
- `make controlpaneltest`: what the Sixty Control Panel decides by itself, on its own source with no mixer.
- `make package` first runs `make hosttests`: every test that needs no mixer, so no package is built from a tree that fails one.
- The debug driver counts the playback packets that USB reports as failed, in its "DBG dp result" line. The release driver is unchanged.

## [0.1.4] — 2026-12-16

A test build: the test kit's checks are stricter, and the MIDI driver no longer logs a false warning. How the driver handles audio hasn't changed since 0.1.3.

### Known gaps: read this first

**This build's driver changes haven't been tried on a mixer.** One tester has used an earlier build, 0.1.1, with a Sixty-Four, where audio, MIDI and Serato DJ Pro 2.5.5 worked. Nobody has used any build with the other models yet, so on those it may not work at all.

**Never tried yet:**
- the Sixty-One, Sixty-Two and Sixty-Eight, on any Mac;
- playing with timecode (DVS) in Serato DJ Pro 2.5.5, on any mixer;
- the Sixty-Two Z: it should look like a Sixty-Two to your Mac, but nobody has checked;
- a second computer on the mixer's other USB port at the same time;
- Intel Macs, where it probably won't work yet: two people on Intel Macs report that our Rane SL 2 driver can't open the SL 2, and this driver finds the mixer the same way.

**Not there, on purpose:**
- no volume control on the Mac: use the mixer's faders and master level;
- 48 kHz only;
- no firmware updates: keep the firmware your mixer has (the test kit records its version).

**Installing it removes Rane's own driver** for these mixers. Uninstalling removes this one, and you can then put Rane's back if your Mac can run it.

**If you try it:** plug in your mixer and run the test kit, `Test-Kit.command` (in Spanish, `Español/Pruebas.command`). It plays only quiet tones and never touches the mixer's firmware. Whatever happens, it leaves one file on your Desktop and its last lines name it, usually a zip with the diagnostic in it: attach it to a new issue for your mixer at <https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose>. `Uninstall.command` removes the driver.

### Changed

- The Sixty Control Panel, `sixtypanel`, `sixtydump` and `Control-Panel.command` no longer say which mixers the driver has been tested on. `README.md` does.

### Fixed

- **The test kit no longer takes the mixer's beat clock for an answer.** A Sixty-Four sends a MIDI beat clock all the time, so the kit's MIDI checks (the state request, MIDI through CoreMIDI, after a replug, after a sleep, the Api frameworks) could pass with no real answer, and it counted the clock's reports as the answer's. They now need a message that isn't beat clock. The one tester's results were checked again: every request in them had a real answer.
- **The MIDI driver no longer warns in the log that its notifications may be lost when they aren't.** With a Sixty-Four's beat clock running, its safety check could find a report a few milliseconds before that report's own notification, and log it as lost. The warning was harmless. The test kit now reports that warning as a problem when it appears. Reproduced and fixed on a simulated mixer, not tried on a real one.
- **Two answers in the test kit's results are now really tested.** Whether the mixer's two USB ports are at different places on the Mac's USB was always `true`, without being compared, and whether the first reply after Serato's handshake request was the Sixty-Four's answer to it was always `false`. Don't use either from an earlier kit's results, #8's included (`docs/KIT-RESULTS.md`).

### Changed and fixed, for people working on the driver

- `chrec`, the recording tool in `tools/latency`, is the same file in all four Rane drivers. Ctrl-C now ends it early and keeps what it recorded, and it stops for a sample-rate change only if the rate really changed.
- The driver's `Info.plist` names the two USB user clients it opens (`AudioServerPlugIn_IOKitUserClients`), as the SL drivers' do and as Apple's `AudioServerPlugIn.h` asks of a driver that opens one, because the process that hosts it is sandboxed. macOS 27.2.1 doesn't enforce this (measured with the SL drivers), nor does macOS 26.3 (two other USB audio drivers work there without it); whether macOS 12 to 15 does isn't known, and nobody has reported a failure.
- The driver's names, its package's and the mixers' USB IDs are in one file, `tools/device.sh`, which the build, `make validate`, `make hwtest` and the install scripts read. `make package` checks it against the driver's own table of models, and its checks are now the same script in all four Rane drivers.
- `make validate`'s summary gives your home folder as `~`, so what you paste no longer shows your Mac's user name.
- `CONTRIBUTING.md` starts with how to test the driver and report a bug, asks contributors to change this repository only, and no longer asks them to sign commits. `AGENTS.md` says the driver has run on one Sixty-Four (#8).
- `sixtyflash --check`, which only reads, may run with a mixer attached. Every other action still runs only as a step in an approved run plan, and the test kit and the diagnostic never run it at all.
- `sixtyflash --check` says that `--update` would refuse an image that isn't Rane's known build, and why (exit status 1), with a mixer connected too; it said "would update". `make flashargstest` checks it with a stand-in mixer.
- `make runthrough` takes `--package FILE`, to test the committed package, the one a release ships, instead of building another.
- The maintainers' steps have a page of their own, `docs/MAINTAINING.md`, and there is a pull request template. A contributor changes this repository only: a changed file that the other Rane drivers use too is a `NOTE` from `make package`, which passes, and fails only in the maintainers' strict mode (`STRICT=1`).
- Each model's issue form takes `make validate`'s summary as well as the test kit's file, and the summary's lines about times say they are for the maintainers.
- The simulated Sixty-Four, in the debug driver and in the test kit's own simulation, sends the beat clock #8's did, an `F8` every 27 ms, so what a running clock does to the MIDI driver and the kit can be tested with no mixer.
- `docs/RELEASING.md`'s release notes block carries the last release's known gaps over until they are fixed: Intel Macs, for now.
- `tools/latency/README.md` says the loopback route through the mixer works on a Sixty-Four (#8), and what its round trip was; it is still inferred for the other models.
- What #8's Sixty-Four showed is now in the docs, for that model only: `docs/OPEN-QUESTIONS.md` marks each question its run answered or partly answered, `PLAN.md` ("Measured so far") has the results together, and the simulated mixer's facts (`tools/sim/simdata.json`) say what it did.
- The test kit no longer asks a Sixty-Four's tester to read the label by the headphone jacks: #8's tester did, and it is `PHONES`.
- `make package` (check-package, check 5) no longer fails on a single quote inside a `$(...)` in the word of a `${NAME:-word}` expansion, which macOS's bash reads right.
- `make package VERSION=x.y.z`, and `Installer/build-pkg.sh x.y.z` run by itself, give the control panel app that version too: it kept the `VERSION` file's. `make package` (check-package, check 2) also fails when the driver's, the MIDI driver's, an Api framework's, `sixtypanel`'s or the test kit's own binary has another version.

## [0.1.3] — 2026-12-15

A test build: two small fixes in the driver, a test kit and a diagnostic that find Serato DJ Pro 2.5.5 under any name, and clearer instructions.

### Known gaps: read this first

**This build's driver changes haven't been tried on a mixer.** One tester has used an earlier build, 0.1.1, with a Sixty-Four, where audio, MIDI and Serato DJ Pro 2.5.5 worked. Nobody has used any build with the other models yet, so on those it may not work at all.

**Never tried yet:**
- the Sixty-One, Sixty-Two and Sixty-Eight, on any Mac;
- playing with timecode (DVS) in Serato DJ Pro 2.5.5, on any mixer;
- the Sixty-Two Z: it should look like a Sixty-Two to your Mac, but nobody has checked;
- a second computer on the mixer's other USB port at the same time;
- Intel Macs.

**Not there, on purpose:**
- no volume control on the Mac: use the mixer's faders and master level;
- 48 kHz only;
- no firmware updates: keep the firmware your mixer has (the test kit records its version).

**Installing it removes Rane's own driver** for these mixers. Uninstalling removes this one, and you can then put Rane's back if your Mac can run it.

**If you try it:** plug in your mixer and run the test kit, `Test-Kit.command` (in Spanish, `Español/Pruebas.command`). It plays only quiet tones and never touches the mixer's firmware. Whatever happens, it leaves one file on your Desktop and its last lines name it, usually a zip with the diagnostic in it: attach it to a new issue for your mixer at <https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose>. `Uninstall.command` removes the driver.

### Changed

- **The installer's pages, the commands, the control panel, `sixtypanel`, `sixtydump`, the test kit and the issue forms say the driver has run on one Sixty-Four so far (#8)**, where they said it had never been tested on hardware; `sixtydump` says its updater mode has never been run.
- **Installing asks you to approve it when macOS asks (with your Mac's password or Touch ID)**, in the wording all four drivers share (`docs/PHRASES.md`), where the instructions and the commands said to type your Mac's password, which is wrong on a Mac set up to use Touch ID for administrator approval.
- **The test kit's times are measured, not estimated:** each step's time is what it took in #8's run on a Sixty-Four (18 minutes in all, the optional steps skipped), and the kit gives its time only on the model that was timed ("not yet timed on this model" on the others), with seconds under 2 min; the instructions, the commands and the release notes say "about 18 min on a Sixty-Four; not yet timed on the other models" (`docs/PHRASES.md`), where they said 40 to 50 minutes by model. The diagnostic no longer says it takes a few seconds.

### Fixed

- **When a stream stops,** the driver aborts its USB transfers a second time once its own work has finished, so a transfer queued in the moment the stream stopped is never left behind when the audio interfaces are released. Not tried on a mixer yet.
- **The MIDI device goes online only once the driver has the mixer open,** so an app that reads the driver's status when it appears finds which of the mixer's USB ports this Mac is on; when the first open was refused and retried, the port could read as not known. Not tried on a mixer yet.
- **The test kit and the diagnostic find Serato DJ Pro by its bundle ID, not by its name**, so a renamed copy of 2.5.5 (such as "_Serato DJ Pro 2.5.5.app") or one kept beside a later version is found: the kit's Serato step names the 2.5.5 copy to open and where it is, skips with the versions found when there is none, and skips its Serato questions when another version is opened; the diagnostic lists every copy with its version and path. They looked only at "/Applications/Serato DJ Pro.app".

### Added, for people working on the driver

- `tools/shared.txt` lists the files the four Rane drivers share (the shared texts and scripts, the Spanish wrappers, the language snippet, and validate's body outside its device block) with their md5s, and the names each device block must set; `make package` fails when one doesn't match (check-package's check 16).
- `CONTRIBUTING.md`: how to set up, build, install a development build, read the driver's log, test with and without a mixer (the simulated mixer and the test kit's simulation included), and send a pull request, shared with the other Rane drivers but for its per-device lines. `AGENTS.md` keeps the rules and what's known about the mixers, and points to it for how to commit, install and run a validation pass; `CLAUDE.md` imports both. The README points to it.
- Every test run records how long it took, for the times the texts give (`docs/PHRASES.md`, section 2): `make validate` writes `timings.txt` in its run folder (each phase, the steps at the mixer, the whole run) and ends its summary with them against its device block, with the lines to paste where a time is not yet timed or off by more than a quarter (the steps at the mixer timed from the first change made there, not from the first prompt, so the wait for someone to reach the mixer is in neither time and is shown apart); hwtest writes `hwtest-timings.txt` (each step, test and progress label, and the steps at the mixer), and its summary lists any test whose label says "(not yet timed)" with the seconds it took. `tools/timings.sh` reads a run folder, the Sixty-series kit's `results.json`, a tester's results or hwtest's timings and gives each time as the texts would, with its source, and what to change where a text's time is missing or off by more than a quarter. The test kit's `results.json` gains `run_seconds`, `at_box_seconds` (the whole run, and the steps for the tester from the first change they make to the end of the last), `at_box_prompt_seconds` and `at_box_wait_seconds` (when the first of those steps' prompts came, and the wait from it to that change), which its `summary.txt` gives as a `Time:` line. The diagnostic's report ends with its run time.
- `make package` (check-package, check 5) fails on a script with a single quote in the word of a `${NAME:-word}` expansion (any of `-`, `=`, `?` and `+`, with or without the colon) outside a double-quoted part of it: macOS's bash 3.2 reads it as an opening quote, and the script can still parse, as something else.
- `make package` (check-package, check 17) fails on a tracked text file that cites a source or doc file by line number (`file.m:<n>`, `#L<n>`, "line <n>" with a file name, "(:<n>)"), which goes stale; `docs/OPEN-QUESTIONS.md` cites each place by a heading, catalogue entry, function, name or quoted phrase.
- `tools/latency/bin/chrec <device> <seconds> -` only holds a stream open: it counts the frames and keeps none, so its memory stays the same however long it runs.

### Changed and fixed, for people working on the driver

- **`make validate` opens with the setup and when you're needed, and checks the setup before the long automatic part**, as in the SL drivers: what to set on the mixer (the leftmost channel from USB 1-2 to the record bus), in the shared prompt format, confirmed with ENTER, then administrator approval once; then a tone through the loop, read on the driver's meters, and what to change until there's a signal. When you're needed is not yet timed on this model. Its steps are lettered phases (`--- Phase M.`), each line with the time it started, and hwtest's are numbered steps on indented dividers (`  == Step N.`, each with the time it started; the steps at the mixer are step 4, which hwtest says at its start), so neither is taken for the other.
- **hwtest's 1000 status reads run after the last step at the mixer**, as in the SL drivers, not between the idle and the mid-stream replugs, where the person waited for them; hwtest says ">>> That's all the steps at the mixer." first, and the reads check the driver's host across both replugs.
- The version is kept only in `VERSION`: `make install` stamps it into the installed driver's Info.plist, as the package, `make midi` and the control panel build already do, so a release changes only `VERSION` and the CHANGELOG.
- **`make hwtest ARGS="--loopback"` checks the loopback's gain first** (a tone through the mixer, on the driver's meters: no signal, or a weak one, fails it), and `tools/hwtest.sh --check-setup` checks only the setup, which `make validate` runs before it installs anything, as in the SL drivers. A gain above the range, where the mixer has no switch to change, is accepted and said to be ("the setup is accepted: gain … above the expected …, with no switch to change"), not called right.
- **`make hwtest` is the shared script of the four Rane drivers** (`tools/hwtest.sh`'s body, the same in all four as `make validate`'s, with the Sixty's facts in its device block; `make package` checks it, check 16), not this driver's own copy. For a run on a mixer:
  - step 1 records the installed driver's transaction lists, checks that a capture stream delivers the model's 12 channels, and checks that the mixer runs the version of the installed firmware images (`sixtyflash --check`, which only reads the mixer; SKIP with no images installed, or a mixer newer than them);
  - while the mixer is unplugged in the idle replug, `sixtyflash --check` must find no mixer (only with no other Rane device on USB);
  - hwtest runs the stop stress (`stopstress.sh`) itself, in a debug build, and `make validate` no longer does;
  - a mixer in its firmware updater, or the debug driver's simulated mixer, stops it before any test (exit 2, not run), and the message names what was found;
  - it no longer checks the driver built here or the Api frameworks' exports (`make plugin` and `make api` do), and `make hwtest` builds `sixtydump` and `sixtyflash` instead;
  - the names of its results are the four drivers' shared list, `tools/hwtest-tests.txt`, which `make package` checks (check 11).
- `make validate`'s restore command, printed when a run fails, downloads the current release by its tag (`docs/RELEASING.md`, step 5, moves the tag with each release): it pointed at GitHub's `releases/latest`, which skips pre-releases, and every release is one, so it found no package.

## [0.1.2] — 2026-12-08

A test build, from the second test report (#8): 0.1.1 worked on a Sixty-Four, and this build fixes the test kit's one false failure there. The driver is unchanged.

### Known gaps: read this first

This is a test build. One tester has used it with a Sixty-Four, where audio, MIDI and Serato DJ Pro 2.5.5 worked. Nobody has used it with the other models yet, so on those it may not work at all.

**Never tried yet:**
- the Sixty-One, Sixty-Two and Sixty-Eight, on any Mac;
- playing with timecode (DVS) in Serato DJ Pro 2.5.5, on any mixer;
- the Sixty-Two Z: it should look like a Sixty-Two to your Mac, but nobody has checked;
- a second computer on the mixer's other USB port at the same time;
- Intel Macs.

**Not there, on purpose:**
- no volume control on the Mac: use the mixer's faders and master level;
- 48 kHz only;
- no firmware updates: keep the firmware your mixer has (the test kit records its version).

**Installing it removes Rane's own driver** for these mixers. Uninstalling removes this one, and you can then put Rane's back if your Mac can run it.

**If you try it:** plug in your mixer and run the test kit, `Test-Kit.command` (in Spanish, `Español/Pruebas.command`). It plays only quiet tones and never touches the mixer's firmware. Whatever happens, it leaves one file on your Desktop and its last lines name it, usually a zip with the diagnostic in it: attach it to a new issue for your mixer at <https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose>. `Uninstall.command` removes the driver.

### Added

- **Where the newest test build is:** `README.txt` and `Español/LEEME.txt` say it is always at the top of the project's Releases page; and older releases' pages now say they are out of date and point there.

### Changed

- **The issue forms' question on how the mixer is connected** says that a dock, or an adapter with more than one port, counts as a USB hub, and offers "Not sure"; the kit's file records the exact path either way (#8).
- **The instructions and the release notes say what has been tested:** the driver has run on one tester's Sixty-Four (#8); the Sixty-One, Sixty-Two and Sixty-Eight, and Intel Macs, have never been tried.

### Fixed

- **The test kit's check "a stream starts" failed when another app had played through the mixer shortly before:** the driver counts each stream's frames from 0 and keeps the last stream's counts after it stops, and the kit waited for the counts to pass the earlier ones. It now sees the reset as the new stream's start (#8).
- **The diagnostic didn't find the driver's host in the log on macOS 27.2.1**, which names the host's process `com.apple.audio.Core-Audio-Driver-Service.helper`, so its section on the host's errors, USB lines and sandbox refusals came out empty. It now matches that name (#8).

## [0.1.1] — 2026-12-07

A test build, from the first test report (#5): the driver now finds the mixer, which 0.1.0 never did, and the test kit always leaves one file to attach.

### Known gaps: read this first

This is a test build. 0.1.0 never found a mixer; this build fixes that, but nobody has used it with a Sixty-series mixer yet, so it may not work at all.

**Never tried yet:**
- any of the four mixers, on any Mac;
- Serato DJ Pro 2.5.5 finding your mixer, and playing with timecode (DVS);
- the Sixty-Four with Serato: part of how Serato checks it's talking to a Sixty-Four is our best guess;
- the Sixty-Two Z: it should look like a Sixty-Two to your Mac, but nobody has checked;
- a second computer on the mixer's other USB port at the same time;
- Intel Macs.

**Not there, on purpose:**
- no volume control on the Mac: use the mixer's faders and master level;
- 48 kHz only;
- no firmware updates: keep the firmware your mixer has (the test kit records its version).

**Installing it removes Rane's own driver** for these mixers. Uninstalling removes this one, and you can then put Rane's back if your Mac can run it.

**If you try it:** plug in your mixer and run the test kit, `Test-Kit.command` (in Spanish, `Español/Pruebas.command`). It plays only quiet tones and never touches the mixer's firmware. Whatever happens, it leaves one file on your Desktop and its last lines name it, usually a zip with the diagnostic in it: attach it to a new issue for your mixer at <https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose>. `Uninstall.command` removes the driver.

### Added

- **The test kit always leaves one file to attach, and says which:** with no mixer connected it asks for one and waits, rather than quitting; if the driver doesn't pick the mixer up within a minute, it runs the steps that don't need the driver and writes the zip with the diagnostic and the driver's log, saying what it found rather than "is the driver installed?"; after a safety stop it still writes the zip, and carries on from there when run again; with no mixer at all, it saves the diagnostic instead (#5).
- **The issue forms ask for one file:** the one the test kit's last lines name, its zip or the diagnostic it saved, now required; the separate diagnostic box is gone, and the kit question asks how the kit ended rather than whether it ran to the end (#5).
- **The diagnostic records more of what a report needs, without asking:** the USB path to the mixer (direct or through hubs, each hub by its vendor and product ID and speed, the location IDs, the Mac's USB controller), the mixer's USB device class, the process that hosts the driver, that process's errors, USB lines and sandbox refusals, and the driver's log for the last 24 hours rather than 30 minutes (#5).
- **The driver logs what it sees on USB as it starts:** each Rane USB device, with its product ID, bcdDevice and model, or that there is none, so a report shows whether the driver could see the mixer at all (#5).

### Fixed

- **The driver never found a mixer:** it searched the USB registry by Rane's vendor ID alone, which macOS's USB matching never matches without the product ID, so no Sixty-series mixer was ever seen, whatever the model, Mac or hub (#5). It now searches every USB device and picks the mixers out by vendor and product ID; the test kit's search had the same fault and the same fix. `make usbmatchtest` checks it against the Mac's own USB devices.

## [0.1.0] — 2026-12-04

The first version, a test build. It ports the Rane SL 4 driver ([pepeleedj/Rane-SL4-macOS-ARM-Driver](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver), at its 1.4.0 release, `v1.4.0`) to the Rane Sixty-One, Sixty-Two (and Sixty-Two Z), Sixty-Four and Sixty-Eight, which share its platform (`PLAN.md`, `docs/UPSTREAM.md`).

**Where its facts come from.** What it knows about the mixers comes from Rane's drivers, Api frameworks and firmware and from Serato DJ Pro 2.5.5, and is marked [read] or [inferred] in the docs; nothing is [measured] on a mixer. Every part has been built for arm64 and x86_64 and checked without one (the host-side tests, `make package`'s checks).

**You need:** a Mac on macOS 12 (Monterey) or later, Apple Silicon or Intel; the mixer and its USB cable; and Serato DJ Pro 2.5.5 if you want to test DVS (later versions don't support these mixers for DVS).

### Known gaps: read this first

This is a test build. Nobody has used it with a Sixty-series mixer yet, so it may not work at all.

**Never tried yet:**
- any of the four mixers, on any Mac;
- Serato DJ Pro 2.5.5 finding your mixer, and playing with timecode (DVS);
- the Sixty-Four with Serato: part of how Serato checks it's talking to a Sixty-Four is our best guess;
- the Sixty-Two Z: it should look like a Sixty-Two to your Mac, but nobody has checked;
- a second computer on the mixer's other USB port at the same time;
- Intel Macs.

**Not there, on purpose:**
- no volume control on the Mac: use the mixer's faders and master level;
- 48 kHz only;
- no firmware updates: keep the firmware your mixer has (the test kit records its version).

**Installing it removes Rane's own driver** for these mixers. Uninstalling removes this one, and you can then put Rane's back if your Mac can run it.

**If you try it:** plug in your mixer and run the test kit, `Test-Kit.command` (in Spanish, `Español/Pruebas.command`). It plays only quiet tones and never touches the mixer's firmware. It saves a zip on your Desktop, with the diagnostic in it: attach it to a new issue for your mixer at <https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose>. If something goes wrong, `Diagnostic-Capture.command` writes one file for a Bug report, and `Uninstall.command` removes the driver.

### Added
- **One CoreAudio driver for all four mixers** (`SixtyDevice.driver`): the SL 4 driver's low-latency engine (deep-scheduled late-write playback, early-read capture, the clock, hot-plug, the level meters, the HID passthrough, page-aligned transaction lists checked by `make check-txlists`), with a model table (`plugin/SixtyModels.h`) for what differs: the product IDs, 8 or 10 channels out and 12 in with Rane's device and channel names, 32-bit float samples, 48 kHz only, its own clock domain. No thru, and no driver-side volume: the mixers have their own faders and master level.
- **Playback that isn't audio is silenced:** a channel whose samples in an IO buffer include one that isn't finite or is beyond +24 dBFS is muted for that buffer before it reaches the mixer, and the driver logs one line at stream stop if any was (from the SL 4's 1.4.1). `make mixtest` checks it.
- **Every buffer handed to USB comes from IOUSBHost's `ioDataWithCapacity:`**, as Apple recommends, never the heap: capture's per stream, the HID interface's for the connection, and `sixtyflash`'s (from the SL 4's 1.4.1). `make check-kernel-buffers`, run by `make plugin`, fails on a heap IO buffer, as well as on a transaction list that could cross a page.
- **A CoreMIDI driver** (`SixtyMidiDriver.plugin`): each mixer's MIDI device with Rane's names, carried over HID as Rane's plug-ins do (Hidi), the MIDI channel and beat-clock settings applied per model, and the mixer's MIDI pushed from the driver as it arrives, not polled. Serato DJ Pro 2.5.5's handshake with the Sixty-Four passes through unchanged.
- **The Api frameworks Serato DJ Pro 2.5.5 loads**, from one source: `SixtyOneApi`, `SixtyTwoApi` and `SIXTY-EIGHTApi.framework`, exporting Rane's names (checked by `make api`), with the MIDI channel and beat-clock calls kept by the driver (`'sixc'`) for each model.
- **The installer package** (`make package`, checked by `tools/check-package.sh`): it removes Rane's own drivers for the four mixers, and installs the driver, the MIDI driver, the frameworks, the empty kexts Serato checks for, the Sixty Control Panel and the command-line tools. It restarts the Mac's audio, with AirPlay's helper, which can otherwise keep it busy and the Mac slow, so the driver loads without a restart. The download is one folder: the commands in English with `README.txt`, and their Spanish twins with `LEEME.txt` in `Español/`, each opening with what to know before you start, a quick start for testing with your mixer, and how to open a command macOS blocks (on macOS 15 and later, Privacy & Security's "Open Anyway"; `Install.command` then unblocks the rest of the folder); installer pages that say the driver is untested.
- **The Sixty Control Panel** (macOS 12+): the attached model, its firmware against Rane's last, the driver's version, the USB port (and whether a computer is on the other), latency and the input safety offset, level meters for the model's inputs and outputs, the MIDI channels (Sixty-One, Sixty-Eight) and beat clock (Sixty-Two, Sixty-Four), and a link to Audio MIDI Setup. Its icon, and the installer's background, are a plain mixer.
- **`sixtypanel`**: the same status, the model's channels, and the MIDI settings, in Terminal.
- **Firmware tools, in the source only** (`tools/firmware/`): not in the package or the download for the test builds, and never used on a mixer: the extractor (each model's image from a user's copy of Rane's 2.0.0b3 drivers), `sixtyflash` (Rane's update sequence and every safety check of the SL flashers; it acts only when told to by name, with exactly one action, `--update`, `--check`, `--backup-only` or `--leave-updater`, and with none prints its usage and touches nothing). `sixtydump` (read-only) is in the package.
- **Tests:** `make hwtest` (the hardware tests in one run; with no mixer it runs the checks that need none and stops; the steps at the mixer come last, with no list and no Enter gate: the first one's own wait is the gate, and one nobody does is SKIP, not FAIL; every prompt leads with its instruction, then its wait and step id (`docs/TEST-DESIGN.md`), none waiting less than 300 s; the summary gives each failure's reason, what wasn't tested and the test configuration; the driver's log streams to a file for the run), `tools/latency/` (round-trip latency and glitch tests, with the loopback through the mixer, [inferred]), `sixtyapitest`, and host-side tests that need no mixer (`make captest`, `sixctest`, `apisettest`, `miditest`, `midipushtest`).
- `make validate` (`tools/validate.sh`, shared with the SL drivers): a maintainer's whole validation pass with a mixer, in one terminal window with one sudo prompt. It captures the driver's log itself, installs the debug build and then the release package, runs hwtest and `stopstress.sh`, checks the installed package against its payload, ends with the steps at the mixer, and prints one summary to paste. Never run on a mixer.
- **Community testing** (`docs/COMMUNITY-TESTING.md`), never run on a mixer:
  - **the test kit**, `sixtykit`, run by double-clicking `Test-Kit.command`: in one run it checks the driver step by step and answers the open questions of `docs/OPEN-QUESTIONS.md` by ID, from no cables to Serato DJ Pro 2.5.5, and writes `rane-sixty-results-<model>-<date>.zip` on the Desktop (`docs/KIT-RESULTS.md`), with the diagnostic in it, so an issue needs only the zip. It sends the mixer only read-only queries and the MIDI Serato sends on connect, plays quiet tones, can skip any step and carry on after a stop, and keeps nothing private. It says first what to expect (its time, from its steps' estimates), what the tester will need and what to do, runs every automatic check, then the guided steps grouped by where the tester is (at the Mac, at the mixer, the physical steps), with no list and no gate: a group's first prompt is one, and if nobody comes the rest are skipped rather than failed. When it asks the tester to quit Serato DJ Pro, it checks that Serato has, and asks again while it still runs. Every prompt leads with its instruction, then its wait and step id (`docs/TEST-DESIGN.md`), nothing that needs the tester to move waits less than 300 s, every step ends with one result line, it ends with what to do now, and the driver's log streams to the results for the whole run;
  - **the diagnostic**, `sixtydiag`, run by double-clicking `Diagnostic-Capture.command`, also before installing: one text file with the Mac's, the driver's and the mixer's facts, the mixer's firmware first, and nothing private; the test kit's results record the firmware too, with its mode and Rane's last for the model;
  - an issue form per model on GitHub, and `tools/kit/ingest.py`, which shows maintainers a results zip by question;
  - how testers hear of new builds, in the instructions and the release notes: watching releases, or their feed; their own issue, where each fix is announced; and a pinned "Sixty testing: status" issue, one comment per release;
  - `make kit` and `make kittest`, which runs the kit and the diagnostic against a simulation of the mixer for every model, opening no device.
- **A simulated mixer, for developers only** (`docs/SIMULATOR.md`): a debug driver stands in for any model with no USB device, answering from one tagged facts file (`tools/sim/simdata.json`), so the driver and every client can be run with no mixer; `sixtysim` drives it. It is marked simulated everywhere (the device and MIDI names, the panels, the kit's results, which `ingest.py` refuses), comes only in the debug run-through package (`make package-sim`, "DEBUG / SIMULATOR BUILD: not for testers"), and `make package` checks none of it ships. `make sixstest` checks it with no coreaudiod. `sixtysim replay` plays a tester's results back as their mixer, marked SIMULATED REPLAY. `sixtysim script` runs a script of its commands with checks between them (`tools/sim/scripts/`), and `make simtest` runs every script with nothing installed.
- **Docs:** `PLAN.md`, `AGENTS.md`, `docs/SIXTY-AUDIO-ENGINE.md` (what the engine does differently from the SL 4's, and the bug catalogue), `docs/SIXTY-COMMANDS.md`, `docs/SIXTY-MIDI.md`, `docs/UPSTREAM.md`, `docs/RELEASING.md`, `docs/COMMUNITY-TESTING.md`, `docs/OPEN-QUESTIONS.md`, `docs/KIT-RESULTS.md`, `docs/SIMULATOR.md`.
