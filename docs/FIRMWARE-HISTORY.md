# Firmware history

Every firmware Rane released for the box, where it came from, which one is best, and how owners were offered
it. It is the background to "Work toward the best available firmware" in `AGENTS.md`: the drivers and panels
build toward the best firmware Rane released, and offer the update to a box that runs older. The structure and the method are the same in the four Rane
drivers; each driver's block below is its own box's.

Facts only: versions, packages, dates and where they were found. The firmware itself, Rane's code and its keys
are not in this repository and never go in it (`CONTRIBUTING.md`, section 11).

## How it was found

- **The packages.** Every Rane driver package for the box that can still be found was downloaded and unpacked,
  Mac and Windows, without running or installing anything. Most come from inMusic's CDN
  (`https://cdn.inmusicbrands.com/rane/legacy-product-downloads/<file>`), which still serves Rane's legacy
  downloads; the file names come from Rane's download pages as the Wayback Machine kept them. Serato's
  installers that bundle Rane's drivers were read the same way.
- **The images.** Each package was searched for Rane's firmware images. An image was identified by its header:
  the product ID and the version it names, with its body's CRC checked. Images found more than once were
  compared by SHA-256, so the same build in two packages is known to be one build.
- **The dates.** The date on Rane's download page where the package was listed there; otherwise the newest file
  date inside it, marked "built". Rane's release notes inside the packages, Serato's release notes and Rane's
  knowledge base give the rest.
- **How owners were offered it.** Read from Rane's control panels (their strings and layouts) and from Serato's
  applications (which Rane functions they load), with Serato's and Rane's support pages.

## How to read the tables

- **Firmware:** the version the box reports (HID `0x01`) once it runs it. **Bold** is the best: the newest Rane
  released, and the one the driver builds toward.
- **Package:** Rane's name for the driver package that carries it, or the application that does.
- **Platform:** the system the package installs on.
- **Date, Source:** when it was released, and where that is known from.
- **Loader:** what runs in the box when it has no firmware to run, and the bootstrap Rane's software loads into
  it to write firmware. Neither is firmware an owner chooses; both are listed so a version seen in the driver's
  log can be placed.

