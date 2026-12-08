# Rane Sixty-One, Sixty-Two, Sixty-Four, Sixty-Eight macOS ARM Driver (Apple Silicon M1 / M2 / M3 / M4)

A user-space CoreAudio and CoreMIDI driver for Rane's Sixty-series mixers on current Macs, Apple silicon
and Intel. Rane's own drivers are Intel-only kernel extensions, last supported on macOS 10.14 Mojave or
10.15 Catalina, depending on the mixer.

> ⚠️ **Test builds are out: working on one Sixty-Four, the other models not yet confirmed.** The newest is at the top of
> [Releases](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases): if you own a Sixty-series mixer, follow its quick start
> and attach the file its test kit leaves to a new [issue](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose).

## Supported mixers

- Rane Sixty-One
- Rane Sixty-Two (and the Sixty-Two Z)
- Rane Sixty-Four
- Rane Sixty-Eight

## What is here

- **A CoreAudio driver** for all four mixers: each appears as an audio device at 48 kHz, with Rane's name,
  8 or 10 outputs and 12 inputs. It has no volume control of its own: the mixers have faders and a master
  level.
- **A CoreMIDI driver:** the mixer's controls as a MIDI device, with Rane's name.
- **Replacements for Rane's Api frameworks** (`SixtyOneApi`, `SixtyTwoApi`, `SIXTY-EIGHTApi`), which Serato
  DJ Pro 2.5.5 loads.
- **The Sixty Control Panel** (macOS 12+) and `sixtypanel` in Terminal: the attached mixer, its firmware,
  its USB port, the level of each channel, and the MIDI channel and beat-clock settings.
- **Firmware tools** (`tools/firmware/`), in the source only, not in the package or the download, which have
  never been used on a mixer.
- **An installer package**, built from source with `make package`: it replaces Rane's own drivers. The
  hardware tests (`make hwtest`) and the latency and glitch tools (`tools/latency/`) are ready for the
  first owner who can run them.
- **A test kit for owners** (`Test-Kit.command`) and a diagnostic (`Diagnostic-Capture.command`), in English, with the
  instructions and the commands in Spanish in the download's `Español` folder:
  the kit tests the driver with your mixer step by step, playing only quiet tones and never touching its
  firmware, and writes a results zip to attach to an issue (`docs/COMMUNITY-TESTING.md`).

## Serato DJ Pro

Serato DJ Pro versions after 2.5.5 don't support these mixers for DVS. This project targets Serato DJ Pro
2.5.5, which connects to the Sixty-One, Sixty-Two and Sixty-Eight through an Api framework and to the
Sixty-Four over MIDI. Other apps (Mixxx, Traktor, Ableton Live and so on) are meant to see each mixer as an
ordinary CoreAudio and CoreMIDI device.

## Documentation

- [`PLAN.md`](PLAN.md): the mixers, the design, the phases, and the facts that still need a mixer.
- [`docs/SIMULATOR.md`](docs/SIMULATOR.md): the simulated mixer, a debug-build harness for developing without a
  mixer (never for testers).
- [`docs/SIXTY-AUDIO-ENGINE.md`](docs/SIXTY-AUDIO-ENGINE.md), [`docs/SIXTY-MIDI.md`](docs/SIXTY-MIDI.md),
  [`docs/SIXTY-COMMANDS.md`](docs/SIXTY-COMMANDS.md): the audio engine, the MIDI, and the mixers' USB
  commands.
- [`tools/latency/README.md`](tools/latency/README.md) and [`tools/firmware/README.md`](tools/firmware/README.md):
  the tests and the firmware tools.
- [`CONTRIBUTING.md`](CONTRIBUTING.md): how to work on the code; [`AGENTS.md`](AGENTS.md): its rules.
  [`CHANGELOG.md`](CHANGELOG.md), [`docs/RELEASING.md`](docs/RELEASING.md), [`docs/UPSTREAM.md`](docs/UPSTREAM.md):
  changes, releases, and where the code comes from.

## Where it comes from

The Sixty-series mixers are built on the same platform as the Rane SL 4, so this driver follows the layout
and architecture of the Rane SL 2, SL 3 and SL 4 drivers and shares their code. The aim is for it to
become one universal build for all of them.

- 🎛️ **Rane SL 2:** [pepeleedj/Rane-SL2-Macos-ARM-Driver](https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver)
- 🎛️ **Rane SL 3:** [pepeleedj/Rane-SL3-Macos-ARM-Driver](https://github.com/pepeleedj/Rane-SL3-Macos-ARM-Driver)
- 🎛️ **Rane SL 4:** [pepeleedj/Rane-SL4-macOS-ARM-Driver](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver)

Working on the code: [`CONTRIBUTING.md`](CONTRIBUTING.md).

### 🔗 Rane drivers for current Macs

Four separate projects, one per family of Rane hardware: install the one for yours.

| Project | Supports | Status |
|---|---|---|
| [Rane SL 2 driver](https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver) | Rane SL 2 | Released |
| [Rane SL 3 driver](https://github.com/pepeleedj/Rane-SL3-Macos-ARM-Driver) | Rane SL 3 | Released |
| [Rane SL 4 driver](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver) | Rane SL 4 | Released |
| [Rane Sixty-series driver](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver) | Rane Sixty-One, Sixty-Two (and Sixty-Two Z), Sixty-Four, Sixty-Eight | Test builds: working on a Sixty-Four; the other models not yet confirmed |

## Credits and licence

- The SL drivers this project builds on: original idea and project by **pepelee (PPLEE)**
  ([@pepeleedj](https://www.instagram.com/pepeleedj/)), with the audio engine and CoreAudio architecture by
  **Ben XO** ([@ben-xo](https://github.com/ben-xo)).
- Licence: [GPL-3.0-or-later](LICENSE), as the SL drivers.
- Rane, Serato and the mixers' names are their owners' trademarks. This project is not affiliated with
  Rane or Serato, and it contains no Rane firmware or software.
