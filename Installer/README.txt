========================================================================
       RANE SIXTY-SERIES DRIVER FOR MAC (APPLE SILICON M1 / M2 / M3 / M4)
          Sixty-One, Sixty-Two (and Sixty-Two Z), Sixty-Four, Sixty-Eight
       Built on the Rane SL drivers by pepelee (PPLEE), @pepeleedj
========================================================================

En español: la carpeta Español tiene estas instrucciones (LEEME.txt) y
los comandos en español.


BEFORE YOU START
----------------
- This is a test build. Tested on one Sixty-Four so far; the other
  models have never been tried. Never test before a gig. Nor on a Mac
  you can't afford to have misbehave.
- Keep the mixer's master, booth and headphone levels low.
- If Rane's original driver is installed, the installer removes it: this
  driver replaces it. To uninstall, double-click "Uninstall.command", in
  this folder.


QUICK START: TESTING WITH YOUR MIXER
------------------------------------
1. Double-click Install.command, and approve it when macOS asks (with
   your Mac's password or Touch ID). The first time, macOS blocks it,
   because this test build isn't signed by Apple: see "IF MACOS BLOCKS
   IT" below.
   Install.command then unblocks the rest of this folder.
2. Plug the mixer into the Mac with its USB cable.
3. Double-click Test-Kit.command, and follow it to the end (about 18
   min on a Sixty-Four; not yet timed on the other models. That's
   without the optional steps).
4. Go to https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose
   (a free GitHub account is needed), choose your mixer's "test
   report", fill it in, and drag in the zip the kit left on your
   Desktop.
Double-click Diagnostic-Capture.command for when something's wrong: no
questions, one text file on your Desktop to attach to a Bug report, at
the same link.


IF MACOS BLOCKS IT
------------------
macOS 15 (Sequoia) and later, the first time you open a command (or
the .pkg):
1. macOS says the command was not opened. Click "Done".
2. Open System Settings -> Privacy & Security, and scroll down to
   Security. Beside the message that "Install.command" was blocked,
   click "Open Anyway". If macOS asks for your password or Touch ID,
   give it.
3. macOS asks once more whether to open it, with three buttons: click
   "Open Anyway". The command opens in Terminal.
macOS 12 to 14: right-click the command -> Open, then Open.


WHICH ONE DO I RUN?
-------------------
- Install.command installs the driver; Uninstall.command removes it.
- Test-Kit.command: to help test the driver with your mixer. Guided,
  about 18 min on a Sixty-Four; not yet timed on the other models
  (without the optional steps). Quiet tones, a few things to do at the
  mixer and a few questions. It writes a zip on
  your Desktop that already holds the diagnostic: attach the zip to the
  test report form for your mixer on GitHub.
- Diagnostic-Capture.command. For when something's wrong: no questions,
  one text file on your Desktop to attach to a Bug report. It works
  before installing too.
- Control-Panel.command shows the mixer's status (the Sixty Control
  Panel app).
GitHub issues: https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues


WARNING: TESTED ON ONE SIXTY-FOUR SO FAR
----------------------------------------
Tested on one Sixty-Four so far: one tester's. The Sixty-One,
Sixty-Two and Sixty-Eight have never been tried, so on those it may not
work yet: what it knows about them comes from Rane's own drivers and
firmware, not from a mixer. If it doesn't work, "Uninstall.command"
removes it; you can then reinstall Rane's original driver if your Mac
supports it.


YOU NEED
--------
- a Mac on macOS 12 (Monterey) or later, Apple Silicon or Intel;
- the mixer and its USB cable;
- Serato DJ Pro 2.5.5, if you want to test DVS. Serato DJ Pro 2.5.5 is
  the last official version to support the Sixty-One, Sixty-Two,
  Sixty-Four and Sixty-Eight.


KNOWN GAPS: READ THIS FIRST
---------------------------
(The same list in Spanish: Español/LEEME.txt.)

This is a test build. One tester has used it with a Sixty-Four, where
audio, MIDI and Serato DJ Pro 2.5.5 worked. Nobody has used it with the
other models yet, so on those it may not work at all.

Never tried yet:
- the Sixty-One, Sixty-Two and Sixty-Eight, on any Mac;
- playing with timecode (DVS) in Serato DJ Pro 2.5.5, on any mixer;
- the Sixty-Two Z: it should look like a Sixty-Two to your Mac, but
  nobody has checked;
- a second computer on the mixer's other USB port at the same time;
- Intel Macs.

Not there, on purpose:
- no volume control on the Mac: use the mixer's faders and master
  level;
- 48 kHz only;
- no firmware updates: keep the firmware your mixer has (the test kit
  records its version).

If Rane's original driver is installed, the installer removes it: this
driver replaces it. Uninstalling removes this one, and you can then put
Rane's back if your Mac can run it.

If you try it: plug in your mixer and run the test kit,
"Test-Kit.command". It plays only quiet tones and never touches the
mixer's firmware. It saves a zip on your Desktop, with the diagnostic
in it: attach it to a new issue for your mixer at
https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/new/choose
Run "Diagnostic-Capture.command" for when something's wrong: no
questions, one text file on your Desktop to attach to a Bug report.
"Uninstall.command" removes the driver.


STAY UP TO DATE
---------------
- The newest test build is always at the top of
  https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases
- New test builds: on the project's GitHub page, Watch -> Custom ->
  Releases. Or follow the feed:
  https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/releases.atom
- Your own issue is your thread: we answer there, and say there when a
  build fixes what you found.
- "Sixty testing: status", the pinned issue at the top of the Issues
  page: subscribe to it for one short note per test build, what
  changed and what to test.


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
  * Made for Serato DJ Pro 2.5.5. Serato DJ Pro 2.5.5 is the last
    official version to support the Sixty-One, Sixty-Two, Sixty-Four and
    Sixty-Eight.
  * Each mixer appears as a 48 kHz sound card in Ableton Live, Traktor,
    Mixxx, Logic Pro and macOS's system audio, and as a MIDI device.
- Architecture: a user-space CoreAudio driver (a HAL plug-in on
  IOUSBHost), a MIDI driver (SixtyMidiDriver.plugin) and the
  SixtyOneApi, SixtyTwoApi and SIXTY-EIGHTApi.framework libraries for
  Serato. It uses NO active kernel extensions (.kext), so it does NOT
  need the Mac's security lowered (SIP / Reduced Security). It installs
  one empty extension per mixer in /Library/Extensions, with no code,
  because Serato DJ Pro 2.5.5 looks for it there.
- If Rane's original driver is installed, the installer removes it: this
  driver replaces it. For any of the four mixers, it removes its kext,
  its "Audio Control Panel", its settings service, its Api library and
  its MIDI driver.


2. WHAT IS IN THIS FOLDER
-------------------------
- RaneSixty-macOS-Universal.pkg -> The macOS graphical installer. It
                                   installs the CoreAudio driver, the
                                   MIDI driver, the SixtyOneApi,
                                   SixtyTwoApi and SIXTY-EIGHTApi
                                   libraries for Serato DJ Pro 2.5.5,
                                   the Sixty Control Panel app (in
                                   Applications) and the sixtypanel,
                                   sixtydump, sixtydiag and sixtykit
                                   tools (in /usr/local/bin).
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
- tools/sixtydiag.sh            -> The diagnostic that
                                   Diagnostic-Capture.command runs.


3. HOW TO INSTALL IT ON ANY MAC
-------------------------------
There are two ways to install it, and both install exactly the same.
No restart needed, except on an Intel Mac that had Rane's original
driver loaded.

OPTION A (Recommended and quickest):
1. Double-click "Install.command".
   (If macOS blocks it, see "IF MACOS BLOCKS IT", at the top.)
2. Approve it when macOS asks (with your Mac's password or Touch ID).
3. The audio engine (coreaudiod) restarts by itself. So does the MIDI
   server (MIDIServer).

OPTION B (With the graphical installer, RaneSixty-macOS-Universal.pkg):
1. Double-click "RaneSixty-macOS-Universal.pkg" to see the installer.
2. If macOS blocks it, because the package isn't signed by Apple, see
   "IF MACOS BLOCKS IT", at the top: the same steps, for the .pkg.
3. Follow the installer's steps, and approve it when macOS asks (with
   your Mac's password or Touch ID).

* IF THE OTHER MAC BLOCKS FILES COPIED FROM A USB STICK OR A DOWNLOAD:
  If Apple's security warning appears after copying the folder to
  another Mac, open the Terminal app and type:
    xattr -cr
  (with a space at the end), drag the Rane-Sixty-Installer folder into
  Terminal and press Return. Then open "Install.command" or the ".pkg".

* The installer and the uninstaller restart macOS's MIDI server
  (MIDIServer) for every logged-in user: close apps that use MIDI
  first.


4. USE WITH SERATO DJ PRO 2.5.5
-------------------------------
- Download and install Serato DJ Pro 2.5.5. Serato DJ Pro 2.5.5 is the
  last official version to support the Sixty-One, Sixty-Two, Sixty-Four
  and Sixty-Eight.
- On a Mac with an M1, M2, M3 or M4 processor, the first time you open
  an Intel app such as Serato DJ Pro 2.5.5, macOS offers to install
  Rosetta 2 in one click if it isn't installed yet.
- Serato talks to the Sixty-One, Sixty-Two and Sixty-Eight through
  their Api library (SixtyOneApi, SixtyTwoApi, SIXTY-EIGHTApi), and to
  the Sixty-Four over MIDI.
- Connect your mixer over USB and open Serato DJ Pro 2.5.5. Tested on
  one Sixty-Four so far, so it isn't known yet whether Serato will find
  the other models: if you try it, please
  report what you see on the project's GitHub page:
  https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues


5. HOW THE DRIVER WORKS DAY TO DAY
---------------------------------
- Hot plugging: you can plug and unplug the mixer's USB at any time.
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
Tested on one Sixty-Four so far: your results help, above all with the
other models. Never test before a gig. How to test, and what each step
finds out: docs/COMMUNITY-TESTING.md in the project on GitHub.

- "Test-Kit.command" (the test kit) checks the driver step by step and
  asks you to do a few things: plug and unplug the mixer, move its
  controls, play a source. It takes about 18 min on a Sixty-Four; not
  yet timed on the other models (that's without the optional steps).
  Every step can be skipped, and it can be stopped and run again to
  carry on. It plays only quiet test tones. Keep the mixer's master,
  booth and headphone levels low. It never updates the firmware. It
  writes rane-sixty-results-<model>-<date>.zip on your Desktop, with the
  diagnostic in it: attach the zip to the test report form for your
  mixer on GitHub. If it can't test the mixer, it still leaves one file
  to attach, and its last lines say which.
- "Diagnostic-Capture.command" (the diagnostic). For when something's
  wrong: no questions, one text file on your Desktop to attach to a Bug
  report. It writes rane-sixty-diagnostic-<date>-<time>.txt.
- Neither keeps your name, your Mac's name, serial numbers or personal
  files. Read what they wrote before you attach it.

========================================================================
  Built on the Rane SL drivers: original idea and project by
  pepelee (PPLEE), Instagram https://www.instagram.com/pepeleedj/
  (@pepeleedj); audio engine and CoreAudio architecture by Ben XO.
========================================================================
