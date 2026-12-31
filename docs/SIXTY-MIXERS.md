# The Sixty-series mixers

What is known of the Rane Sixty-One, Sixty-Two (and Sixty-Two Z), Sixty-Four and Sixty-Eight themselves: what has been
measured on them, the platform they share with the Rane SL 4, what tells the four apart, and which channel each USB
pair reaches. What the driver does with it is in `docs/SIXTY-AUDIO-ENGINE.md`; the mixers' commands and firmware
are in `docs/SIXTY-COMMANDS.md`, and their MIDI is in `docs/SIXTY-MIDI.md`. The questions still open, each with how a
tester's run answers it, are in `docs/OPEN-QUESTIONS.md`.

The facts come from Rane's 2.0.0b3 Mac drivers, the firmware inside them, or Serato DJ Pro 2.5.5's device
descriptions and code, except those measured on a mixer. Each fact is marked:

- **[read]**: taken from Rane's or Serato's binaries, descriptors or firmware, or Rane's manuals. The file and symbol,
  address or page is given.
- **[measured]**: checked on a mixer, with a test report behind it, naming the report and its test
  configuration. A measurement holds for the model and configuration it was made on, not the other models.
- **[inferred]**: reasoning from what was read.

"The SL 4" means the Rane SL 4 driver, [pepeleedj/Rane-SL4-macOS-ARM-Driver][sl4], at its 1.4.0 release.

## Measured so far

From #8 [measured: Sixty-Four, firmware 1.11, macOS 27.2.1, Apple silicon, USB port A through one hub, driver and
test kit 0.1.1; `tools/kit/ingest.py`'s grading, by `docs/OPEN-QUESTIONS.md` question ID], on the Sixty-Four only
(the Sixty-Eight's report, #11, and the two Sixty-Twos', #12 and #13, are below):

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
about the Sixty-One.

From #11 [measured: Sixty-Eight, firmware not given, macOS 27.2.1, Apple silicon, through one hub, driver 0.2.0;
the tester's own report, no test kit], on the Sixty-Eight only: Ableton Live 12 found it as `SIXTY-EIGHT` with 12
inputs and 10 outputs, as `plugin/SixtyModels.h` gives them; it played cleanly at a 32-sample buffer at 48 kHz, with
2.83 ms input, 4.21 ms output and 7.04 ms overall latency as Live reports them (the driver's reported latency, not a
loopback measurement: LAT-01 stays open for it); the analogue channels and the booth output worked. Everything else about
the Sixty-Eight stays [read] or [inferred].

From #12 [measured: Sixty-Two, firmware 2.53, macOS 26.7.1, Apple silicon, USB port A through two hubs, driver and test
kit 0.2.0; the kit's results by `docs/OPEN-QUESTIONS.md` question ID, checked against its captures and the driver's
log], on the Sixty-Two only. The run ended at the sleep step, so nothing after that is known:

- **USB and HID:** product `Rane SIXTY-TWO`, product ID `0x0009`, serial `RH.01.00`, bcdDevice `0x0100` running its
  firmware (USB-02), which Serato's lookup finds (USB-03); the interfaces are the Sixty-Four's (USB-01, in part). Every
  reply came within 6.1 ms (HID-02), `0x41`'s in 4.6 ms median (HID-04). `0x01` gives 2.53, build stamp `558ca6c4`
  (FW-01); `0x13` `[5]` is 0 (FW-02), `0x45` `[5]` 0 on port A (PORT-01, in part).
- **The mixer's reports:** all 52 843 carry `1C C5 00 09` (HID-03), and all are `0x40` but one of type `0x00`: a beat
  clock with a version reply's bytes over it (`docs/SIXTY-AUDIO-ENGINE.md`, bug catalogue entry 10). They came from the
  connect on after a replug, with no gap (START-03, START-04).
