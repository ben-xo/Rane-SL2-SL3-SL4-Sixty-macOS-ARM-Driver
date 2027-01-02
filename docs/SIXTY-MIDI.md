# The Sixty-series mixers' MIDI: Hidi, the driver plug-in and the Sixty-Four handshake

Every Sixty-series mixer sends its controls as MIDI, and Serato DJ Pro reads them as MIDI, even on the mixers it
also reaches through an Api framework. This doc gives what is known about that MIDI, and how
`SixtyMidiDriver.plugin` (`midi/`) carries it.

Facts are marked:
- **[read]**: from Rane's 2.0.0b3 Sixty drivers or Serato DJ Pro 2.5.5, with the binary and address. Rane's MIDI
  plug-ins are `<model>MidiDriver.plugin` (for example `SixtyTwoMidiDriver`); addresses are in their x86_64
  code. Serato's are VM addresses in its x86_64 binary.
- **[measured]**: checked on a Mac or a mixer, with the report and its test configuration named. What has been
  measured on a mixer is in `docs/SIXTY-MIXERS.md`, "Measured so far".
- **[inferred]**: reasoned from what was read.

## What Serato DJ Pro needs [read]

- **Port names.** Serato's RtMidi names a port by its endpoint's name, or its entity's, with the device's name
  before it unless the name already starts with it (`0x100b9c00b`). It maps the result through a table
  (`0x100b96d4d`) from Rane's MIDI device names to the mixers' USB product strings, case-exact:
  `SixtyOne` → `Rane SIXTY-ONE`, `SixtyTwo` → `Rane SIXTY-TWO`, `SixtyFour` → `Rane Sixty-Four`,
  `SIXTY-EIGHT` → `Rane SIXTY-EIGHT`. A name already equal to a product string is used as it is.
- **The mixer's description.** It looks the product string up as an IORegistry name (`IOServiceNameMatching`,
  `0x100b9aaf0`), reads `idVendor` and `idProduct` there, and picks the device description with that
  `vendor_id` and `product_id` (`0x100301bf0`, `0x100b9dc4c`). The IORegistry entry is the USB
  device's own, named by the OS from its product string [inferred; measured on a Sixty-Four: #8], so this needs nothing
  from the driver beyond the name.
- **Input and output together.** It groups ports by the unique ID of the MIDI device that owns them
  (`0x100b9ac57`), so the source and the destination must belong to one driver-owned device.
  Rane's plug-ins create exactly that, with manufacturer "Rane".

### What travels over MIDI

Serato reads every mixer's controls as MIDI, even on the Api models:

- input source and thru state (CC 116/117 conditions in the descriptions);
- fader and EQ positions;
- BPM sysex, each way ("The BPM sysex", below);
- the active USB port (Sixty-Eight).

The rest of what travels is Hidi, `init_midi_string` and the Sixty-Four's handshake, each below.

## Rane's MIDI plug-ins [read]

- One per model, x86_64 only, Apple's sample USB MIDI driver framework with a Rane subclass. MIDIServer on Apple
  silicon is arm64e, so it can't load them [inferred].
- **What they create** (`CreateDevice`, `SixtyTwoMidiDriver` `0x5090`): one device per mixer, with
  `MIDIDeviceCreate(name, "Rane", model = name)`, and one entity of that name, not embedded, with one source and
  one destination. The names are `SixtyOne`, `SixtyTwo`, `Rane Sixty-Four` and `SIXTY-EIGHT`. Endpoint names
  aren't set, so the endpoints take the entity's. The sample framework also sets `USBVendorProduct`,
  `USBLocationID` and `SerialNumber` on the device, and marks a device whose mixer is unplugged offline
  (`kMIDIPropertyOffline`, `0x3fbe`–`0x3ff1`).
- **How they reach the mixer:** through the model's Api framework (`RH*_send_hidimsg` out, the Hidi callback
  in), whose kext sends HID `0x41` and receives the mixer's `0x40` reports. The USB pipes the sample framework
  opens carry nothing.

