# Plan: a macOS driver for the Rane Sixty-series mixers

This is the plan for the driver: what it reuses from the Rane SL 4 driver, what is new, and the order of the work.
It covers the Rane Sixty-One, Sixty-Two (and Sixty-Two Z), Sixty-Four and Sixty-Eight.

**One mixer has run the driver so far: a tester's Sixty-Four** (#8). No maintainer has a Sixty-series mixer, so
the work goes ahead untested and is pushed as it is. The facts about the mixers below come from Rane's 2.0.0b3 Mac
drivers, the firmware inside them, or Serato DJ Pro 2.5.5's device descriptions and code, except those #8
measured on its Sixty-Four, listed under "Measured so far". Each fact is marked:

- **[read]**: taken from Rane's or Serato's binaries, descriptors or firmware. The file and symbol or address is
  given.
- **[measured]**: checked on a mixer, with a test report behind it, naming the report and its test
  configuration. A measurement holds for the model and configuration it was made on, not the other models.
- **[inferred]**: reasoning from what was read.

### Measured so far

From #8 [measured: Sixty-Four, firmware 1.11, macOS 27.2.1, Apple silicon, USB port A through one hub, driver and
test kit 0.1.1; `tools/kit/ingest.py`'s grading, by `docs/OPEN-QUESTIONS.md` question ID], on the Sixty-Four only;
every other fact here stays [read] or [inferred]:
- **USB:** product `Rane Sixty-Four`, product ID `0x0017`, serial `RH.01.00`, bcdDevice `0x0100` running its
  firmware (USB-02); the registry's name for it is the product string, which Serato's lookup finds (USB-03); each
  USB port is its own device with the same product ID and serial, `0x45` `[5]` 0 on A and 1 on B (PORT-01); the
  interfaces are the four read from its firmware, by their number, class and endpoint count (USB-01, in part);
  `0x0a` gives 2 on a high-speed link (USB-05, in part).
- **HID:** every reply within 7.4 ms, none unanswered, so the driver's 150 ms wait is enough (HID-02); a reply
  echoes the opcode and the tag, with its results from byte 5 (HID-01, in part); the mixer's reports carry
  `1C C5 00 17` in bytes 1–4 (HID-03); `0x41` answered with `0x41` in 5.6 ms median, 8.8 ms at most (HID-04);
  `0x01` gives firmware 1.11, build stamp `559af20d` (FW-01); `0x13` `[5]` is 0 on a running mixer (FW-02).
- **The mixer's reports:** they come after the driver's `0x36` at connect, and again after a replug (START-03).
  With the mixer's power on they didn't stop again after a replug, as the SL 4's do (START-04), nor after the Mac
  slept (SYS-04). Switching the mixer on wasn't tried, so the driver's settle check stays.
- **Audio:** playback and capture are 32-bit float, ±1.0, with no sample beyond ±1.0 and none non-finite in 44
  capture streams, the loudest at −9.2 dBFS (FMT-01, FMT-02, FMT-03); the clock ran at 47 998.05 Hz, −40.7 ppm,
  over 30 s (FMT-05, in part); audio flows with `0x36` and alternate setting 1 alone (START-01: the kit's own check
  failed, by a fault in how it counted frames); a stream starts with exact zeros, 2 863 frames of them before a
  tone played from the first frame came back (START-06), and with none of the stream before it (START-05, in
  part); full level for as long as a stream runs with no `0x37` heartbeat, no glitches in 29 s (START-02,
  PLAY-01, in part: idle); the early capture read works, with no input dropouts (CAP-02; LAT-02, in part: idle);
  the round trip is 7.646 ms at a 32-frame buffer to 27.646 ms at 512 (LAT-01).
- **The channels:** each USB playback pair reaches the channel Rane's manual gives, 1-2 to 7-8 on `DECK 3`,
  `DECK 1`, `DECK 2` and `DECK 4`, from the left (CH-01, CH-02: port A's positions only); a source in the nth
  channel from the left comes on the nth record pair (CH-03). As it was found, the leftmost channel's record pair was
  taken before its selector, LOW knob and fader; with its record source changed in the mixer's menu it was the same
  signal as `Record In`, so after the fader (CH-04). The loopback route through the record bus works, at +1.65 dB
  (CH-06); the FlexFX insert's return reaches the record bus (CH-05; its send isn't settled). The headphone jacks on
  the front are labelled `PHONES` (PANEL-01).
- **MIDI:** every control the tester moved sends on channel 1: crossfader CC 0, the second fader from the left CC
  84, the leftmost channel's `HIGH` CC 101, `FILTER` CC 65, `CUE` note 69 and `FLEXFX` note 68, and the input
  selectors CC 116–119 from the left, 1 on port A's USB position and 2 on `PH/CD` (MIDI-01). The state dump is 7
  reports in about 30 ms, with 82 control messages and the BPM sysex, `F0 17 54 …` (MIDI-05, HS-05); `B0 2E 7F` comes
  back as it was sent, and the tester saw nothing change (MIDI-05, MIDI-06). The mixer sends beat clock, an `F8`
  about every 27 ms, all the time (MIDI-09, in part). No running status in 12 626 messages, beat clock left
  out (MIDI-04); the longest of 186 sysex was 26 bytes, each in one report (MIDI-07, in part). A request through
  CoreMIDI is answered in 12.4 ms median (LAT-03).
- **The handshake and Serato:** the firmware answers Serato's handshake on its own, with or without
  `init_midi_string` first, through either USB port, in 12.2 ms median and 15.3 ms at most against Serato's 5 s
  (HS-01, HS-03, HS-04, HS-06). The answer is one 26-byte sysex in one report, its 16 nibbles at offset 9, and its
  header ends `02` where the request's ends `01` (HS-02). Serato DJ Pro 2.5.5 accepted the Sixty-Four through this
  driver after 7.05 s (HS-07), offered no install of Rane's driver (SERATO-01), played its decks through "Rane
  Sixty-Four" (SERATO-03) and followed the input selector (SERATO-04, in part); the mixer followed Serato's BPM
  (SERATO-07, in part).
- **The Mac:** the MIDI driver works from inside MIDIServer's sandbox (SYS-01); the MIDI device keeps its unique
  ID across a replug (SYS-02); the mixer comes back after the Mac sleeps (SYS-04) and after an unplug, idle in
  4.9 s and while streaming (SYS-05); macOS 27.2.1 hosts the driver in a process of its own (SYS-09).

Not settled by #8, so still [read] or [inferred]: the endpoints' addresses, sizes and intervals (USB-01), an opcode
the mixer lacks (HID-01), the copy of bit 0 between capture channels (FMT-04: through the mixer both frame parities
agreed on every frame, and its silent channels arrived as zeros, not the smallest denormal), whether the rate is
fixed (FMT-05: `0x4a` isn't sent by the kit), the packet sizes and anything under load (START-05, PLAY-01, LAT-02:
they need a debug build), a mixer switched on while connected (START-04), the rest of the controls' messages
(MIDI-01), beat clock to the mixer (MIDI-09), a split sysex (MIDI-07), whether Serato follows the faders
(SERATO-04), DVS timecode, a second computer on the other port, the `0x37` challenge (API-01), and everything
about the other three models.

"The SL 4" means the Rane SL 4 driver, [pepeleedj/Rane-SL4-macOS-ARM-Driver](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver),
at its 1.4.0 release.

---

## 1. Why the SL 4 driver is the starting point

Rane built the Sixty-series mixers and the SL 4 on one platform, and wrote one code base for all of them:
- the same kext classes, Api framework and control panel;
- the same FX2 + ARM + FPGA hardware;
- the same firmware format and update procedure.

The evidence for each, all [read]:

- **USB:**
  - Interface 1 is isochronous asynchronous OUT on EP `0x06`.
  - Interface 2 is isochronous IN on EP `0x82`, with implicit feedback.
  - Interface 3 is HID on EP `0x81` IN / `0x01` OUT, with 64-byte reports.
  - All are vendor class `0xFF` with UAC2-shaped class descriptors.
  - This is the same as the SL 4 (the FX2 descriptors inside each firmware image).
- **HID opcodes:** the same, where Rane's code uses them:
  - `0x01` firmware version, `0x13` is-boot-device, `0x36` enable reports, `0x37` the driver-timer challenge;
  - `0x41` Hidi out, `0x40` Hidi in, `0x42`/`0x43` bridge packets, `0x45` port status;
  - `0x14`–`0x17` for firmware updates.

  The immediates are identical in Rane's SL4Api and the four Sixty Api frameworks.