<!-- per-device { -->
## The Sixty-series mixers

Rane never published a standalone firmware updater for these mixers. Their firmware reached owners only inside
Rane's drivers, and the copies of them that Scratch Live and Serato DJ bundled, whose control panel offered the
update. In Rane's Mac drivers each image is embedded in the model's Api framework. No driver package for any of
the four models carries firmware newer than the best below [read: every Mac and Windows driver package for them
still served from Rane's download folder on inMusic's CDN, 2011 to 2018, each image's header version read and its
CRC checked]. So a mixer on an earlier version has not had the last update, and the update is for its owner.

### The Sixty-One

Product ID `0011`.

#### Every firmware Rane released

| Firmware | Package | Platform | Date | Source |
|---|---|---|---|---|
| 1.12 | SixtyOne ASIO 1.1.0f1 (x86, x64) | Windows | 29 Apr 2013 (built 23 Apr 2012) | `SixtyOne_Asio_x86_1.1.0f1.zip`, `SixtyOne_Asio_x64_1.1.0f1.zip` |
| 1.12 | SixtyOne CoreAudio 1.1.0f3 | Mac | 29 Apr 2013 (built 23 Oct 2012) | `SixtyOne_CoreAudio_1.1.0f3.zip` |
| 1.12 | SixtyOne 1.1.0f3 inside Serato Scratch Live 2.5 | Mac | 15 Jul 2013 | Scratch Live 2.5's installer: its `SixtyOneApi` is the package's, byte for byte |
| 1.12 | SixtyOne CoreAudio 1.1.3f1 | Mac | built 6 Mar 2014 | `SixtyOne-1.1.3f1.zip` |
| 1.12 | SixtyOne ASIO 1.1.2f1 (x64; the x86 zip not read) | Windows | built 7 Mar 2014 | `RaneAsioSixtyOnex64Ver1.1.2f1.zip` |
| **1.20** | SixtyOne CoreAudio 1.1.4f1 ("not compatible with Yosemite") | Mac | 5 Sep 2014 | `SixtyOne-1.1.4f1.zip` |
| **1.20** | SixtyOne ASIO 1.1.3f2, Rane's last for Windows | Windows 7 SP1 to 10 | 5 Sep 2014 | `RaneAsioSixtyOneVer1.1.3f2.zip` |
| **1.20** | SixtyOne CoreAudio 1.1.5f1 | Mac OS X 10.7.5 to 10.10.5 | 12 Dec 2014 | `SixtyOne-1.1.5f1.zip` |
| **1.20** | SixtyOne CoreAudio 2.0.0b3, Rane's last; Serato DJ Pro 2.5.5 bundles a package with the same image | Mac OS X 10.11.4 and later | 23 Mar 2016 | `SixtyOne-2.0.0b3.zip` |

### The Sixty-Two (and the Sixty-Two Z)

Product ID `0009`.

#### Every firmware Rane released

| Firmware | Package | Platform | Date | Source |
|---|---|---|---|---|
| 1.17 | SixtyTwo ASIO 1.1.0f3 (x64; the x86 zip not read) | Windows | 29 Apr 2013 (built 20 Jun 2012) | `SixtyTwo_Asio_x64_1.1.0f3.zip` |
| 1.17 | SixtyTwo CoreAudio 1.1.0f4 | Mac | 29 Apr 2013 (built 31 Aug 2012) | `SixtyTwo_CoreAudio_1.1.0f4.zip` |
| 1.17 | SixtyTwo 1.1.0f4 inside Serato Scratch Live 2.5 | Mac | 15 Jul 2013 | Scratch Live 2.5's installer: its `SixtyTwoApi` is the package's, byte for byte |
| 2.14 | Rane's driver bundled with Serato DJ 1.6.0 | Mac, Windows | early 2014 | Rane's knowledge base names it. No copy was found |
| 2.21 | SixtyTwo CoreAudio 1.2.1f2 | Mac | built 13 Mar 2014 | `SixtyTwo-1.2.1f2.zip` |
| 2.21 | SixtyTwo ASIO 1.2.1f2 (x64; the x86 zip not read) | Windows | built 13 Mar 2014 | `RaneAsioSixtyTwox64Ver1.2.1f2.zip` |
| 2.21 | SixtyTwo CoreAudio 1.2.2f1 ("not compatible with Yosemite") | Mac | 5 Sep 2014 | `SixtyTwo-1.2.2f1.zip` |
| 2.21 | SixtyTwo ASIO 1.2.2f2 | Windows | 5 Sep 2014 | `RaneAsioSixtyTwoVer1.2.2f2.zip` |
| 2.21 | SixtyTwo CoreAudio 1.2.3f1 | Mac | 12 Dec 2014 | `SixtyTwo-1.2.3f1.zip` |
| **2.53** | SixtyTwo CoreAudio 1.2.4f1 | Mac OS X 10.7.5 to 10.10.5 | 28 Oct 2015 | `SixtyTwo124f1.zip` |
| **2.53** | SixtyTwo ASIO 1.2.3f2, Rane's last ASIO driver for it | Windows 7 SP1 to 10 | 28 Oct 2015 | `RaneAsioSixtyTwoVer1.2.3f2.zip` |
| **2.53** | SixtyTwo CoreAudio 2.0.0b3, Rane's last for the Mac; Serato DJ Pro 2.5.5 bundles the same package | Mac OS X 10.11.4 and later | 23 Mar 2016 | `SixtyTwo-2.0.0b3.zip` |
| none | Sixty-Two Windows 10 Driver 2.0.0 (beta): another driver family, kernel driver 7.0.0.3503 | Windows 10 | 25 Sep 2018 (files dated 7 Sep 2018) | `Rane_Sixty-Two_Windows_Driver2.0.0.zip` |

Rane's knowledge base article "Important Firmware Update Information For Use With Serato DJ" (7 Feb 2014, updated
3 Jul 2014) says 2.14 must not be used with Scratch Live, and that 2.21, in Serato DJ 1.6.3, fixes this. Rane's
2012 Sixty-Two page links "Scratch Live 2.4.2 and Sixty-Two Firmware Update", with no version; that installer
wasn't found.

