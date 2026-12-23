# Rane Sixty-One, Sixty-Two, Sixty-Four, Sixty-Eight macOS Driver (Apple Silicon and Intel)

**Looking for the Rane SL 2, SL 3 or SL 4?** → [SL 2 driver](https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver) · [SL 3 driver](https://github.com/pepeleedj/Rane-SL3-Macos-ARM-Driver) · [SL 4 driver](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver)

**¿Buscas el Rane SL 2, SL 3 o SL 4?** → [driver del SL 2](https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver) · [driver del SL 3](https://github.com/pepeleedj/Rane-SL3-Macos-ARM-Driver) · [driver del SL 4](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver)

> ⚠️ **These are test builds.** The newest is at the top of [Releases](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases).

🇪🇸 [**Leer en español**](#-español)

---

## 🇬🇧 English

### Why does this exist?

A user-space CoreAudio and CoreMIDI driver for Rane's Sixty-series mixers on current Macs, Apple silicon
and Intel. Rane's own drivers are Intel-only kernel extensions, last supported on macOS 10.14 Mojave or
10.15 Catalina, depending on the mixer.

### What is here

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

### Quick installation

1. Download `Rane-Sixty-Installer-macOS-Universal.zip` from the newest test build in
   [Releases](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases), and double-click it to unzip it.
2. Open the **`Rane-Sixty-Installer`** folder: `README.txt` says which command to run. Double-click
   **`Install.command`** (or **`RaneSixty-macOS-Universal.pkg`**) and approve it when macOS asks (with your Mac's
   password or Touch ID). The first time, macOS blocks it, because this test build isn't signed by Apple:
   `README.txt`'s "IF MACOS BLOCKS IT" gives the steps. `Install.command` then unblocks the rest of the folder.
3. If macOS blocks the files after you copy the folder to another Mac (from a USB stick or a download), open
   Terminal, type `xattr -cr ` with a space at the end, drag the `Rane-Sixty-Installer` folder into Terminal, and
   press **Return**.
4. The audio engine (coreaudiod) and the MIDI server (MIDIServer) restart by themselves. Plug the mixer into the
   Mac with its USB cable.

### Using with Serato DJ Pro 2.5.5

Serato DJ Pro 2.5.5 is the last official version to support the Sixty-One, Sixty-Two, Sixty-Four and
Sixty-Eight. This project targets Serato DJ Pro 2.5.5, which connects to the Sixty-One, Sixty-Two and
Sixty-Eight through an Api framework and to the Sixty-Four over MIDI. Other apps (Mixxx, Traktor, Ableton Live
and so on) are meant to see each mixer as an ordinary CoreAudio and CoreMIDI device.

### Audio channels

- **Rane Sixty-One:** 8 outputs to the mixer, 12 inputs from it.
- **Rane Sixty-Two (and the Sixty-Two Z):** 8 outputs, 12 inputs.
- **Rane Sixty-Four:** 10 outputs, 12 inputs.
- **Rane Sixty-Eight:** 10 outputs, 12 inputs.

All at 48 kHz, 32-bit float. Which of the mixer's channels each USB pair reaches is set on the mixer
([`PLAN.md`](PLAN.md), "Which channel each USB pair reaches").

On an older Mac with USB 2 only (no USB 3 ports, such as a 2010 MacBook Air), memory-heavy work in the background
(a video export, a large copy, many browser tabs playing video) can cause brief input dropouts, which Serato in REL
hears as a dropout and a small slip: close it while you play. The driver already gives the input more time there
(6 ms); a longer offset doesn't help. Measured with an SL 2, which shares this driver's engine, not with a mixer.

> ℹ️ **To help test it:** if you own a Sixty-series mixer, follow the newest test build's quick start and attach
> the file its test kit (`Test-Kit.command`) leaves to a new
> [issue](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose): see `docs/COMMUNITY-TESTING.md`.
> If something's wrong, run `Diagnostic-Capture.command`: no questions, one text file on your Desktop to attach to a Bug report.

Working on the code: [`CONTRIBUTING.md`](CONTRIBUTING.md).

### Documentation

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

### Where it comes from

The Sixty-series mixers are built on the same platform as the Rane SL 4, so this driver follows the layout
and architecture of the Rane SL 2, SL 3 and SL 4 drivers and shares their code. The aim is for it to
become one universal build for all of them.

- 🎛️ **Rane SL 2:** [pepeleedj/Rane-SL2-Macos-ARM-Driver](https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver)
- 🎛️ **Rane SL 3:** [pepeleedj/Rane-SL3-Macos-ARM-Driver](https://github.com/pepeleedj/Rane-SL3-Macos-ARM-Driver)
- 🎛️ **Rane SL 4:** [pepeleedj/Rane-SL4-macOS-ARM-Driver](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver)

Working on the code: [`CONTRIBUTING.md`](CONTRIBUTING.md).

---

## 🇪🇸 Español

> ⚠️ **Son versiones de prueba.** La más reciente está arriba del todo en
> [Releases](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases).

### ¿Qué es este proyecto?

Un driver de CoreAudio y CoreMIDI, en espacio de usuario, para los mezcladores de la serie Sixty de Rane en
los Mac actuales, Apple Silicon e Intel. Los drivers de Rane son extensiones de kernel solo para Intel, que
funcionaron por última vez en macOS 10.14 Mojave o 10.15 Catalina, según el mezclador.

Los mezcladores de la serie Sixty están hechos sobre la misma plataforma que el Rane SL 4, así que este driver
sigue la estructura y la arquitectura de los drivers del Rane SL 2, SL 3 y SL 4 y comparte su código. El objetivo
es que llegue a ser una sola versión universal para todos ellos.

### Qué incluye

- **Un driver de CoreAudio** para los cuatro mezcladores: cada uno aparece como un dispositivo de audio a
  48 kHz, con el nombre de Rane, 8 o 10 salidas y 12 entradas. No tiene control de volumen propio: el
  mezclador tiene sus faders y su master.
- **Un driver de CoreMIDI:** los controles del mezclador como un dispositivo MIDI, con el nombre de Rane.
- **Los frameworks Api de Rane, reescritos** (`SixtyOneApi`, `SixtyTwoApi`, `SIXTY-EIGHTApi`), que carga
  Serato DJ Pro 2.5.5.
- **La app Sixty Control Panel** (macOS 12+) y `sixtypanel` en Terminal (`Español/Panel-de-Control.command`
  en la descarga): el mezclador conectado, su firmware, su puerto USB, el nivel de cada canal y los ajustes
  de canal MIDI y beat clock.
- **Un paquete de instalación**, que sustituye a los drivers de Rane.
- **Un kit de pruebas para los dueños** (`Español/Pruebas.command`) y un diagnóstico
  (`Diagnostic-Capture.command`): el kit prueba el driver con tu mezclador paso a paso, solo con tonos
  suaves y sin tocar nunca su firmware, y deja un zip de resultados para adjuntar a un issue
  (`docs/COMMUNITY-TESTING.md`).

### Instalación rápida

1. Descarga `Rane-Sixty-Installer-macOS-Universal.zip` de la versión de prueba más reciente, en
   [Releases](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases), y descomprímelo con doble clic.
2. Abre la carpeta **`Español`**, dentro de **`Rane-Sixty-Installer`**: `LEEME.txt` dice qué comando ejecutar.
   Haz doble clic en **`Instalar.command`** (o abre **`RaneSixty-macOS-Universal.pkg`**, en la carpeta de arriba)
   y apruébalo cuando macOS lo pida (con la contraseña de tu Mac o con Touch ID). La primera vez macOS lo bloquea,
   porque esta versión de prueba no está firmada por Apple: el apartado "SI MACOS LO BLOQUEA" de `LEEME.txt` da los
   pasos. Después, `Instalar.command` desbloquea el resto de la carpeta.
3. Si al copiar la carpeta a otro Mac (por pendrive o descarga) macOS bloquea los archivos, abre la app Terminal y
   escribe: `xattr -cr ` (con un espacio al final), arrastra la carpeta `Rane-Sixty-Installer` dentro de la
   Terminal y pulsa **Retorno**.
4. El motor de audio (coreaudiod) y el servidor MIDI (MIDIServer) se reinician solos. Conecta el mezclador al Mac
   con su cable USB.

### Uso con Serato DJ Pro 2.5.5

Serato DJ Pro 2.5.5 es la última versión oficial compatible con el Sixty-One, el Sixty-Two, el Sixty-Four y
el Sixty-Eight. Este proyecto está hecho para Serato DJ Pro 2.5.5, que se conecta al Sixty-One, al
Sixty-Two y al Sixty-Eight mediante un framework Api, y al Sixty-Four por MIDI. Las demás apps (Mixxx,
Traktor, Ableton Live, etc.) deberían ver cada mezclador como un dispositivo CoreAudio y CoreMIDI normal.

### Canales de audio

- **Rane Sixty-One:** 8 salidas al mezclador y 12 entradas desde él.
- **Rane Sixty-Two (y el Sixty-Two Z):** 8 salidas y 12 entradas.
- **Rane Sixty-Four:** 10 salidas y 12 entradas.
- **Rane Sixty-Eight:** 10 salidas y 12 entradas.

Todos a 48 kHz, en coma flotante de 32 bits. A qué canal del mezclador llega cada par USB se elige en el mezclador
([`PLAN.md`](PLAN.md), "Which channel each USB pair reaches", en inglés).

En un Mac antiguo con USB 2 solamente (sin puertos USB 3, como un MacBook Air de 2010), el trabajo de fondo que
mueve mucha memoria (exportar un vídeo, copiar un archivo grande, muchas pestañas del navegador con vídeo) puede
causar cortes breves en la entrada, que Serato en REL oye como un corte y un pequeño desfase: ciérralo mientras
pinchas. El driver ya da más tiempo a la entrada ahí (6 ms); un margen más largo no ayuda. Medido con una SL 2, que
comparte el motor de este driver, no con un mezclador.

> ℹ️ **Para ayudar a probarlo:** si tienes un mezclador de la serie Sixty, sigue los pasos de la versión de prueba
> más reciente y adjunta el archivo que deja el kit de pruebas (`Español/Pruebas.command`) a un
> [issue](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose) nuevo: mira `docs/COMMUNITY-TESTING.md`.
> Si algo falla, ejecuta `Diagnostic-Capture.command`: sin preguntas, un archivo de texto en el Escritorio para adjuntar a un "Bug report".

Para trabajar en el código: [`CONTRIBUTING.md`](CONTRIBUTING.md) (en inglés).

---

## Credits and licence / Créditos y licencia

- The SL drivers this project builds on: original idea and project by **pepelee (PPLEE)**
  ([@pepeleedj](https://www.instagram.com/pepeleedj/)), with the audio engine and CoreAudio architecture by
  **Ben XO** ([@ben-xo](https://github.com/ben-xo); Instagram [@benxo](https://www.instagram.com/benxo/)).
- Licence: [GPL-3.0-or-later](LICENSE), as the SL drivers.
- Rane, Serato and the mixers' names are their owners' trademarks. This project is not affiliated with
  Rane or Serato, and it contains no Rane firmware or software.

- Los drivers SL en los que se basa este proyecto: idea y proyecto original de **pepelee (PPLEE)**
  ([@pepeleedj](https://www.instagram.com/pepeleedj/)), con el motor de audio y la arquitectura CoreAudio de
  **Ben XO** ([@ben-xo](https://github.com/ben-xo); Instagram [@benxo](https://www.instagram.com/benxo/)).
- Licencia: [GPL-3.0-or-later](LICENSE), como los drivers SL.
- Rane, Serato y los nombres de los mezcladores son marcas de sus dueños. Este proyecto no está afiliado a
  Rane ni a Serato, y no contiene firmware ni software de Rane.