### Hidi

A Hidi message is a length byte and up to 58 raw MIDI bytes (Rane's `RH_hidimsg_data_t`). One travels in one
64-byte HID report: `[0]` opcode (`0x41` to the mixer, `0x40` from it), `[1..4]` tag, `[5]` length, `[6..63]`
the bytes. So 58 bytes is the most a report holds. Rane's kexts refuse a longer message (`SixtyTwo.10.9`
`0x5de3`, `cmpl $0x39`).

### What the plug-ins do to the bytes

- **Mixer to host** (`HandleHidiMessageCallback` `0x5600`, `ConvertToMidi` `0x5940`, `USBMIDIHandleInput`
  `0x51f0`): copy the bytes, apply the real-time filter and the channel handling (below), then cut them into
  packets by a length table per status nibble (`0x6d90`): sysex goes one byte per packet, and a data byte with
  no status before it becomes a packet of its own.
- **Host to mixer** (`PrepareOutput` `0x53b0`, `USBMIDIPrepareOutput` `0x5480`, `ConvertFromMidi` `0x5ac0`):
  pack bytes by the same lengths into a buffer that allows up to 61 bytes, apply the real-time filter and the
  channel handling (below), and send.
- **The real-time filter** drops `F8 FA FB FC FE FF` (bit `b − 0xF8` of `0xDD`); `F9` and `FD` pass.
- **Sysex is never parsed.** The Hidi parsing helpers in the plug-ins are never called.

### Per model

| | Sixty-One, Sixty-Eight | Sixty-Two, Sixty-Four |
|---|---|---|
| Channel, mixer to host | moved to the MIDI out channel (`outChannel − 1` as the low nibble of `80`–`EF`), except a message on channel 2 (low nibble 1), which passes as it is (`SixtyOneMidiDriver` `0x566d`–`0x5685`, `ConvertToMidi` `0x59f5`–`0x5a12`; `SixtyEightMidiDriver` `0x567d`–`0x5695`, `0x5a05`–`0x5a22`) | left as it is (Rane's "leave it" value `0x63`, `SixtyTwoMidiDriver` `0x5660`) |
| Channel, host to mixer | a message on the MIDI in channel goes to channel 1 (the low nibble cleared); every other channel passes as it is (`SixtyOneMidiDriver` `0x5449`–`0x545f`, `ConvertFromMidi` `0x5b58`, `0x5bf0`–`0x5c05`; `SixtyEightMidiDriver` `0x5459`–`0x546f`, `0x5b68`, `0x5c00`–`0x5c15`) | left as it is: both of `ConvertFromMidi`'s paths copy the byte (`SixtyTwoMidiDriver` `0x5af8`, `0x5ba5`–`0x5bca`) |
| MIDI off | channel 0 drops everything that way (`0x5675` from the mixer, `0x5457` to it) | — |
| Real-time bytes | always dropped, both ways (`0x53a3`) | gated by the beat-clock setting: send gates mixer to host, receive gates host to mixer (`0x537b`–`0x5387`) |

The settings belong to the host, not the mixer. Rane's kexts keep them per model and default to channel 1 both
ways and beat clock {send 0, receive 1}. Here the HAL plug-in keeps them per model, as the `'sixc'` property.

**The channels Serato DJ Pro 2.5.5 maps** [read: its descriptions, the `channel` attribute of every MIDI
mapping]: the Sixty-One 1; the Sixty-Two 1 and 3–6; the Sixty-Four 1–4; the Sixty-Eight 1 both ways and 2 from
the mixer only, where its four channels' FLEXFX buttons are notes 80, 82, 84 and 86. With Rane's default settings the
Sixty-Eight's channel-2 notes reach Serato on 2 and the rest on 1, as Serato maps them. So the Sixty-Eight
sends its FlexFX buttons on channel 2, and the Sixty-One and Sixty-Eight send their other controls on a channel other
than 2, most likely 1, the channel the Sixty-Two's and Sixty-Four's mixer controls arrive on unchanged [inferred].
With the out channel set to anything but 1, Serato's mappings match only the Sixty-Eight's FlexFX notes, and none of the
Sixty-One's controls, with Rane's plug-ins as with this driver.

`sixtypanel` and the Sixty Control Panel show only the settings that change the model's MIDI (the model
table's `offers`, `plugin/SixtyModels.h`): the channels on the Sixty-One and Sixty-Eight, the beat clock on the
Sixty-Two and Sixty-Four. `SixtyTwoApi` still gets and sets the Sixty-Two's channels, and the driver keeps
them for its clients, but its MIDI keeps the channels the mixer sends on whatever they are.

### Serato's `init_midi_string` [read: Serato's device descriptions]

| Model | Messages |
|---|---|
| Sixty-Two, Sixty-Eight | `B0 2E 7F`, `F0 17 04 F7`, `F0 17 20 01 F7`, `F0 17 55 00 F7` |
| Sixty-One | the three sysex only |
| Sixty-Four | `B0 2E 7F`, `F0 17 04 F7` |

`F0 17 04 F7` asks the mixer for every control's state (Rane's `RH_SYSEX_COMMAND_GET_ALL`), as on the SL 4. The other three mean
something to the firmware alone; what they do needs a mixer to find out. The driver passes them through as they
are, in one Hidi message.

