========================================================================
       RANE SIXTY-SERIES DRIVER FOR MAC (APPLE SILICON M1 / M2 / M3 / M4)
          Sixty-One, Sixty-Two (and Sixty-Two Z), Sixty-Four, Sixty-Eight
       Built on the Rane SL drivers by pepelee (PPLEE), @pepeleedj
========================================================================

En español: la carpeta Español tiene estas instrucciones (LEEME.txt) y
los comandos en español.


WHICH ONE DO I RUN?
-------------------
- Install.command installs the driver; Uninstall.command removes it.
- Test-Kit.command: to help test the driver with your mixer. Guided,
  about 40 to 50 minutes by model: quiet tones, a few things to do at
  the mixer and a few questions. It writes a zip on your Desktop that
  already holds the diagnostic: attach the zip to the test report form
  for your mixer on GitHub.
- Diagnostic-Capture.command: for when something's wrong. A few
  seconds, no questions, one text file on your Desktop: attach it to a
  Bug report on GitHub. It works before installing too.
- Control-Panel.command shows the mixer's status (the Sixty Control
  Panel app).
GitHub issues: https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues


WARNING: NOT YET TESTED ON HARDWARE
-----------------------------------
No Sixty-series mixer has been available to test this driver on, so it
may not work yet. What it knows about the mixers comes from Rane's own
drivers and firmware, not from a mixer. If it doesn't work,
"Uninstall.command" removes it; you can then reinstall
Rane's original driver if your Mac supports it.


KNOWN GAPS: READ THIS FIRST
---------------------------
(The same list in Spanish: Español/LEEME.txt.)

This is a test build. Nobody has used it with a Sixty-series mixer
yet, so it may not work at all.

Never tried yet:
- any of the four mixers, on any Mac;
- Serato DJ Pro 2.5.5 finding your mixer, and playing with timecode
  (DVS);
- the Sixty-Four with Serato: part of how Serato checks it's talking
  to a Sixty-Four is our best guess;
- the Sixty-Two Z: it should look like a Sixty-Two to your Mac, but
  nobody has checked;
- a second computer on the mixer's other USB port at the same time;
- Intel Macs;
- the firmware update tool (sixtyflash): it has never been run on a
  mixer. Don't use it unless we ask you to.

Not there, on purpose:
- no volume control on the Mac: use the mixer's faders and master
  level;
- 48 kHz only;
- macOS 12 (Monterey) or later;
- Serato DJ Pro versions after 2.5.5 don't support these mixers for
  DVS;
- installing it removes Rane's own driver for these mixers.
  Uninstalling removes this one, and you can then put Rane's back if
  your Mac can run it.

If you try it: plug in your mixer and run the test kit,
"Test-Kit.command". It plays only quiet tones and never touches the
mixer's firmware. It saves a zip on your Desktop, with the diagnostic
in it: attach it to a new issue for your mixer at
https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues
If something goes wrong, "Diagnostic-Capture.command" writes one file
for a Bug report, and "Uninstall.command" removes the driver.


1. COMPATIBILITY
----------------
- Mixers: Rane Sixty-One, Sixty-Two (and Sixty-Two Z), Sixty-Four and
  Sixty-Eight. One installer for all four.
- Processors: any Mac with an Apple Silicon M-series processor (M1, M2,
  M3, M4 and their Pro, Max and Ultra variants), and Intel Macs. Every
  binary is built Universal (arm64 + x86_64).
- Operating system: macOS Monterey (12), Ventura (13), Sonoma (14),
  Sequoia (15), Tahoe (26) & Golden Gate (27).
- Serato DJ Pro and DAWs:
  * Made for Serato DJ Pro 2.5.5. Serato DJ Pro versions after 2.5.5
    don't support these mixers for DVS.
  * Each mixer appears as a 48 kHz sound card in Ableton Live, Traktor,
    Mixxx, Logic Pro and macOS's system audio, and as a MIDI device.
- Architecture: a user-space CoreAudio driver (a HAL plug-in on
  IOUSBHost), a MIDI driver (SixtyMidiDriver.plugin) and the
  SixtyOneApi, SixtyTwoApi and SIXTY-EIGHTApi.framework libraries for
  Serato. It uses NO active kernel extensions (.kext), so it does NOT
  need the Mac's security lowered (SIP / Reduced Security). It installs
  one empty extension per mixer in /Library/Extensions, with no code,
  because Serato DJ Pro 2.5.5 looks for it there.
- If Rane's original driver for any of the four mixers was installed
  (its kext, its "Audio Control Panel", its settings service, its Api
  library and its MIDI driver), the installer removes it: this driver
  replaces it.


2. WHAT IS IN THIS FOLDER
-------------------------
- RaneSixty-macOS-Universal.pkg -> The macOS graphical installer. It
                                   installs the CoreAudio driver, the
                                   MIDI driver, the SixtyOneApi,
                                   SixtyTwoApi and SIXTY-EIGHTApi
                                   libraries for Serato DJ Pro 2.5.5,
                                   the Sixty Control Panel app (in
                                   Applications) and the sixtypanel,
                                   sixtydump, sixtyflash, sixtydiag and
                                   sixtykit tools (in /usr/local/bin).
- Install.command               -> One-click installer (removes
                                   Gatekeeper's quarantine and installs
                                   everything).
- Uninstall.command             -> Removes the driver and its
                                   components.
- Control-Panel.command         -> Opens the Sixty Control Panel app
                                   (or shows the mixer's status in
                                   Terminal, with sixtypanel).
- Test-Kit.command              -> Tests the driver with your mixer,
                                   step by step, and writes a results
                                   zip on your Desktop (section 6).
