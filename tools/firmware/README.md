# Rane Sixty-series firmware tools

Everything for getting firmware onto a Rane Sixty-One, Sixty-Two (and Sixty-Two Z), Sixty-Four or
Sixty-Eight.

> **`sixtyflash` writes the mixer's flash.** It runs only as a step in a run plan Ben approves (`AGENTS.md`,
> "Safety first"). None of these tools is in the installer package or the download ("Why it isn't in the package",
> below): build them from this repository (`make flash`).
> The protocol and the image format come from the analysis of Rane's drivers, Api frameworks and firmware
> (`docs/SIXTY-COMMANDS.md`, "Firmware images" and "Firmware update"). If an update stops part way, the
> mixer should stay in its firmware updater, where `sixtyflash` can write it again; that recovery depends on
> the updater staying intact, which is read from Rane's code [inferred].

The mixers are built on the Rane SL 4's platform. Their firmware lives in the flash of the main processor
(an ARM7, LPC2148-class): a protected boot program at 0x0000–0x3FFF, a summary table at 0x4000 (address,
length and CRC of every section), a copy of the boot program, the application and its data, the FPGA
bitstream and the USB controllers' (FX2) firmware: seven sections. At every reset the boot program checks
the table and every section's CRC. Only if all match does it start the firmware, and the mixer comes up
under its product ID with bcdDevice `0x0100`. Otherwise it stays in its **firmware updater** (bcdDevice
`0x9900`, the same product ID): no audio, only the commands that read the table and write flash.

The firmware is Rane's and is **not** included here. You extract it from **your own** copy of Rane's
driver for the mixer with `extract-sixty-firmware.py`; `.gitignore` keeps the extracted images out of the
repository. Each image is embedded, obfuscated, in the mixer's Api framework:

| Mixer | Rane's driver package | Api framework | Product ID | Firmware in it |
|---|---|---|---|---|
| Sixty-One | `RaneSixtyOne_2.0.0b3.pkg` | `SixtyOneApi` | `0011` | 1.20 |
| Sixty-Two (and Z) | `RaneSixtyTwo_2.0.0b3.pkg` | `SixtyTwoApi` | `0009` | 2.53 |
| Sixty-Four | `RaneSixtyFour_2.0.0b3.pkg` | `SixtyFourApi` | `0017` | 1.11 |
| Sixty-Eight | `RaneSixtyEight_2.0.0b3.pkg` | `SIXTY-EIGHTApi` | `0004` | 1.40 |

Every version Rane released for each model, and the Rane driver package each came in, are in
`docs/FIRMWARE-HISTORY.md`.

Serato DJ Pro 2.5.5 carries these packages among its resources, and Rane published the same packages on
its download page. `sixtyflash` and the extractor know
these four images by their SHA-256 ("Rane's known build" for each model); any other image needs
`--force`.

## Writing it over USB, with `sixtyflash`

`sixtyflash` follows Rane's own update sequence (`UpdateFirmware` in Rane's Api frameworks, the same code
as the SL 4's):

1. Is the mixer running, or already in its updater (`0x13`, and bcdDevice)?
2. A running mixer gets **`0x17`**: it marks its firmware invalid (adds 1 to a byte of the table's own
   CRC, rewriting flash sector 4) and restarts in its updater. From then until the update succeeds, the
   mixer has no audio, at every power-up.
3. `sixtyflash` opens the updater directly (the driver leaves a mixer in that state alone), reads the
   mixer's table with `0x15` and saves it to `<model>-table-backup-<date>.bin` in the current directory.
4. It writes the image's table first, then each section, in 256-byte pages: per page, seven `0x14`
   blocks posted and an eighth answered when the mixer has programmed the page. The first page of a flash
   sector erases that sector. As Rane does, a section is skipped only if the mixer was running before and
   its table already gives that section the image's CRC; a mixer that was already in its updater gets
   every section.
5. It reads the table back and compares it with the image's, sends **`0x16`** (the mixer restarts and its
   boot program checks every CRC), waits for the mixer, and checks it runs the image's version and is no
   longer in its updater.

**What is verified, and what isn't.** The protocol cannot read the flash back, except the table sector
and only in the updater, so `sixtyflash` cannot compare the written sections with the image. What it
checks: before writing anything, the whole image passes every check Rane's `IsValidFirmwareImage` makes
(header, test bytes, length, CRC-32, every table entry's CRC), plus the model's section count and flash
range; every page is acknowledged as programmed; the table reads back as written; and the mixer's boot
program accepts every section's CRC at the restart (the firmware runs only if it does), after which
`sixtyflash` reads the version.

**If it fails.** According to the analysis of Rane's code [inferred], an update
interrupted at any point after `0x17`, or a section written wrongly, leaves the mixer in its updater: the
boot program and the updater's own USB firmware are below 0x4000, which the updater refuses to write, and
the boot program won't start firmware whose CRCs don't match. Run `sixtyflash` again; it rewrites every
section. The boot program's handling of these commands was read in the SL 4's firmware, and is taken to be
the same on the Sixties from the identical Api code, FX2 command table and image layout [inferred].

Its other guarantees:

- **The image is for the mixer connected.** The image's header names its mixer (type `02`, VID `1CC5`,
  the product ID, `01 00`), and `sixtyflash` takes the image for the model it finds, or refuses one for
  another model. A folder can hold the images for several models. `--model` also refuses any other model.
