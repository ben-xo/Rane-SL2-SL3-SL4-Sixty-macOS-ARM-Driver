# To test

What is still to be tested on a box, as a plain list. When a run tests an item, take it off here, and put what
it found where the item points. Questions a tester's run answers have their own IDs in `docs/OPEN-QUESTIONS.md`;
the items here name them. This is the only place for "still to test": the READMEs, the installer, the kit, the
panels, the tests' output and the source state what the driver does (`docs/PHRASES.md`, "What is still to be
tested").

## Sixty-One, Sixty-Two, Sixty-Four and Sixty-Eight <!-- per-device: the devices -->

<!-- per-device { -->
### Every model

- macOS 12 to 15, and an Intel Mac: the driver has had the fixes the Rane SL 2 driver's testers use there since 0.2.0 (the test kit on such a Mac; its results record the macOS and the processor).
- Playing with timecode (DVS) in Serato DJ Pro 2.5.5 (SERATO-02; the kit's `serato.dvs`).
- A second computer on the mixer's other USB port at the same time, on the Sixty-Two, Sixty-Four and Sixty-Eight (PORT-03 to PORT-05; the kit's `phys.other_computer` and `phys.two_macs`).
- Two DJs changing over by a channel's source knob, on the Sixty-Two and Sixty-Four (SERATO-08; the kit's `phys.changeover`).
- Playback under load (PLAY-01: `tools/latency/dptest.sh`, with a debug build).
- The MIDI device keeps its unique ID across a restart of MIDIServer, with `MIDIDeviceNewEntity` (SYS-02).
- A mixer of another model replacing one that streams (SYS-06; the kit's `phys.swap_models`).
- A Sixty and an SL box on one Mac, each its own clock domain (SYS-07; the kit's `phys.sl_box`).
- The hardware tests and the validation pass (`make hwtest ARGS="--loopback"`, `make validate`: `CONTRIBUTING.md`, section 6).
- A mixer that restarts while streaming: its clients start again (`docs/SIXTY-AUDIO-ENGINE.md`, bug catalogue entry 35).
- A connect, an unplug and replug, and a stream's start: no "was refused" line in the driver's log (bug catalogue entries 48 and 49).
- The Control Panel's About box, on macOS 12 and on a newer one: the app's version, and its link opens the project's page.
- The Control Panel's button beside a warning, on macOS 12 and on a newer one: it opens the warning's explanation with the mouse, from the keyboard (with Keyboard navigation on) and with VoiceOver, and the explanation stays open as a count climbs.
- Input counted by its cause (bug catalogue entry 50), with the debug build: with a good cable, over the longest run, and after a sleep, `sixtypanel status` says "Input Damaged : none" and no stream's stop logs "packets that failed". With `sixtydbg errpkts 20` in a stream, damaged goes up by one, and the stop logs 20 packets; with `sixtydbg lose 50`, missed goes up by one; neither adds to late. After an unplug in mid-stream, the stop's line, if there is one, counts none of the packets the unplug failed.
- Serato DJ Pro 2.5.5 with this driver's Api frameworks, on the Sixty-One, Sixty-Two and Sixty-Eight, and on every model `tools/lifecycle.sh`'s listen step (bug catalogue entry 47).
- USB stalls of 100 and 150 ms during a stream leave no gap (`sixtydbg stall`, with a debug build; bug catalogue entries 20, 21 and 23).
- A Mac with only USB 2 ports: streams start and stop with no late input counted, the glitch test finds no gap with the Sixty Control Panel open, and `sixtypanel safety 1.5` brings the warning of a low input safety offset (bug catalogue entries 16, 18, 19, 22, 23, 25, 27, 51 and 52).
- The latency tools' stop when the device goes away or its rate changes (`tools/latency/README.md`, "Tools", `run.h`).
- `sixtyflash` on a mixer, in a run plan Ben approves: an update, and recovery from an interrupted one (FW-03 to FW-06), and `--leave-updater` (FW-07) (`docs/OPEN-QUESTIONS.md`, "Later: a guided flasher test with a volunteer").
- macOS's question about the microphone, on a user account that hasn't been asked: `make hwtest` and the test kit announce it, wait, and carry on once it's allowed; whether it stays on screen after the first stream gives up (180 s in #13); and its buttons' names, in English and Spanish.
- The same, refused: both say so, and how to allow it.
- `tools/mic.sh`'s `mic_status` on macOS 12: one of its four answers, not "not known".

### Sixty-One

- The driver, with the whole test kit (`Test-Kit.command`).
- The Api framework with the mixer attached: `driver_timer`, `get_usb_port_status` and the MIDI calls (API-02, API-03; the kit's `midi.api`, `sixtyapitest 61`).

### Sixty-Two

- A source playing in each channel: what each record pair carries, and its level (CH-03, CH-04, FMT-02; the kit's `in.channels`, `in.settings` and `in.clip`).
- The USB insert: its send, with a source playing in a channel on the FlexFX bus, and its return, which reached `Record In` in #12 and not in #13 (CH-05; the kit's `out.aux_insert`).
- A full-speed link, through a USB 1.1 hub (USB-05; the kit's `phys.usb11`).
- The mixer's BPM follows Serato DJ Pro 2.5.5, with the effects display's BPM source on `S` (SERATO-07; the kit's `serato.bpm`).
- The Sixty-Two Z looks like a Sixty-Two to the Mac: its product ID, product string and firmware (USB-04).
- The Api framework with the mixer attached: `driver_timer`, `send_hidimsg` and the note and CC sends (API-02, API-03; `sixtyapitest 62`).

### Sixty-Four

- Serato DJ Pro 2.5.5 follows the mixer's faders (SERATO-04; the kit's `serato.controls`).

### Sixty-Eight

- The whole test kit (`Test-Kit.command`): its firmware, its MIDI and where each USB pair reaches on the mixer, beyond #11's report.
- The Api framework with the mixer attached: `driver_timer`, `get_usb_port_status` and the MIDI calls (API-02, API-03; the kit's `midi.api`, `sixtyapitest 68`).

### Timings

- The whole test kit on the Sixty-One, Sixty-Two and Sixty-Eight, and its `midi.api` and `serato.dvs` steps on every model that has them (`sixtykit --plan <model>` names the steps with no time; README.md gives the Sixty-Four's).
- `make hwtest` and `make validate` on a mixer, for their prologues and progress labels (`tools/hwtest.sh` and `tools/validate.sh`, their device blocks).
<!-- } -->
