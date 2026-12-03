# Rane Sixty-One, Sixty-Two, Sixty-Four, Sixty-Eight macOS ARM Driver (Apple Silicon M1 / M2 / M3 / M4)

A user-space CoreAudio and CoreMIDI driver for Rane's Sixty-series mixers on current Macs, Apple silicon
and Intel. Rane's own drivers are Intel-only kernel extensions, last supported on macOS 10.14 Mojave or
10.15 Catalina, depending on the mixer.

> ⚠️ **In development, not yet tested on hardware.** Nothing here works yet. What is known about the mixers
> comes from Rane's drivers and firmware, not from a mixer. See [`PLAN.md`](PLAN.md) once it lands.

## Supported mixers

- Rane Sixty-One
- Rane Sixty-Two (and the Sixty-Two Z)
- Rane Sixty-Four
- Rane Sixty-Eight

## Serato DJ Pro

Serato DJ Pro versions after 2.5.5 don't support these mixers for DVS. This project targets Serato DJ Pro
2.5.5, which connects to the Sixty-One, Sixty-Two and Sixty-Eight through an Api framework (this project
will provide replacements for Rane's) and to the Sixty-Four over MIDI. Other apps (Mixxx, Traktor, Ableton
Live and so on) are meant to see each mixer as an ordinary CoreAudio and CoreMIDI device.

## Where it comes from

The Sixty-series mixers are built on the same platform as the Rane SL 4, so this driver follows the layout
and architecture of the Rane SL 2, SL 3 and SL 4 drivers and shares their code. The aim is for it to
become one universal build for all of them.

- 🎛️ **Rane SL 2:** [pepeleedj/Rane-SL2-Macos-ARM-Driver](https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver)
- 🎛️ **Rane SL 3:** [pepeleedj/Rane-SL3-Macos-ARM-Driver](https://github.com/pepeleedj/Rane-SL3-Macos-ARM-Driver)
- 🎛️ **Rane SL 4:** [pepeleedj/Rane-SL4-macOS-ARM-Driver](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver)

## Credits and licence

- The SL drivers this project builds on: original idea and project by **pepelee (PPLEE)**
  ([@pepeleedj](https://www.instagram.com/pepeleedj/)), with the audio engine and CoreAudio architecture by
  **Ben XO** ([@ben-xo](https://github.com/ben-xo)).
- Licence: [GPL-3.0-or-later](LICENSE), as the SL drivers.
- Rane, Serato and the mixers' names are their owners' trademarks. This project is not affiliated with
  Rane or Serato, and it contains no Rane firmware or software.