### The Sixty-Four

Product ID `0017`.

#### Every firmware Rane released

| Firmware | Package | Platform | Date | Source |
|---|---|---|---|---|
| 1.00 | SixtyFour CoreAudio 1.0.0f1 | Mac | 24 Oct 2013 | `SixtyFourCoreAudio_1.0.0f1.zip` |
| 1.00 | SixtyFour ASIO 1.0.0f2 (x64; the x86 zip not read) | Windows | 28 Oct 2013 (x64), 24 Oct 2013 (x86) | `SixtyFourAsioX64_1.0.0f2_installer.zip` |
| 1.03 | SixtyFour CoreAudio 1.0.1f2 | Mac | built 6 Dec 2013 | `SixtyFour-1.0.1f2.zip`, and `SixtyFour_1.0.1f2.zip`, the same file |
| 1.03 | SixtyFour ASIO 1.0.1f3 (x64; the x86 zip not read) | Windows | built 11 Dec 2013 | `RaneAsioSixtyFourx64Ver1.0.1f3.zip` |
| 1.04 | SixtyFour CoreAudio 1.0.2f2 ("not compatible with Yosemite") | Mac | 5 Sep 2014 | `SixtyFour-1.0.2f2.zip` |
| 1.04 | SixtyFour ASIO 1.0.2f3 | Windows | 5 Sep 2014 | `RaneAsioSixtyFourVer1.0.2f3.zip` |
| 1.04 | SixtyFour CoreAudio 1.0.3f1 | Mac | 12 Dec 2014 | `SixtyFour-1.0.3f1.zip` |
| **1.11** | SixtyFour CoreAudio 1.0.4f1 | Mac OS X 10.7.5 to 10.10.5 | 28 Oct 2015 | `SixtyFour104f1.zip` |
| **1.11** | SixtyFour ASIO 1.0.3f2, Rane's last for Windows | Windows 7 SP1 to 8.1 (later "through 10") | 28 Oct 2015 | `RaneAsioSixtyFourVer103f2.zip` |
| **1.11** | SixtyFour CoreAudio 2.0.0b3, Rane's last; Serato DJ Pro 2.5.5 bundles the same package | Mac OS X 10.11.4 and later | 23 Mar 2016 | `SixtyFour-2.0.0b3.zip` |

### The Sixty-Eight

Product ID `0004`.

#### Every firmware Rane released

