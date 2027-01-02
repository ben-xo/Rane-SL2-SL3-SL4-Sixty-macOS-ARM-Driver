# Rane Sixty-One, Sixty-Two, Sixty-Four, Sixty-Eight macOS Driver (Apple Silicon and Intel)

**Looking for the Rane SL 2, SL 3 or SL 4?** →
[SL 2 driver][sl2] · [SL 3 driver][sl3] · [SL 4 driver][sl4]

**¿Buscas el Rane SL 2, SL 3 o SL 4?** →
[driver del SL 2][sl2] · [driver del SL 3][sl3] · [driver del SL 4][sl4]

> ⚠️ **These are test builds.** The newest is at the top of [Releases][releases].

🇪🇸 [**Leer en español**][es] (más abajo)

---

## 🇬🇧 English

### Why does this exist?

A user-space CoreAudio and CoreMIDI driver for Rane's Sixty-series mixers on current Macs, Apple
silicon and Intel. Rane's own drivers are Intel-only kernel extensions, last supported on
macOS 10.14 Mojave or 10.15 Catalina, depending on the mixer.

### What is here

- **A CoreAudio driver** for all four mixers: each appears as an audio device, with Rane's name.
- **A CoreMIDI driver** for the mixer's controls.
- **Replacements for Rane's Api frameworks** (`SixtyOneApi`, `SixtyTwoApi`, `SIXTY-EIGHTApi`), which
  Serato DJ Pro 2.5.5 loads.
- **The Sixty Control Panel app** (macOS 12+) and `sixtypanel` in Terminal.
- **No active kernel extensions** (.kext), so it does not need the Mac's security lowered (SIP /
  Reduced Security). It installs one empty extension per mixer in /Library/Extensions, with no code,
  because Serato DJ Pro 2.5.5 looks for it there.
- **One installer** for all four mixers.
- **A test kit for owners** and a diagnostic.

### Install

You need a Mac on macOS 12 (Monterey) or later, Apple Silicon or Intel, and the mixer and its USB
cable. This is a test build. Never test before a gig. Nor on a Mac you can't afford to have
misbehave.

The installer and the uninstaller restart macOS's MIDI server (MIDIServer) for every logged-in user:
close apps that use MIDI first.

1. Download `Rane-Sixty-Installer-macOS-Universal.zip` from the newest test build in
   [Releases][releases], and double-click it to unzip it.
2. Open the **`Rane-Sixty-Installer`** folder and double-click **`Install.command`** (or
   **`RaneSixty-macOS-Universal.pkg`**: both install exactly the same).
3. The first time, macOS blocks it, as it does any download not signed by Apple. Click **Done**,
   then open System Settings → Privacy & Security, scroll down and click **Open Anyway**. macOS may
   ask for your password or Touch ID, then asks once more: click **Open Anyway** again. (On macOS 12
   to 14, right-click the file and choose **Open** instead, then **Open** again.)
