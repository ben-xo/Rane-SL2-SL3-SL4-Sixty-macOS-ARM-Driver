# Upstream: where this driver's code comes from

Most of this driver is ported from the Rane SL 4 driver,
[pepeleedj/Rane-SL4-macOS-ARM-Driver](https://github.com/pepeleedj/Rane-SL4-macOS-ARM-Driver), whose engine is
shared with the SL 2 and SL 3 drivers. This file records, for each ported file, the SL 4 file and commit it
came from, so that a fix can be carried across in either direction (`PLAN.md`, section 7).

## How a file is ported

1. Take the SL 4 file at the recorded commit, through the renames in `tools/sl4-rename.sed`:
   `sed -E -f tools/sl4-rename.sed <SL 4 file> > <file here>`. These change identifiers, names and paths only:
   `SL4_` → `SIXTY_`, `SL4Device` → `SixtyDevice`, the HAL property codes `'sl4h'` → `'sixh'` and so on, the
   tool names, the log subsystem (`com.rane.sl4` → `com.rane.sixty`, as the SL repos name theirs today), and the
   bundle and package IDs (`io.github.pepeleedj.sl4…` → `io.github.ben-xo.sixty…`, the GitHub account this repo
   lives on; the package ID `com.pepelee.ranesl4.driver` → `io.github.ben-xo.ranesixty.driver`).
2. Commit that as the port, with nothing else in the commit.
3. Adapt the file to the Sixty-series mixers in later commits, one change each.

So `git diff` between step 1's output for a newer SL 4 commit and the port commit shows the SL 4's fixes since
then, and the history after the port commit shows what this driver changed.

## Ported files

| File here | SL 4 file | SL 4 commit | Changed in the port commit beyond the renames |
|---|---|---|---|
| `plugin/SixtyDevice.m` | `plugin/SL4Device.m` | `35ad7ae` (`release/1.4.0`) | — |
| `plugin/SixtyStatus.h` | `plugin/SL4Status.h` | `35ad7ae` | — |
| `plugin/Device-Info.plist` | `plugin/Device-Info.plist` | `35ad7ae` | — (after it: its own CFPlugIn factory UUID) |
| `tools/check-txlists.sh` | `tools/check-txlists.sh` | `35ad7ae` | — |
| `Makefile` | `Makefile` | `35ad7ae` | only the `plugin`, `check-txlists` and `clean` targets so far |

`35ad7ae` is the head of the SL 4's `release/1.4.0` branch, which carries the transaction-list fix and is
waiting for its release. When 1.4.0 is released, this table moves to its tag.

## Pending upstream

SL 4 changes made or planned after `35ad7ae`, to port here when they land:

- **SL 4 1.4.0's final commit:** it sets the CHANGELOG date only, so there's no code to port. The table above
  moves to the `v1.4.0` tag.
- **The SL alignment's phase 1 ports to the SL 4:**
  - `chrec` and `meters` without a fixed channel count;
  - hwtest's early stops;
  - the uninstaller removing `SL4Device.firmware`;
  - the rest of that phase.
- **Buffer safety, after 1.4.0 (SL 4 issue #7):**
  - every IO buffer from `ioDataWithCapacity:`, the flashers' included;
  - a `check-kernel-buffers` build check.
- **A `TxList` comment about KernelUserShared lists.**

## Until the Sixty-series docs are written

Ported comments refer to `docs/SIXTY-AUDIO-ENGINE.md` and `docs/SIXTY-COMMANDS.md`, which later PRs add.
Until then, the SL 4's `docs/SL4-AUDIO-ENGINE.md` and `docs/SL4-COMMANDS.md` at the commit above are what they
mean, for what the mixers share with the SL 4. Facts about the mixers carry their evidence in the comment
([read] or [inferred]), with the details in `PLAN.md`. Comments that name the SL 4 compare the code with it.
