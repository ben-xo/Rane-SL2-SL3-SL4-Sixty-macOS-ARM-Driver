# Rane Sixty-series mixers — USB command protocol

> ⚠ **`0x17` makes the mixer start in its firmware updater, at once and at every power-up after.** In the
> SL 4's firmware, which the Sixties share, the application adds 1 to a byte of the flash summary table's
> own CRC, rewrites the sector and has the mixer restart; the boot program then refuses to start the
> firmware until it is written again. `0x14` writes flash (erasing a whole sector at its first page),
> `0x16` ends an update and restarts the mixer, and `0x1a` reconnects it under another product ID, which
> Rane's driver doesn't match, until it is power-cycled or sent `0x1b`. Only `tools/firmware/sixtyflash`
> sends `0x14`, `0x16` and `0x17`; the driver never sends them itself (its `'sixh'` passthrough forwards
> what a client writes, unfiltered, as Rane's driver did), `sixtydump` never does, and nothing in this
> project sends `0x1a` or `0x1b`. `0x15` only reads the summary table, in the updater; `sixtyflash` and
> `sixtydump` send it. `sixtyflash` runs only as a step in a run plan Ben approves (`AGENTS.md`, "Safety first").

This document gives the commands the firmware tools send, two computers on one mixer (the USB ports and the
bridge packets), the firmware image format and Rane's update sequence. The rest of the protocol is in:

- `docs/SIXTY-MIDI.md`: the mixers' MIDI, which travels as Hidi messages (`0x40`, `0x41`), and the Sixty-Four's
  handshake;
- `docs/SIXTY-AUDIO-ENGINE.md`: streaming (the samples, the channels and the packets), what the driver asks a mixer
  as it connects, and the reports a mixer sends by itself;
- the same doc: what starts a stream ("Stream start and the packets") and the `0x37` challenge ("How Serato calls
  them", "The challenge:");
- `docs/SIXTY-MIXERS.md`: the mixers themselves, by model, and what has been measured on them.

What the mixers share with the SL 4 beyond that is in the SL 4 driver's `docs/SL4-COMMANDS.md`, at the commit
`docs/UPSTREAM.md` records.

Each fact is marked:

- **[read]**: taken from Rane's binaries or firmware: the four mixers' 2.0.0b3 driver packages
  (`RaneSixtyOne_2.0.0b3.pkg`, `RaneSixtyTwo_…`, `RaneSixtyFour_…`, `RaneSixtyEight_…`), their Api
  frameworks (x86_64 slices), their kexts, and the firmware image inside each framework. Where a fact was
  read in the SL 4's binaries and the Sixties' are the same code, both are said.
- **[measured]**: checked on a mixer, for that model only. #8 was a Sixty-Four's run, #12 and #13 two Sixty-Twos'; their
  configurations are in `docs/SIXTY-MIXERS.md`, "Measured so far".
- **[inferred]**: reasoning from what was read.

## Transport

- Commands and replies are 64-byte reports on the HID interface: commands on EP1 OUT `0x01`, replies and
  unsolicited reports on EP1 IN `0x81` [read: the FX2 descriptors in each image]. Byte 0 is the opcode,
  bytes 1–4 a tag the reply carries back, bytes 5… the arguments [read: the SL 4's FX2 and kext; the
  Sixties' FX2 command handling has the same shape].
- A reply's byte 0 echoes the opcode, or is `0xFF` (no handler), `0xFE` (refused by the ARM) or `0xFD`
  (the updater: the update belongs to the other USB port) [read: SL 4; the Sixties' Api frameworks treat
  any other byte 0 as an error, as the SL 4's does].
- While the HAL driver (`plugin/SixtyDevice.m`) runs it owns the interface, and tools reach a running mixer
  through its `'sixh'` property (`tools/SixtyPassthrough.h`), on the driver's device for the mixer's model
  (`com.rane.sixty.hal.device.<model>`). The driver doesn't open a mixer in its firmware updater (bcdDevice
  `0x9900`); `sixtyflash` and `sixtydump` open that one directly.

## Commands on the firmware path

Which opcodes each model's FX2 firmware handles [read: the FX2 HID dispatch table in each image]:

| Model | Opcodes |
|---|---|
| Sixty-One | `00 01 06 0A 13 14 15 16 17 1A 1B 36 37 41 42 45` |
| Sixty-Two | `00 01 06 0A 13 14 15 16 17 1A 1B 36 37 41 42 45` |
| Sixty-Four | `00 01 06 0A 13 14 15 16 17 36 37 41 42 45`: **no `1A` or `1B`** |
| Sixty-Eight | `00 01 06 0A 13 14 15 16 17 1A 1B 36 37 41 42 44 45` |

c.f. the SL 4's, which also has `4A`. No Sixty has `0x4A`, so none reports a sample rate: they run at
48 kHz only. Any other opcode is answered `0xFF`.

| Op | Sent by | Request (bytes 5…) | Reply / effect | Tools |
|---|---|---|---|---|
| `0x01` | `RH_get_firmware_version` [read: `SIXTY-EIGHTApi` `0x1FD6`] | — | `[5]` major, `[6]` minor, `[7..10]` a build stamp, big-endian. The updater answers its own version [inferred: SL 4]. A Sixty-Four answered 1.11, build stamp `559af20d` [measured: #8]; a Sixty-Two 2.53, `558ca6c4` [measured: #12, #13] | `sixtydump`, `sixtyflash` |
| `0x0a` | `RH_get_port_speed` [read: `0x1C2C`] | — | `[5]` USB state: 0 unconfigured, 1 full speed, 2 high speed [inferred: SL 4]. A Sixty-Four and a Sixty-Two gave 2 on a high-speed link [measured: #8, #12, #13] | `sixtydump`, `sixtyflash` |
| `0x13` | `RH_is_boot_device` [read: `0x2C1B`] | — | `[5]` 0 = running firmware, non-zero = the updater [read: SL 4; inferred for the Sixties]. A Sixty-Four and a Sixty-Two running their firmware gave 0 [measured: #8, #12, #13] | `sixtydump`, `sixtyflash` |
| `0x45` | `RH_get_usb_port_status` [read: `0x1B05`] | — | `[5]` this port's index (0 = A, 1 = B), `[6]` 1 = a computer on the other port [read]. A Sixty-Four gave `[5]` 0 on port A and 1 on port B [measured: #8], and so did a Sixty-Two [measured: #13] | `sixtydump`, `sixtyflash` |
| `0x15` | `ReadFlashBlock` [read: all four Apis] | `[5..8]` flash address, big-endian, `[9]` count ≤ 54 | updater only: `[5..8]` address, `[9]` count, `[10..]` the bytes; only within 0x4000–0x4FFF, the table sector, else `0xFE` [read: SL 4's boot program; inferred for the Sixties] | `sixtyflash`, `sixtydump` |
| ⚠ `0x14` | `WriteFlashIfNecessary` [read: all four Apis] | `[5..8]` flash address (32-aligned), `[9..40]` 32 bytes | updater only: eight blocks make a 256-byte page, programmed when the eighth (address …`E0`) arrives, which is the only one answered (`0x14` and the address, `0xFE` refused, `0xFD` the other port owns the update). The first page written to a sector erases it; pages below 0x4000 are refused [read: SL 4's boot program; inferred for the Sixties] | `sixtyflash` only |
| ⚠ `0x16` | `UpdateFirmware` [read: all four Apis] | — | updater only: `0x16`, then the mixer restarts and its boot program checks every section [read: SL 4; inferred for the Sixties] | `sixtyflash` only |
| ⚠ `0x17` | `UpdateFirmware` [read: all four Apis] | — | running firmware only: `0x17` (`0xFE` if the flash operation failed), then the mixer restarts in its updater [read: SL 4's application; inferred for the Sixties] | `sixtyflash` only |
| ⚠ `0x1a` / `0x1b` | `RH_set_alt_product_id` sends `0x1a` [read: `0x2B2B`; also in `SixtyFourApi`, whose FX2 answers `0xFF`] | — | the mixer disconnects and comes back under its alternate product ID (`0x1a`) or its own (`0x1b`): Sixty-One `0012`, Sixty-Two `000A`, Sixty-Eight `0005`; the Sixty-Four has none [read: the FX2 tables and descriptors] | none: nothing on the Mac calls it [read: no caller in Rane's software] |

Addresses are `SIXTY-EIGHTApi` 2.0.0b3's; the other frameworks send the same opcodes from the same
functions [read].

## Two computers on one mixer

The Sixty-Two, Sixty-Four and Sixty-Eight each take two computers, one on each USB port, and both can play at once
[read: Rane's owner's manuals]. How two DJs share one differs by model. None of it has been tried on a mixer.

| | Sixty-Eight | Sixty-Two | Sixty-Four |
|---|---|---|---|
| Playback | both computers' added together, pair by pair | each deck's source knob picks the computer on port A or B | each deck's source knob picks the computer on port A or B |
| Who keeps the DJs apart | Serato, with the packets below | the mixer | the mixer |
| The mixer's controls | sent to both computers; `F0 17 52 <port> F7` says which one they are for (the CONTROL POINT button) | they follow each deck's knob | they follow each deck's knob |
| How Serato knows | the packets, and that message | the knob's position, CC 116 and 117; which port it is on, from the Api | the knob's position, CC 116 to 119; which port it is on, from CC 53 |

[read: the manuals; Serato DJ Pro 2.5.5's device descriptions; the mixers' main firmware.] A Sixty-Four sent CC 116 to 119
as its selectors turned, with values from 1 to 4 (1 on port A's USB position, 2 on `PH/CD`), and CC 53 = 32 on port A
[measured: #8]. A Sixty-Two sent CC 116 and 117: 1 on `A`, 2 and 3 on `PH / CD`, 4 on `B`. With a knob on `B` it also sent
`F0 17 52 01 00 01 F7` (the left) or `F0 17 52 00 01 00 F7` (the right), and `F0 17 52 00 00 00 F7` with neither there
[measured: #12, #13], and `F0 17 52 01 01 01 F7` with both [measured: #13].

**Bridge packets.** `0x42` carries 59 bytes, `[5..63]`, to the other port's computer, which gets them as a `0x43`
report. The firmware delivers one only if that computer has its reports on (`0x36`), and refuses it (`0xFE`) when four
are waiting. By mixer [read: the main firmware; what the USB chip does first isn't read]:

- **The Sixty-Two**, with nobody on the other port, refuses it too.
- **The Sixty-Eight**, with nobody on the other port, takes it and drops it.
- **The Sixty-Four**'s main firmware has no `0x42`, though its USB chip lists the opcode ("Commands on the firmware
  path", above).

**Serato's changeover** (`CUserIOSwapOverControl`) is on for the Sixty-Eight and the SL 4 only (`provides_swap_over` in their
descriptions). It runs on three packets, the rest of the 59 bytes zero [read: Serato DJ Pro 2.5.5, `0x1003bc0ec` and
`0x1003bc71e`]:

| Packet | Bytes | Sent | What the other Serato does |
|---|---|---|---|
| hello | `00` | once, as Serato opens the mixer | turns the changeover on, and answers with its decks |
| decks | `01 01`, then a bit for each mixer channel it is using, the first in bit 7 | in answer to a hello, and as its decks change | turns the changeover on, and turns OFF each of its decks that the other uses |
| goodbye | `01 01 00 01` | as Serato lets go of the mixer | turns the changeover off |

Serato offers "OFF (Changeover)" for a deck only once it has had a packet from the other one; a computer arriving (`0x49`)
isn't enough, and its going (`0x46`) turns it off. Nothing is sent twice. **A packet of zeros is a hello**, so no test may send
one.

## Firmware images

Each mixer's firmware is one image, embedded in its Api framework (`SixtyOneApi`, `SixtyTwoApi`,
`SixtyFourApi`, `SIXTY-EIGHTApi`) and obfuscated with a repeating 256-byte XOR key, the same key as the
SL 2's, SL 3's and SL 4's (its SHA-256 is in `tools/firmware/extract-sixty-firmware.py`) [read].
`extract-sixty-firmware.py` finds the key by that hash and the image by its de-obfuscated header, so no
fixed offset is needed.

The format is the SL 4's [read: each image checked with the extractor; Rane's `IsValidFirmwareImage`, the
SL 4's code, in each framework]:

| Offset | Size | Content |
|---|---|---|
| `0x00` | 32 | `"Copyright 20?? Rane Corporation\0"`; the year's two digits aren't compared |
| `0x20` | 7 | the test bytes: type `02`, VID `1C C5`, the model's product ID (big-endian), `01 00` |
| `0x27` | 2 | the firmware version, major and minor |
| `0x38` | 4 | the body's length, big-endian; it plus `0x40` is the file's size |
| `0x3C` | 4 | the body's CRC-32 (zlib's), big-endian |
| `0x40` | | the body: the flash sections, in the summary table's order |

The summary table is the body's first section, programmed at flash 0x4000: 12-byte entries
`{flash address, length, CRC}`, little-endian, ending at the first with address 0. Entry 0 describes the
table itself, and its CRC covers the table after itself; each other entry's covers its section. The
table's CRCs are the CRC-32 register with no final reflection or xor (Rane's `CalcChecksum(…, false)`).

The images in Rane's 2.0.0b3 drivers [read: the extractor's output]:

| Model | Test bytes | Version | Size | SHA-256 |
|---|---|---|---|---|
| Sixty-One | `02 1C C5 00 11 01 00` | 1.20 | 0x2BF40 | `1120d018…eedd0511` |
| Sixty-Two | `02 1C C5 00 09 01 00` | 2.53 | 0x4B540 | `79ed3bf6…c96ba6fb` |
| Sixty-Four | `02 1C C5 00 17 01 00` | 1.11 | 0x4F740 | `48193a1b…b330c6c8` |
| Sixty-Eight | `02 1C C5 00 04 01 00` | 1.40 | 0x3D240 | `f2df3664…fc8d1b59` |

The full hashes are in `tools/firmware/sixtyflash.m` and the extractor. Every image has seven sections, at these flash
addresses and of these sizes in bytes [read: each image's summary table]. The Sixty-One's, Sixty-Two's and
Sixty-Eight's are at the same addresses; the Sixty-Four's sections 3 and 4 are at other addresses, and its DSP image
is section 4, not 3:

| # | Sixty-One | Sixty-Two | Sixty-Four | Sixty-Eight |
|---|---|---|---|---|
| 0 | `0x04000`: `0x100` | `0x04000`: `0x100` | `0x04000`: `0x100` | `0x04000`: `0x100` |
| 1 | `0x05000`: `0x3000` | `0x05000`: `0x3000` | `0x05000`: `0x3000` | `0x05000`: `0x3000` |
| 2 | `0x08000`: `0xB000` | `0x08000`: `0x1DA00` | `0x08000`: `0x1D000` | `0x08000`: `0x11200` |
| 3 | `0x38000`: `0xB200` | `0x38000`: `0x11900` | `0x30000`: `0x9B00` | `0x38000`: `0x10700` |
| 4 | `0x60000`: `0x3A00` | `0x60000`: `0x5900` | `0x50000`: `0x12300` | `0x60000`: `0x5000` |
| 5 | `0x68000`: `0xD600` | `0x68000`: `0x11C00` | `0x68000`: `0x11C00` | `0x68000`: `0x11C00` |
| 6 | `0x7A000`: `0x1C00` | `0x7A000`: `0x1C00` | `0x7A000`: `0x1C00` | `0x7A000`: `0x1C00` |

What each holds:

- **Section 0:** the summary table.
- **Section 1:** ARM code that opens the same way on every model, its bytes different by model [read]: a copy of the boot
  program [inferred: the SL 4's section at this address, the same length].
- **Section 2:** the ARM application. Each model's refers to its section 4's address [read].
- **The DSP's image** (section 3; section 4 on the Sixty-Four): a TI AIS boot script for its TMS320C672x, which starts
  with the AIS magic word (`docs/SIXTY-AUDIO-ENGINE.md`, "Capture samples") [read].
- **The other program** (section 4; section 3 on the Sixty-Four):
  - the Sixty-One's and Sixty-Two's: ARM code [read]; which processor runs it is [unknown];
  - the Sixty-Eight's: ARM7 code with exception vectors of its own, linked to run from address 0, so for a processor of
    its own [read];
  - the Sixty-Four's: a program for a Cortex-M microcontroller of the mixer's own, linked to run from that part's own
    flash [read: its vector table], its stack in the on-chip RAM NXP's LPC17xx parts have [inferred: the memory map].
- **Section 5:** the FPGA bitstream.
  - The Sixty-Two's, Sixty-Four's and Sixty-Eight's have the Xilinx sync word [read].
  - The Sixty-One's is a Xilinx bitstream too, in the 16-bit configuration packet format [read: its packet headers],
    for a smaller part [inferred: its size; the Spartan-3A or Spartan-6 family]; only part of the sync word is there,
    so a search for the whole word misses it [read].
- **Section 6:** the FX2 firmware, ending at `0x7BC00`.

c.f. the SL 4's five sections. All lie within 0x4000–0x7CFFF, the flash the updater writes on the SL 4's
ARM [inferred: the same ARM].

## Firmware update

### Rane's sequence

`UpdateFirmware` in each Api framework is the SL 4's [read: the same functions and opcodes]:

1. The image must pass `IsValidFirmwareImage`: the header, the test bytes, the length, the body's CRC-32
   and every table entry's CRC.
2. `0x13`: is the mixer already in its updater?
3. If not, `0x17`; then wait for the mixer to come back in its updater (bcdDevice `0x9900`, the same
   product ID) [read: the kexts' `-bootdev` personality matches bcdDevice `0x9900` on each model's product
   ID].
4. `0x15` reads the mixer's table from 0x4000.
5. Each section is written in table order, the table first, in 256-byte pages of eight `0x14` blocks.
   A section is skipped only if the mixer was running before and its table gives the section the image's
   CRC.
6. `0x16`; then wait for the mixer to come back.

Rane checks nothing after step 6, and reads nothing back. `sixtyflash` adds the checks that the image is
for the mixer's model and is Rane's known build, the downgrade check, the refusals while the mixer streams
audio or a computer is on its other port, a backup of the mixer's table, a read-back of the written table
before `0x16`, and a check of the version the mixer runs afterwards (`tools/firmware/README.md`).

### The boot program and the updater [inferred for the Sixties]

These were read in the SL 4's firmware (`docs/SL4-COMMANDS.md`, "Firmware storage and update"). On the
Sixties they are taken to be the same from the identical Api code, FX2 command tables and image layout;
the Sixties' boot program and application handlers haven't been disassembled.

- At every reset the boot program checks the table's own CRC and every section's CRC, and starts the
  application only if all match. Otherwise it stays in its updater (bcdDevice `0x9900`), whose ARM
  handles only `0x01`, `0x14`, `0x15` and `0x16` of the host's commands (the SL 4's also `0x4A`); its FX2
  answers `0x13`.
- `0x17`, in the running application, adds 1 to the table's byte `0x0A` (a byte of entry 0's CRC) and
  rewrites flash sector 4, so the boot program stays in its updater at every power-up until the table and
  sections are valid again. `sixtyflash --leave-updater` relies on this mark.
- The updater refuses to write below 0x4000, where the boot program and its own USB firmware are, so an
  update interrupted at any point after `0x17` leaves the mixer in its updater, where it can be written
  again. **This recovery depends on the updater staying intact** [inferred, as this whole section].
- The first `0x14` claims the update for its USB port; the other port then gets `0xFD`.
- Nothing but the table sector can be read back: `0x15` reads only 0x4000–0x4FFF, and only in the updater.

### Safety

| Mixer | Opcode | Classification |
|---|---|---|
| running | `0x01`, `0x13`, `0x45`, `0x0a` | safe: reads |
| running | `0x17` | **dangerous**: the mixer stays in its updater until it is written |
| running | `0x1a`, `0x1b` | changes the USB identity; Rane's driver and this one don't match the alternate ID |
| updater | `0x01`, `0x13` | safe |
| updater | `0x15` | safe: a read, only within 0x4000–0x4FFF (`sixtyflash`, `sixtydump`) |
| updater | `0x14` | **dangerous**: erases a whole sector at its first page |
| updater | `0x16` | restarts the mixer |
