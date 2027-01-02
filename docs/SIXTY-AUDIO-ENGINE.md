# The Sixty-series audio engine: how it differs from the SL 4's

The driver's engine (`plugin/SixtyDevice.m`) is the Rane SL 4 driver's, adapted to the Sixty-series mixers
(`docs/UPSTREAM.md`). The SL 4's engine doc, `docs/SL4-AUDIO-ENGINE.md` in
[pepeleedj/Rane-SL4-macOS-ARM-Driver](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver), describes the
design they share: the deep-scheduled late-write playback, the early-read capture, the clock and the
page-aligned transaction lists. What macOS does with any box (the HAL's timeline, completion latency, the platform
facts) is in `docs/PLATFORM.md`. This doc gives only what differs, and this driver's own bug catalogue.

Facts are marked [read] (from Rane's drivers, Api frameworks or firmware, or Serato DJ Pro 2.5.5, with the binary
and address), [measured] (with the report and its test configuration), [inferred] or [unknown]. What has been
measured on a mixer is in `docs/SIXTY-MIXERS.md`, "Measured so far". Firmware addresses are in the images inside Rane's
2.0.0b3 Api frameworks (for example `SIXTY-EIGHTApi`), in the section named.

## What differs

| | Sixty-series | Why |
|---|---|---|
| Models | One driver for the Sixty-One, Sixty-Two, Sixty-Four and Sixty-Eight, one mixer at a time; the model comes from the product ID at attach (`plugin/SixtyModels.h`) | "One driver for the four models" below |
| Samples | 32-bit float, little-endian, ±1.0 both ways: playback clamps and stores the float; capture takes it, with any non-finite sample made silence | [read] descriptors and Rane's kext; "Capture samples" below |
| Channels and packets | 8 out on the Sixty-One and Sixty-Two, 10 on the Sixty-Four and Sixty-Eight; 12 in on all four; at most 7 frames per microframe (224 bytes out for 8 channels, 280 for 10; 336 in); named as Serato names them (below) | [read] descriptors |
| Rate | 48 kHz only; no rate following | [read] clock descriptor, kexts |
| Thru | none | the mixers have no thru |
| Volume | none in the driver: the mixers have their own volume controls | "No driver-side volume" below |
| Clock domain | `'RAN6'`, so a mixer and an SL box on one Mac aren't taken for one clock | bug catalogue entry 1 |
| Early-read fill template | one constant signalling NaN, `0xFFA5A5A5`, in every 4-byte slot, compared byte by byte (c.f. the SL 2's `0xFF` low-byte mark) | "Capture samples" below; the comment at "Early read" in the code |
| Unsolicited reports | `'sixq'` has listeners: the MIDI driver and the Api frameworks, told when reports arrive by the engine's `prop_notify` (shared with the SL drivers; it tells of `'sixs'` too, which the Api frameworks also listen to): one notification per burst, sent from a queue of its own, never the USB queue | the MIDI driver passes the mixer's controls on as they move (`docs/SIXTY-MIDI.md`, "Transport"); the Api frameworks poll nothing (`tools/RaneApiCore.inc.m`) |

## One driver for the four models

One HAL plug-in, `SixtyDevice.driver`, drives all four models (Ben, 2026-12-03). The engines differ only in the model
table, `plugin/SixtyModels.h`: the product ID, the channel counts, the packet sizes and the names. The plug-in matches
all four product IDs and takes the model from the one attached [inferred].

**One mixer at a time.** The SL 4's engine keeps one box in global state (`g_dev`, `g_st`), and this one keeps that. Two
mixers on one Mac, or both of a mixer's USB ports cabled to one Mac, are out of scope. That follows Ben's ruling for the
SL 4 with two computers: such a setup is unlikely and brings no user benefit.

**One package too** (Ben, 2026-12-03). It installs the three Api frameworks and the four stub kexts whichever mixer you
own. Serato consults only the attached mixer's [inferred].

## Design

The engine's sections that are the same in the four Rane drivers are files in `plugin/engine/`, which
`plugin/SixtyDevice.m` includes where each belongs (`tools/shared.txt` lists them). Each is under its section below,
numbered as in the other drivers' engine docs. How the shared design works, and why, is in the SL 4's engine doc and,
for what the SL 4 has unchanged, the SL 2's.

### 1. Timeline clock (`clk_*`)

- `clock.inc.m`: the timeline clock (`clk_*`).
- `clock-track.inc.m`: following the mixer's clock (`clk_first_capture`, `clk_track`).

### 2. Capture

- `capture-progress.inc.m`: the capture completions' progress, which the early reader reads (`cap_prog_*`, `pfc_get`).
- `capture-faults.inc.m`: input that goes wrong, counted by its cause (`cap_fault_*`, `cap_count`).
- `capture-start.inc.m`: which capture transfer a stream starts from (`cap_start_discard`, `cap_first_live`).

**ReadInput doesn't wait for completions (the early read).** [early-read.html][early-read] shows it in an interactive
diagram: GitHub shows the page as code, so download it and open it in a browser. The mixers' own part is the fill mark
("Capture samples", below). On a USB 2 (EHCI) controller it takes only the packets the kernel has finished, by the
kernel's count (`cap_frames_finished`, entry 52).

**Input that goes wrong is counted by its cause.** The HAL gets silence for all of it, but the cure differs:

| Cause | What happened | How the driver knows |
|---|---|---|
| Late | it came whole, after the HAL had asked for it | ReadInput came up short, and the completion then placed a good packet there |
| Missed | the Mac didn't collect it | a gap in the USB frames captured, or a packet that failed with an error of the Mac's own |
| Damaged | it was damaged or lost on the way | a packet's status (`docs/PLATFORM.md`, "What a failed input packet's status means") |

- ReadInput can't tell why it came up short, so it only notes where the input stopped, in one atomic step
  (`cap_fault_short`). The completion that places that frame decides (`cap_fault_late`): a good packet was late; silence
  the driver put there itself was damaged or missed, and is counted as that alone, with the good frames behind it that it
  held up.
- Each cause counts at most once a second, so "3 times" means the same for each: a brief fault, which a person hears as
  one, counts once, and a constant one keeps climbing. The log has every gap, and at a stream's stop one line with the
  packets that failed, by status.
- A failed packet counts only once a good one follows it: an unplug can fail the requests still queued, and that is no
  fault of the cable. The stream's start doesn't count either (input is late only once playback has started and capture
  has caught up with ReadInput), nor what is unresolved when a stream stops.
- **A mixer answers every capture request, so one with no answer is never the mixer's doing** [read]: with no audio
  ready, its FX2 sends an empty packet by itself (the EZ-USB FX2LP's Technical Reference Manual, "EP2ISOINPKTS"), which
  arrives with no error. Each model's 2.0.0b3 FX2 code sets the capture endpoint up at power-up, as capture's alternate
  setting is selected and as it leaves USB, and leaves it alone while capture runs.

The samples are in "Capture samples", below.

### 3. Playback: deep schedule with late writes (`dp_*`)

- `frame-clock.inc.m`: the USB frame clock (`dp_ref_*`).
- `playback-start.inc.m`: starting the playback and steering it (`dp_start`, `dp_track_capture`).

Queueing transfers well ahead and writing the audio into them late comes from Apple DTS
([developer forums thread 853369](https://developer.apple.com/forums/thread/853369)) and from the
[E-MU Tracker Pre plug-in](https://github.com/bbatarelo/emu-apple-silicon) (MIT), which plays this way.

### 4. Reported properties

At 48 kHz the driver reports:

- **Input:** a safety offset of 1.5 ms (72 frames; 6 ms on a USB 2 controller, where only finished packets can be read early), and 32
  frames of device latency.
- **Output:** a safety offset of 2 ms (96 frames), 74 frames of device latency (1.5 ms, and the two-sample playback
  reserve), and 0.6 ms (29 frames) of stream latency.

The input's 32 frames and the output stream's 0.6 ms are the SL 4's figures [measured: an SL 4, jack to jack]. On a
Sixty-Four the round trip through the mixer was 7.646 ms at a 32-frame buffer to 27.646 ms at 512, 2.8 ms of it not in
the HAL's timestamps, against the 2.81 ms these latencies add up to [measured: #8] (`docs/OPEN-QUESTIONS.md`, LAT-01).
The channels' names are in "Channel names are Serato's, not the panel's", below.

### 5. Sample-rate changes

- `rate.inc.m`: the device's sample rate and the box's, made to agree, under one of three modes. The mixers have one
  rate and no command for it (`RATE_FIXED 1`): nothing writes `g_sr` (const, 48 kHz), so the hot paths read a
  constant; `rate_at_connect`, `rate_at_stream_start` and the settle check's `rate_reconcile` do nothing, so nothing is
  sent to the mixer and nothing opens it; `request_sample_rate` takes 48 kHz and refuses any other rate, with a log
  line; and `config_change`, the HAL's configuration change, takes only the debug build's safety-offset trial, which
  `relist_other_way` asks for when `dbg_cfg_safety` is set (0xF2 on the SL drivers; no debug command sets it here, so a
  new input safety offset always takes the device out of the list).

### 6. Connect, disconnect and status

- `models.inc.m`: the box table, a row per model (`BoxModel`: the product ID and name, the loader's and the firmware's
  bcdDevice, the loader's log line), and what the driver works out from a USB device with it: which model it is
  (`svc_model`), what it is to the driver (`svc_kind`), the log's name for it (`svc_name`, `note_other_device`,
  `note_bootloader_device`), the USB matching (`usb_match_pid`: -1, every USB device, as the four models' product IDs
  can't share one matching dictionary), whether the open box runs a loader (`version_is_loader`), and the model driven
  (`box_model`, `box_adopt`). The rows are `plugin/SixtyModels.h`'s, in its order: each takes that row's product ID and
  name and points at the row itself (`MODEL_EXTRA`: `rane`), which holds every other fact; the firmware updater is
  bcdDevice 0x9900 and the firmware 0x0100. `sixty_model()` is the driven row's `rane`, and the status gives its
  product ID and channel counts as it is read.
- `hw-status.inc.m`: what the driver reads from a mixer it has just opened: the version first (`hw_read_version`:
  0x01), then `refresh_hw_status`: the USB link (0x0a), the serial string, the USB ports (0x45: `port_a` this Mac's,
  1 = A or 2 = B; `port_b` the other computer's, or 0), and the reports turned on (0x36, `reports_on`), followed in
  the driver by the Sixty's own part of it (`box_read_state`: nothing, as the driver asks a mixer for no state dump,
  `STATE_BY_DUMP 0`); whether the version is a loader's is the box table's (`version_is_loader`: never); and the
  other USB port's reports, which `hid_report` hands to `port_report`: a computer there going (0x46) or coming (0x49,
  [5] its port's index) sets `port_b`, and a packet from it (0x43) is passed on, each to clients;
  `other_computer_here` asks whether one is there, and `other_computer_left`, called when it goes, does nothing here
  (c.f. the SL 4, which then puts its decks back on thru).
- `lifecycle.inc.m`: the mixer arriving and leaving, the settle check after connecting and after a wake, and setting
  the device up again for a new input safety offset (`connect_box`, `on_usb_added`, `on_usb_removed`, `settle_check`,
  `on_power`, `relist_device`), and watching for it (`start_hotplug_monitor`, `start_power_monitor`, and the start's
  device log, `usb_log_visible`, which ends ", in its loader" for a mixer in its firmware updater), followed in the driver by the Sixty's own part of it (`box_arrivals_held`,
  `box_before_open`, `box_connected`, `box_leaving`, `box_left`, and `settle_box`, which turns the reports on again and
  then asks who is on the USB ports, `ports_ask`). A removal knows the device the driver has open by its registry entry
  ID (`g_dev_regid`, set when the device is opened and cleared when it closes), which a terminated service still has,
  so it needs no lock. When the mixer in use goes and one of another model is attached, the driver takes that one half a
  second later (`take_other_model`), with the device out of the HAL's list meanwhile (entry 56). A box attached but not running its firmware is one state in the shared code: listed in boot
  mode, never routed, settle-checked or streamed from. It is recognised from USB before the box is opened (`svc_kind`
  answers `SVC_LOADER`), or from its version once it is open (`g_loader_open`, for a box whose loader enumerates like
  its firmware). A Sixty-series mixer has only the first: its firmware updater (bcdDevice 0x9900) is never opened, so
  `g_loader_open` stays false.
- `io-buffer.inc.m`: every read and write of a USB buffer goes through a second mapping of its memory, the driver's own
  (`iobuf_map`; the same in the four drivers, and in their firmware flashers). On macOS 12 to 14 the kernel takes the
  buffer's own mapping out of the process as the mixer goes, before the driver hears of it: a use of `bytes` or
  `mutableBytes` after that crashes the driver. The driver's own stays until it lets go of it (`iobuf_unmap`, with the size
  it was mapped with: a constant, the largest model's), and the requests are still given the buffer itself. Entry 55.
- `usb-close.inc.m`: closing the mixer and telling the HAL the device list changed (`usb_release_hid` to
  `notify_device_list_changed`), the search for the mixer to open (`find_box_service`: the first device `svc_kind`
  calls the mixer running its firmware), and the one USB matching the hot-plug notifications, the scan of what is
  attached, that search and the rescans use (`usb_matching`), followed in the driver by the Sixty's own
  part of it (`box_stand_in`). A mixer running its firmware is
  listed (in the plug-in's device list, owned objects and UID lookup) once its first open has settled: once
  `connect_box` has opened it, or tried every time and failed (it is still listed, and its status says it isn't
  connected), so the HAL sets the device up with what the open learnt, such as the controller's input safety offset;
  `hal_sync` tells the HAL whenever the listing differs from what it was last told (`g_hal_listed`, noted in
  `notify_device_list_changed`). A mixer in its firmware updater is listed from its arrival, and the simulator while it
  stands in for a mixer. The driver tells the HAL of new reports (`'sixq'`), of the mixer opening or closing or its
  boot mode changing (`'sixs'`), and of a client's change to the MIDI settings (`'sixc'`, the driver's settings
  property: `PROP_SETTINGS`, `PROP_NOTIFY_SETTINGS`) only while `g_hal_listed` (`prop_notify`); changes made before
  the HAL is told share one call, so a `'sixc'` listener reads the block's set counts to see each write.

### 7. The HID path for clients (`sixh`, `sixs`, `sixq`, `sixm`, `sixi`, `sixc`)

- `hid-rules.inc.m`: how the driver reads the HID IN pipe: a refusal is 0xFD to 0xFF (`reply_refused`); the awaited
  reply is its command or a refusal with its tag, or a rejection while an EEPROM write (0x02) is awaited
  (`reply_is_awaited`; the mixers have no EEPROM write, so only a client's 0x02); and a report that isn't is the
  mixer's own when its tag bytes [1..3] are 1C C5 00 or zero (`report_is_boxs`), else a reply that came too late.

The status (`'sixs'`) is the four drivers' one packet, `RaneStatusPacket` (`plugin/RaneStatus.h`): the fields
every driver has where the SL 2's are, then, from byte 136, the shared layout's mark (`status_layout`,
`RANE_STATUS_LAYOUT`), the box's own rate (`box_rate`: 48000, the mixers' only one), the model's product ID
(`model_pid`), whether the simulator stands in (`simulated`), the USB registry entry ID of the device the driver has
open (`dev_regid`, 0 for none), and how often input was damaged and when it last was (`in_damaged`, `in_damaged_at`). A
client reads those only in a packet that long with that mark (the MIDI driver
checks both). On the mixers `phono`, `thru`, `ext_power` and `overload` stay 0, and the model's channel counts come
from the model table (`plugin/SixtyModels.h`); `simulated` is `RANE_SIMULATED`, or `RANE_SIMULATED_REPLAY` for a
replay. The MIDI settings (`'sixc'`) are the Sixty's own, in `plugin/SixtyMidiSettings.h`.

### 8. The Api frameworks (`tools/SixtyApi.m`)

One source for the three frameworks, on the core that every Rane Api shares, `tools/RaneApiCore.inc.m`. What Serato DJ
Pro 2.5.5 needs of them, and what they export, follows.

#### What Serato resolves [read]

Serato 2.5.5 `dlopen`s each framework with `RTLD_NOW` and resolves every name with `dlsym` on that handle, never
`RTLD_DEFAULT` (`0x1009f4ed2` onwards). If any symbol is missing, the class's load fails.

- **Sixty-One:** `/Library/Frameworks/SixtyOneApi.framework/SixtyOneApi`, five symbols: `RH61_open`, `RH61_close`,
  `RH61_driver_timer`, `RH61_get_usb_port_status`, `RH61_get_driver_version`.
- **Sixty-Two:** `/Library/Frameworks/SixtyTwoApi.framework/SixtyTwoApi`, the same five as `RH62_*`.
- **Sixty-Eight:** `/Library/Frameworks/SIXTY-EIGHTApi.framework/SIXTY-EIGHTApi`, seven symbols: `RH_open`, `RH_close`,
  `RH_driver_timer`, `RH_get_usb_port_status`, `RH_send_bridge_packet`, `RH_set_bridgepacket_callback`,
  `RH_set_usb_port_status_callback`.
- **Sixty-Four:** none. Serato's `Rane64API` class checks only the kext's version.

`RH6x_get_driver_version` is resolved but never called.

#### How Serato calls them [read]

- **Sixty-Eight:**
  - `RH_open()` runs when the framework loads. It must return a handle even with no mixer attached, and Serato
    keeps that handle for the session.
  - The presence check opens and closes a second handle while the first stays open. So callbacks are per
    handle, and opening and closing the second one mustn't disturb the first.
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

#### What the replacements export

Rane's frameworks export their prefixed set, plus the bare `RH_*` set (32 functions) that the prefixed functions
call [read: `nm -gU`; each prefixed function is a tail call, e.g. `SixtyOneApi` `_RH61_open` at `0x72f6`]. The
replacements match that. Rane's own export sets are larger than what Serato needs, and cheap to provide:

- **`SixtyOneApi`:** 29 × `RH61_*`. Beyond the SL4Api: `send_control_change`, `get/set_midi_channels`,
  `set_midi_ch_callback`. No bridge, no sample rate.
- **`SixtyTwoApi`:** 34 × `RH62_*`. Beyond the SL4Api: `send_control_change`, `get/set_midi_channels`,
  `set_midi_ch_callback`, as the Sixty-One's; bridge (×2); and `get/set_midi_beat_clock`,
  `set_midi_beat_clock_callback`.
- **`SIXTY-EIGHTApi`:** the 32 bare `RH_*` are its whole set. Beyond the SL4Api: `set_control_point`,
  `send_control_change`, MIDI channels (×3). No sample rate.

The structs are Rane's `RHApi.h` [read]:
- `RH_version_t` is 16 bytes, but `get_firmware_embedded_version` writes only `{major, minor}`;
- `RH_usb_port_status_t` is two ints;
- the Hidi and bridge structs are 59 bytes each (a length byte plus 58 for Hidi);
- MIDI channels `{in, out}` and beat clock `{send, receive}` are 8 bytes each.

In Rane's design the MIDI-channel and beat-clock settings are values held in the kext and broadcast to every client;
they cause no USB traffic [read: kext user-client selectors 14/15, notifications `0xE0`/`0xE1`]. Here the HAL plug-in
holds them, as it holds the SL 4's other settings [inferred design]: its custom property `'sixc'`, which keeps them in
the plug-in's storage. Each model has its own settings, as each had its own kext, and a write changes only the fields
it names, so two clients can't lose each other's change (Ben, 2026-12-03). The Api frameworks read and set it, and
call each handle's callback for every set, even of the value already there, as Rane's do (Ben, 2026-12-03) [read:
Rane's kexts notify every client of every set without comparing, e.g. SixtyTwo.10.9 0x6870 -> 0x687f, and their Api
frameworks call every callback, SixtyTwoApi 0x5a8c]. The driver counts the sets per model and tells the HAL of each
change (`prop_notify`), and each process, listening, reads the settings and calls a callback per set it counts since
its last read, with the value read then. Serato DJ Pro 2.5.5 uses none of these calls [read: its dlsym sites for the
three frameworks], so only this project's own clients see them.

**One source, three products.** `tools/SixtyApi.m` holds the exports with Rane's names, types and return codes,
the report dispatch, the MIDI settings and the per-model wrappers. It is built once per framework with the model and
prefix as compile-time definitions. Beneath the exports it includes the Api core the four Rane drivers share,
`tools/RaneApiCore.inc.m`: the handles, each with its callbacks, the driver's device and status, one HID command at a
time, its events (IOKit's notifications for the mixer's USB device, and the driver's for its report queue, status and
device list: nothing is polled) and the connect sequence (0x13, then 0x45); "gone" (`{0, 0}`) only when the USB
device the clients were told of goes. Its hooks give the Sixty's own parts: a status counts as connected only for the
framework's model (`STATUS_CONNECTED`), the connect reads the MIDI settings (`EXTRA_CONNECT`), and a listener on them
moves with the core's (`EXTRA_LISTEN`), so their sets reach the callbacks as the driver tells of them.

**The Sixty-Four's framework isn't built** (Ben, 2026-12-03). Rane's `SixtyFourApi` (`RH4_*`) is used only by Rane's own MIDI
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

## Stream start and the packets

**Stream start** is the SL 4's:

- `36 FF FF FF FF 01` at connect, which turns the mixer's reports on;
- alternate setting 1 on interfaces 1 and 2;
- no `0x37` from the driver;
- no UAC `SET_CUR`.

Rane's Sixty kexts do the same [read]. They also send `31 BB 80`, which has no effect: no Sixty firmware handles `0x31`
[read: FX2 HID dispatch tables].

**The packets**, by model [read: the endpoint descriptors]:

| | Sixty-One, Sixty-Two | Sixty-Four, Sixty-Eight |
|---|---|---|
| Channels out, in | 8, 12 | 10, 12 |
| Frame bytes out, in | 32, 48 | 40, 48 |
| Largest packet out, in | 224, 336 | 280, 336 |

- **At most 7 frames a packet**, both ways, on every model.
- **The capture check:** a packet carries 5 to 7 whole 48-byte frames. The window is Rane's kext's (`DoInputCopy` takes
  240–383 bytes) [read]. The pattern, 6 with the odd 5 or 7, is [inferred] from the SL 4, where it is [measured].
- **The first millisecond of capture is discarded**, as on the SL 4: the FX2 queues two stale capture packets at
  alternate setting 1 [read] ("Capture samples", below).
  - So is each transfer after it until one is whole: eight packets that came, are live audio and were written
    (`cap_packet_written`: no sample's top byte reads 0xFF, as the fill template's does). At most 16 in all
    (`CAP_START_MAX`), after which the stream starts with what there is: on a connection that damages every transfer, or if
    the mixer sent a NaN in each. A normal stream starts from its second transfer. Entry 53.
- **The transaction lists** each hold 8 transactions of 28 bytes, 224 bytes in a 256-byte aligned `TxList`. A list's size
  depends on the transaction count, not the packet size, so the SL 4's alignment, its asserts and `make check-txlists`
  hold here unchanged.

## No driver-side volume

A device with its own physical volume control gets none from the driver, and every Sixty has faders and a master level
(Ben, 2026-12-03). The SL 4 keeps its own output volume and mute, because it has no volume knob.

## Channel names are Serato's, not the panel's

The device's channels keep Serato DJ Pro 2.5.5's endpoint names ("Deck 1 Out", "PGM 1 In", "Record In", "USB Insert
Out"), because Serato finds the channels by them. They are not the mixer's labels, and two of them clash with the
panel: on the Sixty-One and Sixty-Two, "Deck 1 In" (record pair 5-6) carries the input PH/CD 1 or 2, before the
selector, while the panel's `DECK 1` channel, after its fader, is "PGM 1 In" (record pair 1-2) [read: Rane's Sixty-Two
owner's manual, p. 12]; and on the Sixty-One and Sixty-Eight "Deck n Out" reaches whichever channel's selector picks it,
while on the Sixty-Two and Sixty-Four it plays on one channel only (`docs/SIXTY-MIXERS.md`, "Which channel each USB pair
reaches"). So no prompt or user-facing doc names a control or a channel by an endpoint name: a
channel is named by its place and its printed labels, a USB pair by its channel numbers ("the Mac's USB output
channels 1-2"), and `make kittest` checks the kit's prompts for it.

## Capture samples

Where the samples the Mac receives come from, and whether one can be a NaN or infinity or look like the
fill template. From static analysis of the firmware images; the Sixty-Eight in detail, the other three
checked.

- **A floating-point DSP makes them.** The section that starts `TIPASX` (section 3 at flash `0x38000`; the
  Sixty-Four's section 4 at `0x50000`: `docs/SIXTY-COMMANDS.md`, "Firmware images") is a TI AIS boot script
  for a TMS320C672x. Its main code is float arithmetic throughout (508 `ADDSP`, 454 `MPYSP` on the
  Sixty-Eight) [read].
  - **ADC to float:** a 24-bit mask, `INTSP`, then a multiply by 2^-31 (Sixty-Eight `0x1002AB64`) [read].
  - **Capture frames:** a routing copy (`0x1002ED54`, then `0x1002CC1C`) fills a double buffer at
    `0x10029538` [read].
  - **To the FPGA:** the DSP's dMAX engine moves one 48-byte frame (12 channels) per event to the FPGA at
    `0x90001000` (setup `0x10033894`, interrupt routine `0x10034C00`) [read].
- **The FX2 only moves bytes.** It is set as a synchronous slave FIFO with the FPGA as master (`IFCONFIG`
  `0xA3`, `EP2FIFOCFG` `0x05`, every model) [read]; it never touches a sample [inferred from that set-up].
  The ARM (LPC2xxx, no floating-point unit) handles control only [inferred].
- **Can a sample be non-finite? Not from its inputs; not ruled out from its processing.**
  - An integer to float conversion is always finite.
  - The DSP sanitises USB *playback* before mixing: a sample with a biased exponent above `0x86` (size 256
    or more, infinity, NaN) becomes 0 (Sixty-Eight `0x1002DE1C`, Sixty-Two `0x10030C48`) [read]. The
    Sixty-Two also zeroes sizes below 2^-23 [read].
  - The *capture* writers (`0x1002ED54`, `0x1002CC1C`, `0x1002B268`) copy words, with no clamp, saturation or
    NaN check [read]. The audio code has no reciprocal or square-root instructions [read]. It calls the
    DSP's on-chip ROM maths routines (`0x2C560` and others), which aren't in the image [unknown]. So a
    NaN or infinity on capture would take a fault inside the DSP's filters or effects: unlikely [inferred],
    but not ruled out. The driver turns any non-finite captured sample into silence (`cap_frame_to_float`), so
    none reaches a client.
- **Firmware fills in the stream, and the fill template.** The SL 4's template has a marker
  byte, `0x81`, that can occur in a real negative float [inferred], so this one is a pattern no finite float
  sample can have. None of the
  firmware's fills can match it, `0xFFA5A5A5`, which is a signalling NaN:
  - the FX2 zeroes its buffer memory once at start-up (Sixty-Eight FX2 `CODE:1BFC`, from `1790`) [read];
  - when the stream starts (alt 0 → 1) the FX2 commits two 288-byte packets (`CODE:141B`–`1477`) [read],
    holding zeros after power-up and earlier samples otherwise [inferred]. The engine discards the first
    millisecond of capture for this, as on the SL 4;
  - the DSP zero-fills its capture buffer at start-up (`0x1003349C`) [read];
  - on every other frame the DSP copies bit 0 of channel 2k into channel 2k+1 (Sixty-Eight `0x1002C6A4`)
    [read], so capture isn't bit-exact. Its purpose is [unknown]. A loopback test must allow a difference
    in the lowest mantissa bit;
  - the FPGA's behaviour on underrun, at start-up and between streams is [unknown]: the bitstream isn't
    read.
- **The models differ in their DSP blocks:** 8 frames on the Sixty-One and Sixty-Two, 16 on the Sixty-Four
  and Sixty-Eight [read]. The Sixty-One's FPGA section is a Xilinx bitstream for a smaller part
  (`docs/SIXTY-COMMANDS.md`, "Firmware images", section 5); the Sixty-Two has its own XC3S100E bitstream, the
  Sixty-Four and Sixty-Eight share one [read].

The samples, both ways, are `plugin/engine/samples.h`, the same in the four drivers: `plugin/SixtyMix.h` sets the
mixers' format, `SAMPLE_F32` (a 32-bit float, full scale ±1.0), and includes it. `sample_out` clips each playback
sample to full scale (a NaN to 0) and stores the float; `cap_frame_to_float` takes each captured float as it is,
makes one that isn't finite silence, and counts those (`g_cap_nonfinite`). The format is fixed when the driver is
built, so the IO thread makes no call or branch for it. The capture fill mark, `CAP_FILL_MARK`, is the driver's.

## Bug catalogue

Fixes to the engine, connect and status handling, and the client interfaces: symptom → cause → fix → test.
Numbered for this driver; the SL 4's catalogue holds the fixes made before the port.

An entry that names only an SL box was seen there, not on a mixer; "its entry N" is in that box's catalogue, and isn't
needed to follow the entry. What is still to run on a mixer is in `docs/TO-TEST.md`.

1. **A Sixty and an SL box on one Mac would share a clock domain.** Symptom (expected): CoreAudio could treat
   a mixer and an SL box as one clock, and aggregate devices would skip drift correction between them.
   Cause: the clock domain `'RAN4'` came with the port. Fix: `'RAN6'`. Test: Audio MIDI Setup's aggregate
   device offers drift correction between them. Commit `3787902`.
2. **A late IO cycle could overrun the HAL's buffer after a model change.** Symptom (expected): with a mixer
   of another model taking the place of the one streaming, ReadInput, ProcessMix and WriteMix could use the
   new model's channel count on the HAL's buffers, made for the old one. Cause: the IO paths read the
   model each cycle. Fix: the channel counts are fixed when the first client starts IO (`g_io_nch_out`,
   `g_io_nch_in`), and WriteMix strides the HAL's buffer by them. Test: swap a Sixty-One for a Sixty-Eight
   while a tone plays; no crash. Commits `b3d240b`, `027cd42`.
3. **A NaN or infinity on capture would reach clients.** Symptom (possible): one non-finite sample poisons a
   client's mix bus. Cause: the converters copied the bits as they were, as Rane's driver does; the mixer's
   DSP doesn't clamp capture ("Capture samples"), and the fill template is NaNs. Fix: both converters
   (`cap_frame_to_float` and `cap_frame_to_float_live`, in `plugin/engine/samples.h`) make any non-finite sample
   silence; they are the only path from the mixer's bytes to the input ring.
   Test: `make captest`. Commit `b2924b0`.
4. **The driver never found a mixer.** Symptom (#5, a Sixty-Four on macOS 27.2.1): the driver loaded, the USB
   registry listed the mixer, and the driver's log had nothing after "Initialized": no device, no MIDI, no
   connect. Cause: it searched the registry for IOUSBDevice with Rane's vendor ID alone, and IOUSBHostDevice
   takes a dictionary's USB keys only in the USB matching rules' combinations, the vendor ID with the product
   ID: a vendor ID alone matches no device [measured: macOS 27.0.1, every USB device attached]. The SL drivers
   match on both. Fix: `usb_matching` is the device class alone, and `svc_model` checks the vendor ID with the
   product ID; the start-up line "USB at start: sees ..." names what the search finds. The test kit's search
   had the same fault and fix. Test: `make usbmatchtest`, which FAILs with the vendor-keyed search. Commits
   `72d4e5a`, `12e75e2`.
5. **A transfer could still be queued when a stream's endpoints were removed.** Symptom: none seen; a narrow race
   in the stop path [read]. Cause: `cap_submit` and `dp_submit` run on the USB queue. Each checks `stream_live()`
   and then queues its transfer a few microseconds later. The stop moves the generation on and aborts both pipes
   from the HAL's thread. A handler or retry that passed its check just before can therefore queue a transfer
   after the abort has returned. That transfer is still queued when `usb_release_audio` selects alternate setting
   0 (no endpoints) and destroys the interface. Fix: `usb_release_audio` aborts both pipes, waits for the USB
   queue, and aborts them again before it releases anything. After the wait nothing more is queued, and the second
   abort takes what was. Found reading the SL drivers' stop path, which is this one. Test: a debug build logs, at
   each stop, the transfers still queued after each abort (`dbg_xf_queued`). `tools/stoplog.sh` reads those lines
   for `tools/latency/restartcheck.sh` and `make validate`, by entry 6's rule. The race itself can't be produced
   on demand. Commit `61d2ff4`, ported as it is from the SL 2's `c379c30`.
6. **A stop can find all 192 transfers still queued after the second abort.** Open: what the driver logs to tell
   the two causes apart. Symptom: a debug build's "DBG stop: 192 transfer(s) queued and not completed after the
   second abort", every transfer of the stream (64 capture, 128 playback). Not seen on a Sixty-series mixer: none
   has run dptest. Seen on the SL 3, whose stop path is the same and has the same counts:
   once, at the end of dptest's loaded stream at 44.1 kHz; 1 of 212 stops in the SL 3's validation run, and 1 of
   about 1,100 across the SL 2's, SL 3's and SL 4's runs. The next stop counted 0, so the transfers did complete,
   later [measured: the SL 3's driver logs]. Cause, not yet known; two candidates: the kernel delivered the
   aborted transfers' completions to the USB queue late, after the release block had run, as completion delivery
   stalls for 5–30 ms whatever the priority (`AGENTS.md`, "Platform lessons"). Of that range, 5–11 ms about once a
   minute was measured on an SL 2 (`docs/PLATFORM.md`, "Completion latency"), and up to 30 ms under load is other
   projects' report; the SL 3's stop came under dptest's load. The
   more likely, as the next stop counted 0 [inferred]. Or an abort returned early without aborting, which can't be
   ruled out, as both aborts passed `error:nil` and a refused abort went unseen. Diagnostics, no change to
   behaviour: every build logs an abort that returns NO, with its error ("Stop: the capture pipe's first abort
   failed: …"; `usb_abort`): a line there points to the abort, none, with the debug line below, to late delivery.
   After "USB disconnected", a failed abort is expected and means nothing: the mixer is gone ("Unable to abort
   IO.", `0xE00002F0`, at every unplug mid-stream on the SL 3). A debug build times the transfers still queued
   when the buffers are released: "DBG stop: the last queued transfer completed N ms after the release" once the
   count reaches 0 (`dbg_xf_done`), or, if it hasn't by the next stream's start, "DBG stop: still N transfer(s)
   queued X ms after the last release, at this stream's start". A time within the 5–30 ms stalls fits late
   delivery; a count still there at the next start means the transfers outlived their buffers' release, which
   entry 5's second abort is there to prevent. Found: the SL 3's validation runs, then its trace of the stop path.
   Test: `make plugin` and `make plugin DEBUG=1`, with 0 warnings, check-txlists and check-kernel-buffers; the
   stop itself can't be produced on demand, and the lines are read from the driver logs of the next runs on a
   mixer (`tools/latency/restartcheck.sh`, `make validate`). `tools/stoplog.sh` reads them, for `make validate`'s
   driver-log check and `tools/latency/restartcheck.sh` alike. It fails a failed abort with the mixer attached, a
   "still" line, a count after the second abort with no completion line before the next stream starts, and a
   completion later than 30 ms (the top of the stall range). A count that drained within 30 ms passes, as a note
   ("N stop(s) delivered a completion late (max X ms), none failed"). A stop with the mixer gone is exempt from
   the count rules: with the device gone its completions may never arrive, so a count proves nothing. A log
   without the completion lines fails any count. The SL 3's first run with the lines had one such stop: a count of
   1, completed 0.0 ms after the release, and no failed abort [measured: the SL 3's driver log, 2026-12-09].
   Commit `cb3d298`, ported from the SL 2's `269d7c4`.
7. **The MIDI device could go online before the driver knew this Mac's USB port.** Symptom: none seen (no mixer
   has run it); reported by a client: an app that reads `'sixs'`'s `port_a` when the MIDI device appears (as
   Serato DJ Pro does when it classifies a mixer) could read 0, not known, and take this Mac for port A. Cause:
   the MIDI driver took the HAL's device as usable once the plug-in listed it with the model's product ID and
   running firmware, without the mixer being open, though its comment said "with the mixer open". The plug-in
   lists the device after its first open, whose connect queries (0x45 among them) fill `port_a` first; but when
   that open is refused, about 1 connect in 30 on the SL boxes [measured], the device is listed and the opens are
   retried for up to a second, so `port_a` stayed 0 meanwhile. Fix: the MIDI driver also needs the status's
   `connected`, which the plug-in sets only after the connect queries have been answered; a device not yet
   usable is looked at again every 200 ms, as before. Test: `make midipushtest` checks that the transport doesn't
   take a listed mixer that isn't open, and takes it once it is (it fails without the fix); `make miditest`. Commit `140634f`.
8. **The MIDI driver warned of lost notifications when none were lost.** Symptom: on a Sixty-Four, "Reports were found
   by the 250 ms safety-net read" in the log after each connect, though its MIDI came in 12.4 ms [measured: #8, driver
   0.1.1]. Cause: `tp_backstop` (`midi/transport_hal.c`) took any report its read found for one whose `'sixq'`
   notification was lost. A report is queued a moment before its notification, and the mixer's beat clock queues one
   every 27 ms, so the read often finds one whose notification is still coming. Reproduced on the simulated
   Sixty-Four with the HAL stubbed: 17 to 29 of about 80 reads found a clock report, and every one's own
   notification followed within 8 ms; that this is what #8's log shows is [inferred]. Fix: the line is logged only if
   no notification has come by the next read. Test: `make midipushtest` runs a beat clock, and the line must not come
   while notifications arrive (it does without the fix) and must once they are lost. Commit `8fc6246`.
9. **One glitch in a loopback test, with every driver counter clean.** Not seen on a Sixty; open on the SL 2 (its catalogue
   entry 87). Symptom there: one glitch in a 30 s test while other boxes were tested on the same Mac, with late 0, refused
   0 and resyncs 0. The driver had no way to say whether the Mac failed to send a playback packet. Diagnostics, debug
   builds only, no change to behaviour: the playback completion counts the packets whose status isn't success
   (`dbg_dp_count`). The result line at a stream's stop ends "playback packets failed on USB N of M", and the first 8 in
   a stream are logged with their status and time. 0 means the Mac sent every packet; it can't show one damaged on the
   way, as isochronous packets aren't acknowledged. Test: the release driver built before and after has the same code.
   What a clean stream counts on a mixer isn't measured. Ported from the SL 2's `506b4f3`.
10. **A report from the mixer that the driver doesn't know left no trace.** Symptom: none, which is the fault. Cause:
   `hid_report` dropped a report that isn't `0x40`, `0x43`, `0x46` or `0x49` as if it were a late reply. A Sixty-Four
   sent 46 234 reports, all `0x40` [measured: #8]; a Sixty-Two sent 52 843, one of them of type `0x00` [measured: #12]. That
   one came amid 100 version queries sent back to back, in place of a beat clock, with the version reply's bytes from
   byte 5 on: the mixer wrote the reply over a report still in its buffer [inferred]. One clock tick was lost, and no
   reply. Fix: one of an unknown type is logged once a connection, in every build. It has `1C C5 00` in bytes 1 to 3,
   where a reply has its tag. It still goes to no client. Unknown MIDI isn't logged, c.f. the SL 2's notes: every control is a message, that
   Sixty-Four sent 95 different ones, and no model's list is known to be whole. The code runs only when the mixer sends a
   report: in the release build only `hid_read`'s completion and `usb_ensure_hid` have different instructions, addresses
   aside [measured: both slices' disassembly, before and after]. Test: `make reporttest`, the driver's own source on a
   stand-in for the mixer. From the SL 3's `933042b`. On #12's Sixty-Two the driver logged that report once.
   On #13's it logged one at each of two connections [measured: #13]: the same `0x00`, holding the version reply, and 0.2 s
   after the other connect one of type `0x01`, the version query's number, holding a beat clock's `F8` and then the end of
   the version reply's build stamp: the same fault, the other way round [inferred].
11. **On macOS 12 to 15 no stream starts.** Symptom: none reported on a mixer; on the SL 2 (its #59, macOS 12.7.6) the box
   opened, and the first app to play or record through it got nothing: "-[IOUSBHostDevice currentMicroframeWithTime:error:]:
   unrecognized selector", which the log has under CoreFoundation. This driver made the same call, so every release up to
   0.1.4 has it [read]. Cause: the USB frame clock came from that call alone, which no macOS from 12 to 15 has; Apple's
   headers don't say which macOS it is for, so the compiler gives no warning; `tools/check-macos-calls.sh` now looks for such
   calls in the built programs. Fix: the driver asks the opened device for it.
   Where it isn't there, `frameNumberWithTime:` gives the 1 ms frame's number and the time of the call, anywhere in the
   frame, so the driver asks until the number changes, which is the frame's start (`fn_edge`). What uses the clock is as it
   was, and so is the latency it reports. Nothing changes on macOS 26 and later. On an SL 2 on macOS 12.7.6 frame starts lay
   within 0.005 ms of a straight line [measured there]. Test: `sixtydbg oldclock 1` (debug build) uses it on any macOS, and
   the log at the stream's stop says how far it was from the newer call; `make faulttest` measures it on a stand-in. From the SL 2's `98e0b06`. Not run on a mixer.
12. **An exception from a USB call leaves the driver locked.** Symptom: none reported on a mixer; on the SL 2, after entry
   11's exception the driver answered nothing: an unplug went unnoticed and its panel hung, until the audio system was
   restarted. Cause: the exception left `StartIO` with `g_mutex` locked, and every other way into the driver waits for it.
   Fix: every USB call made under `g_mutex` is in `usb_ensure_hid`, `usb_open_all`, `usb_stop_streaming`, `usb_close_all` or
   `hid_cmd`, and an exception ends there (`usb_guard`): it is logged, the mixer is closed, the caller gets an error, and the
   next use opens the mixer again. In `hid_cmd` only the command fails, and the mixer stays open: it holds the HID locks
   that closing it needs. The driver is built with `-fobjc-arc-exceptions`, so what the interrupted function held
   is released too. Not covered: USB calls made in blocks on the USB queue, the completions' re-queues and the clock's frame
   calls. libdispatch ends the process on an exception that leaves a block, so one there would stop the driver's host process;
   every method called there is one `check-macos-calls` finds on macOS 12 (found in review; from the SL 2's `35331f6`). Test:
   `make faulttest`: each of those calls throws in turn, at a stream's start and stop, an unplug, a
   connect and a command; the locks are free afterwards and the next stream starts. It also measures entry 11's clock
   against a stand-in's own frames. From the SL 2's `6fc3271`. Not run on a mixer.
13. **On an Intel Mac the driver can't open the mixer.** Symptom: none reported on a mixer; on the SL 2 (its #59 and #60),
   "Failed to open IOUSBHostDevice", 0xE00002C7, at every connect. Cause: the mixer was looked for as an `IOUSBDevice`. On
   Apple silicon one registry entry answers to that name and to `IOUSBHostDevice`; on Intel they are two objects, and
   IOUSBHost opens only the second [read: the SL 2 tester's report]. Fix: the driver, `sixtyflash`, `sixtypanel` and the Api
   frameworks look for `IOUSBHostDevice`, and the driver opens only `IOUSBHostInterface` children. The test kit and the
   control panel already did. The diagnostic lists what each name gives. Test: `make usbmatchtest` checks the name the
   driver asks for, as no Apple silicon Mac shows the difference. The SL 2's testers open theirs with the same change on
   macOS 12.7.6. From the SL 2's `74301ef`. Not run with a mixer on an Intel Mac.
14. **The same period boundary came back with different host times.** Symptom: none reported on a mixer; on an SL 2 with
   macOS 12.7.6, once a stream could start, an IO cycle was skipped about every 46 ms. Cause: `GetZeroTimeStamp` worked the
   latest boundary's host time out again at each call, from the line as it was by then. `clk_track` corrects the line's rate
   every 2048 captured frames, so the same boundary moved by some microseconds, and macOS 12's HAL then skipped a cycle
   [measured: the SL 2, at each correction]. macOS 27's doesn't show it. Fix: a boundary once given keeps its host time
   (`clk_zero`, `g_zts_*`); the next is on the corrected line. The line and its corrections are unchanged. A correction
   reaches the HAL at the next boundary, up to 0.34 s later; until then its timeline is at most 5.8 samples from the
   driver's for a mixer 300 ppm off, against margins of 1.5 ms (input) and 1.0 ms (the write guard) [simulated by the SL 2,
   at 44.1 kHz]. Test: `make faulttest` asks while the rate is being corrected: each boundary has one host time. It fails
   on the code before. On the SL 2, macOS 12.7.6 skipped 101 cycles in 5 s before and none after, and macOS 27 gave the same
   round trips. From the SL 2's `d13a864`. Not run on a mixer.
15. **After a long USB stall, playback could stay silent.** Symptom: none reported on a mixer; on an SL 2, every sample from
   the apps was counted late while the stream went on, until another restart of the schedule or a new stream. Cause: a stall
   that runs the 128 ms schedule dry restarts it (`dp_anchor`), and capture restarts too (`cap_submit`), each 8 ms ahead. If
   capture's first frame is the schedule's first or later, its completion brings the silence filled in for the whole gap,
   and `dp_track_capture` counted all of it as captured since the restart. So `dp_packet_frames` sent up to 7 samples a
   packet to catch up on audio the mixer had never been short of; the schedule's positions ran ahead by as much, and every
   write came too late. Fix: of the filled frames, only those from the restart on count. The code is the same in every
   release up to 0.1.4, on every macOS [read]. On the SL 2 with macOS 27, a stall aimed at a stream's start silenced 5 of 51
   streams before the fix and none of 51 after [measured there]. Test: `make faulttest`, on the driver's own code: after a
   124 ms gap, sent and captured stay within 10 samples; without the fix they end thousands apart. From the SL 2's
   `7c3ed63`. Not run on a mixer.
16. **On an older Mac whose USB controller is USB 2 only, input would have gaps.** Symptom: none reported on a mixer; on an SL 2
   on a 2010 MacBook Air (macOS 12.7.6), 13 to 31 glitches in 40 s with an input safety offset of 2 ms. Cause: the early
   capture read doesn't work on an EHCI controller: at 48 kHz most of what it placed was wrong [measured there; inferred for
   a mixer, whose fill template differs]. Why isn't known. Fix: on one (`AppleUSBEHCI` among the mixer's ancestors in the
   registry) the driver reads nothing early (entry 52: now only the packets the kernel has finished) and chooses 6 ms by
   itself, the smallest with no glitch there, idle and busy.
   It is decided when the mixer is opened, before the device is listed, so no app sees it change. A setting somebody chose
   comes first, and setting the driver's own value gives the choice back to it. Every other Mac keeps 1.5 ms.
   What load 6 ms takes [measured on the same SL 2 and Air: the debug build, a 128-frame buffer, a glitch test on a loop while
   each load ran, 20 s per load at 6 to 12 ms and 120 s at 6 ms, 2026-12-18]: idle, one or both cores busy, and `log show` run
   over and over gave no input glitch. A load saturating memory bandwidth (both cores, 3.3 to 3.5 GB/s) gave about 2 brief
   glitches a minute, now and then with a stall of 57 to 131 ms. 8, 10 and 12 ms did no better: the glitches come from rare
   long stalls in completion delivery, which no offset a DJ would accept covers, so 6 ms stays. Serato in REL hears such a
   glitch as a dropout and a small lasting slip (a DVS test on the same Air). The user docs therefore say only what was
   measured: heavy background work on an older Mac can cause brief input dropouts; close other apps while playing. Not
   measured: a mixer, Serato itself under these loads, and any other kind of load (disk, other USB traffic, graphics), so the
   user docs give no examples of one; from the SL 2's `7227cbd` and `ea8c155`.
   `sixtypanel`, the control panel and the test kit's CAP-02 say it isn't possible on that Mac, not that it failed. Test:
   `make faulttest`: the choice on each kind of controller, somebody's own setting, and no judgement. From the SL 2's
   `06ec4b4`, with its `bd2c57b` (the control panel) and the test from `65e2d9a`. Not run on a mixer.
17. **On the SL 2, the audio slipped by one sample, once, when a second box streamed on the same USB bus.** Not seen on a mixer,
   nor tried. On the SL 2 at 48 kHz, beside an SL 4: 13 streams of 15, 1 to 3 s in [measured there]. Cause there: its playback
   ran dry by one sample: the balancing let its reserve sink by about one sample in a stream's first seconds, and the other
   box's packets, first on the bus, made its own arrive later. The mixers balance playback with the same code [read]. Fix:
   two samples more in reserve (`DP_RESERVE`), carried as silence by a stream's first two packets (7 frames each, the most a
   packet holds); `dp_packet_frames` steers sent − captured to it. Each sample plays two samples (0.04 ms) later, and the
   output latency reported says so. The FX2 holds two packets of playback (EP6CFG `0x9A`, every model [read]); what the FPGA
   and the DSP hold after it isn't read. Test: `make faulttest` checks a stream's first packets and the latency reported;
   `sixtydbg reserve <n>` (debug build) sets n more or fewer. From the SL 2's `74652a9`, with its `6fe9c24` (the hook). Not run
   on a mixer.
18. **On a USB 2 controller, every stream's start would count as late input.** Symptom: none seen on a mixer; on an SL
   2 on a Mac whose USB controller is EHCI, the status's count of late input grew by one with every stream, however
   long, with no gap in the audio: 20 of 20 streams on macOS 12.7.6 [measured there]. hwtest's "early capture read
   working" failed on it, and the control panel would have told the owner to raise the input safety offset, which
   doesn't help. Cause: what counted was any read capture couldn't fill, from the stream's first capture on. On such a
   controller nothing is read early (entry 16), and the stream's first read comes before its input has caught up with
   it: the stream is starting, not late. This driver counts the same way [read]. Fix: a read capture can't fill counts
   only once capture has filled one in this stream (`g_rd_served`). That alone isn't enough: entry 51. Test: `make
   faulttest`, "damaged, missed, late": nothing before capture has caught up, one for a short read after; both fail on
   the code before. From the SL 2's `80aa1e1`. Not run on a mixer.
19. **On a USB 2 controller, the HAL could keep the 1.5 ms input offset after coreaudiod started with the mixer attached.**
   Symptom: none seen on a mixer. The SL 4 saw it on a USB 2 Mac after an install: a round trip of 8.8 to 9.1 ms at 64 frames,
   the 1.5 ms figure, while its driver logged and reported 6 ms; at 1.5 ms that Mac's input comes too late [measured there,
   2026-12-17]. Cause: the HAL reads the input offset as it sets the device up. When coreaudiod starts with the mixer attached,
   that can be before the mixer is open, so before the driver knows it is on a USB 2 controller (`g_late_input`, entry 16), and
   it reads 1.5 ms. The driver set the device up again only for an open on a later attempt, and compared its own two values, not
   what the HAL had read. Fix: the driver notes the input offset the HAL last read (`g_hal_safety_us`), and after every open of
   the mixer sets the device up again if that isn't its choice (`relist_if_hal_stale`). A stream running then puts that off, so
   it is tried again once nothing has streamed for a second (`relist_after_idle`): not at the stop itself, where an app's brief
   stop would lose the device. The driver logs when a stream puts it off, as that stream's input has the HAL's offset.
   Whether the HAL reads the offset again at a configuration change, in place of a relist, isn't
   measured. Test: `make faulttest`: the HAL reads 1.5 ms, the mixer opens on USB 2, and the HAL then reads 6 ms; and with a
   stream running at the open, 6 ms a second after it stops. Each fails on the code before. From the SL 2's `56fd750` and
   `b11f04b`, and the log from its `0aa9279`. Not run on a mixer.
20. **On a USB 3 controller, a busy Mac could miss the mixer's input for moments: "N ms not captured".** Symptom: none reported
   on a mixer; on an SL 2 (its #59, a MacBookPro13,2 with macOS 12.7.6 and a USB 3 controller), input missed 26 times in about 20
   minutes, gaps of 5 to 108 ms, in bursts that came with load (`log show`, a video in a browser), audible in REL [measured
   there]. Cause: a gap is USB frames with no capture request queued. The driver kept 64 requests of 1 ms queued, each re-queued
   from its own completion, so a completion stall of more than about 60 ms left the next frame passed [inferred: the SL 2's gaps
   put the stalls at about 60 to 170 ms]. This driver queued the same 64 [read]. The input safety offset can't cover it: the
   input was never collected. Fix: 256 requests on a USB 3 (XHCI) controller (`CAP_NXF`), well inside what the xHCI
   specification allows (isochronous transfers up to 895 ms ahead, its section 4.11.2.5; Apple's driver may take less); 64 on an
   EHCI one (`CAP_NXF_EHCI`), which refused a request 63 frames ahead on the SL 2
   (now 256 there too: entry 23). A request refused for a frame more than 64
   ahead (`CAP_FAR`) waits until it is 64 ahead and asks for that frame again, logged once a stream, so a controller that takes
   less keeps what it takes. The buffers still come from `ioDataWithCapacity:`, one per transfer, 8 packets of the largest
   model's 336 bytes: about 0.7 MB for 256 [read: `plugin/SixtyModels.h`]; the transaction lists are unchanged and still pass
   `make check-txlists`. Test: `make faulttest`: 256 requests queued, those a stand-in refuses as more than 150 frames ahead
   asked for once more and taken; 64 on EHCI; on the code before, 64 are taken and it fails. On a mixer: `sixtydbg stall 100`
   and `150` during a stream leave no gap. From the SL 2's `c30036f` (its entry 99). Not yet shown on a Sixty-series mixer.
21. **On a USB 3 controller, a stall over about 120 ms would still break the output.** Symptom: none reported on a mixer; on an SL 2
   (its #59's Serato DVS test, with capture already 256 deep, entry 20 here), stalls of 130, 150 and 165 ms gave output dropouts
   of 30, 49 and 65 ms, and Serato's track in REL then played 20, 40 and 57 ms late for the rest of the run [measured there,
   2026-12-18, recorded on a second box]. Cause: the playback schedule held 128 ms, so a longer stall emptied it and it restarted
   (`dp_anchor`), passing over the positions of the frames that got nothing. The driver keeps time through that: with a plain
   player instead of Serato, the SL 2's output came back on time (offsets within 0.1 ms) [measured there]. The lasting delay is
   Serato's own response to the output's gap, so the cure is not to have the gap. This driver's schedule held the same 128 ms
   [read]. Fix: 256 transfers on a USB 3 (XHCI) controller (`DP_SLOTS`), the depth capture has there, and 128 on EHCI
   (`DP_SLOTS_EHCI`), what was known to work there (now 256 there too:
   entry 23). A slot whose request is refused for a frame more than 128 ahead (`DP_FAR`)
   gives the frame back, with its packet sizing as it was (the reserve too, entry 17), and stays out for the stream, logged once:
   the schedule keeps within what the controller takes, with no frame left without a transfer. The buffers still come from
   `ioDataWithCapacity:`, one per slot, 8 packets of the largest model's 280 bytes: about 0.6 MB for 256
   [read: `plugin/SixtyModels.h`]; `DP_SCHED_N` is 1024. Test: `make faulttest`: 256 slots;
   with a stand-in refusing playback more than 150 frames ahead, 143 taken and 113 left out once, the frames and their positions
   in a row; 128 on EHCI; on the code before, 128 are taken and it fails. From the SL 2's `8c3c0af` (its entry 100). Not yet
   shown on a Sixty-series mixer.
22. **On a USB 2 controller, a stream's stop could log "Capture enqueue refused … 63 ahead".** Symptom: none reported on a mixer; on an
   SL 2 on a 2010 MacBook Air (EHCI, macOS 12.7.6), 7 such lines in 143 streams, and hwtest's "restarts" failed when one fell in
   its streams [measured there]. Cause: the stop turns the stream off (`g_io_running`, the generation), then aborts the pipes; a
   capture completion already running re-queued its request into that window, and the abort refused it. Every refusal came in
   the last 0.06 to 0.11 s of its stream; "63 ahead" was just a steady-state request's distance [measured there]. Not a limit of
   the controller: with the debug hooks 0xF0, 0xF1 and 0xFC (`sixtydbg capdepth`, `caplead`, `playdepth` here) it took capture 96 and
   256 deep and playback 256 deep, refusing nothing [measured there]. This driver's stop is the same [read]. Fix: a request
   refused once the stream has stopped is the stop's own: capture (`cap_submit_for`) and playback (`dp_submit`) return without a
   word. Test: none here can make the abort race on demand; on the SL 2's Mac, hwtest's restarts with no such line. From the SL
   2's `65a5379` (its entry 101). Not yet shown on a Sixty-series mixer.
23. **On a USB 2 controller, a stall over about 120 ms would still break the output.** Symptom: none reported on a mixer; on an SL 2
   on a 2010 MacBook Air (EHCI), playback held 128 ms there (entry 21 here), so a longer stall emptied it. Cause: 128 and
   capture's 64 were kept for EHCI as all that was known to work, and for refusals later explained as the stop's own (entry 22).
   Fix: 256 for both on every controller (`DP_SLOTS`, `CAP_NXF`); `DP_SLOTS_EHCI` and `CAP_NXF_EHCI` go, and the far-ahead
   guards (`DP_FAR`, `CAP_FAR`) stay for a controller that takes less. Shown first on the SL 2's Mac with the debug hooks: 6
   streams at 256 and 256, no refusal and no glitch; 3 with a 150 ms stall, no playback restart and nothing unscheduled, the input
   late as silence (no early read on EHCI, entry 16) [measured there]. Test: `make faulttest`: 256 for both on EHCI too; on the
   code before, 64 and 128 there, and it fails. From the SL 2's `7279632` (its entry 102). Not yet shown on a Sixty-series mixer.
24. **A period boundary could still get two host times, when `GetZeroTimeStamp` ran as the clock's line changed.** Symptom: none
   seen; found by reading, in review. The condition entry 14 fixes, which on macOS 12 skips an IO cycle. Cause: `clk_zero` checked
   the sequence lock, then read the time. A `clk_set` in between took its own, later time, stored the boundary at that time on
   the old line as given (N), and changed the line; the reader's time could then be past boundary N+1, which it returned with
   the old line's host time, and every later call worked N+1 out on the new line. It needs a boundary (every 16384 frames) to
   fall in those few instructions, so it is very rare [inferred]. This driver's `clk_zero` is the same [read]. Fix: the time is
   read inside the checked section, before the sequence is read again: a `clk_set` that takes its time after the reader's
   changes the sequence first, so the reader tries again. Test: both builds, `make faulttest` (its zero-timestamp checks run from
   one thread, so they can't make the race). From the SL 2's `417c957` (its entry 103). Not yet shown on a Sixty-series mixer.
25. **On a USB 2 controller, the status said the early read was "not judged yet" until a stream had captured for a second.**
   Symptom: none reported on a mixer; found in review, on the SL 2: `sixtypanel status` and the diagnostic would show "Early
   Read: not judged yet" on an EHCI controller after every connect and every change of the input safety offset, and for good
   with an app that only plays. This driver stores the same states [read]. Cause: the driver knows at open that the early read
   isn't possible there (`g_late_input`, entry 16), but only `early_read_judge`, after a second of capture, stored that
   (`EARLY_NONE`); a connect and a new offset setting stored "not judged". Fix: the open stores `EARLY_NONE` when it finds an
   EHCI controller, and a new offset setting keeps it there. Test: `make faulttest`: on EHCI, a new setting leaves the state
   "not possible"; on another controller, "not judged" until the next stream. The first fails on the code before. From the SL
   2's `d252114` (its entry 104). Not yet shown on a Sixty-series mixer.
26. **A HID read that completed after its pipe's abort threw could read through a released buffer.** Symptom: none seen; found
   by reading, in review. The driver's host process would crash. Cause: `hid_read`'s completion read `g_hbuf_in` first and
   checked that its pipe was still the open one after. When `abortWithError:` throws, `usb_fault` releases the HID side with the
   read still queued (entry 12), and a report from the mixer then completes it: a NULL buffer, or the next connection's. This
   driver's `hid_read` was the same [read]. Fix: the completion returns first if it was aborted or its pipe is no longer the
   open one, before it reads anything. Test: `make faulttest`: the stand-in completes the HID read queued before an unplug whose
   abort or destroy throws, with a report; on the code before, a segmentation fault. From the SL 2's `81a0445` (its entry 105).
   Not yet shown on a Sixty-series mixer.
27. **On a USB 2 controller, an input safety offset under the driver's own went unremarked, and the status said it allowed for the
   missing early read.** Symptom: none seen; found by reading, in review. 0.1.x stored its offset whenever one was set, whether or
   not anyone chose it (hwtest's offset test put 1.5 ms back) [read: v0.1.4], and from 0.2.0 a stored offset comes before the
   driver's own (entry 16). On a USB 2 Mac that means 1.5 ms, not 6, with no early read, while `sixtypanel status` said "the input
   safety offset allows for it" and the control panel warned only where the early read was judged not working (2). Fix: the control
   panel warns when the early read isn't possible (3) and the offset is under the driver's own, naming it ("Set the input safety
   offset to 6 ms (default)."); `sixtypanel status` marks an offset that is a setting, with the driver's own beside it, and says
   "use an input safety offset of N ms" instead of "allows for it" when it is under it. Test: `make controlpaneltest`: the warning
   on USB 2 at 1.5 ms, none at 6 ms, and the one for an early read that doesn't work; the USB 2 case fails on the code before. On a
   mixer on a USB 2 Mac: `sixtypanel safety 1.5`, then the status. From the SL 2's `f327d45` (its entry 107). Not yet shown on a
   Sixty-series mixer.
28. **On macOS 12 to 15, a frame start overdue and not found was looked for again at every completion, each look holding the USB
   queue up to a frame.** Symptom: none seen; found by reading, in review. On a loaded Mac, where the looks are interrupted, the
   USB queue would spend much of its time looking, while it also delivers the audio completions. Cause: after 500 ms with none
   found (`FN_OVERDUE_MS`), `dp_ref_from_frames` waits up to 1.3 ms for the next (entry 11's clock); one not found, or too wide
   to use, left nothing to say it had just been tried, and the next completion, often in the same millisecond, looked again.
   This driver's frame clock is the same [read]. Fix: after an overdue look that finds none it can use, the next waits
   `FN_RETRY_MS` (2 ms). Not changed: the stream's first reference isn't held to `FN_WIDTH_MS` if none is
   found as tight (entry 57); whether a Mac's frame starts are ever all that wide isn't measured (`sixtydbg oldclock`'s counts would show
   it). Test: `make faulttest`: with the frame number stuck after an overdue look, the next 5 completions ask for it 0
   times, one after 2 ms does; on the code before, 311966 times. From the SL 2's `0df6d3c` (its entry 108). Not yet shown on a
   Sixty-series mixer.
29. **A removal waited for the driver's lock just to learn which device the driver had open.** Symptom: [inferred] a USB removal
   on the hot-plug queue waits while a HAL thread holds `g_mutex`, up to about a second when a mixer being opened doesn't answer
   its commands (9 commands of up to 150 ms each). The close and the HAL's notification wait with it. No case seen on a mixer.
   Cause: `on_usb_removed` took `g_mutex` to read `g_dev`'s service, retained it, and compared each terminated service with it.
   Fix: the open device's registry entry ID is stored when it is opened (`g_dev_regid`) and cleared when it closes, before the
   connection is marked closed; a removal compares each terminated service's ID with it, with no lock (`open_device_removed`,
   shared, in `plugin/engine/lifecycle.inc.m`). The SL 3 driver's form, carried over to the four. Test: `make faulttest`: the
   stand-in's services have a registry ID; the open device's removal is known by it, another device's isn't, and none is when
   nothing is open; the close clears it (on the code before, both FAIL). On a mixer: unplug while streaming and while idle, the
   log says "disconnected" and the mixer reopens on replug. From the SL 2's `401a128` (its entry 110). Not yet shown on a
   Sixty-series mixer.
30. **An open that failed after its HID pipes left the mixer looking open, and mute to commands.** Symptom: [read; no case seen
   on a mixer] after a HID buffer allocation failed, every later open returned at once, so no buffer was allocated, no read
   queued and no status read: every command failed, and the MIDI driver never took the mixer, until it was unplugged. Cause:
   `usb_ensure_hid_do` took the mixer for open when the device, the HID interface and both pipes were there; the buffers, the
   read and the status come after the pipes. Fix: the mixer is open only once the open has got to the end (`g_hw_connected`);
   an open that failed part way is undone, and the next starts from scratch (entry 48). The simulator opens nothing, as
   before. Test: `make faulttest`: each of the stand-in's two buffer allocations fails in turn (nil); the open fails, and the
   next allocates both, queues the read and marks the mixer connected. From the SL 2's `a88a09f` (its entry 111). Not yet shown on a Sixty-series mixer.
31. **Retries and settle checks ran against whichever mixer was attached by then, and a settle check could open one.** Symptom:
   [read; no case seen on a mixer] after an unplug and a replug within 2 s, the first connection's settle check ran against the
   second, and its retries, if it was still retrying, ran beside the second's. A settle check on a mixer that wasn't open (after
   a fault, say) opened it, without the relist check an open at connect has. Cause: `connect_box`'s retries and `settle_check`
   checked only that a mixer was present; `settle_box` opened the mixer with `usb_ensure_hid`. Fix: each connection has a number
   (`g_conn_gen`), counted up by each arrival and by the reopen of a restarted mixer; the retries, the settle check after
   connecting and the one after a wake carry the number of the connection they are for, and do nothing for another. The settle
   check runs only on a mixer that is open, and the Sixty's `settle_box(why, gen)` enables the reports only on the mixer open
   then, and only for its connection, under `g_mutex`. The simulator's own settle step is as before. Test: `make faulttest`: with a newer connection started,
   a settle check for the older sends nothing and its retry opens nothing; for the current one it runs; on a mixer attached and
   not open it opens nothing (on the code before, the settle check opened it); the Sixty's settle step for an earlier connection
   sends nothing. From the SL 2's `b9f6e41` (its entry 112). Not
   yet shown on a Sixty-series mixer.
32. **A stream could start on a mixer being unplugged.** Symptom: [read; no case seen on a mixer] a client's StartIO between an
   unplug's notification and its close opened the departing mixer's interfaces and queued transfers on it; the close then
   stopped that stream. Cause: `on_usb_removed` cleared `g_box_present` before taking `g_mutex`, and `StartIO` never checked
   it: it opened whatever mixer was still open, or could be found. Fix: the unplug clears `g_box_present` under `g_mutex`
   (shared, in `plugin/engine/lifecycle.inc.m`), and `SIXTY_StartIO` refuses (`kAudioHardwareNotRunningError`, "StartIO
   refused: no mixer is attached") when it is false and the simulator isn't standing in for a mixer, so a stream either
   starts before the unplug, which stops it, or not at all. With only a mixer in its firmware updater attached, StartIO is
   refused there too, with the same error as when the open found no mixer. Test: `make faulttest`: with a stand-in mixer
   open but `g_box_present` false, StartIO is refused and opens nothing; with it true again a stream starts (on the code
   before, the stream started); `make sixstest` starts streams on the simulator. From the SL 2's `f5c386b` (its entry 113).
   Not yet shown on a Sixty-series mixer.
33. **The device was listed before the mixer was open, and after a refused first open, with the last connection's input safety
   offset.** Symptom: [read; no case seen on a mixer] the HAL could read the device in its list from the moment a mixer arrived,
   before it was open; when the first open was refused (about 1 connect in 30 on the SL boxes [measured]), the HAL was told the
   device was there and set it up with the input safety offset of the previous connection's controller, then had to be set up
   again after the retry opened the mixer. Cause: `on_usb_added` set `g_box_present`, which lists the device, before
   `connect_box`, and told the HAL after the first try whatever its result. Fix: a mixer running its firmware is listed once its
   first open has settled (`g_box_settled`): when `connect_box` opened it, or after its last try. `hal_sync` tells the HAL
   whenever the listing differs from what it was last told (`g_hal_listed`, noted in `notify_device_list_changed` before the HAL
   is told; the `device_list_changing` hook, which did nothing on the Sixty, goes). A mixer in its firmware updater is listed at
   arrival, and the simulator while it stands in for a mixer (`box_stand_in`), as before.
   Test: `make faulttest`: a try that fails with one left tells the HAL nothing and lists nothing; the next,
   which opens the mixer, lists it and tells the HAL once; a last try that fails lists it once too (on the code before, no
   notification: the arrival sent it); `make simtest` and `make sixstest` see the simulator's device listed. From the SL 2's
   `e80323b` (its entry 114). Not yet shown on a Sixty-series mixer.
34. **The MIDI push told the HAL of reports on a device it didn't list.** Symptom: [read; no case seen on a mixer] a report from
   the mixer before its device was listed (as it opens), while the device was out of the list to be set up again
   (`relist_device`), or as it went, still sent `PropertiesChanged` for `'sixq'` on the device; the HAL doesn't know the device
   then, and [inferred: as for its IsAlive, `notify_device_list_changed`] logs "the object is not valid" for it. Cause:
   `unsol_notify` sent whenever a report was queued. Fix: it sends only while the HAL has been told the device is listed
   (`g_hal_listed`, shared since entry 33). No client listens to the device then, and the MIDI driver drops what was queued
   before it takes the device, so no MIDI is lost. Found by the four drivers' lifecycle comparison.
   Test: `make faulttest`: a
   report before the device is added, and one while it is set up again, tell the HAL nothing; one once it is listed, and once
   it is back, tell it once each (on the code before, once each time); `make midipushtest` (the push's latency, with the device
   listed) PASS. Not yet shown on a Sixty-series mixer.
35. **A mixer that restarted while streaming left its clients on a dead stream.** Symptom: [read; no case seen on a mixer] when a
   mixer restarts, its new USB device can arrive before the old one is removed. The arrival started a connection on the old
   device, still open (its settle check would go to the old device's pipes), and the removal closed the old device and opened
   the new one without telling the HAL: the device stayed listed, its clients' stream had ended with the old device, and
   nothing told them to start again. Cause: `on_usb_added` ran `connect_box` for any arrival, and `connect_box` found the old
   device still open; the removal's reopen kept the device listed throughout, so no notification was sent. Fix: an arrival
   while a device is open (`g_dev_regid`) sends nothing and waits; the old device's removal opens the new one as a new
   connection (`connection_begin`, which the arrival uses too: the early read and the input losses judged afresh, and a new
   `g_conn_gen`) and, if clients were streaming, sets the device up again (`relist_device`), so the HAL tells them and they
   start again. Test: `make faulttest`: with a stand-in mixer open, a new
   device's arrival sends nothing and starts no connection (on the code before, it started one); the stand-in's services now
   read as a Sixty-Four running its firmware. The removal's half needs a device still attached, which the stand-in can't
   report: on a mixer, restart it while streaming (`docs/TO-TEST.md`). From the SL 2's `8ae8028` (its entry 115). Not yet shown on a Sixty-series
   mixer.
36. **After a replug, the offset the HAL had read for the previous setup was compared with the new one's.** Symptom: [inferred; no
   case seen on a mixer] after the mixer moved between a USB 2 and a USB 3 port, the relist check after its open could find the
   HAL's last read (for the old setup) different from the driver's choice, and set the device up again for nothing, or skip one
   it needed until the next idle second. Cause: `g_hal_safety_us`, the offset the HAL last read, was kept across the device
   leaving the list. Fix: `notify_device_list_changed` forgets it (-1: not read) when it tells the HAL the device has left the
   list (shared, in `plugin/engine/usb-close.inc.m`); the HAL reads it again when it sets the device up. The simulator going
   off forgets it too. Found by the four drivers' lifecycle comparison (the same code in all four).
   Test: `make faulttest`: after an unplug the offset read is forgotten, and the
   relist check after it does nothing (on the code before, the old read was kept). From the SL 2's `2416423` (its entry 116).
   Not yet shown on a Sixty-series mixer.
37. **A mixer arriving with its firmware cleared boot mode while another, in its firmware updater, was still attached.** Symptom:
   [read; no case seen on a mixer] with a mixer of the model in use in its firmware updater attached, a second one running its
   firmware arriving set the status's `boot_mode` to 0 until the next removal, so the firmware tools couldn't see the mixer
   needing its firmware. Cause: `on_usb_added` set `g_boot_mode` false for every arrival with firmware. Fix: the arrival leaves
   boot mode as it is (shared, in `plugin/engine/lifecycle.inc.m`); each removal works it out again from what is still
   attached (`scan_attached`). The status then says boot mode whichever of the two arrived first, as it already did when the
   updater's arrived second, and the MIDI driver, which takes no mixer in boot mode, waits for the updater's to go either way.
   Found by the four drivers' lifecycle comparison (the same code in all four). Test: `make faulttest`: with boot
   mode on, a mixer with firmware arriving leaves it on (on the code
   before, FAIL). From the SL 2's `bdf3f11` (its entry 117). Not yet shown on a Sixty-series mixer.
38. **A mixer of the model in use with an unexpected bcdDevice was listed as a mixer that never opened.** Symptom: [read; no
   case seen on a mixer] a mixer of the model in use with a bcdDevice other than 0x0100 (its firmware) or 0x9900 (its
   firmware updater), or none readable, was taken for the mixer running its firmware: listed, then ten failed opens, as
   the open takes only 0x0100. Cause: `svc_kind` counted anything of the model in use that wasn't the updater as the
   firmware; the open (`find_sixty_service`) had its own, narrower, test. Fix: one classifier, `svc_kind`, from the model
   table and the bcdDevice: the model in use at 0x0100 is the firmware, at 0x9900 the updater, and at any other bcdDevice,
   or none, `SVC_UNKNOWN`, a kind of its own, left alone and logged at its arrival; another model of the table is another
   model, as before; a device that isn't in the model table (an SL box or any other Rane device beside the mixer, which
   the Sixty's class-only matching also delivers) is `SVC_NONE`, left alone and not logged. The bcdDevice isn't read again:
   macOS publishes it before it announces the mixer (`docs/PLATFORM.md`). The arrival, the scan and the
   open (`find_box_service`, now shared, in `plugin/engine/usb-close.inc.m`) all use it.
   Found by the four drivers' lifecycle comparison (the SL 2's, the SL 4's and the Sixty-series'). Test: `make
   faulttest`: 0x0100 is the firmware, 0x9900 the updater, 0x1234 and none are `SVC_UNKNOWN`, a Sixty-Eight is another
   model and an SL 2 (1cc5:0013) is nothing; an arrival of a mixer with 0x1234 is logged once and left alone (on the code
   before, it was listed), and an SL 2's is left alone and not logged (with the shared arrival's first form, which logged
   any unclassified device with Rane's vendor ID, it was logged). From the SL 2's `368610a` and `f4ba315` (its entry 118).
   Not yet shown on a Sixty-series mixer.
39. **The samples were converted by code of each driver's own.** Symptom: none: the four drivers each wrote the same
    conversions (the SL 2's and SL 4's word for word, the SL 3's and this driver's by their formats), so a fix to one
    reached the others only by hand. Fix: `plugin/engine/samples.h`, shared, replaces this driver's conversions:
    `plugin/SixtyMix.h` sets `SAMPLE_FORMAT` to `SAMPLE_F32` and includes it; the driver's `cap_sample`,
    `cap_sample_finite`, `cap_frame_to_float` and `cap_frame_to_float_live`, and `SixtyMix.h`'s `mix_to_mixer`, give way
    to the header's `cap_frame_to_float`, `cap_frame_to_float_live` and `sample_out`, each with the same arithmetic;
    `CAP_FILL_MARK` stays the driver's. check-package's check 19 covers `plugin/engine/*.h` too. From the SL 2's
    `5272879` (its entry 121). Test: `make mixtest`: the mute on 10 and 8 channels, the clip, known captured floats (a
    NaN and -Inf silence, and counted), and -1 to 1 out and back, the early reader's conversion the same; `make
    captest`, its output unchanged. The driver's `__text` is byte-identical before and after, release and debug, both
    slices.
40. **A mixer opened by a HAL thread before its arrival ran was never connected, nor any mixer after it.** Symptom: [read; no
    case seen on a mixer] with a mixer's arrival not yet run on the hot-plug queue (held up behind a connect's HID waits, a
    settle check or a removal's close), a client's passthrough command (`'sixh'`: Serato's Api, `sixtydump`, `sixtyflash`'s
    version poll) opened the mixer from a HAL thread. Its arrival then waited for that device's removal as for an old one's:
    the device was never listed, and after the unplug every later arrival waited the same way, until coreaudiod restarted.
    The likeliest case here [inferred] is the end of a firmware update: the device is listed while the mixer is in its
    firmware updater (boot mode, entry 33), and `sixtyflash` asks the driver for the version (`wait_for_driver`) as soon as
    the mixer is back on USB running its firmware, which can be before the hot-plug queue has run the updater's removal and
    the firmware's arrival. (On the SL boxes a rate or a configuration change opens the box too; a mixer has one rate, so
    neither does here, and StartIO already refuses without `g_box_present`, entry 32.) Cause: the open's search
    (`find_box_service`) looked for a mixer whenever none was open, whether or not the hot-plug queue had begun a
    connection; and `on_usb_added` deferred on any open device, without comparing its registry entry ID with the arriving
    one's (entry 35's check). Fix (shared, in `plugin/engine/usb-close.inc.m` and `plugin/engine/lifecycle.inc.m`):
    `find_box_service` returns nothing until the hot-plug queue has begun a connection (`g_box_present`), so only it starts
    one; `on_usb_added` defers only for another device than the open one, and leaves the open one alone when it is already
    connected (the old one's removal came first and opened it), where it had logged it as a new device. The simulator opens
    no USB device and a mixer in its firmware updater is never opened, as before; the driver's own part
    (`usb_ensure_hid_do`, which sets `g_dev_regid` as it opens the device, and the lifecycle hooks) is unchanged. Test: `make
    faulttest`: a mixer asked for before its arrival has run is neither searched for nor opened; the arrival of the device
    that is open connects it if it wasn't, and does nothing if it was (on the code before, both FAIL). The "new device while
    the old one is open" case now tests the comparison (its two IDs differ). From the SL 2's `9503329` (its entry 123). Not
    yet shown on a Sixty-series mixer.
41. **A mixer unplugged during a relist: the HAL was told the device left a second time.** Symptom: [read; no case seen on a
    mixer] a mixer unplugged within the half second a relist takes (`relist_device`: after a connect where the HAL had read
    another input safety offset, as on a USB 2 controller; after the offset's setting changes; or after the mixer restarts
    while streaming, entry 35) had the HAL sent a second DeviceList change, and an IsAlive change for a device it had
    already dropped (the "object is not valid" case `notify_device_list_changed` avoids, entry 34); the log said "Device set
    up again" for a device that wasn't. Cause: the relist's delayed block told the HAL unconditionally. Fix (shared, in
    `plugin/engine/lifecycle.inc.m`): the block ends with `hal_sync()`, which tells the HAL only if the listing changed
    (and applies the input safety offset when it lists the device, so the block's own `in_safety_apply` goes), and logs
    "set up again" only if the device is listed. The driver's own part is unchanged. Test: `make faulttest`: a mixer
    unplugged during a relist, the HAL told once, as the relist takes the device out (on the code before, twice: FAIL); and
    a mixer that restarts while streaming, the device out at once and back half a second later, its clients counted from
    zero (passes on the code before too: coverage for entry 35's removal half, which its own test couldn't reach). From
    the SL 2's `4786f76` (its entry 124). Not yet shown on a Sixty-series mixer.
42. **While a restarted mixer's new device waited, the old connection's settle check still talked to the old device.**
    Symptom: [read; no case seen on a mixer] when a mixer restarts, its new device can arrive before the old one's removal
    (entry 35). A settle check queued at the old connect (+2 s) or at a wake (+4 s) that fell between the two sent the
    Sixty's `reports_on` (`settle_box`) to the dead device, each command waiting out its timeout under `g_mutex` on the
    hot-plug queue, which delayed the removal and with it the new device's open. Cause: the arrival that defers
    (`on_usb_added`) didn't end the old connection, so its queued work still passed the connection number check (entry 31).
    Fix (shared, in `plugin/engine/lifecycle.inc.m`): the deferral moves `g_conn_gen` on, which ends the old connection's
    queued work; the removal starts the next connection as before. Commands from HAL threads (the passthrough) can still
    reach the old device until its removal, bounded by their timeouts. The driver's own part is unchanged: `settle_box`
    already checks the connection's number under `g_mutex`. Test: `make faulttest`: the old connection's settle check sends
    nothing once the new device waits (on the code before, FAIL); the deferral case checks the number moved by one,
    nothing sent, and the old device still the open one. From the SL 2's `6080dec` (its entry 125). Not yet shown on a
    Sixty-series mixer.
43. **A restarted mixer's waiting device was never connected if something else closed the old one first.** Symptom: [read;
    no case seen on a mixer] with a restarted mixer's new device waiting for the old one's removal (entry 42), a USB error
    that closed the old device first (`usb_fault`, which forgets `g_dev_regid`) left that removal not the open device's:
    nothing was reopened. The mixer stayed listed but closed, with no settle check (so no `reports_on`), and its status
    said not connected, so the MIDI driver didn't take it, until a StartIO or a passthrough command opened it. Cause: only
    the removal of the device that was open opened the waiting one. Fix (shared, in `plugin/engine/usb-close.inc.m` and
    `plugin/engine/lifecycle.inc.m`): the deferral keeps the connection number it ended and the old device's registry entry
    ID (`g_waiting_gen`, `g_waiting_old`); while no connection has started since, a removal that finds the old device no
    longer open (closed, or a HAL thread has opened the new one meanwhile, which `connect_box` then finds open) opens the
    new one as a new connection. Not keyed on "present and nothing open" alone: with the Sixty's matching, which delivers
    every USB device's removal, any removal on the Mac would then restart the tries of a mixer that had failed all of them.
    The driver's own part is unchanged. Test: `make faulttest`: the old device closed by a USB error, its removal still
    opens the new one (on the code before, FAIL). From the SL 2's `fd7d318` (its entry 126). Not yet shown on a
    Sixty-series mixer.
44. **A closed Api handle's callback could still run after its close returned.** Symptom: [read; no case seen with a
    client] the Api core (`tools/RaneApiCore.inc.m`) calls each handle's callbacks on its poll queue from a copy of the open
    handles (`clients_snapshot`); a handle closed meanwhile, on the client's own thread, still had its callback called
    after `RH_close` returned. A client that frees what its callback reaches on close (on quitting, or switching device)
    would crash on that queue. Cause: `close_handle` didn't wait for the poll queue. Rane's library has the same window,
    wider (it walks its client map with no lock while its close erases from it): not a regression, but it breaks "no
    handle used after close". Fix (shared, in `tools/RaneApiCore.inc.m`): `close_handle`, once the handle is forgotten,
    waits for the poll queue (`dispatch_sync`), unless called from it (a callback closing a handle, which would wait for
    itself): every block on the queue is a `POLL_Q_BLOCK`, which notes its thread (`pthread_self`), written as a macro,
    not a function returning a block (that would need `objc_retainBlock`, not known on macOS 12). `SixtyApi.m` puts no
    block of its own on the queue, so nothing of its own changes; its `RH_close` (and `RH61_close`, `RH62_close`) is
    `close_handle`. Test: `make apicoretest`: a handle closed while another's callback runs gets none of its callbacks
    once its close has returned (on the core before, FAIL). From the SL 2's `2e158c8` (its entry 133).
45. **With a mixer attached that the driver never opened, every Api call waited 2 s.** Symptom: [read; no case seen on a
    mixer] if the driver can't open an attached mixer running its firmware (macOS refuses the open, or something else holds
    the device), every Api call that needs the mixer (`hid_request`, `is_connected`, `RH_get_buffer_millisecs`, and the
    MIDI-setting calls: Serato's `driver_timer` and `get_usb_port_status` among them) waited the full 2 s for it before
    returning 12: a client calling on its main thread would stall 2 s a call for as long as the mixer stayed so. Cause:
    `ready_hal_device` waits up to `READY_WAIT_MS` for the driver to open a mixer that has just arrived (Serato sends its
    hardware check about 25 ms after the mixer appears), and nothing remembered that the wait for this same arrival had
    already timed out. Fix (shared, in `tools/RaneApiCore.inc.m`): `usb_registry_entry` gives the mixer's registry entry
    ID (`in_usb_registry` is it not 0, and `static inline`, as `SixtyApi.m` doesn't call it); the entry whose wait timed
    out is kept (`g_ready_timed_out`), calls for the same arrival return at once, and a new arrival (a new entry ID) is
    waited for again. A mixer in its firmware updater (bcdDevice 0x9900) was never waited for (`BCD_RUNNING`). Test:
    `make apicoretest`: a mixer the driver doesn't open is waited for once (2 s), not again for the same arrival, and again
    for a new one (on the core before, FAIL). From the SL 2's `0b4b7fb` and `1b582f9` (its entry 135).
46. **The status could say a computer was on the mixer's other USB port when it had gone, or none when one had come.**
    Symptom: [read; no case seen on a mixer] the status's `port_b` (the Sixty Control Panel's row for the other port, `sixtypanel
    status`'s "Other Port") is set by `0x45` at connect (`refresh_hw_status`), and then only by the mixer's reports of a
    computer coming to the other port (`0x49`) or going (`0x46`, `port_report`). The mixer sends its reports only while
    they are on (`0x36`) [read, for its `0x43`: `docs/OPEN-QUESTIONS.md`, PORT-04], and doesn't send later what it would
    have reported while they were off [inferred]. A computer that came or went then stayed unseen until the mixer was
    connected again: in the moment between the connect's `0x45` and its `0x36`; if the mixer turned them off as it
    finished starting up (START-04: not on #8's Sixty-Four with its power on; switching it on wasn't tried); or across a
    sleep, if the mixer dropped a report it couldn't send (SYS-04: #8's reports came back after a wake, with no computer
    coming or going meanwhile) [inferred]. The Api frameworks weren't affected: they ask `0x45` at connect and at every
    `RH_get_usb_port_status`, as Rane's do [read: SixtyTwoApi `_RH_get_usb_port_status`, `0x21a5`]. Cause: nothing in
    the driver asked `0x45` after the connect. Fix: the settle check (`settle_box`, 2 s after connecting and 4 s after a
    wake) asks it once more (`ports_ask`, the SL drivers' own, from their `engine/deck.inc.m`), after turning the
    reports on, so a change after its answer is reported; a computer gone is handled as its `0x46` would be
    (`other_computer_left`, which does nothing on a mixer). `0x45` is a read, safe on a running mixer
    (`docs/SIXTY-COMMANDS.md`, "Safety"), every model's firmware has it [read: each FX2 HID dispatch table], and a mixer
    that doesn't answer leaves the status as it was. Test: `make faulttest`: a computer coming to and going from the
    other port with no report is seen by the settle step (on the code before, FAIL). From the SL 2's `a5a7165` (its
    entry 131), which does the same for the SL 4. Not yet shown on a Sixty-series mixer.
47. **One failed status read told the Api frameworks' clients the mixer had gone; a reply a little late gave them no
    port.** Symptom: [read; no case seen on a mixer] the Api core polled the driver every 15 ms and took any poll that
    didn't find the mixer open (the status read failing once, the device list changing, coreaudiod restarting, the
    driver closing and opening the mixer again, a model take-over's relist) for the mixer gone: every client got
    `{0, 0}`, then a fresh connect, as if it had been unplugged; and a `0x45` unanswered at connect gave `{0, 0}` for
    good. Serato DJ Pro 2.5.5 takes `{0, 0}` as the mixer gone. Cause: "gone" came from the driver's status, not from
    the USB device; Rane's libraries say it only when IOKit says the device has gone [read: their monitor thread's
    IOKit notifications]. Fix (shared, in `tools/RaneApiCore.inc.m`): no polling. IOKit's notifications for the mixer's
    USB device (arrival; removal, the only "gone", and only for the device the clients were told of, by its registry
    entry ID, which the status carries: `dev_regid`); the driver tells the HAL when its queue or status changes
    (`prop_notify`), and the core listens to both and to the device list, moving its listeners to the device as the
    list changes and reading the queue as it does. Every event is handled on the core's queue (`EVENT_Q_BLOCK`). The
    connect sequence runs once for each device the driver opens, asked again for a command without a reply, up to 10
    times 100 ms apart; a different device open first says "gone" for the old one. `SixtyApi.m`'s MIDI settings, which
    each poll read, have a listener of their own that moves with the core's (`EXTRA_LISTEN`): read at the connect and
    on a new device and only noted there, their sets passed on as the driver tells of them (its `prop_notify` for
    `'sixc'`). The debug driver's simulator, with no USB device, gives each session its own `dev_regid`, so the
    frameworks connect to it; they hear "gone" only as the next session's device opens. Test: `make apicoretest` (each
    model): a failed status read and a reopen of the same device tell nothing; only the told device's removal is
    "gone"; a restart's new device first gives `{0, 0}` then its port; the listeners follow a list change and read what
    was queued; `0x45` asked again, and `{0, 0}` after 10; a handle closed in the `{0, 0}` callback from IOKit doesn't
    deadlock; nothing asked with no handle open. `make apisettest`: the MIDI settings' sets through `'sixc'`
    notifications, and none passed on from a device-list change. From the SL 2's `5c678bc` (its entry 136), with
    `fe9f53b` (`EXTRA_LISTEN`) and `d845080` (its test). Not yet shown on a Sixty-series mixer or with
    Serato (`docs/TO-TEST.md`).
48. **A USB call refused as the mixer was opened was ignored, and the mixer taken for open.** Symptom: [read; no case seen on
    a mixer] a refused halt clear or first read was passed over: the open went on, no reply could arrive, and the mixer
    counted as connected with no version or status, and no MIDI. A refused configuration or pipe ended the open with no line
    in the log. And after a refused try at taking the HID interface back from another driver, the driver didn't try again
    until a replug. Cause: the results of `configureWithValue:` and `clearStallWithError:` weren't read; a refused first
    read was left to the retry that serves an open mixer, 100 ms later; and `g_hid_reconfigured` was set before the
    configuration was. An open that failed kept its HID interface for the next try, which can't work on an interface that
    has gone (setting the configuration again ends the interfaces open on it). Fix: a refused step ends the open, with a
    line in the log saying which. Once the HID interface is open, `usb_ensure_hid` then undoes it all (`usb_release_hid`),
    and the next try, 100 ms later at connect, starts from scratch. While that interface is still to come, the device is
    kept. A read refused later, on an open mixer, is still tried again. Every model accepts a halt clear on both HID
    endpoints, so checking the result refuses no working mixer [read: the FX2 code in each model's 2.0.0b3 firmware, its
    newest: the handler, at `CODE:1022` in the Sixty-One's and Sixty-Two's, `102E` in the Sixty-Four's and `104C` in the
    Sixty-Eight's, clears the endpoint's stall bit for `0x01` and `0x81`, resets its data toggle and acknowledges]; a
    mixer in its firmware updater is never opened. Test: `make faulttest`, where the stand-in now refuses calls as well as
    throwing: each pipe, halt clear and buffer and the first read refused in turn; a refused configuration, then a HID
    interface that appears late; and an interface held by another driver with the configuration refused (each fails on the
    code before). Found by DJTTN, in a patch for the SL 4 driver. From the SL 2's `a57244d` (its entry 138).
49. **A refused streaming setting was logged as "Failed to open Isoch pipes".** Symptom: [read; no case seen on a mixer]
    when macOS or the mixer refused an audio interface's alternate setting 1, which has the isochronous endpoint, the stream
    didn't start and the log said only that. Which interface it was, and that the setting was refused rather than the
    endpoint missing, was lost. Cause: the results of `selectAlternateSetting:` weren't read; the pipe asked for next
    wasn't there. Fix: `open_isoch_pipe` selects the setting and opens the pipe, and logs which of the two failed, on which
    interface. The audio interfaces are let go and the mixer stays open. Test: `make faulttest`: the playback and the
    capture setting refused in turn: StartIO fails, the log names the interface, and the next stream starts on the same
    open mixer (on the code before, FAIL). Found by DJTTN, in the same patch as entry 48's. From the SL 2's `5f3112c` (its
    entry 139).
50. **Input damaged on the way was counted as late, and missed input as both.** Symptom: [read; no case seen on a mixer]
    with a poor cable, plug, port or hub, some of the input's packets arrive damaged. The driver put silence in their
    place, as it should, and said nothing of them: a release build logged nothing. If ReadInput had wanted the frames by
    then, the status counted late input, and the Control Panel advised a longer input safety offset, which can't help.
    Missed input counted as late too, many times over, as each IO cycle counted. Cause: the count was of ReadInput's
    symptom, a read it couldn't fill, not of what caused it. Fix: each fault is counted by its cause, late, missed or
    damaged, at most once a second each (`plugin/engine/capture-faults.inc.m`; "Input that goes wrong is counted by its
    cause", above). The Mac's own controller errors count as missed. A stream with failed packets logs one line at its
    stop, with their statuses. Test: `make faulttest`, "damaged, missed, late": each cause alone counts only itself, a mix
    counts each, constant faults count once a second, and an unplug, a stream's start and another stream's short read count
    nothing (fails before). On a mixer: `sixtydbg errpkts 20` makes packets damaged, `sixtydbg lose 50` missed ones (debug
    build). From the SL 2's `54ebc9b` (its entry 140).
51. **On a USB 2 controller, a stream's start could still count as late input.** Symptom: none seen on a mixer; on an SL 2
    on a 2010 MacBook Air (EHCI, macOS 12.7.6), hwtest's "early capture read working" failed with input late once in its
    3 s, and 38 of 47 streams counted one at their start [measured there, 2027-01-01]. The Control Panel would have told
    the owner to raise the input safety offset, which doesn't help. Cause: once about 8 ms of input has come, `dp_start`
    queues playback's 256 slots on the queue that handles capture's completions. That took about 25 ms there, with the
    count of captured frames standing still. Nothing is read early on such a controller (entry 16), so a read in that time
    comes up short, and entry 18's guard had opened on a read just before it, which capture could fill. This driver starts
    playback and counts the same way [read]. Fix: the guard (`g_rd_served`) opens only on a read capture can fill once
    playback has started (`g_dp_started`, now atomic, as the IO thread reads it). The start takes as long as before, and
    the audio is the same: only the count changes. Test: `make faulttest`, "late input: a stream whose playback hasn't
    started yet": a short read before playback has started, and one just after, count nothing (both fail on the code
    before); one after capture has caught up counts. From the SL 2's `60f288e` (its entry 141). Not run on a mixer.
52. **On a USB 2 controller, a completion handler started late would leave a gap in the input.** Symptom: none seen on a
    mixer; on an SL 2 on a 2010 MacBook Air (EHCI, macOS 12.7.6), 12 of 13 runs of 30 s with its control panel open had 3 to
    16 gaps, about every 5.5 s, and none of 8 with it closed had any [measured there, 2027-01-01]. Input Late went up with
    them, and each new count had the panel draw its window again, which made the next gap. Cause: with nothing read early
    there (entry 16), ReadInput waited for the completion handler, which was started up to about 30 ms late while the panel
    drew. The USB side was on time: in all 488 late reads traced, the kernel had already finished every packet wanted
    [measured there]. This driver waited the same way [read]. The early read was off because a packet's end can't be seen
    there: a packet is written in whole 64-byte blocks, and the rest of its last block held, where it could be traced, audio of
    earlier packets [measured there; inferred for a mixer]. On the SL 2 such a packet read as longer than it is; a mixer's,
    of 48-byte frames, would end off a frame's edge, and be left to the completion. Fix: on such a controller ReadInput reads
    the packets the kernel has finished, by the kernel's count (`cap_frames_finished`), once the top byte of each of their
    samples has replaced the fill template's 0xFF. A packet with no count yet, an error, or a sample still to come is left to
    the completion. The 6 ms offset and the latency are as they were. Each stream is judged there too: if over 5% of the
    transfers read early turn out different at their completion, the driver logs it and reads nothing early until the mixer
    is connected again (`g_er_off`). The status says "finished packets only". On every controller: a request's packets start
    with the status `kIOReturnInvalid`, which Apple's header says the kernel sets anyway, so a count seen before its status is
    left to the completion; and a packet whose count isn't whole frames is too, as the completion fills it with silence.
    Test: `make faulttest`, "on a USB 2 controller, the packets the kernel has finished are read before their completion, by
    its count" (it fails on the code before), and the checks after it, and "the early read judged there". On a mixer, on a Mac
    with a USB 2 controller: hwtest's "early capture read" *(debug)*, and the glitch test with the Sixty Control Panel open.
    From the SL 2's `6e582ec` (its entry 142). Not run on a mixer.
53. **On a USB 2 controller, a stream's second capture transfer could be counted wrong, and too much audio sent.** Symptom:
    none seen on a mixer: here it comes from the code and from the stand-in in `make faulttest`. On an SL 4 on a 2010
    MacBook Air (EHCI, macOS 12.7.6), one stream in 45 checked at 96 kHz was silent from 0.56 to 1.97 s after it began
    [measured there, 2027-01-01]. Cause: macOS finished the stream's second transfer about 0.05 ms into its 1 ms. Its first
    packet had failed (`kIOReturnOverrun`), and the seven still to come were given as good and full, though six still held
    only the driver's fill [measured there]. Why isn't known. The driver filled and counted the failed packet, though the
    timeline starts at the first good one after it (6 samples too many), and counted the full packets as audio (a sample too
    many each: 7 frames is live audio here). With both, in the stand-in, the clock read up to 900 ppm fast and 13 samples too
    many were sent, about the two packets an SL 4's playback buffer holds. Fix: a stream starts from the first transfer, after
    the one always discarded, that is whole, and packets before the timeline's start aren't counted
    (`plugin/engine/capture-start.inc.m`; "Stream start and the packets", above). Such a stream starts 1 ms later for each
    transfer discarded; a normal one doesn't change. A mixer could send a NaN whose top byte is the fill's 0xFF ("Capture
    samples", above), so the wait has a limit. Later in a stream such a transfer would still be counted as before; none has
    been seen there. Test: `make faulttest`, "a stream's start" and the six cases after it (five of the seven fail on the code
    before), and "a NaN in every transfer". From the SL 2's `e6c430e` (its entry 143). Not run on a mixer.
54. **After coreaudiod or the driver restarted, the mixer's MIDI could come late and in clumps.** Symptom: none seen; it
    comes from the code and from the stand-in in `make midipushtest`. The mixer's faders, knobs and buttons would reach
    an app up to 250 ms late, several at a time, until the mixer was replugged. Cause: the MIDI driver looks at the device
    again when the HAL's device list changes, and did nothing if it found the same model with the same object ID
    (`tp_rescan`, `midi/transport_hal.c`). A restart can give the new device the old one's ID by the time the MIDI driver
    looks, with none of the old listeners [inferred; the Api frameworks allow for it: `ev_listen_device`,
    `tools/RaneApiCore.inc.m`], and then only the read every 250 ms brought the MIDI. Fix: for the same device, the
    listeners are taken off and put on again, and its queue and settings are read, for what came while there was no
    listener. The mixer doesn't go offline to apps. Test: `make midipushtest`, the restart that gives the device the same
    ID (on the code before, no report comes by push). Not run on a mixer.
55. **Unplugging the mixer could crash the driver, on macOS 12 to 14.** Symptom: none seen on a mixer; on an SL 3 on a 2010
    MacBook Air (macOS 12.7.6), the driver's process ended by SIGSEGV as the box lost contact, in `hid_cmd`'s copy into the
    command buffer: once as a stream started, and once, in a test that unplugs the box, in a client's command [measured there,
    2027-01-02]. macOS starts the driver again. Cause: the memory of an `ioDataWithCapacity:` buffer is the kernel's, mapped
    into the process. On macOS 12 to 14 the kernel's side of IOUSBHost removes that mapping as the box's entry stops, whoever
    still holds the object [read in Apple's kernel, 12.6 to 14.6.1]. From then until the driver has closed the mixer, `bytes`
    points at nothing. A check beforehand can't help: the mixer can go between the check and the use. From macOS 15 the
    mapping stays until the connection is closed [read in 15.0 to 27.2]. This driver used its buffers the same way [read]: for
    a command, a report's completion, capture's completion, early read and next request, and playback's write and next
    request. Fix (shared, `plugin/engine/io-buffer.inc.m`): the driver maps each buffer's pages a second time
    (`mach_vm_remap`) and reads and writes only through that. That mapping holds the memory, so after the mixer has gone a
    write goes to memory nobody reads, and the request after it is refused. On that MacBook Air, the SL 3's answer to a USB
    request was read through such a mapping, which kept its contents once the buffer was let go of [measured there,
    2027-01-02]. Playback's buffers are the largest model's size for every model, as the mapping is let go of with the size it
    was made with. With it, `usb_fault` waits for WriteMix (`dp_stop`) before it lets go of the playback buffers: a stop whose
    aborts throw just as playback starts let go of them under it. Not covered: the moment between a buffer being given and its
    second mapping being made; macOS normally refuses the mapping then, and the open fails with a line in the log. Test: `make
    faulttest`: "the box goes …" at a buffer, a command and in mid-stream (on the code before, each access ends the test by a
    signal), "a stream maps each of its USB buffers once", and "a stop whose aborts throw, as playback starts". And the box
    gone at each USB call in turn, before it and after it, in each thing the driver does, and back or not: nothing crashes,
    hangs or stays locked, and the box that is back opens and streams. On a mixer: unplug it while streaming and while idle,
    with the Sixty Control Panel open, on macOS 12 to 14. From the SL 2's `4cd0eb6` (its entry 144). Not run on a mixer.
56. **With two mixers of different models attached, unplugging the one in use could leave macOS with the wrong formats.**
    Symptom: none seen; it comes from the code. With a Sixty-One or Sixty-Two in use (8 channels out) and a Sixty-Four or
    Sixty-Eight attached too (10), the HAL could keep the first one's IO buffers for the second one's channels, and the
    driver's IO would run past their end: noise, or a crash of the driver's process. Cause: `on_usb_removed` took the other
    mixer in the same callback, so the device left the HAL's list and was back at once, under the same object ID. If the HAL
    read the list only once, it would find the device still there and keep its old formats [inferred]. Fix (shared,
    `take_other_model` in `plugin/engine/lifecycle.inc.m`): the device stays out of the list for 500 ms, as `relist_device`
    has it, and then the driver takes the other mixer, if none has arrived meanwhile. A `relist_device` already waiting can't
    cut that short: it took the device out of the list before, for its own 500 ms. Test: `make faulttest`, "one mixer
    unplugged with another model's attached" (on the code before, the device is back after 0 ms). The shared part is the
    SL 2's `63db033`. Not run on a mixer.
57. **On macOS 12 to 15, a stream could fail to start on a very busy Mac.** Symptom: none seen on a mixer. In the shared `make
    faulttest` on an overloaded Mac, StartIO now and then failed, with "macOS's USB frame number didn't change within 4 ms" in
    the log. It had changed: the driver had missed it. Cause: the stream's first clock reference took three looks for a
    frame's start, of 1.3 ms each (`dp_ref_from_frames`). Where the thread loses its turn in all three, for about 1 ms or more
    each time, it sees the number go up by two or more and can't say when, and the stream was refused. Fix (shared,
    `plugin/engine/frame-clock.inc.m`): it looks on while the number changes between looks, for 500 ms at most
    (`FN_FIRST_MS`), until three frame starts are found within `FN_WIDTH_MS`, and else takes the tightest it has. A number that
    stays the same for 50 ms (`FN_STILL_MS`) is refused. Each refusal has its own line in the log. With nothing in the way a
    start takes as long as before: three frames. `g_mutex` is held meanwhile, as through the whole of a stream's start:
    another app's start or stop, a command, a status read and the hot-plug queue (an unplug, a wake) wait for it. Audio
    doesn't: no stream runs, and it isn't on the USB queue. Test: `make faulttest`: a start whose first looks each miss the
    change (refused on the code before), with every call held up by 1.4 ms, and with one held up by 80 ms; the clock with every
    call held up by 0.3 ms; and both refusals. From the SL 2's `63768a3` (its entry 145). Not run on a mixer.

[early-read]: early-read.html