- Diagnostic-Capture.command    -> Writes one text file on your Desktop
                                   with what the Mac, the driver and
                                   the mixer report, for a Bug report.
                                   It works before installing too.
                                   English only.
- README.txt                    -> These instructions.
- Español                       -> These instructions in Spanish
                                   (LEEME.txt), and the install,
                                   uninstall, control-panel and
                                   test-kit commands in Spanish.
- tools/firmware                -> Firmware tools: the extractor that
                                   takes the firmware from your copy of
                                   Rane's drivers, and its README.
                                   Rane's firmware isn't included.
- tools/sixtydiag.sh            -> The diagnostic that
                                   Diagnostic-Capture.command runs.

* sixtyflash (the firmware update over USB) HAS NEVER BEEN USED ON A
  MIXER: none has been available to try it on. If an update is
  interrupted, the mixer should stay in its update mode and be writable
  again, but that is deduced from Rane's code and has never been tried
  on a Sixty.


3. HOW TO INSTALL IT ON ANY MAC
-------------------------------
There are two ways to install it (both install exactly the same, and
NEITHER needs the computer restarted, except an Intel Mac that had
Rane's original driver loaded):

OPTION A (Recommended and quickest):
1. Double-click "Install.command".
   (If macOS asks whether to open it, right-click it -> Open.)
2. Type your Mac's password when the window asks for it, and press ENTER.
3. The audio engine and the MIDI server restart by themselves.

OPTION B (With the graphical installer, RaneSixty-macOS-Universal.pkg):
1. Right-click "RaneSixty-macOS-Universal.pkg" and choose "Open" to see
   the installer.
2. If macOS warns that the package isn't signed by Apple:
   - Go to "System Settings" -> "Privacy & Security".
   - Scroll to the bottom and click "Open Anyway" beside the warning
     about RaneSixty-macOS-Universal.pkg.
3. Follow the installer's steps and type your password.

* IF THE OTHER MAC BLOCKS FILES COPIED FROM A USB STICK OR A DOWNLOAD:
  If Apple's security warning appears after copying the folder to
  another Mac, open the Terminal app, type:
    xattr -cr
  (with a space at the end), drag the Rane-Sixty-Installer folder into
  Terminal and press ENTER. Then open "Install.command" or the ".pkg".

* The installer and the uninstaller restart macOS's MIDI server
  (MIDIServer) for every logged-in user: close apps that use MIDI
  first.


4. USE WITH SERATO DJ PRO 2.5.5
-------------------------------
- Serato DJ Pro versions after 2.5.5 don't support these mixers for
  DVS. Download and install Serato DJ Pro 2.5.5.
- On Macs with an M1/M2/M3/M4 processor, the first time you open an
  Intel app such as Serato DJ Pro 2.5.5, macOS offers to install
  Rosetta 2 in one click if it isn't installed yet.
- Serato talks to the Sixty-One, Sixty-Two and Sixty-Eight through
  their Api library (SixtyOneApi, SixtyTwoApi, SIXTY-EIGHTApi), and to
  the Sixty-Four over MIDI.
- Connect your mixer over USB and open Serato DJ Pro 2.5.5. As the
  driver hasn't been tested on hardware, it isn't known yet whether
  Serato will find the mixer: if you try it, please report what you see
  on the project's GitHub page:
  https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues


5. HOW THE DRIVER WORKS DAY TO DAY
---------------------------------
- Hot-plugging: you can plug and unplug the mixer's USB at any time.
- Audio channels, at 48 kHz:
    * Sixty-One and Sixty-Two: 8 outputs and 12 inputs.
    * Sixty-Four and Sixty-Eight: 10 outputs and 12 inputs.
  Which signal each input carries (phono/line, PGM, Aux) is chosen on
  the mixer itself.
- Sample rate: always 48 kHz.
- MIDI: the mixer's controls appear as a MIDI device, with Rane's name,
  in "Audio MIDI Setup" and in your apps.
- Volume: the driver adds no volume control; use the mixer's own faders
  and master level.
- The Sixty Control Panel app (in Applications, macOS 12 or later) and
  "sixtypanel" in Terminal: the connected model, its firmware, the USB
  port, each channel's level and, depending on the model, the MIDI
  channels (Sixty-One, Sixty-Eight) and beat clock (Sixty-Two,
  Sixty-Four). No volume, thru or sample-rate controls: the mixers don't
  need them.
- With two USB ports (Sixty-Two, Sixty-Four, Sixty-Eight), each Mac
  sees the mixer through the port it is connected to. One mixer per
  Mac.


6. TESTING AND REPORTING
------------------------
This driver has not been tested with a mixer yet: your results help.
Never test before a gig. The test page, with every step and what it
proves, is docs/COMMUNITY-TESTING.md in the project on GitHub.

- "Test-Kit.command" (the test kit) checks the driver step by step and
  asks you to do a few things: plug and unplug the mixer, move its
  controls, play a source. It takes about 40 to 50 minutes, by model,
  every step can be skipped, and it can be stopped and run again to
  carry on. It plays only quiet test tones: keep the master, booth and
  headphone levels down. It never updates the firmware. It writes
  rane-sixty-results-<model>-<date>.zip on your Desktop, with the
  diagnostic in it: attach the zip to the test report form for your
  mixer on GitHub.
- "Diagnostic-Capture.command" (the diagnostic) writes
  rane-sixty-diagnostic-<date>-<time>.txt on your Desktop: attach it
  to a Bug report, for something that's wrong.
- Neither keeps your name, your Mac's name, serial numbers or personal
  files. Read what they wrote before you attach it.

========================================================================
  Built on the Rane SL drivers: original idea and project by
  pepelee (PPLEE), Instagram https://www.instagram.com/pepeleedj/
  (@pepeleedj); audio engine and CoreAudio architecture by Ben XO.
========================================================================
