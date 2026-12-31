# The test kit's results

What `sixtykit` (`docs/COMMUNITY-TESTING.md`) writes, for a maintainer to read and to ingest
(`tools/kit/ingest.py`). The layout is versioned: this is **schema version 1**, and
`tools/kit/results.schema.json` is its machine-readable form, which `make kittest` checks every simulated run
against. A change that a reader of version 1 couldn't follow takes the next version.

## The zip

One run, one folder, zipped beside it: `rane-sixty-results-<model>-<date>.zip`, `<model>` the model's key
(`sixty-one`, `sixty-two`, `sixty-two-z`, `sixty-four`, `sixty-eight`) and `<date>` `YYYY-MM-DD`. A second run on
the same day takes `-2`, `-3`… Everything in it is English, whatever language the tester used.

| File | What it is |
|---|---|
| `results.json` | The results, below |
| `summary.txt` | The same, for the tester to read before attaching the zip |
| `diagnostic.txt` | The diagnostic (`sixtydiag --stdout`), taken near the run's end with the driver still installed and scrubbed as every file here is, so an issue needs only the zip |
| `driver-log.txt` | The driver's log (subsystem `com.rane.sixty`: the HAL plug-in and the MIDI driver), from 30 minutes before the run |
| `captures/hid-reports.txt` | Every report the kit read from the driver's `'sixq'`, with its time: the mixer's `0x40` (Hidi), `0x43`, `0x46` and `0x49` reports, 64 bytes in hex |
| `captures/coremidi-in.txt` | Every MIDI message from the mixer's CoreMIDI source, with its time |
| `captures/sent.txt` | Everything the kit sent the mixer, with its time and path (`sixh`, the report; `coremidi`, the MIDI) |
| `captures/programs.txt` | Every program the kit started (`log`, `pgrep`, `arch`, `open`, `zip`…), recorded before it started: its time, path and arguments. Never a flasher (`AGENTS.md`, "Safety first") |
| `captures/*.json` | The USB registry's view of the mixer, the audio and MIDI devices, the Api framework probe, the handshake's challenges and answers |
| `captures/driver-log-capture.txt` | The driver's log from the run's start, for FMT-03: each stream's start and stop, and each `capture: assumption broken` line (the driver logs one at a stream's stop only if a capture sample wasn't finite), or a note that there was none |
| `captures/*.txt` | The reports around a step: the state dump, each `init_midi_string` message, the controls moved |
| `captures/*.wav` | Short clips (a quarter of a second) of every input channel, 32-bit float, 48 kHz |

**Beat clock.** A Sixty-Four sends MIDI beat clock all the time, an `F8` about every 27 ms. The captures keep every
report; an answer or a count of reports in `results.json` takes only those with a message in them, never ones with only
beat clock. Results from kits up to 0.1.3 count the clock's reports too, and their MIDI checks could pass on the clock
alone: read those against `captures/hid-reports.txt`.

Times in the captures are seconds since the kit started; a run stopped and started again begins a new
`# session`, with its own clock.

**A run against a debug driver's simulated mixer** (`sixtysim`, `docs/SIMULATOR.md`: the driver's status says
`simulated`) is stamped SIMULATED throughout, so it can never pass for a tester's results: the folder and zip are
`rane-sixty-results-SIMULATED-<model>-<date>`; every file but `results.json` and `summary.txt` has `SIMULATED-`
before its name and the stamp at its head (a text file's first line, a JSON file's first key, `"SIMULATED"`, with
the capture under `"capture"`, a WAV file's comment); `summary.txt`'s first line says so; and in `results.json`,
below, `simulated` is `true`, `config.simulator` gives the stamp, and every record's notes start with it.

**A run against a replay** of another run's results in that simulator (`sixtysim replay`, `docs/SIMULATOR.md`: the
status's `simulated` is `RANE_SIMULATED_REPLAY`) is stamped both ways: the folder and zip are
`rane-sixty-results-SIMULATED-REPLAY-<model>-<date>`, every other file's name starts `SIMULATED-REPLAY-`, and the
stamp everywhere above starts `SIMULATED REPLAY:`. Its config holds the replayed run's facts (its firmware, its
port), so `ingest.py` refuses it whatever the options, and `sixtysim replay` refuses to replay it.

## `results.json`

```json
{
  "schema": "rane-sixty-kit-results",
  "schema_version": 1,
  "simulated": false,
  "config": { "model": "Sixty-Four", "firmware": "1.11", "macos": "27.0.1", "arch": "Apple silicon", ... },
  "validation": [ { "name": "glitch test, 30 s, no heartbeat", "result": "pass", "detail": "0 glitches, 0 level drops" }, ... ],
  "records": { "LAT-01": { "id": "LAT-01", "status": "answered", "value": { ... }, ... }, ... },
  "steps": [ { "key": "loop.latency", "section": "5. The loopback through the mixer", "status": "done", "seconds": 61.2 }, ... ],
  "files": [ "captures/hid-reports.txt", ... ],
  "run_seconds": 1079.4,
  "at_box_seconds": 960.2,
  "at_box_prompt_seconds": 74.8,
  "at_box_wait_seconds": 12.5
}
```

- **`simulated`**: `true` for `sixtykit --simulate`, whose results are canned, and for a run against a debug
  driver's simulated mixer, or a replay in it (then `config.simulator` says so). Never ingest one: `ingest.py`
  refuses them all, and a replay even with `--allow-simulated`.
- **`config`**: the test configuration a [measured] fact names (`docs/OPEN-QUESTIONS.md`):
  - `model` (as the tester named it: only the tester can say a Sixty-Two is a Z), `model_key`, `product_id`;
  - `model_variant`: `a Sixty-Two Z or not: not known` when the tester didn't answer whether their mixer is a Z:
    `model` is then `Sixty-Two`, and the run is a Sixty-Two's; absent otherwise. The drafted tag carries it;
  - `firmware` (`0x01`'s major.minor) and `firmware_build_stamp`; `firmware_mode`, running firmware or the
    updater, from bcdDevice; and `firmware_rane_last`, the firmware in Rane's last driver for the model
    (`plugin/SixtyModels.h`), to compare with. `0x01` is the mixers' one version query: the USB, DSP and FPGA
    code are sections of the same image (`docs/SIXTY-COMMANDS.md`);
  - `macos`, `arch` (`Apple silicon` or `Intel`), `process_arch`, `mac_model` (the model identifier, e.g.
    `Mac14,2`);
  - `usb_port` (`A` or `B`, from `0x45`), `hub_depth` (0 = connected directly), `usb_link`;
  - `driver_version`, `driver_build` (`release` or `debug`), `kit_version`;
  - `driver_host`: the process the driver runs in, found at the start as `tools/latency/driver-host.sh` finds
    it (`docs/OPEN-QUESTIONS.md`, SYS-09): `own` (its own host process) or `none` (no such
    process: macOS isn't running the driver; a kit up to 0.2.0 gave `coreaudiod` where it found no driver's host at
    all, which meant the same); and `driver_host_name`, the process name it is looked for by,
    `Core Audio Driver (SixtyDevice.driver)`, never a path;
  - `serato_version`: the version of every copy of Serato DJ Pro on the Mac, found by its bundle ID whatever
    its name, as `2.5.5, 5.1.0`, or `not installed`; the copy the tester opened is in `SERATO-01`'s notes ("Serato DJ
    Pro 2.5.5 at <path>", the home folder as `~`), and a copy other than 2.5.5 skips the Serato questions;
  - `serato_deck_numbering`: how the tester's Serato DJ Pro numbers four decks, `a`
    (1-2 the leftmost pair of channels, 3-4 the rightmost), `b` (1-2 the centre pair, 3-4 the outer pair),
    `don't know`, or, where Serato has fewer decks for the mixer and offers no numbering, `two channels` (the Sixty-One
    and Sixty-Two). It is there once the tester has opened Serato DJ Pro 2.5.5;
  - `tester_language`, `test_level_dbfs`;
  - `microphone`: whether macOS lets the app running the kit use the microphone, which it takes the mixer's input for:
    `allowed`; `refused` or `restricted`, so every capture was silence and the steps that measure one were skipped; or
    `undecided`, its question not answered, so no stream was started (`docs/COMMUNITY-TESTING.md`, section 8, "The
    microphone"). A run of 0.2.0 or earlier has it only when it was `refused`;
  - `microphone_question`: when macOS hadn't been told yet, whether its question was `answered`, and the `seconds` until
    then.
- **`validation`**: the checks of what is built, as hwtest makes them: `pass`, `fail` or `skip`, and a detail. Two
  say why a run tested less than it could: `a Sixty-series mixer, running its firmware, alone on USB` (passed by the
  start, failed by a safety stop, the steps after which are `not-run`) and `the driver has a device for the mixer`
  (failed when the driver had no device for the mixer within a minute, after which only the steps that need no
  driver run).
- **`heard_about`**: where the tester heard of the project, as typed, less any control characters and cut at 300; only if
  they answered. It isn't a test: it has no question and no result.
- **`records`**: one per question in `docs/OPEN-QUESTIONS.md`, keyed by its ID, every ID present:
  - `id`; `kind`, as the document classes it (`a` auto, `g` guided, `u` unsafe, `n` none);
  - `status`:
    - `answered`: every part of the question the kit asks was answered;
    - `partial`: some parts were, and the notes say what is missing (a part the kit never asks, such as one
      needing a debug build or a send outside the kit's limits, is `not-asked` and makes the record partial);
    - `skipped`: the tester couldn't do it, or the step didn't run: nobody was at the mixer (the notes say
      `not run: nobody at the mixer:` and which prompt saw nothing within its wait), or the driver had no device
      for the mixer (`not run: the driver had no device for the mixer`), or macOS refused the microphone to the app
      running the kit, so the step's capture was silence (`not run: macOS has refused the microphone ...`), or the run
      did only what the run before it left out (`not in this run, which did only what the run before it left out`);
    - `not-asked`: an unsafe or none question, or one that doesn't apply to the model, or a guided one whose
      row says why no step asks it; its notes start `not asked:` and give the reason;
    - `failed`: the step ran and the measurement failed (no answer, IO didn't start);
  - `value`: an object of the parts' values, by part name, or `null`;
  - `parts`: each part's status;
  - `evidence`: files in the zip that hold the raw data;
  - `notes`: what to know reading the value, a line per part, the parts not answered first;
  - `steps`: the kit's steps that answer the question (`sixtykit --list-ids`).
- **`steps`**: every step, in the order a run takes them (`docs/COMMUNITY-TESTING.md`, section 8), `done`,
  `failed`, `not-run` (also a step skipped because nobody was at the mixer or the driver had no device for it, and
  every step after a safety stop but the diagnostic) or `not-applicable` (to the model), and
  how long it took. `section` is its section of the test script (`docs/COMMUNITY-TESTING.md`, section 8).
- **`files`**: every file in the folder, as the zip holds them.
- **`run_seconds`**: the whole run, from its start to its results, a break between sessions included (a run
  carried on after a safety stop). **`at_box_seconds`**: the steps for the tester (the guided steps of "1. At
  the Mac", "2. At the mixer" and "3. Physical steps", and the steps that measure a guided setup), from the first
  answer or change the tester makes in one to the end of the last; absent when none was made. It starts at that
  change, not at the first prompt, so the wait for someone to get there is in no time but its own:
  **`at_box_prompt_seconds`**, when the first of those steps' prompts came, since the run started; and
  **`at_box_wait_seconds`**, from that prompt to the first change. Each in seconds, to a tenth; `summary.txt`
  gives the run and the time at the mixer as its `Time:` line, and `tools/timings.sh <zip>` as the texts give
  times (`docs/PHRASES.md`, section 2), with each step's seconds.

**What some values hold:**
- a control's (MIDI-01, MIDI-02): `raw`, the messages of the control that moved, and `also_sent`, those of any other that
  changed by less than a move while it was asked for (a knob that wobbles by itself);
- CH-06's `setup`: `attempts`, and `put_right`, each setting the mixer reported wrong before the loopback: the control,
  the number it was `found` at and what was `wanted`;
- CH-03's, for each channel: `source_heard`. Without one, the part is `skipped`.

**Values not to use from a kit up to 0.2.0**: a CH-03, CH-04 or FMT-02 marked `answered` whose captures hold no source
(their loudest sample is below -45 dBFS), #12's included; and a control's `raw` where another control's wobble ended
the step.

**Two values not to use from a kit up to 0.1.3**, #8's results included: HS-05's `is_the_answer` is always `false`
there, as it was compared with the request's header, which a Sixty-Four's answer doesn't repeat (judge by
`first_sysex`); and PORT-01's `location_differs_from_A` is always `true` for the second jack, as nothing was compared.
From 0.1.4 both are tested.

## An SL box's results

The kit runs an SL box from its own table (`docs/COMMUNITY-TESTING.md`, section 8, "The kit's tables"). Its results
have the layout above, with these differences:

- **`config`**:
  - `model` and `model_key` are `SL 2` and `sl2`, `SL 3` and `sl3`, or `SL 4` and `sl4`; `driver_host_name` is
    `Core Audio Driver (SL2Device.driver)` and so on; it has no `firmware_build_stamp` or `firmware_rane_last`;
  - `loopback_cable`, `true` when a maintainer's validation had the loopback cable in (`--leave-out`, "listening"), so
    a step that listens measured through it instead;
  - `serato_deck_numbering`: `two decks: no numbering to choose` (the SL 2) or `three decks: no numbering to choose`
    (the SL 3). On the SL 4 it is as on a four-channel mixer, and the channels are those of the tester's mixer it is
    cabled to.
- **`validation`**: the check of the box names it: `an SL 2, running its firmware, alone on USB`.
- **`records`**: `id` is as the box's own `docs/OPEN-QUESTIONS.md` gives it, such as the SL 2's `FX2-01`; `kind` can also
  be `s`, special: a setup a tester may not have; and `not-asked` also covers a special question no step asks.

## What is never in it

As `docs/COMMUNITY-TESTING.md`, section 6, says, and `make kittest` checks: no user or host name, no path
in the home folder (they become `~`), no serial number (the mixer's is only `RH.01.00` or `other`), no
unique ID, and no other device's name (only counts). The Sixty-Four handshake's challenges and answers are
kept, for a maintainer to check offline; no key is.