### The BPM sysex

- **From the mixer:** `F0 17 54`, eight data bytes, `F7`: in the state dump, at each change of the BPM by hand, and at
  each step of the beat multiplier [measured: #12, #13]. Counting `F0` as byte 0:

  | Byte | What |
  |---|---|
  | 3 | 0 in all of them [measured] |
  | 4 | the BPM's source: 0 manual (`*`), 1 Serato (`S`) [inferred: 0 with every tapped BPM; 1 only after a `FLEXFX` button, which the manual says selects `S`] |
  | 5–8 | the BPM × 100, a nibble a byte, the highest first: `02 06 05 02` is 98.10 [measured: it fits the tapped tempos and the beat clock's rate; Serato reads the same four, as "Nibble Bytes" [read: its Sixty-Two and Sixty-Four descriptions]] |
  | 9 | 0 in all of them [measured] |
  | 10 | the beat multiplier, by its place in the manual's list from 1/16 = 0 to 64/1 = 11, so 5 is 1/1 [inferred: one step at each press of the `BEAT` joystick] |

- **To the mixer:** Serato sends its decks' BPMs as `F0 17 53 …` [read: its Sixty-Two, Sixty-Four and Sixty-Eight
  descriptions, sysex key `1753`]. It hasn't been seen on a mixer: the test kit can't see what another program sends.
- **When the mixer follows it:** the Sixty-Two and Sixty-Four show the source after the BPM, `*`, `S`, `A` or `B`, and
  follow Serato only on `S`. Two things select it: a `FLEXFX` button with no other one on, on a channel playing a track
  with a BPM in Serato; or `TAP` held and the `BEAT` joystick moved. Tapping a tempo goes back to `*` [read: Rane's
  Sixty-Two owner's manual, p. 20; Rane's Sixty-Four owner's manual, pp. 19-20]. The Sixty-Eight has no source letter: with no
  other channel on the FlexFX, a channel's `FLEXFX` button makes it follow, and its `*` flashes while it does [read:
  Rane's Sixty-Eight owner's manual, p. 18].
- **120.00 on source 1 isn't Serato's BPM.** Two Sixty-Twos gave exactly that after a `FLEXFX` button with Serato closed,
  one of them in a run that never opened it [measured: #12, #13]: it is what the mixer shows on `S` with no BPM from
  Serato [inferred].

## The Sixty-Four's handshake

Serato connects to the Sixty-Four by a MIDI handshake, not an Api framework (`MIDIDeviceVerifier`) [read]:

- **It sends** a 26-byte sysex: `F0 00 20 7F 01 02 01 01`, a random byte, an 8-byte random challenge as 16
  nibbles, `F7` (built at `0x100178206`).
- **It accepts** the first sysex that comes back while it waits, and compares 16 nibbles at data offset 9 with
  an XXTEA encryption of the challenge under the description's 16-byte key, its `secret_key` (`0x1001762b6`, `0x100923864`).
- **It resends** every 5 s or more, up to 12 times. After that the device stays unverified and its mapping isn't
  used.
- **The mixer's firmware answers it.** The key and the XXTEA constant are in the Sixty-Four's ARM application and
  in no other Sixty's [read: the firmware inside Rane's `SixtyFourApi`]. No host-side Rane binary contains
  either, and Rane's MIDI plug-in never parses sysex [read]. The same key serves the TTM57mkII, which has no Rane
  MIDI driver at all [read]. A Sixty-Four answered every request, with no key on the Mac, and Serato DJ Pro 2.5.5
  accepted it [measured: #8]. The ARM reply routine itself hasn't been disassembled.

On a Sixty-Four [measured: #8] the answer takes 12.2 ms median, 15.3 ms at most, in one report, with or without
`init_midi_string` first and through either port. It is 26 bytes like the request, with its 16 nibbles at the same
offset, but its header ends `02` where the request's ends `01`. The state dump holds a sysex too, the BPM one
(`F0 17 54 …`).

So the driver has to carry sysex both ways unchanged, in one Hidi message each way (26 ≤ 58), within the 5 s.
It holds no key and computes nothing.

## The driver plug-in

`SixtyMidiDriver.plugin`: `make midi` builds it, arm64 and x86_64, into the repository root. It is a
`MIDIDriverInterface` CFPlugIn for all four models, bundle `io.github.ben-xo.sixtymididriver`, factory
`94691F7B-7D54-4012-A9C0-F1A116FAB470`, CoreMIDI's MIDI-driver type. Its place is `/Library/Audio/MIDI Drivers/`,
where the installer puts it.

| File | What it is |
|---|---|
| `midi/SixtyMidiDriver.c` | The CFPlugIn, the devices, and MIDI to and from CoreMIDI |
| `midi/transport.h`, `midi/transport_hal.c` | The way to the mixer: the HAL plug-in's properties |
| `midi/hidi.h`, `midi/hidi.c` | Hidi to and from MIDI 1.0 bytes, per model (pure C) |
| `midi/ump.h`, `midi/ump.c` | MIDI 1.0 to and from Universal MIDI Packets (pure C) |
| `midi/Info.plist` | The bundle's `Info.plist` |

### Why a driver plug-in

The alternatives, and why each is out:

- **Virtual endpoints from an agent** (`MIDISourceCreate`/`MIDIDestinationCreate`): rejected. The source and
  destination would have no common device, so Serato's input/output pairing fails, and with it the Sixty-Four's
  handshake [inferred from the pairing code].
- **MIDIDriverKit:** rejected. It appears only in the newest DriverKit SDK, needs entitlements Apple grants, and
  would fight the HAL plug-in for the USB interface [inferred].
- **MIDI inside the HAL plug-in:** not possible. The AudioServerPlugIn API has no MIDI.

### Devices

- Per mixer, one device as Rane's: Rane's name (`plugin/SixtyModels.h`, `midi_name`), model the same,
  manufacturer `Rane`, one entity of that name holding one source and one destination, which take its name. So
  Serato's port names are Rane's names, which its table maps.
- The device carries `USBVendorProduct` (`0x1CC5 << 16 | product ID`), as Rane's do. `USBLocationID` and the
  serial number aren't set: the serial is the constant `RH.01.00` on every mixer, nothing reads either, and
  without the location a mixer on another USB port stays the same MIDI device.
- **Lifecycle.** The device is made with `MIDIDeviceCreate` and `MIDIDeviceNewEntity`, and added with
  `MIDISetupAddDevice`, the first time its mixer appears. At Start the driver takes its devices back from the
  list MIDIServer passes, by `USBVendorProduct`, and marks them offline. When a mixer comes (once the HAL
  plug-in has it open: its status's `connected`, so `port_a` is known by then) or goes, its device goes online
  or offline (`kMIDIPropertyOffline`); it isn't removed, so its unique ID, which Serato pairs by, and any
  settings a user gave it stay. This is what `MIDISetup.h` asks of drivers and what Rane's plug-ins did.
  - A device added with `MIDISetupAddDevice` from a version 2 driver's Start appears to clients; one added only
    to Start's list doesn't [measured: a probe plug-in in MIDIServer, macOS 27.0.1, Apple silicon, no mixer].
  - The probe used `MIDIDeviceAddEntity`; this driver uses `MIDIDeviceNewEntity`, which takes the protocol
    (MIDI 1.0). Whether that makes any difference in MIDIServer is SYS-02's to answer (`docs/OPEN-QUESTIONS.md`).
- **Interface:** version 3 (`kMIDIDriverInterface3ID`, macOS 12), whose MIDI is Universal MIDI Packets
  (`SendPackets` out, `MIDIReceivedEventList` in). Version 2 (`Send`, byte packets) is accepted too, from the
  same table, in case MIDIServer asks for it; version 1 is refused. Which version MIDIServer takes is logged at
  Start: version 3 [measured: "Checked on a Mac", below].
- **Threads**, as `MIDIDriver.h` requires: device changes are made on MIDIServer's main thread (the run loop
  Start runs on). The mixer's MIDI goes to `MIDIReceivedEventList` from the transport's queue. `Send` only
  queues bytes. A queue of the driver's own sends them, because a write to the HAL plug-in waits for the
  mixer's answer.
- **The simulator.** While a debug driver's simulated mixer stands in for the mixer (`docs/SIMULATOR.md`; the
  HAL plug-in's status says `simulated`), the device and its entity are named with " (SIMULATED)" after Rane's
  name, each time it goes online, so no app takes it for a mixer. A real mixer's next appearance gives the same
  device Rane's name back.

### The bytes (`midi/hidi.c`, `midi/ump.c`)

The same filtering and rewriting as Rane's, per model and setting (the table above), and the same rule for sysex:
it passes unchanged. Where this differs from Rane's, it is because CoreMIDI's event lists carry whole MIDI 1.0
messages as Universal MIDI Packets, not raw bytes:

- **Mixer to host:** messages are split by status as Rane's are. Sysex goes as type 3 packets of up to 6 bytes,
  each Hidi message's part passed on before the next report comes, rather than one byte per packet. A data byte
  with no status before it takes the last channel status (running status). Rane's give it a packet of its own,
  but a packet can't carry a lone data byte. With no status to run on it is dropped. Whether the mixers send
  running status at all needs a mixer.
- **Host to mixer:** packed into Hidi messages of **at most 58 bytes**, cut only between messages. Rane's packer
  allows 61, which doesn't fit a report and which Rane's kext refuses. A sysex that fits in 58 bytes is kept
  whole in one Hidi message, starting a new one if need be. Serato's 26-byte handshake is one of these. Whether
  the firmware joins a sysex cut across two Hidi messages is unknown, so a sysex is cut only when it is longer
  than 58 bytes. Such a sysex starts a Hidi message of its own and is cut at 58.
- A channel setting outside 0–16 (which `sixtypanel` and the Sixty Control Panel don't offer, but an Api
  client or a `'sixc'` write can set) leaves every channel as it is, both ways. Rane's plug-ins don't check
  the range [read: `SixtyEightMidiDriver` `0x5695`, `0x546f`; `SixtyOneMidiDriver` `0x5685`, `0x545f`]: they
  take (setting − 1) mod 256, and
  - from the mixer, OR it into the status byte's top nibble (`SixtyEightMidiDriver` `0x5a1f`), so most such settings change the
    message's type: 17 makes a note-off a note-on and a pitch bend `F0`. Only 100, their "leave it" value
    `0x63`, leaves every channel as it is;
  - to the mixer, compare it with the status's channel nibble (`0x5c12`), which never matches above 16, so
    nothing moves. Only 100 (`0x63`) moves every channel to 1 (`0x5c05`).

  So this driver does as Rane's except where Rane's would send malformed MIDI, and at 100 to the mixer.

### Transport (`midi/transport_hal.c`)

The HAL plug-in owns the mixer's HID interface, so the MIDI driver goes through it, as a CoreAudio client of its
custom properties:

| Property | Use |
|---|---|
| `'sixh'` | Each Hidi message for the mixer, written as a `0x41` report. The plug-in sends it and waits for the mixer's answer |
| `'sixq'` | The mixer's `0x40` reports, read from this process's queue. The plug-in tells listeners when reports arrive |
| `'sixs'` | Whether the mixer is open, which model it is, and whether it is in its firmware updater |
| `'sixc'` | The attached model's MIDI settings, read when the mixer comes and whenever they change |

It finds the mixer as `tools/SixtyApi.m` does: the HAL's device list, and the per-model device UID
`com.rane.sixty.hal.device.<uid>`. Everything the driver uses of it is in `midi/transport.h`, so another transport
can replace this file without touching the driver.

**The sandbox.** MIDIServer runs driver plug-ins in its sandbox.
- A probe plug-in in MIDIServer read the HAL's device list, device names and plug-in list. Its Mach lookups of
  `com.apple.audio.audiohald` and `com.apple.audio.coreaudiod` succeeded, and no sandbox denial was logged
  [measured: a probe plug-in in MIDIServer, macOS 27.0.1, Apple silicon, no mixer]. MIDIServer loaded it ad-hoc
  signed.
- Custom device properties, `AudioObjectSetPropertyData` and property-change notifications there go over the
  same channel, and work with a mixer's device published [measured: #8, SYS-01].

**Push, not poll.** Serato's faders, jog wheels and crossfader ride on the mixer's `0x40` reports. A poll would
add its period and its jitter to every move (the Api frameworks listen too: `tools/RaneApiCore.inc.m`). So the mixer's MIDI
comes by push:
- the engine calls `PropertiesChanged` for `'sixq'` as reports arrive (`prop_notify` in `plugin/engine/usb-close.inc.m`),
  from a queue of its own, never the USB queue or the IO thread, with one notification per burst;
- the transport listens (`AudioObjectAddPropertyListenerBlock`) and reads the queue in the listener; it puts its
  listeners on the device again each time the HAL's device list changes, as a restart of coreaudiod or the driver can
  give a new device the old one's ID and none of its listeners;
- the driver passes the messages to `MIDIReceivedEventList` straight away, stamped with the time of the read.

A read every 250 ms also takes anything a lost notification left queued. It says so in the log, once per
connection, if no notification follows by its next read. A report it finds isn't enough: one that has just come is
queued a moment before its notification, and a beat clock's come every 27 ms. It is a safety net, not the path the
MIDI takes.

**How long the push takes** [measured: `make midipushtest`, this project's code with the HAL stubbed, Apple
silicon, macOS 27; four runs of the arm64 slice, two of the x86_64]: from the engine's `unsol_push` to
`MIDIReceivedEventList`, through the notification queue, the listener's queue, the `'sixq'` read, the parser and
the event list:

| Pattern | arm64: median, 99th percentile, max | x86_64 under Rosetta: median, 99th percentile, max |
|---|---|---|
| single reports, 5 ms apart | 19 µs, 48–59 µs, under 100 µs | 30–35 µs, 89–114 µs, up to 1.6 ms |
| one report every 1 ms | 14–15 µs, 29–33 µs, under 100 µs | 26 µs, 49–50 µs, up to 0.5 ms |
| bursts of 8 every 10 ms | 18–19 µs, 40–44 µs, 70 µs or less | 31–33 µs, 100–114 µs, up to 0.6 ms |

What it doesn't measure: the HAL's delivery of the notification from coreaudiod to MIDIServer, and the `'sixq'`
read's round trip to coreaudiod. Each is a cross-process message, and they need the driver installed to measure.
They come on top of the figures above.

## Tests

| Test | What it checks |
|---|---|
| `make miditest` | The byte handling: the 58-byte cut, sysex across messages both ways, running status, the channel handling on every channel against Rane's byte for byte, a setting outside 0–16, and MIDI off per model, the channels Serato's Sixty-One and Sixty-Eight descriptions map (the Sixty-Eight's FlexFX notes on channel 2), real-time gating per model and setting, the handshake both ways byte for byte (through the packets too), each model's `init_midi_string` in one Hidi message, and the packet conversion |
| `make midipushtest` | The mixer's MIDI from the engine to `MIDIReceivedEventList` by push alone, every report in order, and its latency; also after a restart that gives the device the same ID |
| `make midi` | Both slices build, and each exports the factory |

## Checked on a Mac

Installed from the package on a Mac with no mixer [measured: a package built before 0.1.0, macOS 27.0.1, Apple silicon,
2026-12-03]:
- MIDIServer loads `SixtyMidiDriver.plugin` from `/Library/Audio/MIDI Drivers` and takes interface version 3.
- No sandbox denial is logged.
- The plug-in stays loaded through a restart of coreaudiod.

## To check on a mixer

With no mixer the driver publishes no device, so each of these needs one. What a run settled for one model is said
here, and stays open for the others (`docs/SIXTY-MIXERS.md`, "Measured so far", has the results and the test
configurations).

**The driver's own paths:**
- Its devices appear, go offline when the mixer goes, and keep their unique IDs across a restart of MIDIServer. On the
  Sixty-Four and Sixty-Two: it appeared, and kept its unique ID across a replug [measured: #8, #12, #13].
- Inside MIDIServer's sandbox: reading `'sixq'`, `'sixs'` and `'sixc'`, writing `'sixh'`, and receiving the
  `'sixq'` notifications. On the Sixty-Four and Sixty-Two: it works [measured: #8, #12, #13].
- Whether a restart of coreaudiod leaves the transport's device listeners in place: it puts them on again as
  the device list changes. If not, the safety-net read says so in the log.
- The cross-process part of the push latency.

**The mixer's MIDI:**
- The IORegistry name of each mixer's USB device is its product string, so Serato's lookup finds it. The
  Sixty-Four's and Sixty-Two's are [measured: #8, #12, #13].
- What `F0 17 20 01 F7`, `F0 17 55 00 F7` and `B0 2E 7F` do. The Sixty-Four and Sixty-Two send `B0 2E 7F` back, and
  the Sixty-Two answers `F0 17 55 00 F7` with `B0 36 00`; their testers saw nothing change [measured: #8, #12, #13].
- Which channels the Sixty-One and Sixty-Eight send on before the channel handling (1, and 2 for the
  Sixty-Eight's FlexFX buttons, by Serato's mappings), and whether the mixers use running status (the
  Sixty-Four and Sixty-Two don't [measured: #8, #12, #13]).
- Whether the firmware joins a sysex cut across two Hidi messages, and how it sends one longer than 58 bytes
  (the Sixty-Four's longest was 26 bytes [measured: #8], the Sixty-Two's 12 [measured: #12, #13]).
- How Serato picks the Sixty-Four's audio device (its description's `mac_audio_device_name` is empty) isn't
  traced, though with this driver it plays through "Rane Sixty-Four" [measured: #8].