- **Audio:** a stream starts with `0x36` and alternate setting 1 alone (START-01), and the early capture read works,
  with no input dropouts (CAP-02). Playback 1-2 plays on `DECK 1` and 3-4 on `DECK 2`, at the `SOURCE` position `A`
  (CH-01, CH-02); the FlexFX insert's return, 7-8, reaches `Record In` at 0.0 dB (CH-05, the return only).
- **The panel:** the headphone jacks on the front are labelled `HEADPHONES` (PANEL-01), and each channel fader's
  reverse switch `REVERSE` (PANEL-02).
- **MIDI:** every control sends on channel 1, with the number in Rane's Sixty-Two owner's manual, pp. 30-31 (MIDI-01):
  crossfader CC 0, faders CC 83 and 84, `DECK 1`'s `HIGH` CC 101, `CUE` notes 69 and 70, `DECK 1`'s `FLEXFX` note 68,
  `USB INSERT` note 31, and the input selectors CC 116 and 117: 1 on `A`, 2 and 3 on `PH / CD`, 4 on `B`. The state dump
  is 10 reports within 38 ms, with the BPM sysex (MIDI-05). The mixer sends beat clock, an `F8` every 24.5 ms median,
  all the time (MIDI-09, in part). No running status in 6 373 messages (MIDI-04). A request through CoreMIDI is answered
  in 15.5 ms median (LAT-03).
- **The Mac:** the MIDI driver works from inside MIDIServer's sandbox (SYS-01), and its device keeps its unique ID
  across a replug (SYS-02). The mixer comes back after an unplug, idle in 4.3 s and while streaming (SYS-05); at 2 of 3
  connects the first open was refused and the second worked. macOS 26.7.1 hosts the driver in a process of its own
  (SYS-09). Both slices of `SixtyTwoApi` open, give the port status and bring the state dump (API-02, API-03, in part).

From #13 [measured: another Sixty-Two, firmware 2.53, macOS 26.6.2, Apple silicon, connected directly, driver and test
kit 0.2.0; the kit's results by question ID, checked against its captures and the driver's log], on the Sixty-Two only.
The cable was on USB port A up to Serato's controls step and on port B after it, for all the audio below. Where it asked
what #12 had, the answers agree, but for the insert's return:

- **Audio:** the loopback works, at +0.94 dB (CH-06). No glitch, gap or level drop in 29 s, idle, with no `0x37`
  heartbeat (START-02, PLAY-01, in part); no stale audio in 5 runs (START-05, in part); every stream of 42 with only
  finite samples (FMT-03); two levels 6.02 dB apart come back 6.02 dB apart (FMT-01). The clock ran at 47 998.39 Hz,
  −33.5 ppm, over 30 s (FMT-05, in part). A stream starts with exact zeros, 2 847 frames of them (START-06).
- **The round trip** is 7.313 ms at a 32-frame buffer, 8.646 ms at 64, 11.313 ms at 128 and 27.313 ms at 512, 2.4 to
  2.5 ms of it hidden (LAT-01).
- **The channels:** playback 1-2 plays on `DECK 1` and 3-4 on `DECK 2` at the `SOURCE` position `B` too (CH-01, CH-02).
  They come back on `PGM 1 In` and `PGM 2 In`, and both on `Record In`; `Deck 1 In` and `Deck 2 In` don't carry them.
  Playback 5-6 plays through the `USB AUX` section's `LEVEL` to the main mix and `Record In` (CH-05). The insert's
  return, 7-8, reached no input this time, though the tester wrote that the main meter showed it: why is [unknown].
- **The Mac:** it comes back after the Mac sleeps, on the same port (SYS-04), and after an unplug, idle and while
  streaming; no open was refused (SYS-05). `0x45` `[5]` is 0 on `USB A` and 1 on `USB B` (PORT-01).
