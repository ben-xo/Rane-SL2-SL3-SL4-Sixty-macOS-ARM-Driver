# To test

What is left to test on a mixer, by model, and where each is asked: a question ID from `docs/OPEN-QUESTIONS.md`, a
test kit step, or a tool. What a run has measured is in `PLAN.md`, "Measured so far".

## Every model

- [ ] macOS 12 to 15, and an Intel Mac: the driver has had the fixes the Rane SL 2 driver's testers use there since 0.2.0 (the test kit on such a Mac; its results record the macOS and the processor).
- [ ] Playing with timecode (DVS) in Serato DJ Pro 2.5.5 (SERATO-02; the kit's `serato.dvs`).
- [ ] A second computer on the mixer's other USB port at the same time, on the Sixty-Two, Sixty-Four and Sixty-Eight (PORT-03 to PORT-05, SERATO-08; the kit's `phys.other_computer`, `phys.two_macs` and `phys.changeover`).
- [ ] Playback under load (PLAY-01: `tools/latency/dptest.sh`, with a debug build).
- [ ] The MIDI device keeps its unique ID across a restart of MIDIServer, with `MIDIDeviceNewEntity` (SYS-02).
- [ ] A mixer of another model replacing one that streams (SYS-06; the kit's `phys.swap_models`).
- [ ] A Sixty and an SL box on one Mac, each its own clock domain (SYS-07; the kit's `phys.sl_box`).
- [ ] The hardware tests and the validation pass (`make hwtest ARGS="--loopback"`, `make validate`: `CONTRIBUTING.md`, section 6), which also time their steps for their prologues (`tools/hwtest.sh` and `tools/validate.sh`, their device blocks).
- [ ] The latency tools' stop when the device goes away or its rate changes (`tools/latency/README.md`, "Tools", `run.h`).
- [ ] `sixtyflash` on a mixer, in a run plan Ben approves: an update, and recovery from an interrupted one (FW-03 to FW-06), and `--leave-updater` (FW-07) (`docs/OPEN-QUESTIONS.md`, "Later: a guided flasher test with a volunteer").

## Sixty-One

- [ ] The driver, with the whole test kit (`Test-Kit.command`), which also times the kit on this model (`sixtykit --plan sixty-one` names its untimed steps).
- [ ] The Api framework with the mixer attached: `driver_timer`, `get_usb_port_status` and the MIDI calls (API-02, API-03; the kit's `midi.api`, `sixtyapitest 61`).

## Sixty-Two

- [ ] The driver, with the whole test kit (`Test-Kit.command`), which also times the kit on this model (`sixtykit --plan sixty-two` names its untimed steps).
- [ ] The Sixty-Two Z looks like a Sixty-Two to the Mac: its product ID, product string and firmware (USB-04).
- [ ] The Api framework with the mixer attached: `driver_timer`, `get_usb_port_status` and the MIDI calls (API-02, API-03; the kit's `midi.api`, `sixtyapitest 62`).

## Sixty-Four

- [ ] Serato DJ Pro 2.5.5 follows the mixer's faders (SERATO-04; the kit's `serato.controls`).

## Sixty-Eight

- [ ] The whole test kit (`Test-Kit.command`): its firmware, its MIDI and where each USB pair reaches on the mixer, beyond #11's report, and the kit's time on this model (`sixtykit --plan sixty-eight` names its untimed steps).
- [ ] The Api framework with the mixer attached: `driver_timer`, `get_usb_port_status` and the MIDI calls (API-02, API-03; the kit's `midi.api`, `sixtyapitest 68`).