| Firmware | Package | Platform | Date | Source |
|---|---|---|---|---|
| 1.30 | SixtyEight ASIO 1.1.2f5 (x64; the x86 zip not read) | Windows | 29 Apr 2013 (built 30 May 2011) | `SixtyEight_Asio_x64_1.1.2f5.zip` |
| 1.30 | SixtyEight CoreAudio 1.1.2f5 | Mac | 29 Apr 2013 (built 12 Sep 2012) | `SixtyEight_CoreAudio_1.1.2f5.zip` |
| 1.30 | SixtyEight 1.1.2f5 inside Serato Scratch Live 2.5 | Mac | 15 Jul 2013 | Scratch Live 2.5's installer: its `SIXTY-EIGHTApi` is the package's, byte for byte |
| **1.40** | SIXTY-EIGHT CoreAudio 1.1.5f1 | Mac | built 4 Jan 2014 | `SIXTY-EIGHT-1.1.5f1.zip` |
| **1.40** | SixtyEight ASIO 1.1.3f4 (x64; the x86 zip not read) | Windows | built 7 Jan 2014 | `RaneAsioSixtyEightx64Ver1.1.3f4.zip` |
| **1.40** | SIXTY-EIGHT CoreAudio 1.1.6f1 ("not compatible with Yosemite") | Mac | 5 Sep 2014 | `SIXTY-EIGHT-1.1.6f1.zip` |
| **1.40** | SixtyEight ASIO 1.1.4f2, Rane's last for Windows | Windows 7 SP1 to 10 | 5 Sep 2014 | `RaneAsioSixtyEightVer1.1.4f2.zip` |
| **1.40** | SIXTY-EIGHT CoreAudio 1.1.7f1 | Mac OS X 10.7.5 to 10.10.5 | 12 Dec 2014 | `SIXTY-EIGHT-1.1.7f1.zip` |
| **1.40** | SIXTY-EIGHT CoreAudio 2.0.0b3, Rane's last; Serato DJ Pro 2.5.5 bundles the same package | Mac OS X 10.11.4 and later | 23 Mar 2016 | `SIXTY-EIGHT-2.0.0b3.zip` |

### The best

| Mixer | Best | First in |
|---|---|---|
| Sixty-One | **1.20** | SixtyOne CoreAudio 1.1.4f1 and ASIO 1.1.3f2 (5 Sep 2014) |
| Sixty-Two (and Z) | **2.53** | SixtyTwo CoreAudio 1.2.4f1 and ASIO 1.2.3f2 (28 Oct 2015) |
| Sixty-Four | **1.11** | SixtyFour CoreAudio 1.0.4f1 and ASIO 1.0.3f2 (28 Oct 2015) |
| Sixty-Eight | **1.40** | SIXTY-EIGHT CoreAudio 1.1.5f1 and ASIO 1.1.3f4 (built Jan 2014) |

- **Every 2.0.0b3 package** (23 Mar 2016), Rane's last for each model, carries the best for its model. Each is the
  version `plugin/SixtyModels.h` gives (`fw_maj`, `fw_min`), and the image `tools/firmware/` knows as Rane's known
  build. Every copy of a best version found is one build, byte for byte.
- **The Sixty-Two Z has no driver of its own.** Every Sixty-Two package's image is for product ID `0009` [read].
- **The Sixty-Two's Windows 10 Driver 2.0.0 (beta, 2018)** is the only package newer than 2.0.0b3, and it carries
  no firmware image [read: no image in any file of its four MSIs, and no part of its binaries large enough to hold
  one]. Its `RaneAsioSixtyTwo.dll` still exports `RH62_get_firmware_embedded_version` and
  `RH62_set_update_firmware_from_embedded`.
- **Windows carries the best too.** Each model's last Windows driver carries the same firmware as its last Mac
  driver.

### The loader

- **The firmware updater:** a mixer whose firmware doesn't pass its checks enumerates under its own product ID
  with bcdDevice `0x9900`, where running firmware has `0x0100` [read: the kexts' `-bootdev` personality, on each
  model's product ID]. It passes no audio. Rane's kexts match it with a personality of its own; this driver
  doesn't open it, and `sixtyflash` opens it directly.
- **Where it lives:** in the boot program at the bottom of the main processor's flash (0x0000 to 0x3FFF), with
  its own USB firmware. The updater refuses to write there [read: the SL 4's boot program; inferred for the
  Sixties]. At every reset the boot program checks the summary table at 0x4000 and every section's CRC, and starts
  the firmware only if all match. Otherwise it stays in the updater.
- **What it does:** its processor handles only `0x01`, `0x14`, `0x15` and `0x16` of the host's commands, and its
  USB controller answers `0x13`. It answers `0x01` with a version of its own [inferred: the SL 4]. `0x15` reads
  only the table sector; `0x14` writes flash from 0x4000 up; `0x16` restarts the mixer [read: the SL 4's boot
  program; inferred for the Sixties, from the same Api code, USB command tables and image layout].
- **How a mixer gets there:** `0x17`, sent to running firmware, marks the table invalid and restarts the mixer in
  its updater, where it stays at every power-up until its firmware is written again. Rane's update sends it first
  [read: `UpdateFirmware` in each Api framework]. So an update cut short leaves the mixer in its updater, where it
  can be written again [inferred].
- **No bootstrap.** Rane's software loads nothing into the updater before writing firmware (c.f. the SL 2 and
  SL 3).