- **Api:**
  - Rane's `RH_*` code in the Sixty frameworks is the SL4Api's: the same C++ classes, unsolicited-report table,
    challenge path and port-status arithmetic.
  - It drops the SL 4's sample-rate calls.
  - The Sixty-Two and Sixty-Four add MIDI beat clock.
  - (`nm` diff of the 2.0.0b3 frameworks; decompilation of `SIXTY-EIGHTApi` and `SixtyTwoApi`.)
- **Kext:** the SL 4 kext's method set is the Sixty-Eight's plus six sample-rate methods (`nm | c++filt` diff of
  the 2.0.x kexts).
- **Firmware:**
  - One type-`02` image per mixer, XOR'd with the same 256-byte key as the SL 2, SL 3 and SL 4.
  - The same header, CRC-32 and summary table (seven sections where the SL 4 has five).
  - The same `0x17` → `0x15` → `0x14` → `0x16` update flow, with the updater at bcdDevice `0x9900`.

So most of the work is a port of the SL 4. The mixers differ from it in six ways:

| | Sixty-series | SL 4 | Evidence |
|---|---|---|---|
| Samples | 32-bit IEEE float, little-endian, full scale ±1.0 | 24-bit integer in a 4-byte slot | [read] `bmFormats 0x4`, subslot 4, 32 bits in each firmware's AS descriptors; Rane's `clipOutputSamples` clamps to ±1.0 and stores the float, and `convertInputSamples` is a plain copy (`SIXTY-EIGHT.10.9.kext` `0x2A60`, `0x63BE`) |
| Channels | 8 out / 12 in (Sixty-One, Sixty-Two); 10 out / 12 in (Sixty-Four, Sixty-Eight) | 10 / 10 | [read] AS descriptors |
| Packets | `wMaxPacketSize` 224 or 280 out, 336 in: at most 7 frames per microframe | 520 both ways (13 frames, 96 kHz) | [read] endpoint descriptors |
| Rate | fixed 48 kHz: internal fixed clock, no `0x4A`/`0x4B`, no rate methods in the kexts | 48 or 96 kHz, from the SL 4's switch | [read] clock source descriptor; kext symbol diff; Serato `sample_rate HZ48000` |
| Thru | none: the mixers are mixers. Notes `0x5C`–`0x5F` are lamp notes on the Sixty-Eight | thru notes `0x5C`–`0x5F` | [read] the Sixty descriptions; kext |
| MIDI | part of the product: Rane ships a CoreMIDI driver per mixer, and Serato reads the mixer's controls over MIDI | none | [read] `*MidiDriver.plugin`; Serato's descriptions hold 23–553 MIDI mappings per mixer |

The Sixty-Four goes further: Serato connects to it by a MIDI handshake, not through an Api framework (section 5).

---

## 2. The mixers

| | Sixty-One | Sixty-Two (and Z) | Sixty-Four | Sixty-Eight |
|---|---|---|---|---|
| USB PID (alternate after `0x1A`) | `0011` (`0012`) | `0009` (`000A`) | `0017` (none: no `0x1A`/`0x1B`) | `0004` (`0005`) |
| USB ports | 1 | 2 | 2 | 2 |
| Channels out / in | 8 / 12 | 8 / 12 | 10 / 12 | 10 / 12 |
| Frame bytes out / in | 32 / 48 | 32 / 48 | 40 / 48 | 40 / 48 |
| Rane's audio device name | `Sixty-One` | `Sixty-Two` | `Rane Sixty-Four` | `SIXTY-EIGHT` |
| Serato's `mac_audio_device_name` | `Sixty-One` | `Sixty-Two` | empty | `SIXTY-EIGHT` |
| Rane's MIDI device name | `SixtyOne` | `SixtyTwo` | `Rane Sixty-Four` | `SIXTY-EIGHT` |
| USB product string | `Rane SIXTY-ONE` | `Rane SIXTY-TWO` | `Rane Sixty-Four` | `Rane SIXTY-EIGHT` |
| Serato's connection | `SixtyOneApi`, `RH61_*` | `SixtyTwoApi`, `RH62_*` | MIDI handshake | `SIXTY-EIGHTApi`, `RH_*` |
| Serato's driver check | `/Library/Extensions/SixtyOne.10.9.kext` | `SixtyTwo.10.9.kext` | `SixtyFour.10.9.kext` | `SIXTY-EIGHT.10.9.kext` |
| Firmware in Rane's 2.0.0b3 package | 1.20 | 2.53 | 1.11 | 1.40 |

All [read]: the FX2 descriptors in each firmware image, Rane's kexts and MIDI plug-ins, and Serato 2.5.5's
descriptions. The Sixty-Two Z has no Serato description of its own. It probably reports the Sixty-Two's PID
[inferred].

Common to all four [read]:
- the serial string is the constant `"RH.01.00"`, as on the SL 4;
- running firmware is bcdDevice `0x0100`, and the updater is `0x9900`;
- Rane's kexts match only the main PID, never the alternate one.

### Channel order [read]

Serato lists each mixer's endpoints in an order that matches the measured SL 3 and SL 4 channel orders. Rane's
control panel labels "USB-3 Aux" and "USB-6 Record" agree. So pair *n* in Serato's list is
USB channels 2*n*−1 and 2*n*:

| | Out pairs | In pairs |
|---|---|---|
| Sixty-One, Sixty-Two | Deck 1, Deck 2, Aux, USB Insert | PGM 1, PGM 2, Deck 1, Deck 2, USB Insert, Record |
| Sixty-Four, Sixty-Eight | Deck 1–4, USB Insert | Deck 1–4, USB Insert, Record |

Rane's owner's manuals give the same order in their USB tables [read: Rane's Sixty-One owner's manual, p. 12; Rane's
Sixty-Two owner's manual, p. 12; Rane's Sixty-Four owner's manual, p. 23; Rane's Sixty-Eight owner's manual, p. 20].
Which signal a Deck or PGM input carries is chosen on the mixer or in Rane's control panel (below).

### Which channel each USB pair reaches

"Deck *n*", "PGM *n*", "Aux", "USB Insert" and "Record" are Serato's names for pairs of USB channels. They are
names, not places, and not the mixer's labels: which channel a playback pair reaches, and what a record pair
carries, is set on the mixer, and differently on each model [read: Rane's owner's manuals, the pages given]:

| Model | USB playback pairs (to the mixer) | USB record pairs (from the mixer) |
|---|---|---|
| Sixty-One | 1-2 ("Deck 1 Out") and 3-4 ("Deck 2 Out") play on whichever channel's `SOURCE` selector picks them: the position marked with the USB symbol and `1` picks 1-2, with `2` picks 3-4, on `DECK 1` or `DECK 2` (pp. 12-13). 5-6 ("Aux Out") is the section headed by the USB symbol and `AUX`; 7-8 ("USB Insert Out") the return of the FlexFX bus's USB insert (pp. 12, 14, 16) | 1-2 ("PGM 1 In"): `DECK 1` after its fader and the crossfader; 3-4: `DECK 2`'s; 5-6 ("Deck 1 In"): input PH/CD 1 or 2, before the selector; 7-8 ("Deck 2 In"): PH/CD 3 or 4; 9-10: the FlexFX bus's USB insert send; 11-12 ("Record In"): the main mix or the mic. Rane's control panel alone sets the choices (pp. 12, 16-18) |
| Sixty-Two | 1-2 play on `DECK 1` (the left channel) only, 3-4 on `DECK 2`, at the `SOURCE` position marked with the USB symbol and `A` from the computer on `USB A`, or `B` from the one on `USB B`; the position also sends the channel's MIDI to that port (pp. 12-13). 5-6: the USB `AUX` section, both ports summed; 7-8: the FlexFX insert return (pp. 12, 15, 18) | As the Sixty-One's; the PH/CD choice for 5-6 and 7-8 is also each channel's `SHIFT` and `CUE` menu, the main mix or mic one the mic's options menu (pp. 12, 22-23) |
| Sixty-Four | Each pair plays on one channel only: 1-2 on the leftmost (`3` at its top, `DECK 3` above its fader) at its positions marked with the USB symbol and `3A` (port A) or `3B` (port B); 3-4 on the second (`DECK 1`) at `1A` or `1B`; 5-6 on the third (`DECK 2`) at `2A` or `2B`; 7-8 on the rightmost (`DECK 4`) at `4A` or `4B`; each position also routes that channel's MIDI (p. 12). 9-10: the FlexFX insert return, through `A INSERT` or `B INSERT` (pp. 17, 23) | 1-2 to 7-8: each channel's, from the left: its PH/CD input before the selector, or its signal after the fader, set in its `SHIFT` and `CUE` menu or the control panel; 9-10: the FlexFX insert send; 11-12: the main mix, `MIC 1` or `MIC 2` (pp. 23, 25) |
| Sixty-Eight | 1-2 and 3-4 play on whichever of `PGM 1` and `PGM 2` picks them: `PGM 1 SOURCE` and `PGM 2 SOURCE` each offer the USB symbol with `1` (1-2) and `2` (3-4); 5-6 and 7-8 likewise on `PGM 3` or `PGM 4`, at the USB symbol with `3` or `4` (pp. 10, 12, 20). 9-10: the FlexFX insert return, `5 INSERT` (pp. 16, 20) | 1-2 to 7-8: `PGM 1` to `PGM 4` in turn: PH/CD *n*, PGM *n* POST or AUX *n*, as Rane's control panel sets it; 9-10: the FlexFX insert send; 11-12: the main mix, MIC 1 or MIC 2 (pp. 20, 22) |

So only on the Sixty-Two and the Sixty-Four is a playback pair tied to one channel, and there the position to
pick depends on the port. On the Sixty-One and the Sixty-Eight the channel's selector picks the pair. The test
kit names, for each channel, the position to choose by its printed label (from `tools/sim/simdata.json`'s
panel), and asks which channel's meter shows each pair's tone (CH-01, CH-02); the loopback uses the leftmost
channel on the position that plays 1-2.

- **The Sixty-Four's control panel agrees** [read]: Rane's Sixty-Four control panel titles its four channel
  columns, from the left, "Deck 3", "Deck 1", "Deck 2", "Deck 4", and puts under them "USB 1-2 Record", "USB 3-4
  Record", "USB 5-6 Record" and "USB 7-8 Record", each offering its own column's "PH / CD *n*" and "Deck *n*
  POST" (`Sixty-Four Audio Control Panel.prefPane`, `-[SixtyFourAudioControlPanelPref setupControlsForSixtyOneTwo]`:
  the titles `0x5840`–`0x591d`, the record choices `0x6cc1`–`0x703f`; the columns' places from its nib).
- **Serato DJ Pro 2.5.5's mappings** [read: its Sixty-Four and Sixty-Eight descriptions]: record source "CH1"
  is `Deck1In`, and so on to `Deck4In`. Its `audio_channel_setup` maps the per-channel CCs (faders 83–86, EQ,
  filters, input selectors 116–119, in that order) to decks 1, 2, 3, 4 ("Primary 1 and 2") or decks 3, 1, 2, 4
  ("Primary 2 and 3"), which is the Sixty-Four's labels if the CCs run from the left [inferred]. Serato's deck
  numbers are its own, so with "Primary 2 and 3" it plays deck 1 to `Deck2Out` [inferred: otherwise its faders
  would follow another deck]. On the Sixty-Eight it maps the input selectors and crossfader assigns (CC 116–123)
  to decks 3, 1, 2, 4 in either set-up; the Sixty-Eight's panel is labelled `PGM 1` to `PGM 4` from the left
  [read: Rane's Sixty-Eight owner's manual, p. 10], so that order is Serato's deck numbering, not a label
  [inferred].
- **Serato's deck numbers are a user setting, not places.** With four decks, Serato DJ Pro numbers them
  (a) 1-2 for the leftmost pair of channels and 3-4 for the rightmost, or (b) 1-2 for the centre pair and
  3-4 for the outer pair; on screen 1-2 are the top row and 3-4 the bottom (Ben, 2026-12-03). The two
  `audio_channel_setup` set-ups above are taken to be these [inferred]. So the leftmost channel is Serato's
  deck 1 in (a) and deck 3 in (b); the second from the left deck 2 in (a), deck 1 in (b); the third deck 3
  in (a), deck 2 in (b); the rightmost deck 4 in both.
- **On a Sixty-Four, checked** [measured: #8, "Measured so far"]: the playback pairs, port A's positions, the
  record pairs, and that the input selectors' CCs, 116–119, run from the left; the second fader from the left is
  CC 84, as that order has it.
- **Still open** (CH-01 to CH-03, MIDI-01): the other three models; on the Sixty-Four, port B's positions, and the
  order of the EQ and filter CCs beyond the leftmost channel's.

**Endpoint names are not panel names.** The driver keeps Serato's names for the USB pairs, because Serato finds
the channels by them; they are names for the Mac's channels only. On the Sixty-One and Sixty-Two, "Deck 1 In"
(record 5-6) carries input PH/CD 1 or 2 before the selector, while the panel's `DECK 1` channel is "PGM 1 In"
(record 1-2) [read: Rane's Sixty-Two owner's manual, p. 12]. So no prompt or user-facing doc uses an endpoint
name for a physical channel or control (`docs/SIXTY-AUDIO-ENGINE.md`, "Channel names are Serato's").

A tester is told a channel by its place from the left and its labels as printed ("the leftmost channel
(labelled 'DECK 3' above its fader, '3' at its top)" on the Sixty-Four), never by a Serato deck number alone;
where Serato's deck matters, it is given under both numberings (`tools/latency/README.md`,
`docs/COMMUNITY-TESTING.md`).

---

## 3. Architecture

The parts, and where each comes from:

| Part | From the SL 4 | New for the Sixties |
|---|---|---|
| HAL engine (`plugin/`) | The whole engine: deep-scheduled late-write playback, early-read capture, the clock, hot-plug, meters, the passthrough, the page-aligned `TxList` with its `_Static_assert`s, and `make check-txlists` on both slices | A model table, float32, per-model channel counts and names, fixed 48 kHz, no driver-side volume (section 4) |
| Api frameworks (`tools/SixtyApi.m`) | The SL4Api's `RH_*` core: handle model, callbacks, the `0x37` challenge through the passthrough, port status, Hidi, bridge packets, firmware update | One source built three times, with Rane's names and prefixes, beat clock and MIDI-channel calls (section 5) |
| MIDI driver (`midi/`) | — | A CoreMIDI driver plug-in that carries Hidi to and from CoreMIDI (section 6) |
| Firmware tools (`tools/firmware/`) | `sl4flash`, `sl4dump`, the extractor and its method (SHA-256 key check, header search, pure Python) | A per-model table: PIDs, test bytes, seven sections |
| Installer (`Installer/`) | The package builder, the stub kext that Serato checks for, the preinstall that removes Rane's driver, Rane's metadata plists kept as Rane shipped them, the uninstaller | Four models' Rane components to remove, including the MIDI plug-ins; four stub kexts; the MIDI plug-in to install, and MIDIServer to restart |
| Control panel (`tools/controlpanel/`) | The app: status, meters, firmware version, the USB port, the Audio MIDI Setup link (no volume sliders) | No thru and no rate. MIDI channel and beat-clock settings where the model has them |
| Test tools | `hwtest.sh`, `tools/latency/`, `apitest`, `install-*.sh`, `restart-audio.sh` | A loopback route through the mixer (USB out → channel → record bus → USB in), an apitest per framework, and host-side tests for what can be checked without a mixer |

**One HAL plug-in for all four models.** The engines differ only in the model table: the PID, channel counts,
packet sizes and names. So one `SixtyDevice.driver` matches all four PIDs and takes the model from the PID at
attach [inferred]. The SL 4's engine keeps one box in global state (`g_dev`, `g_st`). The port keeps that, so one mixer is
driven at a time. Two mixers on one Mac, or both of a mixer's USB ports cabled to one Mac, are out of scope.
That follows Ben's SL 4 two-computer ruling: such a setup is unlikely and brings no user benefit.

**Two USB ports.** On the Sixty-Two, Sixty-Four and Sixty-Eight each port is its own FX2. A computer sees the
mixer through one port, as with the SL 4's ports A and B [read: descriptors; port status from HID `0x45` is
`{thisPort, otherPort}` with 0 none, 1 A, 2 B, `_RH_get_usb_port_status` in each framework]. The engine reports
the port as the SL 4's does. How two DJs change over, and Serato's bridge packets, are in
`docs/SIXTY-COMMANDS.md`, "Two computers on one mixer" [read]; none of it has been tried on a mixer.

---

## 4. Engine work

The SL 4's `SL4Device.m` changes as follows. [read] from the Sixty kexts and the SL 4 source unless marked.

**Kept as it is:**
- the VID, the interface and endpoint numbers, and bootloader-mode handling at bcdDevice `0x9900`;
- `0x36` at connect;
- the `0x01`/`0x0A`/`0x45` queries;
- port-status and bridge relaying through the passthrough;
- discarding the first millisecond of capture: the FX2 queues two stale capture packets at alt 1, as on the SL 4;
- the HID properties;
- the transaction lists. Each holds 8 transactions of 28 bytes, 224 bytes in a 256-byte aligned `TxList`. The
  list's size depends on the transaction count, not the packet size, so the alignment, asserts and
  `check-txlists` carry over unchanged.

**Made per-model (a model table, `plugin/SixtyModels.h`):**
- the PID table, with the updater PIDs;
- `NCH` split into output channels (8 or 10) and input channels (12);
- `FRAME_BYTES` 32 or 40 out, 48 in;
- `PKT_MAX` 224 or 280 out, 336 in, with packet frames capped at 7;
- the capture check: a packet carries 5 to 7 whole 48-byte frames;
- the device name, the channel names, the meter count and the status packet (which gains the model and
  its channel counts);
- the latency figures, which are re-measured on a mixer.

**Changed:**
- **Samples:** the 24-bit packing is replaced by a clamp to ±1.0 and a copy of the float, as Rane's kext does.
  Capture copies the float. Whether the mixer sends anything outside ±1.0 needs a mixer.
- **Early-read fill template:** its marker byte `0x81` can occur in a real negative float [inferred]. The
  template changes to a pattern no float sample can have in that position, chosen and argued in the engine doc.

**Removed:**
- 48/96 kHz rate following and its storage (`0x4A`, `0x4B`, `rate_follow`, `rate_load`/`rate_save`);
- thru: notes `0x5C`–`0x5F`, note `0x60`, `set_thru`, the phono fields;
- driver-side output volume and mute. A device with its own physical volume control gets none from the
  driver, and every Sixty has faders and a master level (Ben, 2026-12-03). The SL 4 keeps its own, because
  it has no volume knob. The code says why where the controls were.

**Stream start** stays the SL 4's:
- `36 FF FF FF FF 01` at connect;
- alt 1 on interfaces 1 and 2;
- no `0x37` from the driver;
- no UAC `SET_CUR`.

Rane's Sixty kexts do the same. They also send `31 BB 80`, which has no effect: no Sixty firmware handles `0x31`
[read: FX2 HID dispatch tables].

---

## 5. The Api frameworks Serato DJ Pro 2.5.5 loads

### What Serato resolves [read]

Serato 2.5.5 `dlopen`s each framework with `RTLD_NOW` and resolves every name with `dlsym` on that handle, never
`RTLD_DEFAULT` (`0x1009f4ed2` onwards). If any symbol is missing, the class's load fails.

| Model | Framework path | Symbols Serato resolves |
|---|---|---|
| Sixty-One | `/Library/Frameworks/SixtyOneApi.framework/SixtyOneApi` | `RH61_open`, `RH61_close`, `RH61_driver_timer`, `RH61_get_usb_port_status`, `RH61_get_driver_version` |
| Sixty-Two | `/Library/Frameworks/SixtyTwoApi.framework/SixtyTwoApi` | the same five as `RH62_*` |
| Sixty-Eight | `/Library/Frameworks/SIXTY-EIGHTApi.framework/SIXTY-EIGHTApi` | `RH_open`, `RH_close`, `RH_driver_timer`, `RH_get_usb_port_status`, `RH_send_bridge_packet`, `RH_set_bridgepacket_callback`, `RH_set_usb_port_status_callback` |
| Sixty-Four | none: Serato's `Rane64API` class checks only the kext's version | — |

`RH6x_get_driver_version` is resolved but never called.

### How Serato calls them [read]

- **Sixty-Eight:**
  - `RH_open()` runs when the framework loads. It must return a handle even with no mixer attached, and Serato
    keeps that handle for the session.
  - The presence check opens and closes a second handle while the first stays open. So callbacks are per
    handle, and the background thread is reference-counted.
  - The port-status callback is registered, and later unregistered with NULL, so NULL must be accepted.
  - The bridge callback is registered only after the challenge passes. The packets are Serato's changeover between two
    computers (`docs/SIXTY-COMMANDS.md`, "Two computers on one mixer").
- **Sixty-One, Sixty-Two:** every check opens a new handle, calls `driver_timer` or `get_usb_port_status` at once,
  then closes it. So `open` must return a handle that is already connected.
- **The challenge:**
  - Serato passes 8 random bytes to `driver_timer` and compares the 8-byte reply with its own XXTEA result.
  - The key is the one Serato uses for the SL 2 and SL 4.
  - Rane's Api only forwards the challenge to the mixer as HID `0x37`, so the mixer's FX2 answers it.
  - The SL 4 replacement already does this through the driver's passthrough, and it works with Serato on an
    SL 4 [measured on the SL 4: its README's test results]. For the Sixties that is [inferred] until checked
    on a mixer.
- **The driver check:**
  - Serato reads `CFBundleVersion` from the stub kext at the detection path. It parses each dotted part as hex
    and requires at least `2.0.0b3`.
  - For the Sixty-One and Sixty-Two, the check also needs the framework to load with all five symbols.
  - The stub kexts carry Rane's 2.0.0b3 `Info.plist` as Rane shipped it, which passes. A version such as `2.0.1`
    would read as older than `2.0.0b3`.
  - Serato reads no framework `Info.plist`, bundle ID or code signature.

### What the replacements export

Rane's frameworks export their prefixed set, plus the bare `RH_*` set (32 functions) that the prefixed functions
call [read: `nm -gU`; each prefixed function is a tail call, e.g. `SixtyOneApi` `_RH61_open` at `0x72f6`]. The
replacements match that. Rane's own export sets are larger than what Serato needs, and cheap to provide:

| Framework | Prefixed exports | Beyond the SL4Api |
|---|---|---|
| `SixtyOneApi` | 29 × `RH61_*` | `send_control_change`, `get/set_midi_channels`, `set_midi_ch_callback`; no bridge, no sample rate |
| `SixtyTwoApi` | 34 × `RH62_*` | the Sixty-One's, plus bridge (×2) and `get/set_midi_beat_clock`, `set_midi_beat_clock_callback` |
| `SIXTY-EIGHTApi` | the 32 bare `RH_*` are its whole set | `set_control_point`, `send_control_change`, MIDI channels (×3); no sample rate |

The structs are Rane's `RHApi.h` [read]:
- `RH_version_t` is 16 bytes, but `get_firmware_embedded_version` writes only `{major, minor}`;
- `RH_usb_port_status_t` is two ints;
- the Hidi and bridge structs are 59 bytes each (a length byte plus 58 for Hidi);
- MIDI channels `{in, out}` and beat clock `{send, receive}` are 8 bytes each.

In Rane's design the MIDI-channel and beat-clock settings are values held in the kext and broadcast to every
client; they cause no USB traffic [read: kext user-client selectors 14/15, notifications `0xE0`/`0xE1`]. Here
the HAL plug-in holds them, as it holds the SL 4's other settings [inferred design]: its custom property
`'sixc'`, which keeps them in the plug-in's storage. Each model has its own settings, as each had its own kext,
and a write changes only the fields it names, so two clients can't lose each other's change (Ben, 2026-12-03).
The Api frameworks read and set it, and call each handle's callback for every set, even of the value already
there, as Rane's do (Ben, 2026-12-03) [read: Rane's kexts notify every client of every set without comparing,
e.g. SixtyTwo.10.9 0x6870 -> 0x687f, and their Api frameworks call every callback, SixtyTwoApi 0x5a8c]. The
driver counts the sets per model, and each process calls a callback per set it counts at its 15 ms poll, with
the value at the poll. Serato DJ Pro 2.5.5 uses none of these calls [read: its dlsym sites for the three
frameworks], so only this project's own clients see them.

**One source, three products.** `tools/SixtyApi.m` holds the SL4Api's `RH_*` core and the per-model wrappers. It
is built once per framework with the model and prefix as compile-time definitions.

**The Sixty-Four's framework isn't built.** Rane's `SixtyFourApi` (`RH4_*`) is used only by Rane's own MIDI
plug-in, control panel and settings service [read: `otool -L`]. The package removes all of those, and Serato
never loads it.

**Two frameworks with bare `RH_*` in one process are safe:**
- Serato resolves by handle [read];
- Rane itself shipped five frameworks with identical bare `RH_*` exports [read].

The replacements keep:
- all state in file-static variables, with internal calls direct;
- no weak C++ symbols;
- no Objective-C classes, or uniquely named ones;
- a distinct log category and queue label per framework.

---

## 6. MIDI

### What Serato needs [read]

- **Port names.** Serato matches a CoreMIDI port by name, case-exact, through a rename table from Rane's driver
  names to the USB product strings:
  - `SixtyOne` → `Rane SIXTY-ONE`;
  - `SixtyTwo` → `Rane SIXTY-TWO`;
  - `Rane Sixty-Four` (also `SixtyFour`);
  - `SIXTY-EIGHT` → `Rane SIXTY-EIGHT`.
- **Pairing with the device description.** Serato then calls `IOServiceNameMatching` with the product string, and
  reads `idVendor`/`idProduct` from the USB device's registry entry. Those pick the description, by
  `vendor_id`/`product_id` (`0x100b9dc4c`, `0x100b9aaf0`, `0x100301bf0`).
  - The registry entry is the USB device's own, named by the OS from its product string [inferred; measured on a
    Sixty-Four: #8]. It needs nothing from the driver.
- **Pairing input with output.** Serato pairs the two by the unique ID of the CoreMIDI *device* that owns them.
  So one driver-owned device, with one entity holding one source and one destination, is required. Rane's
  plug-ins create exactly that, with manufacturer "Rane".
- **How Serato picks the Sixty-Four's audio device** (whose `mac_audio_device_name` is empty) isn't traced yet,
  though with this driver it plays through "Rane Sixty-Four" [measured: #8]. It is
  still open, with the other questions in `docs/SIXTY-MIDI.md`, "Not checked yet".

### What travels over MIDI [read]

- **Every mixer's controls.** Serato reads them as MIDI even on the Api models:
  - input source and thru state (CC 116/117 conditions in the descriptions);
  - fader and EQ positions;
  - BPM sysex;
  - the active USB port (Sixty-Eight).
- **Serato's `init_midi_string`:**
  - `F0 17 04 F7` asks the mixer to send every control's state (as on the SL 4).
  - `F0 17 20 01 F7`, `F0 17 55 00 F7` and `B0 2E 7F` are handled in the firmware alone. Their meaning is
    unknown; the tester of #8 saw nothing change on a Sixty-Four after `B0 2E 7F` [measured].
- **Hidi, the HID carriage:**
  - HID `0x41` out and `0x40` in, as on the SL 4.
  - Each message is a length byte plus up to 58 raw MIDI bytes.
  - Rane's packer allows 61, more than the report holds, so the replacement cuts at 58.
- **Rane's plug-ins:**
  - Mixer → host, they split bytes into packets by status byte, and sysex one byte per packet.
  - On the Sixty-One and Sixty-Eight they move mixer → host messages to the stored MIDI out channel, except
    those on channel 2, which pass as they are; and host → mixer messages on the MIDI in channel to channel
    1. Channel 0 is MIDI off that way. They drop real-time bytes.
  - On the Sixty-Two and Sixty-Four they don't rewrite channels, and real-time bytes are gated by the
    beat-clock setting.
  - Defaults: channel 1 in and out; beat clock to the host off, from the host on.

### The Sixty-Four's handshake [read; the mixer's answer measured]

- **What Serato sends** (`MIDIDeviceVerifier`, builder at `0x100178206`): a 26-byte sysex:
  - a Serato header;
  - a random byte;
  - an 8-byte challenge as 16 nibbles.
- **What it accepts:**
  - It takes the first sysex that arrives afterwards.
  - It compares 16 nibbles at data offset 9 with an XXTEA encryption of the challenge under the description's
    16-byte `secret_key` (`0x100923864`).
- **Timing:** it resends every 5 s or more, up to 12 times. After that the device stays unverified, and its
  mapping isn't used.
- **The mixer's firmware answers it:**
  - The key and the XXTEA constant appear in the Sixty-Four's ARM application code and in no other Sixty's.
  - No host-side Rane binary contains them, and Rane's MIDI plug-in never parses sysex.
  - The same key serves the TTM57mkII, which has no Rane MIDI driver at all.
  - A Sixty-Four answered every request, with no key on the Mac, and Serato accepted it [measured: #8]. The ARM
    reply routine itself hasn't been disassembled.
- **So the driver only has to carry sysex both ways, unchanged and promptly.** No secret lives in this project.

### Design: a CoreMIDI driver plug-in

`SixtyMidiDriver.plugin` is a `MIDIDriverInterface` CFPlugIn in `/Library/Audio/MIDI Drivers/`, universal
(arm64 for MIDIServer on Apple silicon, x86_64 for Intel).
- It creates one device per attached mixer, with Rane's names and one entity holding one source and one
  destination.
- It reaches the mixer through the HAL plug-in, which owns the HID interface. It uses passthrough and
  unsolicited-report properties of the same kind as the SL 4's `sl4h`/`sl4q`, so MIDI and the Api share one
  HID pipe.
- **The mixer's MIDI comes by push, not by polling.** Serato's faders, jog wheels and crossfader ride on it,
  and a 15 ms poll, as the Api frameworks use, would add up to 15 ms and its jitter to every move. The engine
  calls `PropertiesChanged` for `'sixq'` as reports arrive, from a queue of its own (never the USB queue or the
  IO thread). The plug-in listens and reads the queue at once. A read every 250 ms catches anything a lost
  notification left, and logs it.
  - From the engine's push to `MIDIReceivedEventList`, this project's part takes a median of 14–19 µs and at
    most 0.1 ms on arm64 [measured: `make midipushtest`, the HAL stubbed, Apple silicon, macOS 27]. The HAL's
    own delivery, coreaudiod to MIDIServer and back for the read, is on top, and needs the driver installed to
    measure.
- Its byte handling is Rane's, with a 58-byte cut, and the details are in `docs/SIXTY-MIDI.md`.

The alternatives:
- **Virtual endpoints from an agent** (`MIDISourceCreate`/`MIDIDestinationCreate`): rejected. The source and
  destination would have no common device, so Serato's input/output pairing fails, and with it the Sixty-Four's
  handshake [inferred from the pairing code].
- **MIDIDriverKit:** rejected. It appears only in the newest DriverKit SDK, needs entitlements Apple grants, and
  would fight the HAL plug-in for the USB interface [inferred].
- **MIDI inside the HAL plug-in:** not possible. The AudioServerPlugIn API has no MIDI.

**The sandbox.** MIDIServer runs MIDI driver plug-ins under its own sandbox.
- A probe plug-in in MIDIServer read the HAL's device list, device names and plug-in list, with no sandbox
  denial [measured: a probe plug-in, macOS 27.0.1, Apple silicon, no mixer]. MIDIServer loaded it ad-hoc
  signed. Devices it added with `MIDISetupAddDevice` appeared to clients; ones added only to Start's list
  didn't.
- Custom properties, writes and notifications go over the same channel to coreaudiod, and work with a mixer's
  device published [measured: #8, SYS-01].
- The transport is one file behind `midi/transport.h`, so a fallback can replace it.

---

## 7. Repository layout

The layout mirrors the SL 4's, with the device name changed and model-specific facts kept in one table:

| Path | What it is | SL 4 equivalent |
|---|---|---|
| `plugin/SixtyDevice.m` | The HAL driver | `plugin/SL4Device.m` |
| `plugin/SixtyModels.h` | The per-model table: PIDs, channel counts, packet sizes, names | (constants in `SL4Device.m`) |
| `plugin/SixtyStatus.h` | The status packet, shared with every client | `plugin/SL4Status.h` |
| `plugin/Device-Info.plist` | The driver bundle's `Info.plist` | same |
| `tools/SixtyApi.m` | The three Api frameworks, from one source | `tools/SL4Api.m` |
| `tools/SixtyPassthrough.{h,m}` | The passthrough client | `tools/SL4Passthrough.{h,m}` |
| `midi/SixtyMidiDriver.c`, `midi/transport_hal.c`, `midi/hidi.c`, `midi/ump.c`, `midi/Info.plist` | The CoreMIDI driver plug-in: the devices, the way to the HAL plug-in, Hidi and packet conversion | (new) |
| `tools/sixtypanel.m`, `tools/sixtydump.m`, `tools/sixtyapitest.c` | CLI status, read-only dump, Api test | `sl4panel`, `sl4dump`, `sl4apitest` |
| `tools/firmware/` | `sixtyflash.m`, the extractor, `README.md` | same |
| `tools/controlpanel/` | The Sixty Control Panel app | same |
| `tools/latency/`, `tools/hwtest.sh`, `tools/check-txlists.sh`, `tools/install-sixty.sh`, `tools/restart-audio.sh` | Test and install tools | same |
| `Installer/` | Package builder, scripts, Rane's metadata plists, pages | same |
| `docs/SIXTY-AUDIO-ENGINE.md` | A differences doc against the SL 4's engine doc, with this driver's own bug catalogue | `docs/SL4-AUDIO-ENGINE.md` |
| `docs/SIXTY-COMMANDS.md`, `docs/SIXTY-MIDI.md` | The mixers' HID protocol; MIDI, Hidi and the handshake | `docs/SL4-COMMANDS.md` |
| `docs/UPSTREAM.md` | Provenance: each ported file's source repo and commit | (new) |
| `AGENTS.md`, `CHANGELOG.md`, `docs/RELEASING.md` | As in the SL repos, with the shared AGENTS section from the alignment work | same |

**Naming.**
- Identifiers use `SIXTY_` where the SL 4 uses `SL4_`: `SIXTY_CMD_*`, `SIXTY_DEBUG`, `SIXTY_VERSION`.
- Subsystem prefixes (`clk_`, `cap_`, `dp_`, `usb_`, `hid_`, `dbg_`, `g_`) and function names stay the SL 4's,
  so a diff against `SL4Device.m` shows only what the hardware needs.
- Rane's names stay where Serato or users see them: the framework paths and prefixes, the stub kext paths, and
  the audio and MIDI device names.
- Bundle and package IDs are on the GitHub account this repo lives on: `io.github.ben-xo.sixtydevice`,
  `io.github.ben-xo.sixtycontrolpanel`, the package `io.github.ben-xo.ranesixty.driver` (Ben, 2026-12-03).
- The log subsystem follows the SL repos' current pattern, `com.rane.slN`: here `com.rane.sixty`. It moves only
  when the SL repos' planned move off `com.rane.*` happens.

**Provenance.** Ported files keep their `SPDX-License-Identifier: GPL-3.0-or-later` header. `docs/UPSTREAM.md`
records the source repo and commit for each, not code comments, so that fixes can be synced both ways. A fix to
the shared engine in the SL repos is ported here as it is, and the other way round.

### How this fits the SL alignment plan

The SL alignment plan proposes splitting each SL engine into a shared `engine.m` and a `device_slN.m`. Its end
state is C (one repo, several build products), with B (a shared repo pulled in by subtree) as the fallback. This
repo is laid out for that:
- **Now:** `SixtyDevice.m` is the SL 4's single file, renamed, with the model table beside it. Its function
  names match the SL 4's, so the split applies to it in the same way.
- **When the SL repos split:** this repo follows the same split, as `engine.m` plus `device_sixty.m`. The Sixty
  hooks are the same set as the SL 4's: rate policy (fixed), thru (none), packing (float), loader detection,
  routes and the status tail.
- **Under C:** this repo becomes the universal build, with `make DEVICE=sl2|sl3|sl4|sixty`. It is already named
  for it. Each product keeps its own installer names, because Serato looks for them.
- **Under B:** it pulls the shared repo like the other three.

---

## 8. Phases

While releases are pre-releases, the work is committed straight to `main`, one topic per commit (Ben, 2026-12-03 and 2026-12-07). Each
push leaves `main` finished and coherent: a port lands with its adaptation. Only what #8 ran on a Sixty-Four is
tested on a mixer ("Measured so far", at the top), and nothing else claims to be. In each phase, "without a mixer" lists what the phase can still prove.

| Phase | Work | What it can prove without a mixer |
|---|---|---|
| **0. Scaffold and plan** (done) | LICENSE, README, VERSION, `.gitignore`; this plan | — |
| **1. Port the SL 4** (done: the engine here; each tool was ported with its own phase, with its adaptation: `sixtydump` with 6, `sixtypanel`, the latency tools, `hwtest.sh` and `AGENTS.md` with 7) | The engine, the SL4Api core, the passthrough, `sixtypanel`, `sixtydump`, the latency tools, `hwtest.sh`, `check-txlists`, the Makefile, `AGENTS.md`, `docs/UPSTREAM.md`. Renamed only: the behaviour is still the SL 4's | It builds for arm64 and x86_64; `make check-txlists` passes on both slices; a diff against the SL 4 at the recorded commit shows only renames |
| **2. The Sixty engine** (done) | The model table; float32; per-model channels, packet sizes and names; fixed 48 kHz; thru and rate following removed; the capture check; the fill template; the status packet | Builds and `check-txlists`; host-side tests of the pure parts (model lookup, float clamp and copy, the packet-frame check, the fill template against every float pattern); the plug-in loads in `coreaudiod` and publishes no device with nothing attached |
| **3. Api frameworks** (done) | `SixtyApi.m` built as `SixtyOneApi`, `SixtyTwoApi` and `SIXTY-EIGHTApi` (`make api`, which checks each build's exports against Rane's lists in `tools/api-exports/`); the driver's `'sixc'` MIDI settings; `sixtyapitest` | Export sets compared by `nm` with a committed list of Rane's names; both slices; Serato's call patterns with no mixer: `open` returns a handle, a second handle opens and closes, NULL callbacks are accepted, `driver_timer` reports no device |
| **4. MIDI** (done; on a Mac with no mixer, 2026-12-03, from the phase 6 package [measured: macOS 27.0.1, Apple silicon]: MIDIServer loads the plug-in from `/Library/Audio/MIDI Drivers` with interface version 3, with no sandbox denials, and it stays loaded through a coreaudiod restart. What needs a mixer: the HAL's custom properties and notifications from inside MIDIServer, the device names, and the MIDI itself) | The sandbox check first (a probe plug-in: CoreAudio reads work in MIDIServer), then `SixtyMidiDriver.plugin` (`make midi`): device and endpoint names, Hidi packing and unpacking, channel rewriting and real-time gating per model, MIDI-channel and beat-clock settings; `'sixq'` notifications in the engine, so the mixer's MIDI comes by push; `docs/SIXTY-MIDI.md` | Host-side tests: `make miditest` (the 58-byte cut, sysex both ways, running status, channel rewriting and MIDI off, real-time gating, the handshake, `init_midi_string`, the packet conversion) and `make midipushtest` (the push path and its latency); the built bundle loads through CFPlugIn on both slices |
| **5. Installer** (done; `sixtyflash` and `sixtydump` joined the package with phase 6; installed and uninstalled on a Mac with no mixer, 2026-12-03, from the phase 6 package [measured: macOS 27.0.1, Apple silicon]: the receipt lists exactly the payload, the driver, frameworks, MIDI plug-in and tools work as far as they can without a mixer, and the uninstaller leaves the Mac as it was. The control panel and `sixtypanel`, added with phase 7, haven't been through an install yet) | The package; preinstall removing Rane's Sixty components (kexts, frameworks, MIDI plug-ins, control panels, settings daemons, preferences, per Rane's own preinstalls); the four stub kexts; the uninstaller; the installer's pages, commands and instructions (`README.txt`, `Español/LEEME.txt`), which say it is not yet tested on hardware | The package builds (`make package`); `tools/check-package.sh` passes: its payload matches `Installer/package/payload.txt`, every binary has both slices for macOS 12.0 and is signed, each stub kext passes Serato's version check, and every script parses; installing and uninstalling on a Mac with no mixer leaves nothing behind (this restarts `coreaudiod` and MIDIServer, so it is done only when Ben says) |
| **6. Firmware tools** (done, except a real update, and a recovery from an interrupted one, on a mixer) | `sixtydump` (read-only: it reads the updater's table with `0x15`, as the SL 4's does, but never sends `0x14`, `0x16`, `0x17` or `0x1a`/`0x1b`, and the flasher's code for them isn't built into it); the extractor; `sixtyflash` with the per-model table and every flasher safety check from the SL 4 and SL 2 #38: a typed yes, known-image hashes, the header ID check, `--check` (and `--check IMAGE`, with no mixer), verifying the whole image before finishing, distinct failure messages, the table backup. `sixtydump` ships in the package in `/usr/local/bin`; `sixtyflash` and the rest of `tools/firmware` stay in the repository, out of the package and the zip (decision 5); their docs and `--help` say plainly that `sixtyflash` hasn't been used on a mixer. `docs/SIXTY-COMMANDS.md` begins with the firmware and updater commands | The extractor finds and checks the images in a user's copy of Rane's frameworks (headers, CRCs, versions 1.20/2.53/1.11/1.40); `sixtyflash --check IMAGE` passes on those images and refuses a corrupted copy, another model's image and a truncated file, each with its own message (`tools/firmware/check-firmware-tools.sh`, run by hand on Rane's frameworks); `check-package.sh` finds no firmware image in the package or the zip. Nothing is written to a mixer |
| **7. Control panel and tests** (done, except what needs a mixer: the app, `sixtypanel`, `hwtest.sh` and the latency tools run with one; the loopback route through the record bus is confirmed on a Sixty-Four, #8) | The Sixty Control Panel (`make controlpanel`): the attached model, firmware, USB port, driver status, level meters by the model's channels, the MIDI channels and beat clock where the model has them, the Audio MIDI Setup link, "not yet tested on hardware"; no volume, thru or rate. Its icon is a plain mixer, and the installer's background is drawn from it. `sixtypanel` (`make panel`). Both in the package, with `Control-Panel.command` in the zip. The latency tools (`make latency`: the attached model's device, channel counts from the device, 48 kHz, captured samples compared allowing the lowest mantissa bit) for a loopback through the mixer, [inferred] in `tools/latency/README.md`; `hwtest.sh` (`make hwtest`) per model; `install-sixty.sh`, `restart-audio.sh`; `AGENTS.md` and `CLAUDE.md`; `CHANGELOG.md` | The app builds for both slices and runs with no driver ("driver not loaded"); `sixtypanel --help`, and "No Sixty-series mixer connected" with none; `hwtest.sh` runs its no-mixer checks (the transaction lists, the frameworks' exports), then stops with exit 2; the latency tools report no device for `mixer`; `make package` and `check-package.sh` pass with the app and `sixtypanel` in the payload |
| **First release** | `docs/RELEASING.md`, modelled on the SL 4's (written with phase 5); the first version, released as a test build for phase 8. **From the first full release on, every change is a PR, and users get released versions** (Ben, 2026-12-03; until then, pre-releases cut from `main`: Ben, 2026-12-07) | The release builds from a clean checkout, and installs and uninstalls on a Mac with no mixer |
| **8. Community testing** (built; run once on a mixer, a Sixty-Four, #8: `docs/COMMUNITY-TESTING.md`) | The diagnostic (`sixtydiag`, `Diagnostic-Capture.command`); the test kit (`sixtykit`, `Test-Kit.command`), which checks what is built and answers `docs/OPEN-QUESTIONS.md` by question ID into one results zip (`docs/KIT-RESULTS.md`); `tools/kit/ingest.py` for maintainers; an issue form per model and a catch-all; all in the package and the zip. See below | `make kittest`: the kit simulated for every model with no device opened, every question's record against the document, the schema, the privacy rules and every send; the diagnostic simulated; the ingest helper on a simulated zip; `sixtykit --self-test`, the safety gate; `make package` with the new tools and commands |
| **Harness: the simulated mixer** (permanent, for the project's developers; milestones 1 to 3 built: `docs/SIMULATOR.md`) | In a debug build only, the driver stands in for a mixer of any model with no USB device (`plugin/SixtySim.m`, switched by the plug-in object's `'sixS'`): it answers the HID commands from one facts file (`tools/sim/simdata.json`, each fact tagged and keyed by question ID, which the kit's simulation shares), sends the mixer's reports through the driver's own path, and streams on a timer of its own. `sixtysim` drives it. Everything shows it is simulated: the device and MIDI names, the status, the panels' banner, the kit's SIMULATED stamping, the issue forms' box. `sixtysim replay` plays a tester's results zip back as their mixer: their facts over the facts file's, their reports at their times, their clips as the capture, read and scrubbed in user space into a cache under the user's Library, and marked SIMULATED REPLAY everywhere, the kit's stamping included, so `ingest.py` always refuses its results. The debug run-through package (`make package-sim`) carries it; nothing released does. `sixtysim script` runs a script of its commands with checks between them (`tools/sim/scripts/`), against an installed debug driver or, with nothing installed, through `make simtest` | `make sixstest` (the simulator through `'sixS'` with a stub host; a replay of the kit's simulated zips, its facts, timing, audio, marking and privacy refusals; and none of it in a release build of the same source); `make simtest` (every script in `tools/sim/scripts`, through `sixtysim`'s own code to the driver's source in one process); `make kittest`'s runs against stand-ins for it and for a replay; `make package` (none of it shipped) and `make package-sim` (its marking, the simulator in the driver alone). A run-through on a Mac with no mixer needs an install |

### Phase 8: community testing (built; run once on a mixer, a Sixty-Four, #8)

**0.1.0 pre-release readiness checklist.** Before Ben's first test build goes to Sixty-series owners, each of
these must be true. Status as of 2026-12-03, each with its evidence; nothing here has been run on a mixer.

1. **Ben's run-through: open.** Ben runs the driver, the control panel and the test kit himself, with the
   simulated mixer, before anything goes to testers (Ben's decision, 2026-12-03). The debug run-through package
   is built from `b238488` (`make package-sim`, `check-package: PASS`) and staged, with the uninstaller, for him;
   `docs/SIMULATOR.md`, "Run-through walkthrough", is the script. It needs an install (`sudo`, coreaudiod and
   MIDIServer restarts), so it waits for his time and the orchestrator's clearance. Done when he has run the
   walkthrough and what he found is fixed or listed under item 3.
2. **The kit, the diagnostic and the issue forms: done, as far as they can be without a mixer.** Built and in
   the package and the zip: `sixtykit` with `Test-Kit.command`, `sixtydiag` with
   `Diagnostic-Capture.command` (`check-package.sh` checks both commands are in the zip), `ingest.py`, and an
   issue form per model plus a catch-all (`.github/ISSUE_TEMPLATE/`: `sixty-one.yml`, `sixty-two.yml`,
   `sixty-four.yml`, `sixty-eight.yml`, and `other.yml`, the "Bug report"). `make kittest` passes on `b238488` [measured]: every model's
   simulated run, every record against `docs/OPEN-QUESTIONS.md` and the schema, the privacy rules, every send,
   the SIMULATED and SIMULATED REPLAY stamping, and lens 40 (no flasher run in any form). Still to see: the
   kit through a real install (item 1), and the model swap's driver-host check (SYS-06), which no simulation
   runs.
3. **The known gaps, listed for testers: drafted, for Ben to read.** Every unknown is in
   `docs/OPEN-QUESTIONS.md` (89 questions, each with the kit step that answers it), and the README, the
   installer's pages and both instruction files say it is untested on hardware. The short list a tester reads
   first is `CHANGELOG.md`'s "Known gaps: read this first", in `[0.1.0]`, so it becomes 0.1.0's release
   notes: what has never been tried, what isn't there on purpose, and what to send back. The same list, worded
   the same, opens both instruction files in the zip ("KNOWN GAPS: READ THIS FIRST" in `README.txt`,
   "LO QUE AÚN FALTA: LÉELO PRIMERO" in `Español/LEEME.txt`), each pointing to the other. Done when Ben has
   read it.
4. **The release notes say it is untested: done, in the procedure.** `docs/RELEASING.md` section 5 writes
   "**Not yet tested on hardware:** no Sixty-series mixer has been available to test this release on." into every
   release's notes until one is tested, and publishes it with `--prerelease` [read]. The README's banner, the
   installer's Welcome pages and `README.txt`/`Español/LEEME.txt` say the same [read]. For
   0.1.0 itself, the release PR sets `VERSION` to `0.1.0` and closes the CHANGELOG's section as `## [0.1.0]`,
   which the notes take (`docs/RELEASING.md` section 2).
5. **Install and uninstall verified: open.** Done once, on 2026-12-03, from the phase 6 package, on a Mac with no
   mixer [measured: macOS 27.0.1, Apple silicon]: the receipt listed exactly the payload, and the uninstaller left
   the Mac as it was (phase 5, above). Since then the package has gained the control panel, `sixtypanel`, the kit
   and the diagnostic, which haven't been through an install. To do: install and uninstall the 0.1.0 release
   package from a clean checkout, by `docs/RELEASING.md` section 6 (the receipt, the binaries, the log's
   `SixtyDevice 0.1.0 (release)` line, the MIDI plug-in starting), and the uninstaller leaving nothing behind;
   the run-through (item 1) covers the debug package, not this one.
6. **From the first full release, every change is a PR: decided, not yet in force.** Ben's decisions (2026-12-03,
   the "First release" row above; 2026-12-07: "Just get everything you build onto main and then cut another
   pre-release when it's finished"): while releases are pre-releases, commits go straight to `main`; from the
   first full release, every change is a PR and users get released versions, by `docs/RELEASING.md`. `main` has no branch protection today [measured: GitHub's
   branch-protection API answers 404 "Branch not protected"]: whether to turn it on with the switch is Ben's call.

Ben will ask Sixty-series owners to test and report back. He approved the design in
`docs/COMMUNITY-TESTING.md` on 2026-12-03 (its section 7: one issue form per model, a packaged double-click test
kit, English and Spanish for what testers read, debug builds only when a maintainer asks, the first
pre-release `0.1.0`, credit by GitHub handle on request). Built:
- `sixtydiag`, the one-command diagnostic: one file that collects only this driver's and the mixer's facts,
  runnable from the download before installing;
- `sixtykit`, the test kit, with two roles in one run: it checks what is built, step by step, as hwtest does,
  and it answers every `auto:` and `guided:` question in `docs/OPEN-QUESTIONS.md`, in the test script's order
  (no cables, MIDI, audio out and in, the loopback, sleep and replug, Serato DJ Pro 2.5.5, uninstall), into
  one zip: `results.json`, keyed by question ID with the test configuration (`docs/KIT-RESULTS.md`), the raw
  captures and the driver's log. It sends the mixer only the read-only queries and the MIDI Serato sends on
  connect, plays tones at -30 dBFS, stops safely without a usable mixer, carries on after a stop, and keeps
  nothing private. A simulation of the mixer, driver, CoreAudio, CoreMIDI and tester lets `make kittest` check
  the whole run with no mixer;
- `tools/kit/ingest.py`, which shows a tester's results by question with drafts of the [measured] tags;
- an issue form per model and a catch-all (`.github/ISSUE_TEMPLATE`);
- results recorded as [measured] with the test configuration, never the tester's details;
- the rules of what may never be asked: no firmware writes, no ⚠ commands, no MIDI of unknown effect.

### The simulated mixer: a permanent harness

Ben may never own a Sixty-series mixer, so the project keeps a simulated one for good (Ben, 2026-12-03;
`docs/SIMULATOR.md`): a debug driver that stands in for a mixer with no USB device, so the driver and every
client (Audio MIDI Setup, the control panel, the MIDI driver, the Api frameworks, the latency tools, the test kit)
can be run end to end without one. It replaces the mixer's USB pipe and nothing above it, takes its canned facts
from one tagged data file, and marks everything it touches as simulated, so it can never pass for a mixer or reach
a tester. When testers' results make a fact [measured], the data file changes and the simulation follows.

It is SL-family-shaped: it stands in at the HID boundary the SL 2, SL 3 and SL 4 drivers share with this one (the
report layout, `hid_cmd`, `hid_report`, `unsol_push`, the IO entry points), so in the unified build (section 7)
the same simulator could serve the SL boxes with facts files of their own. That isn't built now.

---

## 9. Facts that need a real mixer

Every open question, from this table, the docs and the code, with how a tester's run answers it: `docs/OPEN-QUESTIONS.md`.
One run, #8 on a Sixty-Four, has answered some for that model ("Measured so far", at the top); each stays open for the others.

| Fact | Why it matters | Best evidence so far |
|---|---|---|
| The samples are float32 little-endian, ±1.0, both ways | The engine's sample path | [read] descriptors and Rane's kext code; [measured on a Sixty-Four: #8] |
| The channel order, per model | Every channel name, and Serato's routing | [read] Rane's owner's manuals and Serato's endpoint order; [measured on a Sixty-Four: #8] |
| Streaming starts with `0x36` and alt 1 alone | Stream start | [read] Rane's kexts do only that; [measured on a Sixty-Four: #8] |
| The 5/6/7-frame packet pattern, and the two stale capture packets | The capture check and the first-millisecond discard | The two stale packets [read] in the FX2 code; the 5–7-frame window [read] in Rane's kext (`DoInputCopy` takes 240–383 bytes); the pattern, 6 with the odd 5 or 7, [inferred] from the SL 4, where it is [measured] |
| Whether the early read works on float data | Capture latency | [inferred]; [measured on a Sixty-Four: #8] |
| Port status, A/B indexes, and changeover with two computers | Dual-USB models | [read] the port-status code; the indexes [measured on a Sixty-Four: #8], a changeover not tried |
| Which MIDI messages the mixer sends and accepts, on which channel before rewriting | The MIDI driver, and Serato's mappings | [read] Serato's mappings and Rane's plug-ins; some of the Sixty-Four's controls [measured: #8, MIDI-01] |
| Whether the Sixty-Four answers Serato's handshake, how fast, and whether it needs `init_midi_string` first | Serato on the Sixty-Four | [read] the key in its ARM code; it does, in 12.2 ms median, with no need of it [measured: #8] |
| What `F0 17 20 01`, `F0 17 55 00`, `B0 2E 7F` and HID `0x44` (Sixty-Eight only) do | Completeness | firmware only; after `B0 2E 7F` the tester of #8 saw nothing change on a Sixty-Four [measured] |
| Sysex longer than 58 bytes: split across reports? | Hidi carriage | unknown; none longer than 26 bytes came from a Sixty-Four [measured: #8] |
| The firmware version query (`0x01`) and the update path on each model | `sixtydump`; `sixtyflash`, in the repository only (decision 5) | [read] the same opcodes and flow as the SL 4; the query [measured on a Sixty-Four: #8] |
| Whether the Sixty firmware answers the `0x37` challenge as the SL 4's does | Serato on the Api models | [read] Rane's Api forwards it |
| The Sixty-Two Z's PID | The model table | [inferred] the Sixty-Two's |
| Latency | The engine's figures | 7.646 ms round trip at a 32-frame buffer [measured on a Sixty-Four: #8] |
| The loopback route: a mixer channel on its USB input reaches USB In "Record" (11–12) through the program mix and record bus, at a usable level | The latency and glitch tests, and `hwtest --loopback` | [inferred] from the channel names (`tools/latency/README.md`); it does, at +1.65 dB [measured on a Sixty-Four: #8] |

---

## 10. Decisions

Ben answered the plan's open questions on 2026-12-03:

1. **One HAL plug-in for all four models** (section 3): yes.
2. **One package for all four models:** yes. It installs the three frameworks and four stub kexts whichever
   mixer you own. Serato consults only the attached mixer's [inferred].
3. **Bundle and package IDs:** on the GitHub account the repo lives on, `io.github.ben-xo.*`, following the SL
   repos' pattern otherwise. The log subsystem follows the SL repos' current `com.rane.slN`, so
   `com.rane.sixty`; the planned move off `com.rane.*` isn't made early (section 7).
4. **`SixtyFourApi` isn't built:** agreed.
5. **`sixtyflash` stays out of the package and the download** (Ben, 2026-12-04), as does the rest of
   `tools/firmware`: `tools/check-package.sh`'s check 6 fails if any firmware tool is in either. It stays in the
   repository with every flasher safety check from the SL 4 and SL 2 #38 (phase 6), and its tests (`make
   flashargstest`); its docs say plainly that it hasn't been used on a mixer. **Later:** a guided flasher test
   with a volunteer, supervised by a maintainer, under a run plan Ben approves (`docs/OPEN-QUESTIONS.md`, FW).
6. **No driver-side output volume:** a device with a physical volume control gets none from the driver. The
   Sixties get none, because they have faders and a master level; the SL 4 keeps its own (section 4).
7. **The engine split:** port the single SL 4 file now, and follow the SL repos' `engine.m`/`device_*.m` split
   when it lands.
8. **The MP25 and MP26** stay out. The model table leaves room for them.