4. Approve it when macOS asks (with your Mac's password or Touch ID).
5. The audio engine (coreaudiod) and the MIDI server (MIDIServer) restart by themselves. No restart
   needed, except on an Intel Mac that had Rane's original driver loaded. Plug the mixer into the
   Mac with its USB cable.

If Rane's original driver is installed, the installer removes it: this driver replaces it.

### How the driver works day to day

- **Serato DJ Pro:** Serato DJ Pro 2.5.5 is the last official version to support the Sixty-One,
  Sixty-Two, Sixty-Four and Sixty-Eight. This project targets Serato DJ Pro 2.5.5, which connects to
  the Sixty-One, Sixty-Two and Sixty-Eight through an Api framework and to the Sixty-Four over MIDI.
  On a Mac with M1 or later, the first time you open an Intel app such as Serato DJ Pro 2.5.5, macOS
  offers to install Rosetta 2 if it isn't installed yet.
- **Other apps** (Mixxx, Traktor, Ableton Live and so on) see each mixer as an ordinary CoreAudio
  and CoreMIDI device.
- **Audio channels**, all at 48 kHz, 32-bit float:
  - Rane Sixty-One: 8 outputs to the mixer, 12 inputs from it.
  - Rane Sixty-Two (and the Sixty-Two Z): 8 outputs, 12 inputs.
  - Rane Sixty-Four: 10 outputs, 12 inputs.
  - Rane Sixty-Eight: 10 outputs, 12 inputs.

  Which of the mixer's channels each USB pair reaches is set on the mixer
  ([docs/SIXTY-MIXERS.md][mixers], "Which channel each USB pair reaches").
- **MIDI:** the mixer's controls appear as a MIDI device, with Rane's name, in "Audio MIDI Setup"
  and in your apps.
- **Volume:** the driver adds no volume control; use the mixer's own faders and master level.
- **The Sixty Control Panel app** (in Applications) and `sixtypanel`: the connected model, its
  firmware, the USB port, each channel's level and, depending on the model, the MIDI channels
  (Sixty-One, Sixty-Eight) and beat clock (Sixty-Two, Sixty-Four). No volume, thru or sample-rate
  controls: the mixers don't need them.
- **Hot plugging:** you can plug and unplug the mixer's USB at any time.
- **With two USB ports** (Sixty-Two, Sixty-Four, Sixty-Eight), each Mac sees the mixer through the
  port it is connected to. One mixer per Mac.
- **On an older Mac with USB 2 only** (such as a 2010 MacBook Air), heavy background work can cause
  brief input dropouts, which Serato in `REL` hears as a dropout and a small slip. Close other apps
  while you play.

### The commands in the folder

- **`Install.command`** installs the driver; **`Uninstall.command`** removes it, and you can then
  put Rane's back if your Mac can run it. macOS keeps the driver's settings (the input safety
  offset, the MIDI channels and the beat clock), so a later install starts with them.
- **`Control-Panel.command`** shows the mixer's status (the Sixty Control Panel app).
- **`Test-Kit.command`** and **`Diagnostic-Capture.command`** are for the next section.
- **`Español`** has the install, uninstall, control-panel and test-kit commands in Spanish, and
  **`tools`** has what the commands use.

### Help to test, or report a problem

Your results help. Never test before a gig.
[How to test, and what each step finds out][testing].

1. Install the driver, and plug the mixer into the Mac with its USB cable. Keep the mixer's master,
   booth and headphone levels low.
2. Double-click **`Test-Kit.command`**, and follow it to the end (about 18 min on a Sixty-Four,
   without the optional steps). It tests the driver with your mixer step by step, playing only quiet
   tones and never touching its firmware. Every step can be skipped, and it can be stopped and run
   again to carry on.
3. Open a [new issue][new-issue] (a free GitHub account is needed), choose your mixer's "test
   report", fill it in, and drag in the zip the kit left on your Desktop. If the kit can't test the
   mixer, it still leaves one file to attach, and its last lines say which.

**`Diagnostic-Capture.command`** is for when something's wrong: no questions, one text file on your
Desktop to attach to a [Bug report][new-issue]. It works before installing too.

Run one of the two, not both: the test kit's zip has the diagnostic in it. Neither keeps your name,
your Mac's name, serial numbers or personal files. Read what they wrote before you attach it.

**Stay up to date:**

- New test builds: on the project's GitHub page, Watch → Custom → Releases. Or follow
  [the feed][feed].
- Your own issue is your thread: we answer there, and say there when a build fixes what you found.
- "Sixty testing: status", the pinned issue at the top of the [Issues page][issues]: subscribe to it
  for one short note per test build, what changed and what to test.

### Where it comes from

The Sixty-series mixers are built on the same platform as the Rane SL 4, so this driver follows the
layout and architecture of the Rane SL 2, SL 3 and SL 4 drivers and shares their code. The aim is
for it to become one universal build for all of them.

Working on the code: [CONTRIBUTING.md][contributing].

---

## 🇪🇸 Español

> ⚠️ **Son versiones de prueba.** La más reciente está arriba del todo en [Releases][releases].

### ¿Qué es este proyecto?

Un driver de CoreAudio y CoreMIDI, en espacio de usuario, para los mezcladores de la serie Sixty de
Rane en los Mac actuales, Apple Silicon e Intel. Los drivers de Rane son extensiones de kernel solo
para Intel, que funcionaron por última vez en macOS 10.14 Mojave o 10.15 Catalina, según el
mezclador.

### Qué incluye

- **Un driver de CoreAudio** para los cuatro mezcladores: cada uno aparece como un dispositivo de
  audio, con el nombre de Rane.
- **Un driver de CoreMIDI** para los controles del mezclador.
- **Los frameworks Api de Rane, reescritos** (`SixtyOneApi`, `SixtyTwoApi`, `SIXTY-EIGHTApi`), que
  carga Serato DJ Pro 2.5.5.
- **La app Sixty Control Panel** (macOS 12+) y `sixtypanel` en Terminal.
- **Sin extensiones de kernel activas** (.kext), por lo que no requiere desactivar la seguridad del
  Mac (SIP / Reduced Security). En /Library/Extensions instala una extensión vacía por mezclador,
  sin código, porque Serato DJ Pro 2.5.5 la busca ahí.
- **Un solo instalador** para los cuatro mezcladores.
- **Un kit de pruebas para los dueños** y un diagnóstico.

### Instalar

Necesitas un Mac con macOS 12 (Monterey) o posterior, Apple Silicon o Intel, y el mezclador y su
cable USB. Es una versión de prueba. Nunca pruebes antes de una actuación. Ni en un Mac que no pueda
permitirse fallar.

El instalador y el desinstalador reinician el servidor MIDI de macOS (MIDIServer) de todos los
usuarios con sesión abierta: cierra antes las apps que usen MIDI.

1. Descarga `Rane-Sixty-Installer-macOS-Universal.zip` de la versión de prueba más reciente, en
   [Releases][releases], y descomprímelo con doble clic.
2. Abre la carpeta **`Español`**, dentro de **`Rane-Sixty-Installer`**, y haz doble clic en
   **`Instalar.command`** (o abre **`RaneSixty-macOS-Universal.pkg`**, en la carpeta de arriba:
   ambos instalan exactamente lo mismo).
3. La primera vez, macOS lo bloquea, como cualquier descarga no firmada por Apple. Cierra el aviso
   sin trasladar el archivo a la Papelera, abre Ajustes del Sistema → Privacidad y seguridad, baja y
   pulsa **Abrir igualmente**. macOS puede pedirte la contraseña o Touch ID, y después pregunta otra
   vez: pulsa de nuevo **Abrir igualmente**. (En macOS 12 a 14, haz clic derecho en el archivo y
   elige **Abrir**, y otra vez **Abrir**.)
4. Apruébalo cuando macOS lo pida (con la contraseña de tu Mac o con Touch ID).
5. El motor de audio (coreaudiod) y el servidor MIDI (MIDIServer) se reinician solos. No hace falta
   reiniciar el Mac, salvo en un Mac Intel que tuviera cargado el driver original de Rane. Conecta
   el mezclador al Mac con su cable USB.

Si el driver original de Rane está instalado, el instalador lo quita: este driver lo sustituye.

### Cómo funciona el driver en el día a día

- **Serato DJ Pro:** Serato DJ Pro 2.5.5 es la última versión oficial compatible con el Sixty-One,
  el Sixty-Two, el Sixty-Four y el Sixty-Eight. Este proyecto está hecho para Serato DJ Pro 2.5.5,
  que se conecta al Sixty-One, al Sixty-Two y al Sixty-Eight mediante un framework Api, y al
  Sixty-Four por MIDI. En un Mac con M1 o posterior, si es la primera vez que abres una app Intel
  como Serato DJ Pro 2.5.5, macOS te ofrecerá instalar Rosetta 2 si aún no lo tenías instalado.
- **Las demás apps** (Mixxx, Traktor, Ableton Live, etc.) ven cada mezclador como un dispositivo
  CoreAudio y CoreMIDI normal.
- **Canales de audio**, todos a 48 kHz, en coma flotante de 32 bits:
  - Rane Sixty-One: 8 salidas al mezclador y 12 entradas desde él.
  - Rane Sixty-Two (y el Sixty-Two Z): 8 salidas y 12 entradas.
  - Rane Sixty-Four: 10 salidas y 12 entradas.
  - Rane Sixty-Eight: 10 salidas y 12 entradas.

  A qué canal del mezclador llega cada par USB se elige en el mezclador
  ([docs/SIXTY-MIXERS.md][mixers], "Which channel each USB pair reaches", en inglés).
- **MIDI:** los controles del mezclador aparecen como dispositivo MIDI, con el nombre de Rane, en
  "Configuración de Audio MIDI" y en tus apps.
- **Volumen:** el driver no añade control de volumen; usa los faders y el nivel master del propio
  mezclador.
- **La app Sixty Control Panel** (en Aplicaciones) y `sixtypanel`: el modelo conectado, su firmware,
  el puerto USB, los niveles de cada canal y, según el modelo, los canales MIDI (Sixty-One,
  Sixty-Eight) y el beat clock (Sixty-Two, Sixty-Four). Sin controles de volumen, thru ni
  frecuencia: los mezcladores no los necesitan.
- **Conexión en caliente:** puedes enchufar y desenchufar el mezclador por USB en cualquier momento.
- **Con dos puertos USB** (Sixty-Two, Sixty-Four, Sixty-Eight), cada Mac ve el mezclador por el
  puerto al que está conectado. Un solo mezclador por Mac.
- **En un Mac antiguo con USB 2 solamente** (como un MacBook Air de 2010), el trabajo pesado de
  fondo puede causar cortes breves en la entrada, que Serato en `REL` oye como un corte y un pequeño
  desfase. Cierra las demás apps mientras pinchas.

### Los comandos de la carpeta

En `Español`:

- **`Instalar.command`** instala el driver; **`Desinstalar.command`** lo elimina, y después puedes
  volver a poner el de Rane si tu Mac puede usarlo. macOS guarda los ajustes del driver (el margen
  de seguridad de entrada, los canales MIDI y el beat clock), así que una instalación posterior
  empieza con ellos.
- **`Panel-de-Control.command`** muestra el estado del mezclador (la app Sixty Control Panel).
- **`Pruebas.command`** es para la sección siguiente.

En la carpeta de arriba están los mismos comandos en inglés, **`Diagnostic-Capture.command`** (solo
en inglés, también para la sección siguiente) y **`tools`**, con lo que usan los comandos.

### Ayudar a probarlo, o informar de un problema

Tus resultados ayudan. Nunca pruebes antes de una actuación.
[Cómo probarlo, y qué averigua cada paso][testing] (en inglés).

1. Instala el driver y conecta el mezclador al Mac con su cable USB. Mantén bajos el master, la
   cabina y los auriculares del mezclador.
2. Haz doble clic en **`Pruebas.command`** y síguelo hasta el final (unos 18 min en un Sixty-Four,
   sin los pasos opcionales). Prueba el driver con tu mezclador paso a paso, solo con tonos suaves y
   sin tocar nunca su firmware. Cada paso se puede saltar, y se puede parar y volver a ejecutar para
   seguir.
3. Abre un [issue nuevo][new-issue] (hace falta una cuenta gratuita de GitHub), elige el "test
   report" de tu mezclador, rellénalo y arrastra el zip que el kit dejó en tu Escritorio. Si el kit
   no puede probar el mezclador, deja igualmente un archivo para adjuntar, y sus últimas líneas
   dicen cuál.

**`Diagnostic-Capture.command`** es para cuando algo falla: sin preguntas, un archivo de texto en el
Escritorio para adjuntar a un ["Bug report"][new-issue]. También funciona antes de instalar.

Ejecuta uno de los dos, no ambos: el zip del kit de pruebas ya incluye el diagnóstico. Ninguno
guarda tu nombre, el nombre de tu Mac, números de serie ni archivos personales. Lee lo que han
escrito antes de adjuntarlo.

**Entérate de lo nuevo:**

- Versiones de prueba nuevas: en la página del proyecto en GitHub, Watch → Custom → Releases. O
  sigue [el feed][feed].
- Tu propio issue es tu conversación: contestamos ahí, y decimos ahí cuándo una versión arregla lo
  que encontraste.
- "Sixty testing: status", el issue fijado arriba en la [página de Issues][issues]: suscríbete para
  recibir una nota corta por cada versión de prueba, con lo que cambia y qué probar.

### De dónde viene

Los mezcladores de la serie Sixty están hechos sobre la misma plataforma que el Rane SL 4, así que
este driver sigue la estructura y la arquitectura de los drivers del Rane SL 2, SL 3 y SL 4 y
comparte su código. El objetivo es que llegue a ser una sola versión universal para todos ellos.

Para trabajar en el código: [CONTRIBUTING.md][contributing] (en inglés).

---

## Credits and licence / Créditos y licencia

- The SL drivers this project builds on: original idea and project by **pepelee (PPLEE)**
  ([@pepeleedj][pepelee]), with the audio engine and CoreAudio architecture by **Ben XO**
  ([@ben-xo][benxo-github]; Instagram [@benxo][benxo]).
- Contributors and testers: [CREDITS.md][credits].
- Projects we learned from, and other drivers: [CREDITS.md][credits].
- Licence: [GPL-3.0-or-later][license], as the SL drivers.
- Rane, Serato and the mixers' names are their owners' trademarks. This project is not affiliated
  with Rane or Serato, and it contains no Rane firmware or software.

En español:

- Los drivers SL en los que se basa este proyecto: idea y proyecto original de **pepelee (PPLEE)**
  ([@pepeleedj][pepelee]), con el motor de audio y la arquitectura CoreAudio de **Ben XO**
  ([@ben-xo][benxo-github]; Instagram [@benxo][benxo]).
- Colaboradores y testers: [CREDITS.md][credits].
- Proyectos de los que aprendimos, y otros drivers: [CREDITS.md][credits].
- Licencia: [GPL-3.0-or-later][license], como los drivers SL.
- Rane, Serato y los nombres de los mezcladores son marcas de sus dueños. Este proyecto no está
  afiliado a Rane ni a Serato, y no contiene firmware ni software de Rane.

[sl2]: https://github.com/pepeleedj/Rane-SL2-Macos-ARM-Driver
[sl3]: https://github.com/pepeleedj/Rane-SL3-Macos-ARM-Driver
[sl4]: https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver
[releases]: https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases
[feed]: https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases.atom
[es]: #-español
[mixers]: https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/blob/main/docs/SIXTY-MIXERS.md
[testing]: https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/blob/main/docs/COMMUNITY-TESTING.md
[new-issue]: https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose
[issues]: https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues
[contributing]: https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/blob/main/CONTRIBUTING.md
[credits]: https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/blob/main/CREDITS.md
[pepelee]: https://www.instagram.com/pepeleedj/
[benxo-github]: https://github.com/ben-xo
[benxo]: https://www.instagram.com/benxo/
[license]: https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/blob/main/LICENSE