- It doesn't write firmware older than, or the same as, what the mixer runs, nor an image other than
  Rane's known build for the model, unless given `--force` (Rane's control panel only ever offered a newer
  one). In the updater no firmware version can be read (the updater answers its own), so the version check
  applies only to a running mixer.
- It refuses while the mixer streams audio, while a computer is on the mixer's other USB port (the updater
  takes writes from one port only), with more than one Sixty-series USB device attached, and with a mixer
  under its alternate product ID (set by `0x1a`; the Sixty-Four has none).
- It says what it will do and asks for a typed `yes` before changing the mixer (`--yes` skips the
  question; with no terminal and no `--yes` it changes nothing).

`--leave-updater` is for a mixer left in its updater by `0x17` alone (an update that stopped
before writing anything): if the mixer's table differs from a valid one only by `0x17`'s mark, and the
rest of the table sector is blank, it rewrites the table page with the byte put back and restarts the
mixer. If the other sections are intact, the mixer then runs the firmware it already had [inferred]; if not, it stays
in its updater, as before. It never writes a section.

## Usage

```bash
tools/firmware/extract-sixty-firmware.py RaneSixtyTwo_2.0.0b3.pkg      # into sixty-fw-out/
sudo tools/firmware/sixty-firmware-install.sh sixty-fw-out/sixty-two_firmware_2.53.bin
make flash dump
./sixtydump                          # model, version, updater flag, ports, USB state (in the updater:
                                     # its table); change nothing
./sixtyflash --check sixty-fw-out/sixty-two_firmware_2.53.bin   # the image alone; no mixer
./sixtyflash --check                 # check the image and the mixer, say what --update would do; change nothing
./sixtyflash --update                # update the mixer if the image is newer than what it runs (asks first)
./sixtyflash --backup-only           # (mixer in its updater) save its table; change nothing
./sixtyflash --leave-updater         # (mixer in its updater) undo 0x17's mark and restart it
./sixtyflash --help
```

**`sixtyflash` acts only when told to by name: exactly one action.**
- `--update` writes the mixer's flash, and `--leave-updater` rewrites its table and restarts it.
  These are the two actions that change the mixer. `--force` goes with `--update` only, and `--yes` with
  either.
- `--check` (or `--dry-run`) and `--backup-only` change nothing, and take neither option. `--backup-only`
  opens the updater of a mixer already in it and reads the table (`0x15`); it never writes the flash. This
  platform has no bootstrap stage to load first (c.f. the SL 2 and SL 3). A running mixer's table can be
  read only in its updater, which only `0x17` starts, so `--backup-only` refuses a running mixer.
- With no action, two actions, an option that doesn't go with the action, or an unknown argument,
  `sixtyflash` prints its usage and exits 2, before it reads an image or looks for a mixer.
  `tools/firmware/test-sixtyflash-args.sh` (`make flashargstest`) checks these rules on a build that stops
  after parsing them, so it touches no device.

`sixtyflash` is built in this repository (`make flash`) and is not in the package or the download ("Why it
isn't in the package", below); the package installs `sixtydump` in `/usr/local/bin`. `sixtyflash` reads the image from
`/Library/Audio/Plug-Ins/HAL/SixtyDevice.firmware` (where `sixty-firmware-install.sh` puts it), or from
`--firmware PATH` (the image, or a folder holding it). It needs no root. A running mixer is reached through
this project's HAL driver, so the driver must be installed; stop any audio on the mixer and quit Serato
and anything else using the mixer first, since they talk to the mixer through the same driver channel. Exit status: 0 done or nothing to do (with an IMAGE, `--update` would write the image); 1 failed
or refused; 2 bad arguments, no action included; 3 (`--check`) the mixer would be written.

`--check` sends only safe commands: `0x01`, `0x13`, `0x45` and `0x0a` to a running mixer; `0x13`, `0x01`
and `0x15` (table read) to a mixer already in its updater. `--check IMAGE` sends nothing: it checks that
file as `sixtyflash` checks an image before writing it, for `--model`'s model or the one its header names,
and never looks for a mixer. With either, an image that isn't Rane's known build is refused, as `--update` refuses
it without `--force`: `--check` says so and exits 1.

`check-firmware-tools.sh <folder>` checks the extractor and `sixtyflash --check IMAGE` on a folder holding
Rane's four Api frameworks (or packages), from a checkout of this repository: the four versions and CRCs,
each image passing, and each kind of bad image refused with its own message. It needs no mixer, and isn't
run by `make`. It refuses to run while a Rane USB device (an SL box or a Sixty-series mixer) is attached, and
also when it can't read the USB device tree: `rane-attached.sh` holds that check, and `make flashargstest`
tests it against a stand-in `ioreg`.

`test-sixtyflash-standin.sh` (`make flashstandintest`) runs every way out of `sixtyflash` on a build whose mixer is
a stand-in, with made-up images and a made-up flash: each refusal, `--check`'s answers, `--backup-only`,
`--leave-updater` and `--update`, what each sends to the mixer, in order, each way an update can fail, with its
own message (a mixer that comes back after `0x17` only under its alternate product ID, only as another model, or
only under the registry entry it had before, isn't taken for the mixer in its updater: nothing more is written), and the recovery path run
by run: a mixer left in its updater by an update that stopped (gone after `0x17`, or a page refused) is checked,
backed up and written whole, and runs again. The stand-in box
(`test-armflash-standin.inc.m`, with `test-sixtyflash-standin.m` for the Sixty-Two it stands in for and its
passthrough) takes the place of the USB registry, the driver's passthrough and IOUSBHost
(`test-armflash-standin.h`, in place of its header), so the build links no IOUSBHost and calls no IOKit function
that finds or opens a device; the script checks that before it runs a case. It runs
the writing paths, so it refuses while a Rane device is attached. `make hosttests` (and so `make package`) runs it: with
a Rane device attached it says it wasn't run and why, and `check-package`'s last line names it,
`check-package: PASS (not run: flashstandintest: ...)` (`not_run_here`, in `rane-attached.sh`). It keeps
what it prints in `build/flashstandintest-<date>-<time>.txt`.

## Why it isn't in the package

`sixtyflash` and the rest of `tools/firmware` stay out of the package and the download (Ben, 2026-12-04).
`tools/check-package.sh`, check 6, fails if any firmware tool is in either. `sixtyflash` stays in the repository, with
every flasher safety check from the SL 4 and the SL 2 (its #38), and its tests (`make flashargstest`,
`make flashstandintest`).

Later comes a guided flasher test with a volunteer, supervised by a maintainer, under a run plan Ben approves
(`docs/OPEN-QUESTIONS.md`, "FW: firmware queries and the update path").

## Files

- `extract-sixty-firmware.py` — de-obfuscate the firmware images out of your own copy of Rane's Api
  frameworks (from a package, which it expands with `pkgutil --expand-full` into a temporary folder, from
  an expanded package, from a folder holding several, or from the binary, universal or thin x86_64). It
  finds the XOR key by its SHA-256 and each image by its decrypted header (no fixed offsets), checks it as
  Rane's `IsValidFirmwareImage` does for its model, and checks its SHA-256 against Rane's 2.0.0b3 build.
  Python 3 standard library only.
- `sixtyflash.m` — the flasher: the words its messages use, one row per model and its passthrough, over the
  ARM family's flow, `armflash.inc.m`, with its types and protocol values in `armflash.h`. The SL 4 driver's
  `sl4flash` is built on the same two files; `make flash` builds `sixtyflash.m`, which includes them.
- `sixty-firmware-install.sh` — install images next to the HAL driver for `sixtyflash`.
- `check-firmware-tools.sh` — the checks above, without a mixer.
- `rane-attached.sh` — the check that no Rane USB device is attached, failing closed (it also stops when the USB
  device tree can't be read), for any script that exercises more of the flasher than its read-only `--check`:
  such a script sources it first, and refuses while a box is attached. `test-rane-attached.sh` tests it.
- `test-sixtyflash-args.sh` — sixtyflash's argument rules, on a build that stops after parsing them.
- `test-sixtyflash-standin.sh`, `test-sixtyflash-standin.m`, `test-armflash-standin.inc.m`,
  `test-armflash-standin.h` — every way out of sixtyflash, on a build whose mixer is a stand-in
  (`make flashstandintest`); it refuses while a Rane device is attached, and keeps what it prints in
  `build/flashstandintest-<date>-<time>.txt`. The script's body and the two `test-armflash-standin` files are the
  SL 4 driver's too.

Outside this folder: `tools/sixtydump.m` reads what can be read safely (through the driver for a running
mixer; the updater flag, the updater's version and the summary table, `0x15`, directly, for a mixer in its
updater, compared with an image given with `--image` and saved with `--save-table`). It never sends `0x14`,
`0x16`, `0x17`, `0x1a` or `0x1b`, and the flasher's code for them isn't built into it.
`tools/SixtyPassthrough.{h,m}` sends commands to a running mixer through the HAL driver.

## Licensing

The firmware is proprietary Rane / Serato code, extracted only for interoperability with hardware you
own. Do not commit the extracted images or the table backups, or redistribute them; supply your own copy
of the official drivers.
