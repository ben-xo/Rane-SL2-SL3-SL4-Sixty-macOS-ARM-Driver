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

Every firmware Rane released for each model, which is best, and how owners were offered it: `docs/FIRMWARE-HISTORY.md`.