`docs/SIXTY-COMMANDS.md`, "Firmware update", has the sequence and the evidence.

### What owners were offered, and how

- **No standalone updater.** Rane Control Panel 2.4.0 (2016), Rane's standalone firmware tool of those years,
  covers only the MP2014, MP2015 and TTM57mkII, and carries no Sixty image. Rane's firmware posts (2015) cover only
  those mixers and the Seventy-Two.
- **Rane's control panels (a System Preferences pane in each driver, 2011 to 2016):** the only route from Rane.
  Each is passive: an owner had to open it. It shows "Device Firmware Version" and, when the firmware embedded in
  the driver is newer than the mixer's (never for an older one or the same), "New Firmware Version" and an active
  "Update Firmware" button, which writes that firmware [read: the strings and imports of the four 2.0.0b3 panes; the
  condition in the Sixty-Two's at `0x79e0`]. For a mixer in its updater it shows "Device Firmware Version: Boot"
  and starts the update itself, after a short delay, with no click [read: the Sixty-Two's pane, `0x76dc` to
  `0x77e5`]. Each driver's pane offered the firmware in its package (the tables above).
- **Scratch Live (to 2.5, 2013):** its installer carried Rane's drivers for the Sixty-One, Sixty-Two and
  Sixty-Eight, with their panes; Scratch Live 2.5 carries 1.12 (Sixty-One), 1.17 (Sixty-Two) and 1.30 (Sixty-Eight).
  Whether Scratch Live itself updated a Sixty wasn't read. Scratch Live 2.5 is a 32-bit Intel application, so it runs
  on no Mac this driver supports.
- **Serato DJ (from 1.6.0, 2014):** Rane's knowledge base article (above) says the Sixty-Two, Sixty-Four and
  Sixty-Eight needed a firmware update for Serato DJ 1.6.0 and later, made from the driver's control panel.
  Serato's article "Rane Hardware Drivers and Firmware" gives the same route: install the driver, then press the
  control panel's Update Firmware button. Neither mentions a separate firmware download.
- **Serato DJ Pro 2.5.5:** never offers firmware itself. It resolves five functions in the Sixty-One's and the
  Sixty-Two's Api framework and seven in the Sixty-Eight's, none of them a firmware function, and for the
  Sixty-Four it checks only the kext's version [read: `docs/SIXTY-AUDIO-ENGINE.md`, "What Serato resolves"]. It
  bundles the 2.0.0b3 packages, whose panes offered the update.
- **This driver:** its package removes Rane's panes. The Sixty Control Panel shows the mixer's firmware in red
  when it is older than the best for the model, with the best beside it ("(latest: 1.11)" on a Sixty-Four), and
  `sixtypanel status` flags it the same way. For a mixer in its updater both say it passes no audio until its
  firmware is written again. Neither has an update button. `sixtyflash` writes the best from the owner's own
  copy of Rane's 2.0.0b3 package (`tools/firmware/README.md`). It stays in the repository, out of the package
  and the download, and runs only as a step in a run plan Ben approves (`AGENTS.md`, "Safety first").
  `tools/firmware/README.md`, "Why it isn't in the package", plans a guided flasher test with a volunteer,
  supervised by a maintainer, under such a plan. The Api frameworks report Rane's embedded version, so a client
  offers an update only where Rane's panel would, but their update functions send nothing and return "not
  connected" (`tools/SixtyApi.m`, `RH_set_update_firmware`).
<!-- } -->