- **Serato DJ Pro 2.5.5:** it offered no install of Rane's driver (SERATO-01) and followed the faders and the input
  selector (SERATO-04), the selector on port B too (SERATO-05), and the mixer's `FLEXFX` and `CUE` lamps followed it
  (MIDI-08, in part). The mixer's BPM didn't follow it: the mixer was on its manual BPM source
  while Serato ran [inferred: byte 4 of its BPM sysex], and it follows Serato only on source `S` [read: Rane's Sixty-Two
  owner's manual, p. 20], so that is the cause [inferred] (SERATO-07; `docs/SIXTY-MIDI.md`, "The BPM sysex").
- **The first stream didn't start:** the kit's first start failed after 180 s with CoreAudio's error `0x10004003`, and the
  driver's log has no start in that time. macOS was holding it for its microphone question [inferred]; the driver had
  no part in it.

Not settled by #12 or #13: what each record pair carries with a source playing (CH-03, CH-04), and full scale (FMT-02);
the insert's send, and its return, on which they differ (CH-05); timecode control in Serato DJ Pro 2.5.5 (SERATO-02) and
the `0x37` challenge (API-01); the mixer's BPM following Serato (SERATO-07); a full-speed link (USB-05); anything under
load (PLAY-01, LAT-02); and a second computer.

## The platform is the SL 4's

Rane built the Sixty-series mixers and the SL 4 on one platform, and wrote one code base for all of them:
- the same kext classes, Api framework and control panel;
- the same FX2 + ARM + FPGA hardware;
- the same firmware format and update procedure.

The evidence for each, all [read]:

- **USB:**
  - Interface 1 is isochronous asynchronous OUT on EP `0x06`.
  - Interface 2 is isochronous IN on EP `0x82`, with implicit feedback.
  - Interface 3 is HID on EP `0x81` IN / `0x01` OUT, with 64-byte reports.
  - Interfaces 0, 1 and 2 are vendor class `0xFF`, with UAC2-shaped class descriptors; interface 3 is HID
    class `0x03`.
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

### How they differ from the SL 4

| | Sixty-series | SL 4 |
|---|---|---|
| Samples | 32-bit float, ±1.0 | 24-bit integer in a 4-byte slot |
| Channels, Sixty-One and Sixty-Two | 8 out, 12 in | 10 out, 10 in |
| Channels, Sixty-Four and Sixty-Eight | 10 out, 12 in | 10 out, 10 in |
| Packets | at most 7 frames | 13 frames (96 kHz) |
| Rate | 48 kHz, fixed | 48 or 96 kHz |
| Thru | none | notes `0x5C`–`0x5F` |
| MIDI | part of the product | none |

The evidence, all [read]:

- **Samples:** IEEE float, little-endian, full scale ±1.0: `bmFormats 0x4`, subslot 4, 32 bits in each firmware's
  AS descriptors; Rane's `clipOutputSamples` clamps to ±1.0 and stores the float, and `convertInputSamples` is a plain
  copy (`SIXTY-EIGHT.10.9.kext` `0x2A60`, `0x63BE`).
- **Channels:** the AS descriptors.
- **Packets:** the endpoint descriptors. `wMaxPacketSize` is 224 or 280 out and 336 in, so at most 7 frames per
  microframe; the SL 4's is 520 both ways.
- **Rate:** an internal fixed clock, by the clock source descriptor; no `0x4A` or `0x4B`; no rate methods in the kexts,
  by a diff of their symbols; Serato's `sample_rate HZ48000`. The SL 4's rate comes from its switch.
- **Thru:** the mixers are mixers. Notes `0x5C`–`0x5F` are lamp notes on the Sixty-Eight (the Sixty descriptions; the
  kext).
- **MIDI:** Rane ships a CoreMIDI driver per mixer (`*MidiDriver.plugin`), and Serato reads the mixer's controls over
  MIDI: its descriptions hold 23–553 MIDI mappings per mixer.

The Sixty-Four goes further: Serato connects to it by a MIDI handshake, not through an Api framework
(`docs/SIXTY-MIDI.md`, "The Sixty-Four's handshake").

## The mixers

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
| Serato's driver check, in `/Library/Extensions/` | `SixtyOne.10.9.kext` | `SixtyTwo.10.9.kext` | `SixtyFour.10.9.kext` | `SIXTY-EIGHT.10.9.kext` |
| Firmware in Rane's 2.0.0b3 package | 1.20 | 2.53 | 1.11 | 1.40 |

All [read]: the FX2 descriptors in each firmware image, Rane's kexts and MIDI plug-ins, and Serato 2.5.5's
descriptions. The Sixty-Two Z has no Serato description of its own. It probably reports the Sixty-Two's PID
[inferred].

Common to all four [read]:
- the serial string is the constant `"RH.01.00"`, as on the SL 4;
- running firmware is bcdDevice `0x0100`, and the updater is `0x9900`;
- Rane's kexts match only the main PID, never the alternate one.

The driver covers these four. Rane's MP25 and MP26 stay out; the model table (`plugin/SixtyModels.h`) leaves room for
them (Ben, 2026-12-03).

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
Which signal a Deck or PGM input carries is chosen on the mixer or in Rane's control panel, by model ("Which channel
each USB pair reaches", below).

### Which channel each USB pair reaches

"Deck *n*", "PGM *n*", "Aux", "USB Insert" and "Record" are Serato's names for pairs of USB channels. They are
names, not places, and not the mixer's labels. Which channel a playback pair reaches is set on the mixer, and
differently on each model; where what a record pair carries is set is given under each mixer, and on the Sixty-One and
Sixty-Eight it isn't on the mixer [read: Rane's owner's manuals, the pages given]:

**The Sixty-One** (its manual's pages):

- Playback 1-2 ("Deck 1 Out") and 3-4 ("Deck 2 Out") play on whichever channel's `SOURCE` selector picks them: the
  position marked with the USB symbol and `1` picks 1-2, with `2` picks 3-4, on `DECK 1` or `DECK 2` (pp. 12-13).
- Playback 5-6 ("Aux Out") is the section headed by the USB symbol and `AUX`; 7-8 ("USB Insert Out") is the return of
  the FlexFX bus's USB insert (pp. 12, 14, 16).
- Record 1-2 ("PGM 1 In") is `DECK 1` after its fader and the crossfader; 3-4 is `DECK 2`'s (pp. 12, 16-18).
- Record 5-6 ("Deck 1 In") is input PH/CD 1 or 2, before the selector; 7-8 ("Deck 2 In") is PH/CD 3 or 4
  (pp. 12, 16-18).
- Record 9-10 is the FlexFX bus's USB insert send; 11-12 ("Record In") is the main mix or the mic
  (pp. 12, 16-18).
- Rane's control panel alone sets the record pairs' choices (pp. 12, 16-18), and this driver has no such setting.

**The Sixty-Two** (its manual's pages):

- Playback 1-2 plays on `DECK 1` (the left channel) only, and 3-4 on `DECK 2`, at the `SOURCE` position marked with the
  USB symbol and `A` from the computer on `USB A`, or `B` from the one on `USB B`. The position also sends the
  channel's MIDI to that port (pp. 12-13).
- Playback 5-6 is the USB `AUX` section, both ports summed; 7-8 is the FlexFX insert return (pp. 12, 15, 18).
- Record 1-2 ("PGM 1 In") is `DECK 1` after its fader and the crossfader; 3-4 is `DECK 2`'s (p. 12).
- Record 5-6 ("Deck 1 In") is input PH/CD 1 or 2, before the selector; 7-8 ("Deck 2 In") is PH/CD 3 or 4 (p. 12).
  Which one is set in each channel's `SHIFT` and `CUE` menu on the mixer, or in Rane's control panel (pp. 22-23).
- Record 9-10 is the FlexFX bus's USB insert send (p. 12).
- Record 11-12 ("Record In") is the main mix or the mic, set in the mic's options menu on the mixer, or in Rane's
  control panel (pp. 12, 22-23).

**The Sixty-Four** (its manual's pages):

- Each playback pair plays on one channel only, and each position also routes that channel's MIDI (p. 12):

  | Pair | Channel, from the left | On port A | On port B |
  |---|---|---|---|
  | 1-2 | the leftmost (`DECK 3`) | `3A` | `3B` |
  | 3-4 | the second (`DECK 1`) | `1A` | `1B` |
  | 5-6 | the third (`DECK 2`) | `2A` | `2B` |
  | 7-8 | the rightmost (`DECK 4`) | `4A` | `4B` |

  Each position is marked with the USB symbol and those characters. The leftmost channel has `3` at its top and
  `DECK 3` above its fader.
- Playback 9-10 is the FlexFX insert return, through `A INSERT` or `B INSERT` (pp. 17, 23).
- Record 1-2 to 7-8 are each channel's, from the left: its PH/CD input before the selector, or its signal after the
  fader, set in its `SHIFT` and `CUE` menu or the control panel (pp. 23, 25).
- Record 9-10 is the FlexFX insert send; 11-12 is the main mix, `MIC 1` or `MIC 2` (pp. 23, 25).

**The Sixty-Eight** (its manual's pages):

- Playback 1-2 and 3-4 play on whichever of `PGM 1` and `PGM 2` picks them: `PGM 1 SOURCE` and `PGM 2 SOURCE` each offer
  the USB symbol with `1` (1-2) and `2` (3-4). 5-6 and 7-8 play likewise on `PGM 3` or `PGM 4`, at the USB symbol with
  `3` or `4` (pp. 10, 12, 20).
- Playback 9-10 is the FlexFX insert return, `5 INSERT` (pp. 16, 20).
- Record 1-2 to 7-8 are `PGM 1` to `PGM 4` in turn: PH/CD *n*, PGM *n* POST or AUX *n* (pp. 20, 22).
- Record 9-10 is the FlexFX insert send; 11-12 is the main mix, MIC 1 or MIC 2 (pp. 20, 22).
- Rane's control panel alone sets the record pairs' choices (pp. 20, 22), and this driver has no such setting.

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
- **On a Sixty-Two, checked** [measured: "Measured so far"]: playback 1-2 and 3-4, at port A's positions (#12) and port
  B's (#13), and that the faders' and input selectors' CCs run from the left (both).
- **Still open** (CH-01 to CH-03, MIDI-01): the Sixty-One and Sixty-Eight (#11's Sixty-Eight played through its
  analogue channels, without the kit's per-channel check); on the Sixty-Two, the record
  pairs with a source playing; on the Sixty-Four, port B's positions, and the order of the EQ and filter CCs beyond the leftmost channel's.

### Endpoint names are not panel names

The driver keeps Serato's names for the USB pairs, because Serato finds the channels by them; they are names for the
Mac's channels only. On the Sixty-One and Sixty-Two, "Deck 1 In" (record 5-6) carries input PH/CD 1 or 2 before the
selector, while the panel's `DECK 1` channel is "PGM 1 In" (record 1-2) [read: Rane's Sixty-Two owner's manual, p.
12]. So no prompt or user-facing doc uses an endpoint name for a physical channel or control
(`docs/SIXTY-AUDIO-ENGINE.md`, "Channel names are Serato's").

A tester is told a channel by its place from the left and its labels as printed ("the leftmost channel
(labelled 'DECK 3' above its fader, '3' at its top)" on the Sixty-Four), never by a Serato deck number alone;
where Serato's deck matters, it is given under both numberings (`tools/latency/README.md`,
`docs/COMMUNITY-TESTING.md`).

## Two USB ports

On the Sixty-Two, Sixty-Four and Sixty-Eight each port is its own FX2. A computer sees the mixer through one port, as
with the SL 4's ports A and B [read: descriptors; port status from HID `0x45` is `{thisPort, otherPort}` with 0 none,
1 A, 2 B, `_RH_get_usb_port_status` in each framework]. The engine reports the port as the SL 4's does. How two DJs
change over, and Serato's bridge packets, are in `docs/SIXTY-COMMANDS.md`, "Two computers on one mixer" [read].

[sl4]: https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver
