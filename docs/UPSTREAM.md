# Upstream: where this driver's code comes from

For the maintainers (`docs/MAINTAINING.md`, section 5): a contributor changes this repository only.

Most of this driver is ported from the Rane SL 4 driver,
[pepeleedj/Rane-SL4-macOS-ARM-Driver](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver), whose engine is
shared with the SL 2 and SL 3 drivers. This file records, for each ported file, the SL 4 file and commit it
came from, so that a fix can be carried across in either direction (`PLAN.md`, section 7).

## How a file is ported

1. Take the SL 4 file at the recorded commit, and apply the renames below. They change identifiers, names and
   paths only.
2. Commit that as the port, with nothing else in the commit.
3. Adapt the file to the Sixty-series mixers in later commits, one change each.

To bring a newer SL 4 fix across, apply the same renames to the SL 4 file before and after the fix, and apply
the difference here. A fix made here goes back to the SL 4 through the same table, read right to left.

### The renames

| SL 4 | Here |
|---|---|
| `SL4Device`, `SL4Status`, `SL4Passthrough`, `SL4Api` | `SixtyDevice`, `SixtyStatus`, `SixtyPassthrough`, `SixtyApi` |
| the control panel: its source, executable and app type `SL4ControlPanel…`, the app's name `SL 4 Control Panel`, and its driver namespace `SL4Driver` | `SixtyControlPanel…`, `Sixty Control Panel`, `SixtyDriver` |
| `SL4_` (macros, constants, the HAL entry points) | `SIXTY_` |
| `kSL4Prop…` | `kSixtyProp…` |
| HAL property codes `'sl4h'`, `'sl4i'`, `'sl4m'`, `'sl4q'`, `'sl4s'` | `'sixh'`, `'sixi'`, `'sixm'`, `'sixq'`, `'sixs'` |
| `find_sl4_service` | `find_sixty_service` |
| the passthrough's functions `sl4h_…` | `sixh_…`, after the property they use |
| log prefix `[SL4]`, and in the scripts' patterns `\[SL4\]` | `[SIXTY]`, `\[SIXTY\]` |
| `docs/SL4-…` | `docs/SIXTY-…` |
| tools `sl4flash`, `sl4panel`, `sl4dump`, `sl4dbg`, `sl4apitest`, `install-sl4.sh` | `sixtyflash`, `sixtypanel`, `sixtydump`, `sixtydbg`, `sixtyapitest`, `install-sixty.sh` |
| hwtest's log and recording, `sl4-hwtest-…` | `sixty-hwtest-…` |
| `SL4FLASH_NO_MAIN` | `SIXTYFLASH_NO_MAIN` |
| the firmware tools `extract-sl4-firmware.py`, `sl4-firmware-install.sh`, the extractor's folder `sl4-fw-out/`, and the table backups `sl4flash` writes, `sl4-table-backup-…` | `extract-sixty-firmware.py`, `sixty-firmware-install.sh`, `sixty-fw-out/`, `sixty-table-backup-…` |
| log subsystem and queue labels `com.rane.sl4…` | `com.rane.sixty…`, as the SL repos name theirs today |
| bundle IDs `io.github.pepeleedj.sl4…` | `io.github.ben-xo.sixty…`, on the GitHub account this repo lives on |
| installer organization `io.github.pepeleedj` | `io.github.ben-xo` |
| package ID `com.pepelee.ranesl4.driver` | `io.github.ben-xo.ranesixty.driver` |
| installer files `RaneSL4-…`, `Rane-SL4-Installer-…`, `Instalar-Rane-SL4.command`, `Desinstalar-Rane-SL4.command`, `Panel-Control-SL4.command` | `RaneSixty-…`, `Rane-Sixty-Installer-…`, then the download layout's names: `Install.command`, `Uninstall.command`, `Control-Panel.command`, with Spanish twins in `Español/` (`docs/LOCALISATION.md`) |

Rane's SL 4 names aren't renamed: its kext IDs, daemon labels, paths and file names stay in the port, and the
commits that adapt the file replace them with Rane's names for the Sixty-series mixers. Prose naming the SL 4
isn't renamed either: the commits that adapt a file make its comments describe the mixers, and keep the SL 4
only as a cross-reference ("c.f. the SL 4, which …").

## Ported files

| File here | SL 4 file | SL 4 commit | Changed in the port commit beyond the renames |
|---|---|---|---|
| `plugin/SixtyDevice.m` | `plugin/SL4Device.m` | `v1.4.0` (`e092e52`) | — |
| `plugin/SixtyStatus.h` | `plugin/SL4Status.h` | `v1.4.0` | — |
| `plugin/Device-Info.plist` | `plugin/Device-Info.plist` | `v1.4.0` | — (after it: its own CFPlugIn factory UUID) |
| `tools/check-txlists.sh` | `tools/check-txlists.sh` | `v1.4.0` | — |
| `tools/SixtyApi.m` | `tools/SL4Api.m` | `v1.4.0` | — |
| `tools/sixtyapitest.c` | `tools/sl4apitest.c` | `v1.4.0` | — |
| `Installer/package/scripts/preinstall` | same | `v1.4.0` | — |
| `Installer/package/scripts/postinstall` | same | `v1.4.0` | — |
| `Installer/package/Distribution.xml` | same | `v1.4.0` | — |
| `Installer/package/resources/{en,es}.lproj/{Welcome,Conclusion}.html` | same | `v1.4.0` | — |
| `Installer/Install.command` | `Installer/Instalar-Rane-SL4.command` | `v1.4.0` | — |
| `Installer/Uninstall.command` | `Installer/Desinstalar-Rane-SL4.command` | `v1.4.0` | — |
| `Installer/Control-Panel.command` | `Installer/Panel-Control-SL4.command` | `v1.4.0` | — |
| `Installer/Español/LEEME.txt` | `Installer/LEEME-INSTRUCCIONES.txt` | `v1.4.0` | — |
| `Installer/build-pkg.sh` | same | `v1.4.0` | — |
| `docs/RELEASING.md` | same | `v1.4.0` | — |
| `AGENTS.md`, `CLAUDE.md` | same | `v1.4.0` | — |
| `CHANGELOG.md` | same | `v1.4.0` | — (its entries are the SL 4's history: the commit after the port starts this repository's own, in the same form) |
| `tools/SixtyPassthrough.h`, `tools/SixtyPassthrough.m` | `tools/SL4Passthrough.h`, `tools/SL4Passthrough.m` | `v1.4.0` | — |
| `tools/sixtydump.m` | `tools/sl4dump.m` | `v1.4.0` | — |
| `tools/sixtypanel.m` | `tools/sl4panel.m` | `v1.4.0` | — |
| `tools/hwtest.sh` | `tools/hwtest.sh` | `v1.4.0` | — |
| `tools/install-sixty.sh` | `tools/install-sl4.sh` | `v1.4.0` | — |
| `tools/restart-audio.sh` | `tools/restart-audio.sh` | `v1.4.0` | — |
| `tools/latency/sixtydbg.c` | `tools/latency/sl4dbg.c` | `v1.4.0` | — |
| `tools/latency/`: `README.md`, `common.h`, `chrec.c`, `chtone.c`, `devprobe.c`, `meters.c`, `rtlat.c`, `setrate.c`, `sinetest.c`, `startcheck.c`, `dptest.sh`, `logq.sh`, `restartcheck.sh`, `envelope.py` | same | `v1.4.0` | — |
| `tools/firmware/sixtyflash.m` | `tools/firmware/sl4flash.m` | `v1.4.0` | — |
| `tools/firmware/extract-sixty-firmware.py` | `tools/firmware/extract-sl4-firmware.py` | `v1.4.0` | — |
| `tools/firmware/sixty-firmware-install.sh` | `tools/firmware/sl4-firmware-install.sh` | `v1.4.0` | — |
| `tools/firmware/README.md`, `tools/firmware/.gitignore` | same | `v1.4.0` | — |
| `tools/controlpanel/SixtyControlPanel.swift` | `tools/controlpanel/SL4ControlPanel.swift` | `v1.4.0` | — |
| `tools/controlpanel/Info.plist`, `build-app.sh`, `make-icon.swift` | same | `v1.4.0` | — |
| `Makefile` | `Makefile` | `v1.4.0` | the SL 4's targets, each with the file it builds: `plugin`, `check-txlists`, `install`, `api`, `panel`, `dump`, `flash`, `controlpanel`, `package`, `apitest`, `latency`, `hwtest`, `clean`. The rest are this repository's own |

Not ported, because the mixers don't have what they test:
- `tools/latency/volctl.c`, which sets the driver's output volume and mute: the driver has none (`PLAN.md`,
  decision 6);
- `tools/latency/ratetest.sh`, which times speech while someone flips the SL 4's 48/96 kHz switch: the mixers
  run at 48 kHz only.

Later SL 4 commits, ported on top of the table above:

| File here | SL 4 commit | What | Adapted to the mixers |
|---|---|---|---|
| `tools/hwtest.sh` | `9fc4aff`, `43677fc` | the steps at the box last, behind one gate (`phys.gate`: Enter or the ready file, `HWTEST_AT_BOX`, `HWTEST_GATE_WAIT`, default 900 s), skipped rather than failed if nobody comes; the whole list printed at the start and at the gate (`physical_plan`); every instruction from one helper, `act`, in the shared prompt format (`AGENTS.md`, "Testing"), with the same step ids; from `43677fc`, the gate through `ack_wait` (Enter or the ready file) and the mid-stream replug's recording lasting the prompt's wait plus 10 s | the mixers' steps (no rate switch: `phys.sleep`, `phys.replug.idle.*`, `phys.replug.stream.*`); the ready file `sixty-hwtest-ready`; no loopback cable to unplug, so the loopback's channel goes back to its usual input at the gate, with no step of its own; `HWTEST_WAIT` 300 s, not 120 s (review lens 36: no wait for a person under 300 s); `act` prints its hint line itself (an optional fourth argument, with a default), so every prompt has one; `tools/check-package.sh` check 11 checks the prompts |
| `plugin/SixtyMix.h`, `plugin/SixtyDevice.m`, `tools/tests/test-mix.c`, `Makefile` | `v1.4.1`: `625c48e` | in ProcessMix, a channel whose samples in the IO buffer include one not finite or beyond +24 dBFS is silenced for the buffer; one error line at stream stop if any was; `make mixtest` | the mixers take floats: `mix_to_mixer` clips and maps a NaN to silence, with no integer conversion (the SL 4's `mix_to_s32`); no volume, so the mute comes before the meters alone; the test covers 8 and 10 channels, built into `tools/tests` as the other host tests are |
| `plugin/SixtyDevice.m`, `tools/firmware/sixtyflash.m`, `tools/check-kernel-buffers.sh`, `Makefile`, `AGENTS.md` | `v1.4.1`, #8: `ef108c3`, `be9a05e`, `e6a7590`, `0614fd3`, `8aaec78`, `8aa1a39` | every IO buffer from IOUSBHost's `ioDataWithCapacity:`: capture's per stream (released once the early reader is out of them), the HID IN and OUT buffers for the connection, the flasher's; `make check-kernel-buffers`, run by `make plugin`; the `TxList` comment on Apple's KernelUserShared lists | names only (the capture buffers are `CAP_PKTS` x 336 bytes); `sixtydump` reads through `sixtyflash`'s buffers too |
| `plugin/SixtyDevice.m` ("Early read") | `v1.4.1`, #9: `34a2b65` | the SL 4 marks capture slots as the SL 2 does | nothing to port: `CAP_FILL_MARK`'s cross-reference names the SL 4 beside the SL 2 |
| `tools/latency/memload.c`, `tools/latency/dptest.sh`, `tools/hwtest.sh`, `Makefile`, `tools/latency/README.md` | `v1.4.1`, #4: `d4f8148`, `a015efe` (the SL 2's `53c79b2`, `8ad95b8`) | `dptest.sh`'s loaded run under `memload` (one thread per core copying over buffers far larger than the cache, capped at a quarter of memory and 8 GB) instead of `yes` on every core, with the GB/s it applied; the counter lines' log tag stripped by one pattern | `memload.c` as it is; the tag pattern also matches this driver's `[SIXTY]`, so the line reads the same in all four |
| `tools/sixtydump.m` | `v1.4.1`, #14: `eaf422b` | `sl4dump`'s advice names `sl4flash --update` | the same in `sixtydump`; the rest of #14 came here earlier from the SL 3's #31 |
| `tools/validate.sh`, `Makefile` | `release/1.4.2`: `ad1318b` | the shared body asks for the loopback before its one sudo prompt (`>>> Connect <LOOPBACK>.`, then `(then type your Mac's password below to start; validate.loopback)`), with `sudo -k` first; the run folder on its own line | the body byte for byte (everything outside the device block: md5 `51bbbabced77706d0f541c94143579a6`); the device block's `LOOPBACK` is the route through the mixer, not a cable: the leftmost channel to the record bus, its selector on USB 1-2, its fader up, every other channel down; the rest of the setup, and each model's positions, are in `tools/latency/README.md` |

Compared with `v1.4.1` and not ported:
- #13 (`837e0b2`, `ac5ccb2`): the SL 4 counts its capture's non-zero pad bytes and logs one line at stop. This
  driver's equivalent counts non-finite float samples (`d504aed`, `88f9ce7`), in the same line template; the
  pad byte doesn't exist in float samples, so this driver keeps its own.
- #12 (`a01cc9b`): hwtest and restartcheck watch the driver's host; here since the SL 3's #30, the same.
- #14's flasher change (`eaf422b`, `501119d`): here since the SL 3's #31; `sixtyflash` also keeps
  `--backup-only`, which the SL 4's has no counterpart for.
- #15, the thru wait (`0bcaa86`, `ea099a8`, `638836d`, `8ef8627`, `b377325`, `33a78a8`, `2013eb0`): all about
  thru, which the mixers don't have; `usb_open_hid`'s restructure goes with it.
- The rate gap (`a00e988`): the mixers run at 48 kHz only.
- #11 (`9fc4aff`, `4bd9677`, `43677fc`): superseded by the SL 2's `190876d` (below), ported here first.
- #10 (channel names in the SL 4's docs), `8476b5e` (the CHANGELOG's one-line rule, here already) and
  `fe4d43c` (PHONO/CD wording): nothing for the mixers.

From the SL 3 (pepeleedj/Rane-SL3-Macos-ARM-Driver), ported the same way:

| File here | SL 3 commit | What | Adapted to the mixers |
|---|---|---|---|
| `tools/latency/driver-host.sh` | PR #30: `27416de`, `13775e6` | the pid of the process CoreAudio runs a HAL driver in, "Core Audio Driver (<bundle>)", or coreaudiod on a macOS that runs no such processes | none: byte for byte (blob `26256a9`); the bundle is an argument |
| `tools/hwtest.sh`, `tools/latency/restartcheck.sh` | PR #30: `27416de`, `13775e6` | the survival checks watch the driver's own host (`DRIVER_BUNDLE`, `host_pid`; restartcheck's `SL_DRIVER_BUNDLE`), and hwtest says at the start which host it found | `SixtyDevice.driver`; the Sixty's mid-stream replug has no routing checks to keep beside the host's pid |
| `tools/kit/backend_real.m`, `tools/kit/backend_sim.m`, `tools/kit/steps.m` | PR #30: `27416de`, `13775e6` | the test kit's survival checks (the mid-stream replug, the model swap) watch the driver's host as `driver-host.sh` finds it, with coreaudiod's pid as well, and the results' config records the host found at the start (SYS-09) | the SL 3 has no test kit: `driverHost` in each backend, in Objective-C, since the kit ships without `driver-host.sh`; the exact name through `/usr/bin/pgrep`, since no unentitled process can read another user's process name (`proc_name` and `KERN_PROCARGS2` can't [measured: macOS 27.0.1]) |
| `tools/firmware/sixtyflash.m`, `tools/firmware/test-sixtyflash-args.sh`, `tools/firmware/README.md` | PR #31: `cabf1db`, `ec0add7` | the flasher acts only when told to by name: exactly one action (`--update`, `--check`/`--dry-run`, `--backup-only`); none, two or an unknown argument prints the usage and exits 2 before any image or device; `--force`/`--yes` only with an action that can change the box; an args-only build tests the parsing | `sixtyflash` also keeps `--leave-updater` as an action (with `--yes`); `--backup-only` opens the updater and reads the flash table only: this platform has no bootstrap stage, and a running mixer is refused because only 0x17, which changes the mixer, starts its updater |

From the SL 2 (pepeleedj/Rane-SL2-Macos-ARM-Driver), ported the same way:

| File here | SL 2 commit | What | Adapted to the mixers |
|---|---|---|---|
| `tools/hwtest.sh`, `tools/latency/restartcheck.sh`, `tools/latency/README.md` | PR #55: `190876d` | the suite's test design goals (`docs/TEST-DESIGN.md`): no step list and no Enter gate (the first step's own wait is the gate, nobody there skips every step at the box), no loopback unplug, prompts with the instruction first and `(waits up to <n> s for the change; <id>)` after, 300 s waits, SKIP rather than FAIL for a step nobody does with the unplug and replug seen in the USB registry, a summary with each failure's reason, what wasn't tested and the configuration; restartcheck "not run" (exit 2) with no device or driver host, and the rate it reads once | the first step at the mixer is the sleep (the mixers have no switch to flip), or the idle unplug when something prevents sleep; `on_usb` looks for the model's product ID with bcdDevice neither 0 nor the updater's; the mixers have no thru, so no loopback step to drop. Beyond it here: the driver's log streamed to a file for the run (goal 12), the latency tools stopping on a replug or rate change (goal 11), and the same approach in the test kit (`tools/kit`) |
| `tools/hwtest.sh`, `Makefile`, `tools/validate.sh` (its `TOOLS`) | PR #57: `072ad86` | after the idle replug, 1000 status reads through the driver, each answered, with the driver host kept; `HWTEST_UNPLUGGED_HOOK`, run while the box is unplugged there | the reads are `sixtydump`'s read-only queries (0x01, 0x13, 0x45, 0x0a), as the Sixty's `sixtypanel status` reads only the driver's cached status and sends the mixer nothing; so hwtest and `validate.sh` build `sixtydump`; the hook stays empty (`validate.sh`'s `UNPLUGGED_HOOK=""`) |
| `tools/latency/stopstress.sh` | PR #57: `8f664d8` | streams stopped, after a 20 ms stall from the debug hook, while the early capture read runs; the driver's host must survive them all | the device "mixer", `sixtydbg`, `SixtyDevice.driver`; one temporary file, not a folder. For `validate.sh`'s extra checks, when it is adopted here, and it exercises the capture buffers' release (`cap_release`, from the SL 4's #8) |
| `tools/validate.sh`, `Makefile` (`make validate`) | PR #57: `4c2122e`, `09f4990`, `267cf65` | a whole validation pass in one window with one sudo prompt (`docs/TEST-DESIGN.md`, goal 1a) | the body byte for byte (`267cf65`, which takes this repository's four: several USB IDs and an updater's bcdDevice, one rate, `RTLAT_ARGS` as an array, `SERATO=""`); the device block is the Sixty's: `USB_ID` for the four models, `USB_BOOT_BCD=39168`, `RATES="48000"`, the loopback channels by name, a pre-check that refuses the simulated mixer, `stopstress.sh` as its extra check, no Serato step (the body's check is about thru), and `RESTORE` pointing at the first release once there is one |
| `tools/validate.sh`, `Makefile` | PR #57: `5cca9d0`, `501df26`, `1940825`, `5ecc772` (head `4a3d8bd`) | a prologue with the setup and when you're needed (from a measured run, or not yet timed), confirmed with ENTER, then administrator approval once; a setup check: what the box reports, then a tone's level through the loop, from the driver's meters; each step's line with its start time | the body byte for byte (md5 `c73ba8306bd68026ed8e866f26e2dec7`; `501df26` is this repository's patch, for a loop between different channels and unequal channel counts); the device block: `LOOP_CH=1` and `LOOP_IN=11` (Deck 1 Out L to Record In L), a check for a signal only (`LOOP_GAIN_CD="-10 10"`, around #8's +1.7 dB, and no `LOUD_FIX`: the loop has no CD/PHONO switch), `setup_reported` empty (the mixers report nothing the loop depends on), and no times: no validate run on a mixer yet |
| `tools/hwtest.sh`, `tools/check-package.sh` (check 11) | PR #57: `b7c0353` | the 1000 status reads after the last step at the box, with ">>> That's all the steps at the box." before them (check 11 allows that one line, once); a step that doesn't happen makes them a SKIP with its reason | "the mixer" for "the box"; nobody at the mixer still skips them with every other step (`skip_rest`); the reads stay `sixtydump`'s, labelled "(not yet timed)"; the Sixty's hwtest gives no time for the steps at the mixer, so there is none to change |
| `tools/validate.sh`, `tools/hwtest.sh`, `tools/check-package.sh` (check 11) | PR #57: `c3c5f70` | validate's units are lettered phases (`--- Phase M. HH:MM:SS <name>`) and its group headings lose their numbers; hwtest's dividers are numbered steps, indented two spaces (`  == Step N. <name> (HH:MM:SS)`, `  == summary (...)`), and its header names the step with the steps at the box; check 11 checks the dividers | the body byte for byte (md5 `c991cc44f9ff34e032676098beb7754c`), the device block unchanged; hwtest's sections were numbered from 0 and had no times, so "without a mixer" is step 1, the steps at the mixer step 4, and every divider gains its time; the header's line is one, the same with and without the loopback ("not yet timed on this model"), so check 11 asks for one line naming step 4 and none naming another |
| `tools/validate.sh`, `tools/hwtest.sh`, `tools/latency/README.md` | PR #57: `041cf91` | hwtest owns the loopback's setup check: `loop_gain`, `gain_now`, `setup_reported`, `setup_now` and `check_setup` move from validate's body into hwtest, with a "loopback gain" test at the start of its loopback step and `--check-setup`, which validate's "setup checked" phase runs; the `--loopback` flag's variable is `WITH_LOOPBACK` | the body byte for byte (md5 `6df868b35e9676163aaaad53e9208217`); the device block keeps only `LOOPBACK` of the setup check's values, and its `TOOLS` gains `plugin`, since the Sixty's hwtest stops without the driver built here; hwtest keeps its `LOOP_OUT` and `LOOP_IN`, names on the device, and `loop_gain` reads the meters by their numbers (`chnum`), for a loop between different channels and unequal counts (Deck 1 Out L to Record In L); `setup_reported` is empty and `LOUD_FIX` too (the loop has no CD/PHONO switch); the gain range is the one measured in #8 with a wide margin; the SKIP's reason says "no stream" where the SL 2's says "muted" (the driver has no mute) |
| `tools/hwtest.sh` | PR #57: `30a43d7` | hwtest records its timings: `hwtest-timings.txt` beside its log, or `HWTEST_TIMINGS` (`hwtest_start`, `build`, `step`, `test`, `running`, `at_box_start`/`at_box_end` or `at_box_skipped`, `hwtest_end`), and its summary lists the tests whose label says "(not yet timed)" with the seconds measured | the helpers and the summary's list as they are; `step_mark` after each of the four dividers; the first prompt at the mixer is the sleep, or the idle unplug when something prevents sleep, so `at_box_mark start` comes before whichever is first; `at_box_skipped` at either place nobody comes; the timings file named after the driver log in the summary |
| `tools/timings.sh` | PR #57: `b39a65b`, with `536be28`'s, `4acfad2`'s and `fe683c2`'s, `58b3991`'s, `520bd73`'s, `0363806`'s and `acd333e`'s lines (md5 `a20dbb47`) | a run's times as the texts give them, with their source: a validate run folder, the kit's results, an hwtest timings file; `--about`, and `--compare` for validate's Timings block | none: byte for byte, shared by all four. `fe683c2` reads the Sixty kit's `results.json` (each step's seconds, `run_seconds`, `at_box_seconds`); its patterns for a validate run from before `timings.txt` look for "steps at the box", which no Sixty run has (no validate run on a mixer yet) |
| `tools/stoplog.sh` | PR #57: `e1a1255` | what each stream stop left behind, read from a driver's log: the rule `make validate`'s driver-log check and `tools/latency/restartcheck.sh` share (bug catalogue entry 6) | whole, byte for byte (`tools/shared.txt`) |
| `tools/validate.sh`, `tools/check-package.sh` (check 11) | PR #57: `2c9bd60`, `520bd73`, `f5bba3c`, `059cacb`, `e1a1255`, `62cd112`, `352cf25`, `acd333e`, `c17c7f7`, `f4cf66b`, `20fcc97` | validate records its timings: `timings.txt` in the run folder (each phase, the steps at the box from the release hwtest's timings, the Serato step, the whole run), hwtest's timings in the run folder under validate's label, and a Timings block at the end of its summary with the device-block lines to paste; `about_min` is `timings.sh --about` | the body byte for byte (md5 `fe4a41980609881b654d4d19b7eba54c`; `520bd73` carries hwtest's `at_box_prompt` into `timings.txt`; `f5bba3c` prints a hwtest detail holding a "|" whole; `059cacb` passes a stop whose late completion came within 30 ms; `e1a1255` moves that rule into `tools/stoplog.sh`; `62cd112` finds Serato DJ Pro by bundle ID, a step this device block leaves off with `SERATO` empty; `352cf25` checks the debug install by each slice's LC_UUID and an md5 of its `__TEXT` sections, which signing leaves as they are; `acd333e` records the wait when nobody came to the box, `at_box_nobody`, which `timings.sh` leaves out of the run's time; `c17c7f7` wraps a long detail onto indented lines instead of cutting it, with check 11's case for it, which here has no kit `record()` line, the Sixty's kit being C; `f4cf66b` drops the stray space in the Serato step's list of times, and `20fcc97` the one after the driver-log check's replug routing times), the device block unchanged: its three times are empty (not yet timed), so a run on a mixer prints all three lines to paste |
| `plugin/SixtyDevice.m`, `tools/latency/restartcheck.sh` | 1.4.5: `c379c30`, `37fd638` (the SL 3's `9824bd6`, `dc55eff`) | the stop aborts the pipes, waits for the USB queue and aborts them again, so no transfer queued in the moment the stream stopped is left when the endpoints are removed; a debug build counts transfers queued and not completed (`dbg_xf_queued`) and logs them after each abort; restartcheck fails if one is left after the second | none: the code and the check as they are; the release block keeps `cap_release` (from the SL 4's #8); the simulated mixer's stream stops without `usb_release_audio`; the bug catalogue's entry 5, with no design text here (the SL 4's engine doc holds the stop path) |
| `plugin/SixtyDevice.m`, `docs/SIXTY-AUDIO-ENGINE.md` | PR #57: `269d7c4`, with `0765c38`'s wording | the stop's diagnostics: every build logs an abort that returns NO (`usb_abort`); a debug build times the transfers still queued after the release (`dbg_drain_t0`, `dbg_xf_done`) or counts them at the next stream's start; no change to behaviour | the `SL2_` → `SIXTY_` names; the same counts (64 capture, 128 playback); the catalogue entry is 6, in this doc's paragraph form, citing entry 5 for the second abort and saying no Sixty-series mixer has run the test |
| `tools/install-sixty.sh`, `plugin/Device-Info.plist`, `tools/controlpanel/Info.plist`, `docs/RELEASING.md` | 1.4.5: `118b9b3` | `VERSION` the only version source: `make install` stamps it into the driver's Info.plist with `plutil`, as the package and `build-app.sh` do, and stops if it is missing; the repo's Info.plists hold `0.0.0`, with a comment naming what stamps them; RELEASING's step 2 edits only `VERSION` | `midi/Info.plist` too (`make midi` stamps it, and `install-sixty.sh --midi` installs the plug-in as `make midi` built it); RELEASING names the Api frameworks' `-current_version` and the MIDI plug-in |
| `tools/hwtest.sh`, `tools/hwtest-tests.txt`, `tools/shared.txt`, `tools/validate.sh`, `tools/check-package.sh` (check 11), `CONTRIBUTING.md`, `Makefile` | PR #58 and the device-block audit: `fc7d18f` to `ba53983` (body md5 `b81a5a7c`; validate's `45605a69`) | hwtest's body is shared by all four drivers, as validate's is, with the device's facts in its device block (`tools/shared.txt`'s keys); the record names the four share, `tools/hwtest-tests.txt`, checked by check 11; step 1 records the installed driver's transaction lists, checks the channels a capture stream delivers and that the box runs the flasher's firmware (its read-only `--check`); the flasher's check while the box is unplugged is body code; the stop stress, the setup check and the live reads run in hwtest | the device block is the Sixty's: the model read from the panel (its Api framework and arguments, the channels, `USB_ID`), the loopback through the mixer (out 1, in 11), `sixtyflash` comparing versions, the updater's bcdDevice, the simulated mixer and the updater as not testable, the live read `sixtydump`, the socket by the model's USB port, no thru, switches or volume, the MIDI settings as the device's tests and the settings a replug must keep; check 11 without the kit's parts, which `make kittest` checks; `make hwtest` builds `dump` and `flash`, not `plugin` and `api`, as the body no longer checks the driver built here or the Api frameworks' exports |
| `tools/latency/chrec.c`, `tools/latency/README.md` | PR #58: `6561b9b` | `chrec`'s `-` for the WAV: it holds a stream open, counting the frames and keeping none | A rate change doesn't stop it then, and a replug does: `stop_if_device_goes()` in `run.h`, the first half of `stop_if_device_changes()` (the SL 2's tools have neither) |
| `tools/hwtest.sh`, `tools/hwtest-tests.txt`, `tools/shared.txt` | PR #58: `97c8c0c`, `8abd2ab`, `8bc8faf`, `ab8aa88` (body md5 `937dd44d`) | hwtest's shared body: the thru-restart test waits for the previous test's restore; the capture packet sizes are judged by the net of the one-frame-off packets, in ppm; the thru test across a rate change also runs where the box sets the rate, over a stream `chrec` holds with `-`; "thru switching" waits for the previous stream's restore, and for every deck on thru, before it starts | The device block is unchanged: a mixer has no thru, so the thru tests are SKIP |
| `tools/check-package.sh` (check 5) | PR #58: `60c42b7` | the rule on a single quote in a `${NAME:-word}` expansion skips a `$(...)` in the word, which bash 3.2 reads right | As it is |
| `Installer/build-pkg.sh`, `tools/controlpanel/build-app.sh`, `tools/check-package.sh` (check 2), `docs/RELEASING.md` | PR #58: `08596a2` | a version passed to the package build reaches every part; check-package fails on a mix | `build-pkg.sh` already passed it to `make` here, so only the control panel app missed it. The SL 2's check 4 is part of check 2 here, which had the Info.plists; check 4 is the stub kexts |
| `docs/PHRASES.md`, `tools/shared.txt` | PR #58: `7ef7b65` | "Tested on ... so far" takes the number of boxes, as a word with the model's name | As it is; the texts here still say one Sixty-Four |
| `docs/MAINTAINING.md`, `.github/pull_request_template.md`, `docs/PHRASES.md`, `docs/LOCALISATION.md`, `tools/timings.sh`, `tools/shared.txt`, `tools/check-package.sh` (check 16), `docs/RELEASING.md`, the issue forms | PR #58: `153cec2`, `55467c1` | contributors change one repository: the maintainers' steps have their own page, a changed shared file is a NOTE for a contributor and fails in the strict mode, and validate's lines about times are for the maintainers; every code block has a type | validate's and hwtest's parts of it came with Round B (below). Each model's form takes the summary |
| `CONTRIBUTING.md`, `AGENTS.md`, `docs/TEST-DESIGN.md`, `tools/firmware/README.md`, `tools/firmware/rane-attached.sh` | PR #58: `8ec37dc` | the flasher's read-only `--check` may run with a box attached, and the rest only in an approved run plan; CONTRIBUTING is for anyone testing or fixing this driver, and asks them to change this repository only | The per-device lines; AGENTS.md's rules on porting and refactoring are in MAINTAINING, section 5; the kit and the diagnostic still never run the flasher; the full pass is said never to have run on a Sixty-series mixer |
| `tools/device.sh`, `tools/check-package.sh`, `tools/validate.sh`, `tools/hwtest.sh`, `tools/shared.txt`, `Installer/build-pkg.sh`, `Makefile`, `docs/RELEASING.md` | PR #58: `599f3ca`, `8d8a088`, `bb257bf`, `28a5585`, `ef16d41`, `61bc58e`, `b3b5b86` (Round B; body md5s: device `38724ebf`, check-package `11070745`, validate `ee893758`, hwtest `c9510d6d`) | the device's names, USB IDs and package are in one file, `tools/device.sh`, which every script reads; check-package is one body for all four drivers, with a device block; validate's summary gives the home folder as `~` | `device.sh`: `USB_ID` holds all four models' pairs, `USB_ID_ALL` adds the product IDs after `0x1a`, and `ZIP_FILE_SIM` is the Sixty's alone. check-package's device block has the simulator's checks, the Sixty's parts of check 6, and `check_facts`, which compares `device.sh` with `plugin/SixtyModels.h` and with `tools/sixtydiag.sh`. The download doesn't have `device.sh`: `sixtydiag` is also installed on its own, in `/usr/local/bin`, so it holds its facts itself, and the kit is C. `tools/install-sixty.sh` and `tools/runthrough.sh` read it |
| `plugin/Device-Info.plist` | PR #58: `b93e17c`, `455c965` | the bundle names the two USB user clients the driver opens (`AudioServerPlugIn_IOKitUserClients`), as Apple's `AudioServerPlugIn.h` asks of a driver that opens a custom one, and a comment beside the key says why. macOS 27.2.1 doesn't enforce it: the driver hosts aren't sandboxed [measured by the SL 3]; nor does macOS 26.3, where two other USB audio drivers work without it; whether macOS 12 to 15 does isn't known | "mixer" for "box". The MIDI driver needs nothing like it: it links CoreMIDI, CoreAudio and CoreFoundation only and opens no IOKit user client [read], and the key is for drivers coreaudiod loads, not MIDIServer |
| `tools/validate-together.sh`, `tools/together.sh`, `tools/sections.sh`, the bodies of `tools/validate.sh`, `tools/hwtest.sh` and `tools/check-package.sh`, `tools/check-txlists.sh`, `tools/hwtest-tests.txt`, `tools/latency/stopstress.sh`, `docs/TEST-DESIGN.md`, `docs/MAINTAINING.md`, `tools/shared.txt` | PR #58, merged (`88250a8`): `abf264a`, `7175008`, `e64adb3`, `4bd9d0f`, `0f1defe`, `6533090`, `ed8a54c`, `297e3a8`, `d4ec2fe`, `84d24db`, `8303f84`, `5607296`, `0d3c3e6` | several boxes tested at once; sections; a plain PASS only when everything ran; a step that had to run and didn't is a FAIL; a failed test keeps its output | the device blocks: the loop is inside the mixer, so `LOOP_CABLE` is "" and `LOOP_AT` the whole instruction; `LOOP_OUTS` and `LOOP_INS` are "", as there is no `chancheck.c` here; `usb_socket` prints nothing for the Sixty-One. `ratechange-thru.sh` isn't taken (no thru, one rate) |
| `plugin/SixtyDevice.m`, `tools/latency/sinetest.c`, `tools/latency/dptest.sh` | PR #58: `506b4f3`, `ed8a54c` | the debug driver counts the playback packets USB reports as failed; a glitch is given with the Mac's time and its samples | by hand: none but the names, the device lines and the log's tag |
| `tools/sixtydiag.sh` | the SL 2's `panel/external-power`: `60eba29` | refusals asked only of the kernel and sandboxd; a line kept only if it comes from a host or is a refusal naming one | only these two fixes: the SL 2's took its other parts from this file |
| `tools/latency/restartcheck.sh`, `tools/sixtydiag.sh`, `tools/kit/` | the SL 2's `fix/older-macos`: `9196099` | a system log that can't be read is said to be so, not taken for an empty one | by hand; its part in `tools/hwtest.sh`'s shared body came with the shared files of `74652a9` |
| `plugin/SixtyDevice.m`, `tools/tests/reporttest.m` | the SL 3's `933042b` (from the SL 2's `cb582fb`) | a report of a type the driver doesn't know is logged once a connection | told from a late reply by `1C C5 00`, as the SL 2's; the line says "The mixer sent"; unknown MIDI isn't logged |
| `tools/latency/chrec.c`, `tools/latency/run.h`, `tools/latency/common.h`, `tools/shared.txt`, `Makefile`, `tools/latency/README.md` | PR #58: `15edcdb` (md5s `8079de32`, `49019da6`) | `chrec.c` and `run.h` are the same in all four drivers: what stops a tool (a rate notification with the rate unchanged no longer does), `run_for()`, which lets Ctrl-C end a run early with its results, and `device_channels()` | `common.h` keeps `find()`, `find_mixer()`, `channel_arg()`, `same_but_lsb()` and `is_silence()`. Only `chrec` uses `run_for()` here; `rtlat`, `sinetest`, `startcheck`, `meters` and `chtone` take `run.h`'s stop alone, so a run of theirs stopped early still prints nothing, and `meters` has no `[every]` |
| `plugin/SixtyDevice.m`, `tools/latency/sixtydbg.c`, `tools/latency/README.md` | the SL 2's `fix/older-macos`: `98e0b06` | the USB clock from frame numbers on macOS 12 to 15 | none but the names |
| `plugin/SixtyDevice.m`, `tools/tests/usbfaulttest.m`, `Makefile` | the SL 2's `fix/older-macos`: `6fc3271` | an exception from a USB call no longer leaves the driver locked; `make faulttest` (the SL 2's `tools/test-usb-faults.m`) | `usb_ensure_hid` is the SL 2's `usb_open_hid`; no thru to restore and no rate change to test |
| `plugin/SixtyDevice.m`, `tools/SixtyApi.m`, `tools/sixtypanel.m`, `tools/firmware/sixtyflash.m`, `tools/sixtydiag.sh`, `tools/tests/usbmatchtest.m` | the SL 2's `fix/older-macos`: `74301ef` | the mixer is looked for as an `IOUSBHostDevice`, which IOUSBHost can open on an Intel Mac too | one place, `usb_matching`, for the driver's four searches; `usbmatchtest` checks the name |
| `plugin/SixtyDevice.m`, `tools/tests/usbfaulttest.m` | the SL 2's `fix/older-macos`: `d13a864` | a period boundary keeps the host time it was first given | the seed stays 1, as the rate never changes |
| `plugin/SixtyDevice.m`, `tools/tests/usbfaulttest.m` | the SL 2's `fix/older-macos`: `7c3ed63` | after a long stall, only the silence from the schedule's restart on counts as captured | none |
| `plugin/SixtyDevice.m`, `plugin/SixtyStatus.h`, `tools/sixtypanel.m`, `tools/controlpanel/SixtyControlPanel.swift`, `tools/kit/steps.m`, `tools/tests/usbfaulttest.m` | the SL 2's `fix/older-macos`: `06ec4b4`, `bd2c57b`, `65e2d9a`'s test | a longer input safety offset, chosen by the driver, on an EHCI controller | CAP-02 passes there if no input dropped out; the simulator has no controller. `65e2d9a`'s part in `tools/hwtest.sh`'s shared body came with the shared files of `74652a9` |
| `tools/check-macos-calls.sh`, `tools/macos-calls.m`, `tools/macos12-calls.txt`, `Makefile` | the SL 2's `fix/older-macos`: `9c0f2d3`, `86018e7` | the builds fail on a system call that isn't known to be on macOS 12 | the Api frameworks and the MIDI driver are checked too; not the debug driver (its simulated mixer), the test kit or `sixtysim`, which the compiler's own check covers |
| `plugin/SixtyDevice.m`, `tools/tests/reporttest.m` | the SL 2's `fix/older-macos`: `45045c6` | the driver's own properties are one table, and the list the HAL reads takes its size from it | the list was whole here (six of six); the table keeps it so |
| `plugin/SixtyDevice.m` | the SL 2's `fix/older-macos`: `f1ec909`, its `clk_reset` part | a new timeline clears `clk_zero`'s last answer | the rest is about a rate change, which these mixers don't have |
| `plugin/SixtyDevice.m`, `tools/latency/sixtydbg.c`, `tools/latency/README.md`, `tools/tests/usbfaulttest.m` | the SL 2's `fix/older-macos`: `74652a9`, with `6fe9c24`'s debug hook | two samples more in the mixer's playback reserve | the most a packet holds is the model's (`pkt_out / frame_out`, 7 frames); the FX2's buffering read in each model's firmware first |
| `Makefile`, `tools/macos12-calls.txt`, `tools/shared.txt` | the SL 2's `fix/older-macos`: `c29376f`, `df29abe` | the test tools built universal from macOS 12, and checked | the shared list as the SL 2 has it |
| `plugin/SixtyDevice.m`, `tools/tests/usbfaulttest.m` | the SL 2's `fix/older-macos`: `80aa1e1` | a stream's start isn't counted as an input dropout | none |
| `plugin/SixtyStatus.h`, `plugin/SixtyDevice.m`, `tools/controlpanel/SixtyControlPanel.swift`, `tools/controlpanel/test-control-panel.{sh,swift}`, `Makefile` | the SL 2's `fix/older-macos`: `faa6ab2` | the status carries the offset the driver chooses (`in_safety_auto_us`), and the panel's menu takes its default from it | the field goes where the packet had padding, so its size stays 136; the panel test is the Sixty's own, its checks the SL 2's |
| `tools/controlpanel/SixtyControlPanel.swift` | the SL 2's `fix/older-macos`: `5f9498e`, `4f8ad82` | the panel's sections drawn by hand on macOS 12 (`PanelSection`, `SwitchRow`), and the Sound Settings link there | `PanelSection` also takes a header with no footer, as the Sixty's first section has; the switches are the beat-clock settings |
| `tools/controlpanel/SixtyControlPanel.swift`, `tools/controlpanel/test-control-panel.swift` | the SL 2's `fix/older-macos`: `bbc2596` | the meters at 20 Hz, each one plain fill | none |
| `Makefile`, `docs/RELEASING.md` | the SL 2's `fix/older-macos`: `58638fb` | `make package` runs every host test first (`make hosttests`) | this driver's own tests; CONTRIBUTING's and AGENTS.md's lists wait for Ben's word, as the SL 2's does |
| `tools/controlpanel/SixtyControlPanel.swift`, `tools/controlpanel/test-control-panel.swift` | the SL 2's `fix/older-macos`: `6adcc17`, `e7e4d7b`, `bfd1c8f`, `41b7515` | the window is told only of a change, a climbing input count at most every 5 s, and the meters are drawn outside SwiftUI (`MeterBar`, two Core Animation layers each), changed only by a pixel's move | the test's tick cost is for a Sixty-Four's 22 meters, with no stand-in driver, and its limit 100 ms for them; this panel has no lost-input count, so only the dropouts are held |
| `plugin/SixtyDevice.m`, `tools/tests/usbfaulttest.m` | the SL 2's `fix/older-macos`: `56fd750`, `b11f04b` | after every open, the device is set up again if the HAL read another input offset; a stream that put that off, a second after it stops | the test has its own stand-in for the HAL; the mixers have no thru, so the second's wait is its own (`relist_after_idle`) |
| `plugin/SixtyDevice.m`, `tools/tests/usbfaulttest.m` | the SL 2's `fix/meters-1.5.1`: `c30036f` | capture keeps 256 ms of requests queued on a USB 3 controller (64 on EHCI); one refused as too far ahead waits and is asked for again (`CAP_FAR`, `cap_submit_for`) | the buffers are the largest model's input packet (`SIXTY_PKT_IN_MAX`, 336 bytes); the test starts a new stand-in mixer (`plug_in`) where the SL 2's reopens its box |
| `tools/hwtest.sh`'s shared body, `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `ce1d50f` (md5 `5328a0c9`) | the fault hook's stall is 300 ms, longer than any capture queue, so the test still sees a gap filled and logged | the body as it is; `tools/latency/README.md` has no expected result for the stall here, so nothing to change there |
| `tools/validate.sh`'s shared body, `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `2b4a28b` (md5 `0cb26bb1`) | the version the installed package must have comes from the environment for a test package built with its own (`make package VERSION=x.y.z`), else from `VERSION` | the body as it is |
| `plugin/SixtyDevice.m`, `tools/latency/sixtydbg.c`, `tools/latency/README.md` | the SL 2's `fix/meters-1.5.1`: `542e0cb` | debug hook 0xF9, `sixtydbg lose <ms>`: the next capture request skips that many USB frames, so input is lost as after a stall, with playback untouched | none but the names; the range of debug commands named at the top of the driver and in the README's table (`0xF3`-`0xF9`); this driver's engine doc has no list of debug commands, so `sixtydbg.c`'s header and the README describe it |
| `plugin/SixtyDevice.m` | the SL 2's `fix/meters-1.5.1`: `c7cceaf` | the debug build logs what a playback resync passes over: the frames that got nothing, and the timeline positions skipped | none but the names |
| `plugin/SixtyDevice.m`, `tools/tests/usbfaulttest.m` | the SL 2's `fix/meters-1.5.1`: `8c3c0af` | playback keeps 256 ms queued on a USB 3 controller (128 on EHCI); a slot refused as too far ahead gives its frame back, with its sizing and reserve as they were, and stays out for the stream (`DP_FAR`) | the buffers are the model's output packet (`pkt_out`); the sizing's state is kept after the model is looked up, where this `dp_submit` has no hold hook (0xF7); the test starts a new stand-in mixer (`plug_in`) |
| `tools/validate.sh`'s device block | the SL 2's `fix/meters-1.5.1`: `f84694c` | validate's round trip and its setup prompt follow the loop hwtest is given, for a run that leaves the usual loop to something else | the SL 2 takes `SL_LOOP_CH` (its right deck); this driver's hwtest takes `SL_LOOP_OUT` and `SL_LOOP_IN`, so validate does: `RTLAT_ARGS` from them, and `LOOP_AT` names the route by the Mac's USB channels, which the person sets on the mixer |
| `plugin/SixtyDevice.m`, `tools/latency/sixtydbg.c`, `tools/latency/README.md` | the SL 2's `fix/meters-1.5.1`: `d84bb04` | debug hooks 0xFA `capdepth`, 0xFB `caplead`, 0xFC `playdepth` for the next streams, and a debug log of each capture refusal with what was in flight, to find a controller's isochronous limits | the SL 2's numbers, free here; `dbg_command`'s header lists the three, as it lists every debug command here; the driver's top comment and the README name the range `0xF3`-`0xFC` |
| `Installer/README.txt`, `Installer/Español/LEEME.txt`, `Installer/Install.command`, both `Welcome.html` | the SL 2's `fix/meters-1.5.1`: `46a06a9` | the download's own titles say "Apple Silicon and Intel" (Spanish "Apple Silicon e Intel"), not "Apple Silicon M1 / M2 / M3 / M4" | the Sixty-series' titles in the SL 2's words ("RANE SIXTY-SERIES MACOS DRIVER", "DRIVER DE MACOS PARA LA SERIE SIXTY DE RANE"); `Install.command`'s banner has the platform on a line of its own, and each Welcome page in its subtitle, not a badge |
| `tools/sixtydiag.sh`, `tools/kit/kittest.py`, `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `d2bb3cc` | the diagnostic's USB path on macOS 12 to 15: the mixer and its hubs as `AppleUSBDevice` too, and the controller taken from an `AppleUSBRootHubDevice`'s name | by hand, as `sixtydiag.sh` isn't shared: the same awk; `kittest.py` runs `probe_usb_path` on canned planes in place of `ioreg`, a current one and a macOS 12 one, where the SL 2's `kittest.sh` replaces its `usb_tree`; `tools/shared.txt` takes the SL 2's md5s for its `BOXdiag.sh` and `kittest.sh`, which this driver hasn't got |
| `plugin/SixtyDevice.m` | the SL 2's `fix/meters-1.5.1`: `65a5379` | a capture or playback request refused after the stream has stopped is the stop's own abort: returned from without a word | none but the names |
| `plugin/SixtyDevice.m`, `tools/tests/usbfaulttest.m`, `tools/latency/sixtydbg.c` | the SL 2's `fix/meters-1.5.1`: `7279632` | 256 ms of capture and playback queued on every controller, EHCI too; `CAP_NXF_EHCI` and `DP_SLOTS_EHCI` go | none but the names; `sixtydbg.c`'s `lose` line gives the capture queue's depth as 256 ms, or `capdepth`'s, where the SL 2's still says 64 or 256; this driver's latency README gives no expected result for a stall, so nothing changes there |
| `tools/hwtest.sh`'s shared body, `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `caabeef` (md5 `dfa4c09f`) | the debug test "early capture read" under a stall is SKIP where the status's Early Read says the early read is not possible (USB 2, EHCI) | the body as it is; `sixtypanel`'s Early Read line already starts "not possible on this Mac" there |
| `plugin/SixtyDevice.m`, `tools/latency/sixtydbg.c`, `tools/latency/README.md`, `docs/SIXTY-AUDIO-ENGINE.md` | the SL 2's `fix/meters-1.5.1`: `1046af2` | the depth and lead hooks move to 0xF0 `capdepth` and 0xF1 `caplead` (0xFC `playdepth` stays), numbers free in all four drivers | none but the names; `dbg_command`'s header lists the two first, the driver's top comment and the README name the range `0xF0`-`0xFC`, and catalogue entry 22 names the hooks by their new numbers |
| `Installer/Install.command`, `Installer/Control-Panel.command`, `Installer/README.txt`, `Installer/Español/LEEME.txt`, the Welcome and Conclusion pages (en, es), `README.md`, `CHANGELOG.md` | the SL 2's `fix/meters-1.5.1`: `81e36af` | the credit names pepelee and Ben XO, with Instagram @benxo under @pepeleedj | the Sixty's credit is "Built on the Rane SL drivers by pepelee", in other places than the SL 2's: each adapted, the banners kept at 58 characters; no credit added where the Sixty has none (INSTALLATION COMPLETE); `9c4bdee` after it changes nothing here (no such footer) |
| `docs/LOCALISATION.md`, `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `c623e9a` | SYS-04 answered: the installer's window follows the Mac's language; LOCALISATION.md copied whole, and shared.txt's three lines | the Sixty's kit never asked it, so nothing else changes; `e2d3dbe` after it changes nothing here either |
| `plugin/SixtyDevice.m` | the SL 2's `fix/meters-1.5.1`: `8a79207` | `dp_track_capture` no longer stores to `missed` after its last use; no change in behaviour | none |
| `plugin/SixtyDevice.m`, `docs/SIXTY-AUDIO-ENGINE.md` | the SL 2's `fix/meters-1.5.1`: `417c957` | `clk_zero` reads the time inside its checked section, so a `clk_set` after the read makes it try again and a boundary keeps one host time | none but the names; the comment cites entry 14, this driver's copy of the SL 2's 92; catalogue entry 24 |
| `plugin/SixtyDevice.m`, `tools/tests/usbfaulttest.m`, `docs/SIXTY-AUDIO-ENGINE.md` | the SL 2's `fix/meters-1.5.1`: `d252114` | on a USB 2 (EHCI) controller the open stores the early read as not possible, and a new input safety offset setting keeps it so, so the status no longer says "not judged yet" there | none but the names; catalogue entry 25 |
| `plugin/SixtyDevice.m`, `tools/tests/usbfaulttest.m`, `docs/SIXTY-AUDIO-ENGINE.md` | the SL 2's `fix/meters-1.5.1`: `81a0445` | `hid_read`'s completion checks that it wasn't aborted and that its pipe is the open one before it reads the buffer; the test's stand-in keeps the HID read's completion and runs it after an unplug whose abort or destroy throws | none but the names; catalogue entry 26 |
| `plugin/SixtyDevice.m`, `docs/SIXTY-AUDIO-ENGINE.md` | the SL 2's `fix/meters-1.5.1`: `0aa9279` | `relist_if_hal_stale` logs, while a stream runs, the input offset the HAL read and the driver's, and that the device is set up again once nothing has streamed for a second | none but the names; entry 19, this driver's copy of the SL 2's 98, says so |
| `tools/tests/reporttest.m` | the SL 2's `fix/meters-1.5.1`: `5bfaf88` | the test checks that the driver's custom property list fits its 16 entries, and reads it into no more than that | none but the names (the SL 2's `tools/test-reports.m`); this driver declares 6 |
| `tools/check-macos-calls.sh` | the SL 2's `fix/meters-1.5.1`: `7290b14` | its header says a method is checked by its name only, and what that catches | none |
| `tools/check-macos-calls.sh`, `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `c90bf0d` (md5 `c8358573`) | the catalogue reference by what the entry is (on macOS 12 to 15 no stream started), not its number, so the file is the same in all four drivers and shared whole | none: byte for byte; this driver's entry is 11 |
| `tools/hwtest.sh`'s shared body, `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `50bcb0f` (md5 `b8f2e187`) | "no unknown reports from the box" reads the driver's start time with `ps` and `date` both in the C locale (`unknown_since`), so a Mac set to Spanish no longer falls back to the last hour; the PASS wording goes by it | the body as it is; the SL 2's test is a case in its `kittest.sh`, which this driver hasn't got: `tools/shared.txt` takes its md5 |
| `tools/hwtest.sh`'s shared body, `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `5d6fc72` (md5 `a3b6a2d7`) | `driver_log_since` fails only if its own read of the system log failed, and `restore_done` goes by it, so one failed `log show` no longer makes every later wait for the thru restore time out | the body as it is (the mixers have no thru, so the wait doesn't run here); the SL 2's tests are cases in its `kittest.sh`, which this driver hasn't got: `tools/shared.txt` takes its md5 |
| `tools/controlpanel/SixtyControlPanel.swift`, `tools/controlpanel/test-control-panel.swift`, `tools/sixtypanel.m`, `docs/SIXTY-AUDIO-ENGINE.md` | the SL 2's `fix/meters-1.5.1`: `f327d45` | on a USB 2 controller the control panel warns of an input safety offset under the driver's own, and `sixtypanel status` marks an offset that is a setting and says "use an input safety offset of N ms" instead of "allows for it" when it is under it | the panel's warnings take a `MixerState`, and it has no lost-input count, so the test builds a Sixty-Four's state for the three cases; the test's header lists what it covers in its own list; catalogue entry 27 |
| `tools/hwtest.sh`'s shared body, `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `ac7dda6` (md5 `a6f26404`) | on a USB 2 (EHCI) controller "early capture read working" also needs the status to say the offset "allows for it", which `sixtypanel` says only at or above the driver's own | the body as it is; `sixtypanel`'s wording came with `f327d45`'s port |
| `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `c4bf1be`, `64c0aea` | the SL drivers' `kittest.sh`: its power supply cases through the real `power_read`, and its restore cases with no `tools/device.sh` names set | only `tools/shared.txt`'s md5 for that file (`e74f7be6`): this driver has no `kittest.sh` and no power supply step |
| `Installer/Install.command`, `docs/PHRASES.md`, `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `a4a0b63` (PHRASES md5 `e9944592`) | `Install.command` checks for Rane's kexts itself after the install and says "Restart the Mac now: Rane's original driver is still loaded." or "No restart needed.", in English and Spanish | Rane's four kext IDs for the Sixty-series (`com.rane.driver.sixtyone`, `.sixtytwo`, `.sixtyfour`, `.sixtyeight`), the ones `preinstall` unloads; this package's stub kexts have no code, so they never load |
| `plugin/SixtyDevice.m` | the SL 2's `fix/meters-1.5.1`: `d9b0e8b` | stale comments: the driver's top comment gives playback as queued 256 ms ahead, and the debug build's comment and `dbg_command`'s point to the `SIXTY_CMD_DBG_*` enum for the debug commands | this driver's own comments: `dbg_command`'s list was whole here, but a second copy of the enum's; `sixtydbg.c`'s `lose` line already gives 256 ms (or `capdepth`'s), so it stays |
| `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `de12571` | the SL drivers' kit names Serato's decks in its Serato step from its device block (`SERATO_DECKS_EN`, `SERATO_DECKS_ES`) | only `tools/shared.txt`'s md5 and keys for that kit script (`tools/kit/BOXkit.sh`), which this driver hasn't got: its kit's Serato steps already name each channel by the labels printed on the mixer |
| `tools/hwtest.sh` (body and device block), `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `593c7e7` (md5 `60c9c0e9`) | a device hook, `dev_thru_skip`, for a box whose driver leaves the decks' thru alone for now: "thru switching" is SKIP with its reason | the body as it is; the device block's hook fails, as the SL 2's does: the mixers have no thru, so the test is SKIP before it is asked |
| `tools/hwtest.sh`'s shared body, `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `08e1c0d` (md5 `858f827f`) | with no box attached, or one that can't be tested, hwtest prints the installed driver's transaction lists' PASS before its "not run" | the body as it is |
| `Installer/README.txt`, `Installer/Español/LEEME.txt` | the SL 2's `fix/meters-1.5.1`: `c693b22` | the texts' uninstall lines say macOS keeps the driver's settings, so a later install starts with them | this driver's settings: the input safety offset, the MIDI channels and the beat clock (no rate, volume or Serato decks); where the uninstall line is, in "Before you start" |
| `plugin/SixtyDevice.m`, `docs/SIXTY-AUDIO-ENGINE.md` | the SL 2's `fix/meters-1.5.1`: `35331f6` | `usb_guard`'s comment and the catalogue entry say USB calls in blocks on the USB queue aren't covered, and what stands in for it (`check-macos-calls`) | none but the names; entry 12 is this driver's copy of the SL 2's 90 |
| `plugin/SixtyDevice.m`, `tools/tests/usbfaulttest.m`, `docs/SIXTY-AUDIO-ENGINE.md` | the SL 2's `fix/meters-1.5.1`: `0df6d3c` | on macOS 12 to 15, an overdue frame-start look that finds none it can use makes the next wait `FN_RETRY_MS` (2 ms, `g_fn_tried_at`), not run at every completion | none but the names; catalogue entry 28 |
| `tools/controlpanel/SixtyControlPanel.swift`, `tools/controlpanel/test-control-panel.swift` | the SL 2's `fix/meters-1.5.1`: `f742f5b` (not its next commit, `d519f79`, which the SL 2 reverted in `cc17300`) | `Legacy.views`, set only by the test, makes the panel's macOS 12 branches run on any macOS; the test checks System Preferences' Sound link and draws the window with the macOS 12 views | the same four branches (the Sound link, `PanelSection`, `LabeledRow`, the column's form); this test has no `--picture`, so it gains a `render` of a state it gives (a Sixty-Four, streaming), with no stand-in driver |
| `tools/check-package.sh`'s shared body, `docs/LOCALISATION.md`, `docs/MAINTAINING.md`, `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `772f7f0` (md5s: check-package body `27c1319a`, LOCALISATION `bdea6947`, MAINTAINING `7c23de97`) | check 16's `marked` kind: a doc shared but for its lines marked `<!-- per-device: ... -->` and its `<!-- per-device { -->` ... `<!-- } -->` blocks, with stand-ins; described in `tools/shared.txt`'s header, check 16's, LOCALISATION's list of checks and MAINTAINING section 2 | none: the body and the docs as they are; no file here is listed `marked` yet |
| `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `63592dc` | the SL drivers' `docs/RELEASING.md`: one check-package paragraph, and the doc shared as `marked` (md5 `68395c9a`) by the SL 2, SL 3 and SL 4 | only `tools/shared.txt`'s new line, which doesn't list this driver: its `docs/RELEASING.md` is its own (231 lines to the SL 2's 168) and joins the shared one after its first full release, as the SL 2's commit says |
| `CHANGELOG.md` | the SL 2's `fix/meters-1.5.1`: `be5dfcf` | the title line "All notable changes to the Rane <box> macOS driver are documented in this file.", and each release's sections in one order: Added, Changed, Removed, Fixed | the title line already said it; 0.1.4, 0.1.3, 0.1.2 and 0.1.1 take the order. "Known gaps: read this first" stays first and the sections "for people working on the driver" stay last, as `docs/RELEASING.md`'s release notes read them |
| `README.md`, `docs/OPEN-QUESTIONS.md` | the SL 2's `fix/meters-1.5.1`: `2fe7fbd` | the README in the four drivers' sections: in each language, why it exists, the features, the quick installation with the `xattr -cr` help (type it with a space, drag the folder in, press Return), using it with Serato DJ Pro 2.5.5, the audio channels, then the testing callout with "if something's wrong"; the credits in one section at the end | the Sixty's own text moved into those sections: "Where it comes from" into "Why does this exist?" (its three links are the title's), "Supported mixers" becomes "Audio channels" with each model's channel counts from `plugin/SixtyModels.h`, "Documentation" stays, for people working on the code. A quick installation is new, from `README.txt`'s and `LEEME.txt`'s own steps (a test build: from Releases, no `latest` link); the credit already had @benxo; USB-04 names the new heading |
| `docs/MAINTAINING.md`, `tools/shared.txt` | the SL 2's `fix/meters-1.5.1`: `a46dc58` (md5 `4578057b`) | the SL 2's porting table moves from its engine doc to `docs/MAINTAINING.md`, section 5; MAINTAINING.md copied whole, and shared.txt's line | only the shared file: this driver's record of what it takes from the others is this document, which the outline keeps and section 5 names, and `docs/SIXTY-AUDIO-ENGINE.md` has no porting section to move |

`v1.4.0` is the SL 4's 1.4.0 release, tagged on its main at `e092e52`. The port was made from `35ad7ae`, the
head of its `release/1.4.0` branch then; the tag adds only documentation to it (`CHANGELOG.md`'s date, and
`README.md` and `docs/SL4-AUDIO-ENGINE.md` on the SL 4's own Serato timecode check). So every file in the table
is the same at the tag, except `CHANGELOG.md`, whose only change is 1.4.0's release date.

## Pending upstream

SL 4 changes made or planned after `v1.4.1`, to port here when they land:

- **The SL alignment's phase 1 ports to the SL 4:**
  - `chrec` and `meters` without a fixed channel count (made here too, below: compare the two when the SL 4's
    lands, and keep one);
  - hwtest's early stops (also made here, below);
  - the uninstaller removing `SL4Device.firmware` (this repo's already removes `SixtyDevice.firmware`);
  - the rest of that phase.

## Made here, to carry back to the SL 4

- **The driver's start-up USB line** (`usb_log_visible`, `plugin/SixtyDevice.m`; 0.1.1, after the first
  tester's report, #5): as the hot-plug watch starts, the driver logs every device its USB search finds, with
  its product ID, bcdDevice and model, or "sees no Rane USB device". A box the registry lists that this line
  doesn't name was invisible to the driver's own host process. The SL 4's search takes its own product IDs;
  the rest carries across through the rename table. The fix beside it, a search that matches every USB
  device with `svc_model` checking the vendor ID (bug catalogue entry 4), isn't needed there: the SL 4
  matches on its vendor and product ID together, which USB matching allows.

Changes to the ported firmware tools that aren't about the Sixty-series hardware, so the SL 4's tools could
take them through the rename table, read right to left:

- **`sixtyflash`:**
  - `--check IMAGE` checks an image file alone, and never looks for a box;
  - `--help`, saying the flasher hasn't been used on the hardware;
  - a failed table backup is removed, with `strerror` (as SL 2 PR #38 did in `sl2flash`);
  - the model table checked against the driver's (`models_consistent()`), and `--model`.
- **`sixtydump`:** the flasher's writing code (`0x14`, `0x16`, `0x17`) isn't built into it
  (`SIXTYFLASH_NO_MAIN`), so it can't send them; it reads the table with `0x15`, as `sl4dump` does, and a
  failed `--save-table` is removed, with `strerror`.
- **`check-firmware-tools.sh`:** the extractor and `--check IMAGE` checked on Rane's frameworks, without a
  box.
- **`check-package.sh`:** no firmware image in the package or the zip; the installer's background is in the
  package.

- **Localisation** (`docs/LOCALISATION.md`, the same in all four drivers; Ben, 2026-12-03), for the SL 2,
  SL 3 and SL 4 alike:
  - the package's title as `DISTRIBUTION_TITLE`, with `Localizable.strings` in `en.lproj` and `es.lproj`;
  - the download layout (Ben, 2026-12-04): one folder, `Rane-<X>-Installer`, with the English commands
    (`Install.command`, `Uninstall.command`, `Control-Panel.command`, and the SL 2's and SL 3's firmware
    command under an English name), `README.txt` and the package at its top, and `Español/` with `LEEME.txt`
    and a three-line wrapper per command (`Instalar.command`, `Desinstalar.command`,
    `Panel-de-Control.command`) that sets `UI_LANG=es` and runs its English twin; `build-pkg.sh`'s zip step;
  - the ui-lang snippet (`UI_LANG` from the environment, `en` unless it is `es`), copied into every English
    `.command`, and every message through `msg`;
  - `Installer/README.txt`, translated from each SL driver's own LEEME, with a "Which one do I run?" section
    near the top of it and of `LEEME.txt`;
  - `check-package.sh`'s checks 7, 8, 9 and 14 (the SL drivers have no `check-package.sh` yet: they take it
    whole, through the rename table).

Changes to the ported panel, latency tools and hwtest that aren't about the Sixty-series hardware:

- **`sixtypanel`:** `--help`; an unknown command is refused before anything is looked up.
- **The control panel runs on macOS 12,** as the driver does. The SL 2, SL 3 and SL 4 panels need macOS 13;
  to bring theirs down, port these:
  - `tools/controlpanel/`: `build-app.sh` builds both slices with `-target <arch>-apple-macos12.0`, and
    `Info.plist`'s `LSMinimumSystemVersion` is 12.0;
  - every macOS 13 API is behind `if #available(macOS 13, *)`, with a macOS 12 fallback and a comment
    saying what the gate is for. Building with the 12.0 target reports each one as an error. In this
    panel there are three:
    - `LabeledRow`, a form row, wraps `LabeledContent` (on macOS 12: the label, a spacer and the value in
      an `HStack`), and every `LabeledContent(` becomes `LabeledRow(`, with the same arguments;
    - `column()`: `.formStyle(.grouped)`, `.scrollDisabled(true)` and `.scrollIndicators(.never)` (on
      macOS 12: a padded `Form`, which doesn't scroll);
    - the app: a scene can't be chosen by `#available` in an app's body on macOS 12, so `@main` is
      `SixtyControlPanelMain`, which starts `SixtyControlPanelApp` (`Window`,
      `.windowResizability(.contentSize)`, marked `@available(macOS 13, *)`) or `SixtyControlPanelApp12`
      (a `WindowGroup` without the New Window command);
    - the SL 3 only: its deck table uses `Grid`/`GridRow` (macOS 13), gated with rows of the same cells
      on macOS 12 (found by the SL 3's port, its PR #25). The SL 2's, the SL 4's and this panel use no
      `Grid`;
  - `tools/check-package.sh` expects macOS 12.0 for the app as for every other binary;
  - the docs say macOS 12 for the app: the README, `AGENTS.md`, the `CHANGELOG.md` entry, the `Makefile`,
    `build-pkg.sh`, the installer's Welcome pages and `LEEME-INSTRUCCIONES.txt`; `docs/RELEASING.md`'s
    check list gives the app no minimum of its own.
- **The latency tools:**
  - `make latency` builds both slices, for macOS 12.0, with `-Wall` (and `sinetest`'s unused `g_in0`, which
    `-Wall` reports, is gone);
  - `common.h`'s helpers are `static inline`, so a tool that uses one doesn't warn about the others;
  - `device_channels()` in `run.h`, shared (`startcheck`'s own copy goes); `meters` and `chrec` take their channel
    counts from the device, and `chrec` records every input channel;
  - `channel_arg()`: a channel by number or by its name on the device; `rtlat`, `sinetest`, `chtone` and
    `startcheck` refuse a channel the device doesn't have;
  - `startcheck <device> <out-ch> <in-ch> [runs]`: the tone and the recording on separate channels;
  - `dptest.sh` and `restartcheck.sh` take `SL_LOOP_OUT` and `SL_LOOP_IN`, with `SL_LOOP_CH` setting both.
- **`hwtest.sh`:**
  - `--help`; exit status 2 when the tests didn't run;
  - a first section that needs no box (the tools built, check-txlists on the tree's driver and the installed
    one, the Api's exports), then an early stop, with a summary, when no box is attached;
  - its updater check: the SL 4's matches any `1CC5` device with bcdDevice `0x9900` in `ioreg`, so another
    Rane box in its updater would stop the SL 4's tests; here it goes by the models' product IDs
    (through `sixtypanel`).
  - from the `9fc4aff` port: `HWTEST_WAIT` defaults to 300 s; and `tools/check-package.sh` check 11 runs
    `act` alone and checks hwtest's prompts (the format, stable ids, no wait under 300 s). (`act` printing
    its hint line itself came back to the SL 4 in `43677fc`.)
## Until the Sixty-series docs are written

`docs/SIXTY-AUDIO-ENGINE.md` gives what this engine does differently from the SL 4's, and points to the SL 4's
engine doc for the shared design. Ported comments also refer to `docs/SIXTY-COMMANDS.md`, which so far
covers the firmware and updater commands and the firmware images; for the rest, the SL 4's
`docs/SL4-COMMANDS.md` at the commit above is what they mean, for what the mixers share with the SL 4. Facts about the mixers carry their evidence in the comment
([read] or [inferred]), with the details in `PLAN.md`. Comments that name the SL 4 compare the code with it.
