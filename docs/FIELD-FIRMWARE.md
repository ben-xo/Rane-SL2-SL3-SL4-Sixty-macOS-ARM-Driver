# Firmware seen in test reports

The firmware each tester's mixer runs, one row per report, so the reports show which firmware the driver has met
and whether owners run Rane's last. "Rane's last" is the firmware in Rane's last driver package for the model,
2.0.0b3 (`plugin/SixtyModels.h`, `fw_maj` and `fw_min` [read]). A row says where its version came from: the
mixer's own answer to `0x01` (in the kit's `config.firmware` or the diagnostic's firmware section), or what the
tester typed on the issue form. Testers aren't named here.

| Model | Firmware | Where it came from | Rane's last? | Report |
|---|---|---|---|---|
| Sixty-Four | 1.11 | the tester, on the form; the diagnostic read bcdDevice `0x0100` (running firmware) but no `0x01` answer, as the driver had no device for the mixer | yes (1.11) | [#5](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/5) |
| Sixty-Four | 1.11, build stamp `559af20d` | the mixer's own `0x01` answer (the kit's `config.firmware`), running firmware (bcdDevice `0x0100`), driver 0.1.1 | yes (1.11) | [#8](https://github.com/ben-xo/Rane-SL2-SL3-SL4-Sixty-macOS-ARM-Driver/issues/8) |

Add a row for each report that gives a firmware version, from its zip's `config.firmware` where there is one
(`tools/kit/ingest.py` shows it), and update a row when a later report from the same mixer gives the mixer's own
answer.

## Firmware Rane released

Rane never published a standalone firmware updater for these mixers: their firmware reached owners only inside
Rane's drivers (and the copies of them that Scratch Live and Serato DJ bundled), whose control panel offered the
update. No driver package for any of the four models carries firmware newer than Rane's last [read: every Mac and
Windows driver package for them still served from Rane's download folder on inMusic's CDN, 2011 to 2018, each
image's header version read and its CRC checked]. So a mixer on an earlier version below has never been updated,
and the update is for its owner.

Each version, with the first Mac driver package that carries it and the date on Rane's download page (or "built":
the newest file date in the package, where the page didn't list it). The Windows ASIO packages of the same time
carry the same versions.

| Model | Firmware | First Mac package with it | Date |
|---|---|---|---|
| Sixty-One | 1.12 | SixtyOne CoreAudio 1.1.0f3 | 29 Apr 2013 (built 23 Oct 2012) |
| Sixty-One | **1.20** (Rane's last) | SixtyOne CoreAudio 1.1.4f1 | 5 Sep 2014 |
| Sixty-Two | 1.17 | SixtyTwo CoreAudio 1.1.0f4 | 29 Apr 2013 (built 31 Aug 2012) |
| Sixty-Two | 2.14 | Rane's driver bundled with Serato DJ 1.6.0 (named in Rane's knowledge base; no copy found) | early 2014 |
| Sixty-Two | 2.21 | SixtyTwo CoreAudio 1.2.1f2 | built 13 Mar 2014 |
| Sixty-Two | **2.53** (Rane's last) | SixtyTwo CoreAudio 1.2.4f1 | 28 Oct 2015 |
| Sixty-Four | 1.00 | SixtyFour CoreAudio 1.0.0f1 | 24 Oct 2013 |
| Sixty-Four | 1.03 | SixtyFour CoreAudio 1.0.1f2 | built 6 Dec 2013 |
| Sixty-Four | 1.04 | SixtyFour CoreAudio 1.0.2f2 | 5 Sep 2014 |
| Sixty-Four | **1.11** (Rane's last) | SixtyFour CoreAudio 1.0.4f1 | 28 Oct 2015 |
| Sixty-Eight | 1.30 | SixtyEight CoreAudio 1.1.2f5 | 29 Apr 2013 (built 12 Sep 2012) |
| Sixty-Eight | **1.40** (Rane's last) | SIXTY-EIGHT CoreAudio 1.1.5f1 | built 4 Jan 2014 |

Every 2.0.0b3 package (23 Mar 2016) carries Rane's last for its model, the version `plugin/SixtyModels.h` gives.
The Sixty-Two Z has no driver of its own: every Sixty-Two package's image is for product ID `0009` [read]. The
Sixty-Two's Windows 10 driver 2.0.0 (beta, 25 Sep 2018) carries no firmware image [read].
