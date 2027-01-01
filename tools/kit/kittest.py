# SPDX-License-Identifier: GPL-3.0-or-later
"""kittest.py: the test kit, checked with no mixer (make kittest; run with python3 -I).

1. The kit's question table is docs/OPEN-QUESTIONS.md's: the same IDs in the same order, each classed the
   same; every auto and guided question has a step that answers it, and every unsafe and none one a reason
   and no step. So a question added to the document and not to the kit fails here. Every label of the panel
   data (tools/sim/simdata.json) that no drawing shows ("?") names a PANEL question of the document, which a
   step asks; and each model's run asks the tester to read each of its own (panel.<id>).
2. sixtykit --self-test: its safety gate. And no flasher runs (AGENTS.md, "Safety first"): in the kit's sources
   (tools/kit/*.m, *.h),
   sixtyflash is named only on the installed-payload presence list's line, in that list; the diagnostic names
   no flasher at all (neither sixtyflash nor $FLASHER), and globs the installed tools ("$TOOLS/$SLUG"*) only in its
   presence loop, whose next line only tests that each exists; programs start only in kit_run_program, which
   records each; sixtydump runs only with read-only arguments (--save-table only to a temp dir). The check is
   first run on broken copies of the sources, and on crafted records, and must fail on each.
3. sixtykit --simulate, for each model, non-interactively, with scripted answers (one guided step skipped):
   - it finishes and writes rane-sixty-results-<model>-<date>.zip;
   - results.json matches tools/kit/results.schema.json, and its file list is the zip's;
   - results.json has run_seconds and at_box_seconds, and summary.txt's Time line gives them;
   - results.json has at_box_prompt_seconds and at_box_wait_seconds (the first prompt for the tester, and the wait
     from it to the first change they make, where the time at the mixer starts), and the three fit in the run;
   - the diagnostic in the results ends with its "== Run time", as sixtydiag's report does;
   - every question has a record: unsafe and none ones "not-asked" with their reason, the rest asked
     unless they don't apply to the model; the scripted skip recorded as skipped; nothing failed; every
     record's evidence is in the zip;
   - the driver's host (SYS-09): the config names it, and the survival checks (the mid-stream replug, the
     model swap) watch its pid and coreaudiod's;
   - LAT-02 gives how often input was late, lost or damaged during the glitch test, from the driver's status;
   - USB-06 gives macOS's counts for the USB ports to the mixer at the start and the end, and no disconnect but
     those the steps asked for;
   - nothing private: no home path, user name, host name, the Mac's serial, the simulated mixer's own
     serial or the MIDI device's unique ID;
   - every program it started (captures/programs.txt, recorded before each started) is there, the zip last, and
     none is or names a flasher (AGENTS.md, "Safety first");
   - everything the kit sent (captures/sent.txt) is, by this file's own reading, what the kit may send:
     the queries 0x01, 0x0a, 0x13, 0x45 alone, and the model's init_midi_string, its messages, the halves
     of F0 17 04 F7, and on the Sixty-Four the handshake request's format.
   - every prompt is in the shared format (docs/TEST-DESIGN.md, goals 5 and 6; docs/LOCALISATION.md): each line
     starting ">>>" leads with the instruction (PROMPT_RE: nothing in brackets before it) and is followed by
     its untranslated line, "    (waits up to <n> s for the change; <key>)" or "    (waits for your answer; <key>)"
     (WAITS_RE); and every wait is 300 s or more.
   - what the tester reads (every prompt, and every line of sixtykit --plan) names no channel or control by one of
     Serato's endpoint names ("Deck 1 Out", "PGM 1 In", "Record In", "USB Insert", "Aux Out"), nor by a Serato
     deck number ("Deck 3"): those name the Mac's channels, not the mixer's (docs/SIXTY-AUDIO-ENGINE.md,
     "Channel names are Serato's"), and a channel is named by its place and its printed labels.
   - every control it names comes from the panel data (tools/sim/simdata.json; docs/TEST-DESIGN.md, goal 5): each quoted
     label ('DECK 1', 'SOURCE', the '1' after the USB symbol) is one the model's panel data prints; a word in
     capitals outside quotes is one of the few that aren't labels (USB, MIDI, BPM...); a label no drawing shows
     comes asked, "(labelled 'FLEXFX MIX LEVEL'?)"; no placeholder is left unfilled; and none of this project's
     own names for controls is used ("gain", "clip", "input selector", "record source selector", "FX on",
     "monitors", "master", in English or Spanish).
   - the prompt and phase checks, each first seen to fail on 9 broken copies of the Sixty-Eight run's output
     (a bracket block before the instruction, no second line, a translated or run-together one, a short wait,
     the plan or a gate in the run, the gate wait missing or misplaced);
   - the phases (docs/TEST-DESIGN.md, goal 2): no plan and no gate in the run (the plan is sixtykit --plan's,
     for maintainers); the phases run in order (start, auto, mac, mixer, phys, finish); no automatic step
     runs after the first guided one except those the plan names (the loopback's measurements after its
     set-up, the whole run's analysis), and no automatic step prompts; every step after the automatic checks
     is in the plan; the first prompt of each guided group that watches for a change waits the gate wait
     (900 s), and no other prompt waits longer than the plan says for its step.
   - 80 columns (check_columns, run_kit; docs/LOCALISATION.md): no line of any run here is over the width of a new Terminal
     window, but for a path alone on its line; and for every model, in English and Spanish, neither is one of the plan, of a
     whole run, of one with no driver device, or of one with no mixer.
   - the language: sixtykit speaks Spanish only when UI_LANG is es (what the download's Español/Pruebas.command
     sets), English otherwise; and the time the download's texts give for the kit ("about 18 min on a
     Sixty-Four", and nothing beside it on the other models, in both halves of README.md, Test-Kit.command
     and Diagnostic-Capture.command), is the Sixty-Four's plan total, guided and automatic, which is #8's run;
     every other model's plan names the steps no run has timed.
   - FMT-03, from the driver's log over the run's capture streams: answered, 0 non-finite samples (the
     simulation logs no "capture: assumption broken" line), and its evidence says there was none.
   Then a run whose simulated driver logs that line at the first stream's stop (sim.nonfinite: 3): FMT-03 is
   answered with 3 non-finite samples in one stream, the samples it captured, and the line in the record and its
   evidence.
   Then two Sixty-Four runs that HS-05's is_the_answer and PORT-01's location_differs_from_A must tell apart: the
   handshake's answer first and a USB location per jack, true and true; the state dump's BPM sysex first
   (sim.bpm_sysex: on) and one location for both (sim.usb_location: same), false and false.
   Then the changeover between two DJs (phys.changeover, SERATO-08), which needs a second Mac (sim.second_mac): with one,
   a Sixty-Two's and a Sixty-Four's run ask every question in order, record each answer, the knob's message and that
   no control of the other Mac's channel came here, and keep none of the mixer's other MIDI; a "no", and a control
   that does come, are in the record, the first failing the check; an x in the middle leaves the answers so far and still puts
   everything back; with no second Mac, one prompt and no more; and why it wasn't run or was cut short, a "no" about the
   first Mac's track told from no answer about it.
   Which model it is, where the product ID leaves two (check_which_model): a Sixty-Two whose tester doesn't say whether it
   is a Z is recorded as a Sixty-Two with the Z not known, in the drafted tag too, and the run asks what a Sixty-Two's does.
   The mixer's BPM against Serato's (check_bpm, SERATO-07): what each model is asked to get it to follow, and that only a
   match answers it, not the mixer's own 120.00, a mixer left on its manual BPM, or a track too near 120.
   Answers put right, and what isn't an answer (check_corrections): an output pair asked again before the step ends (CH-01),
   the USB insert with no answer and no signal (CH-05), a hub whose link stays at high speed (USB-05), and the input counts
   before an unplug from a stream apart from what the unplug made (SYS-05).
   What a run left out (check_left_out): named at its end, and done alone by the next, if the tester wants, in a zip of its own.
   Where the tester heard of the project (check_heard): asked once, and never a test; an answer with quotes, accents and control
   characters is in results.json and on one line of the summary without them, and a skip leaves nothing.
   In the SL 4's run (check_box_answers): its Serato step and its changeover with no answer, one the kit can't read and
   a "no": only a "no" is recorded as one, and with no answer to any question the step is skipped.
   Then the paths that test less, each leaving one file to attach: a run whose driver never has a device for the
   mixer (sim.driver_device: never) runs only the steps that need no driver, asks nothing else, and writes its zip
   with the diagnostic and the driver's log, the driver's device the one failed check; a mixer connected only at the
   kit's first prompt (sim.usb: late) gives a run as usual; a run after another app's stream through the mixer
   (sim.earlier_stream_s: the driver keeps its frame counts, and counts the kit's first stream from 0, as in #8)
   answers START-01 with no failed check; with no mixer ever, the kit saves the diagnostic instead
   and names it; a safety stop (the mixer not plugged back in) writes the zip with the diagnostic, says how to carry
   on, and a second session finishes the run without the stop.
   Then a run where nobody comes to the physical steps (the group's first prompt, phys.idle.unplug, sees no
   change within its 900 s): those steps and every guided one after are skipped, not failed, with the reason
   "nobody at the mixer"; the mixer's group before them runs; the whole run's analysis still runs and the zip
   is written.
4. tools/kit/ingest.py on a simulated zip: it refuses it without --allow-simulated, and with it shows every
   question in the document's order, drafts the [measured] tag and names each "Used in", changes no file,
   and refuses a results.json that breaks the schema.
   Then a run standing in for a debug driver's simulated mixer (sixtykit --simulate sixty-eight
   --driver-simulator, as the kit sees sixtysim's): its zip is named SIMULATED; results.json says simulated and
   names the simulator in its config; every record's notes start SIMULATED; every other file's name starts
   SIMULATED- and its header says so (a text file's first line, a JSON file's first key, a WAV file's comment);
   and ingest refuses it, naming the simulator. And a run standing in for a replay in that simulator
   (--driver-replay, as the kit sees sixtysim replay's): the same, stamped SIMULATED REPLAY and SIMULATED-REPLAY-,
   and ingest refuses it even with --allow-simulated.
   Then the run-through's answer limit (SIXTYKIT_ASK_WAIT, tools/runthrough.sh): against the driver's simulator,
   with nobody typing at start.quit and the terminal left open, the prompt's limit runs out, the kit says so
   after the prompt in its usual format, and the run finishes; without the driver's simulator the same prompt
   still waits for the person.
5. The diagnostic (tools/kit/sixtydiag.sh), run whole for each model in a copy of the download's folder, with
   stand-ins for the USB registry, the system log, the processes, Serato DJ Pro's copies, sixtypanel, sixtydump
   and the kit beside it: it writes one file and says to drag it into the issue; the report has every section,
   the firmware first (the mode, and the version 0x01 gave); the mixer's serial, not the one every mixer has, is
   "other"; the home path, user and host names planted in the driver's log are scrubbed; and the driver's host is
   found from log lines in the system log's own format, its process named as macOS 27.2.1 names it
   ("com.apple.audio.Core-Audio-Driver-Service.helper[pid:tid]", #8), and its events listed. Its Serato helpers
   are tools/validate.sh's, word for word (both are shared bodies). And its USB path, from canned registry planes:
   through a hub on a current macOS, and on macOS 12 to 15, whose plane has the legacy classes (the mixer an
   AppleUSBDevice, the controller named by its root hub).
In each model's run, the config records the firmware: its version and build stamp, its mode (running firmware,
from bcdDevice) and Rane's last for the model (plugin/SixtyModels.h).
Nothing here opens a device: the simulations stand in for the mixer, the driver, CoreAudio and CoreMIDI.
Prints PASS or FAIL for each check and exits 1 if any failed.
"""
import contextlib
import datetime
import importlib.util
import io
import json
import os
import pathlib
import re
import shutil
import socket
import signal
import subprocess
import sys
import tempfile
import unicodedata
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
KIT = ROOT / "sixtykit"
MODELS = ["sixty-one", "sixty-two", "sixty-two-z", "sixty-four", "sixty-eight"]
# Each model's title, as plugin/SixtyModels.h and the kit print it.
MODEL_TITLE = {"sixty-one": "Sixty-One", "sixty-two": "Sixty-Two", "sixty-two-z": "Sixty-Two Z", "sixty-four": "Sixty-Four",
               "sixty-eight": "Sixty-Eight"}
FAILS = []
# The shared prompt format: the instruction first, then, untranslated, what it waits for and its key.
PROMPT_RE = re.compile(r"^>>> [^\[\s].*\S$")
WAITS_RE = re.compile(r"^    \((?:waits up to (\d+) s for the change|waits for your answer); ([a-z0-9._-]+)\)$")
GATE_WAIT = 900


def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / "tools" / "kit" / f"{name}.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def check(ok, what):
    print(("PASS: " if ok else "FAIL: ") + what)
    if not ok:
        FAILS.append(what)
    return ok


# The kit's lines over 80 columns, and how many runs and lines were looked at (run_kit).
COLUMNS = 80
WIDE, READ = [], {"runs": 0, "lines": 0}


def too_wide(out):
    """The lines of a run's output over 80 columns, a new Terminal window's width, but for one that is a single word, as a
    path is never cut; a space at the end doesn't show. An accented letter is one column."""
    return [line for line in out.split("\n")
            if len(unicodedata.normalize("NFC", line).rstrip(" ")) > COLUMNS and " " in line.strip(" ")]


def whole_lines(out):
    """A run's output with each line the kit broke at 80 columns put together again: it ends with a space, and no other
    line does (tools/kit/kit.h, kit_print)."""
    return re.sub(r" \n *", " ", out)


def run_kit(args, **kw):
    """subprocess.run for a run of the kit: its lines checked against 80 columns, and then, in what it returns, whole."""
    r = subprocess.run(args, **kw)
    if isinstance(r.stdout, str):
        READ["runs"] += 1
        READ["lines"] += r.stdout.count("\n")
        WIDE.extend(too_wide(r.stdout))
        r.stdout = whole_lines(r.stdout)
    return r


def check_columns():
    """Everything the kit prints fits 80 columns, for every mixer, in English and Spanish: the plan, a whole run, a run whose
    driver has no device for the mixer, and one with no mixer, which saves the diagnostic instead; and every run above. The
    check first finds a long line, and not a long path alone on one."""
    stand_in = "    PASS  " + "word " * 20 + "\n  /" + "a" * 90 + "\n" + "á" * 79 + " a\n" + "a" * 80 + " \n"
    check(len(too_wide(stand_in)) == 2, "the 80-column check finds the 2 long lines of its stand-in")
    short = []
    prompt_lines = lambda out: [line for line in out.split("\n") if line.startswith(">>> ")]
    for model in MODELS:
        for lang in ("en", "es"):
            env = dict(os.environ, UI_LANG=lang)
            run_kit([str(KIT), "--plan", model], capture_output=True, text=True, check=True, env=env)
            for answers in ({}, {"sim.driver_device": "never"}, {"sim.usb": "late", "start.plug": "nobody"}):
                with tempfile.TemporaryDirectory() as tmp:
                    r = run_sim(model, answers, tmp, env=env)
                    if not prompt_lines(r.stdout):
                        short.append(f"{model} {lang} {answers}")
    check(not WIDE and not short, f"every line the kit prints fits 80 columns, in every mixer's runs, in English and Spanish "
          f"({READ['lines']} lines of {READ['runs']} runs)" + (f" (not: {WIDE[:3]})" if WIDE else "") + (f" (cut short: {short[:3]})" if short else ""))


def doc_questions():
    """docs/OPEN-QUESTIONS.md's rows, in order: (id, kind letter), the kind the answer column's first word."""
    rows, col = [], None
    for line in (ROOT / "docs" / "OPEN-QUESTIONS.md").read_text().splitlines():
        cells = [c.strip() for c in line.strip().strip("|").split("|")] if line.startswith("|") else None
        if not cells:
            col = None
            continue
        if cells[0] == "ID":
            col = cells.index("How a tester's run answers it")
            continue
        if col is not None and re.fullmatch(r"[A-Z]+-\d\d", cells[0]):
            kind = re.match(r"\w*", cells[col]).group(0)
            rows.append((cells[0], {"auto": "a", "guided": "g", "unsafe": "u", "none": "n"}.get(kind, "?")))
    return rows


def panel_unconfirmed():
    """Each model's labels no drawing shows, from tools/sim/simdata.json's panel: {model: {id: [question IDs]}}, a
    {n} id once per channel."""
    panel = json.loads((ROOT / "tools" / "sim" / "simdata.json").read_text())["panel"]["models"]
    out = {}
    for model, md in panel.items():
        nch = 4 if model in ("sixty-four", "sixty-eight") else 2
        for lid, e in md["labels"].items():
            labels = e.get("label")
            for n in range(1, nch + 1) if "{n}" in lid else [0]:
                lab = labels[n - 1] if isinstance(labels, list) else labels
                if lab == "?":
                    out.setdefault(model, {})[lid.replace("{n}", str(n))] = e.get("ids", [])
    return out


def init_strings():
    """Each model's init_midi_string, read from plugin/SixtyModels.h."""
    src = (ROOT / "plugin" / "SixtyModels.h").read_text()
    arrays = {m.group(1): bytes(int(x, 16) for x in re.findall(r"0x([0-9A-Fa-f]{2})", m.group(2)))
              for m in re.finditer(r"kSixtyInitMidi(\w+)\[\]\s*=\s*\{([^}]*)\}", src)}
    return {"sixty-one": arrays["61"], "sixty-two": arrays["62_68"], "sixty-two-z": arrays["62_68"],
            "sixty-four": arrays["64"], "sixty-eight": arrays["62_68"]}


def messages(b):
    out, i = [], 0
    while i < len(b):
        n = b.index(0xF7, i) + 1 - i if b[i] == 0xF0 else (2 if b[i] & 0xF0 in (0xC0, 0xD0) else 3)
        out.append(b[i:i + n])
        i += n
    return out


def midi_allowed(b, model, init):
    if b == init or b in messages(init) or b in (bytes([0xF0, 0x17]), bytes([0x04, 0xF7])):
        return True
    return (model == "sixty-four" and len(b) == 26 and b[:8] == bytes([0xF0, 0x00, 0x20, 0x7F, 0x01, 0x02, 0x01, 0x01])
            and b[8] <= 0x7F and all(x <= 0x0F for x in b[9:25]) and b[25] == 0xF7)


def private_strings():
    """What must never be in a result: the home folder, the user and host names, the Mac's serial."""
    home = os.path.expanduser("~")
    names = {os.environ.get("USER", ""), os.path.basename(home), socket.gethostname(), socket.gethostname().split(".")[0]}
    for args in (["scutil", "--get", "ComputerName"], ["scutil", "--get", "LocalHostName"]):
        try:
            names.add(subprocess.run(args, capture_output=True, text=True).stdout.strip())
        except OSError:
            pass
    serials = set()
    try:
        out = subprocess.run(["ioreg", "-rd1", "-c", "IOPlatformExpertDevice"], capture_output=True, text=True).stdout
        serials.update(re.findall(r'"IOPlatform(?:SerialNumber|UUID)" = "([^"]+)"', out))
    except OSError:
        pass
    return home, {n for n in names if len(n) >= 3}, serials


def check_prompts(tag, out):
    """Every prompt in a run's output in the shared format, its second line after it, and no wait for a person under
    300 s. Returns the prompts, as (line number, key, wait or None)."""
    lines = out.splitlines()
    prompts, bad, nowaits, short, noskip = [], [], [], [], []
    for i, line in enumerate(lines):
        if not line.startswith(">>>"):
            continue
        if not PROMPT_RE.match(line):
            bad.append(line)
            continue
        w = WAITS_RE.match(lines[i + 1]) if i + 1 < len(lines) else None
        if not w:
            nowaits.append(line[:60])
            continue
        wait = int(w.group(1)) if w.group(1) else None
        prompts.append((i, w.group(2), wait))
        if wait is not None and wait < 300:
            short.append(f"{w.group(2)} {wait} s")
        if wait is not None and not line.endswith(("[x and Return to skip]", "[x y Retorno para saltarlo]")):
            noskip.append(w.group(2))
    check(prompts and not bad, f"{tag} every prompt leads with its instruction ({len(prompts)} prompts)" + (f" (not: {bad[:2]})" if bad else ""))
    check(not nowaits, f"{tag} every prompt is followed by its untranslated wait and key" + (f" (not: {nowaits[:3]})" if nowaits else ""))
    check(not short, f"{tag} every prompt waits 300 s or more, or for an answer" + (f" (not: {short[:3]})" if short else ""))
    check(not noskip, f"{tag} every wait for a change ends its instruction with the keys that skip it" + (f" (not: {noskip[:3]})" if noskip else ""))
    return prompts


RESULT_RE = re.compile(r"^    (PASS|FAIL|SKIP|DONE)  \S")


def check_results(tag, out):
    """Every step a run prints ends with its result line (docs/TEST-DESIGN.md, goal 8): each "-- [key]" or "-- <n> steps"
    block has one, and nothing but blank lines follows its last. The run's closing lines ("Done.", "Done: SIMULATED", "Done, without
    the driver" or "Stopped early") end the last block."""
    blocks, cur = [], None
    for line in out.splitlines():
        if line.startswith("=== ") or re.match(r"^(Done|Terminado)[.:,]|^(Stopped early|Detenido antes de tiempo):", line):
            cur = None
            continue
        # The optional question between two steps (check_heard) is part of neither.
        if line.startswith((">>> Optional: where did you hear", ">>> Opcional: ¿dónde oíste")):
            cur = None
            continue
        if line.startswith("-- "):
            cur = (line, [])
            blocks.append(cur)
            continue
        if cur is not None and line.strip():
            cur[1].append(line)
    bad = [h[:50] for h, body in blocks if not body or not RESULT_RE.match(body[-1])]
    check(blocks and not bad, f"{tag} every step ends with its result line ({len(blocks)} steps)" + (f" (not: {bad[:3]})" if bad else ""))


def prompt_key(lines, i):
    """The key of the prompt at line i, from its second line."""
    w = WAITS_RE.match(lines[i + 1]) if i + 1 < len(lines) else None
    return w.group(2) if w else None


# Serato's endpoint names, and a Serato deck number in its mixed case: names of the Mac's channels, never the
# mixer's (the mixer prints its labels in capitals: DECK 1, PGM 1).
ENDPOINT_RE = re.compile(r"\b(Deck [1-4]( (In|Out))?|PGM [1-4] (In|Out)|Record In|USB Insert|Aux Out|Insert (In|Out))\b")


def tester_texts(out):
    """What the tester reads of a run (each prompt's instruction) and of sixtykit --plan (each line), as (where, text)."""
    lines, texts, in_plan = out.splitlines(), [], False
    for i, line in enumerate(lines):
        if line.startswith("== [plan]"):
            in_plan = not line.startswith("== [plan] end")
            continue
        m = PLAN_RE.match(line) if in_plan else None
        if m:
            texts.append((line.split()[1], line[m.end() - 1:]))
        if line.startswith(">>>"):
            texts.append((prompt_key(lines, i) or line[:30], line[4:]))
    return texts


def check_names(tag, out):
    """No endpoint name or Serato deck number names a channel or control in what the tester reads."""
    bad = [f"{w}: {m.group(0)}" for w, t in tester_texts(out) for m in [ENDPOINT_RE.search(t)] if m]
    check(not bad, f"{tag} no prompt or plan line names a channel by an endpoint name or a Serato deck number"
          + (f" (not: {bad[:3]})" if bad else ""))


# A quoted label: an opening quote not after a letter (so not an apostrophe: "Mac's"), to the next quote not before one.
QUOTED_RE = re.compile(r"(?<![A-Za-z])'([^']+?)'(?![A-Za-z])")
# Words in capitals a prompt may use outside quotes: none of them a label.
CAPS_OK = {"USB", "MIDI", "BPM", "DJ", "CD", "SL", "DVS"}
# This project's own names for controls, which no Sixty prints (English and Spanish).
OWN_NAMES_RE = re.compile(r"\b(gain|trim|clip|input selector|record source selector|FX on|monitors?|master|ganancia|piloto de clip|"
                          r"selector de entrada|selector de fuente de grabación|monitores)\b", re.I)


def panel_texts(model):
    """What the model's panel data prints: every label, position, heading and neighbour, as quoted in a prompt (the USB
    symbol's text alone: '1' of "<USB> 1"); and the names the manuals give labels no drawing shows."""
    panel = json.loads((ROOT / "tools" / "sim" / "simdata.json").read_text())["panel"]["models"]
    md = panel["sixty-two" if model == "sixty-two-z" else model]
    printed, guesses = set(), set()

    def add(v):
        for x in v if isinstance(v, list) else [v]:
            if isinstance(x, list):
                add(x)
            elif isinstance(x, str) and x not in ("", "?"):
                printed.add(x[len("<USB> "):] if x.startswith("<USB> ") else x)
    for e in md["labels"].values():
        for k in ("label", "positions", "analogue", "by", "under", "section"):
            add(e.get(k, []))
        if e.get("guess"):
            guesses.add(e["guess"])
        for u in e.get("usb", []):
            add([x[0] for x in u] if u and isinstance(u[0], list) else u[0])
    return printed, guesses - printed


def check_labels(tag, model, out):
    """Every control the tester reads of comes from the panel data, as the docstring says."""
    printed, unconfirmed = panel_texts(model)
    unknown, caps, asked, own, left = [], [], [], [], []
    for where, text in tester_texts(out):
        for m in QUOTED_RE.finditer(text):
            q = m.group(1)
            if q in unconfirmed and not text[m.end():].startswith("?"):
                asked.append(f"{where}: '{q}'")
            elif q not in printed and q not in unconfirmed:
                unknown.append(f"{where}: '{q}'")
        bare = QUOTED_RE.sub(" ", re.sub(r'"[^"]*"', " ", text))
        caps += [f"{where}: {w}" for w in re.findall(r"\b[A-Z]{2,}\b", bare) if w not in CAPS_OK]
        own += [f"{where}: {m.group(0)}" for m in [OWN_NAMES_RE.search(bare)] if m]
        if "{" in text or "}" in text:
            left.append(where)
    check(not unknown, f"{tag} every label a prompt or plan line quotes is in the model's panel data" + (f" (not: {unknown[:3]})" if unknown else ""))
    check(not caps, f"{tag} no label outside quotes (every word in capitals is quoted, or one of {sorted(CAPS_OK)})" + (f" (not: {caps[:3]})" if caps else ""))
    check(not asked, f"{tag} a label no drawing shows always comes asked, (labelled '...'?)" + (f" (not: {asked[:3]})" if asked else ""))
    check(not own, f"{tag} none of this project's own names for a control (gain, clip, input selector, FX on, monitors...)" + (f" (not: {own[:3]})" if own else ""))
    check(not left, f"{tag} every placeholder filled" + (f" (not: {left[:3]})" if left else ""))


PHASES = ["start", "auto", "mac", "mixer", "phys", "finish"]
PLAN_RE = re.compile(r"^\s+- ([a-z0-9._-]+)\s+~(?:\d+ (?:s|min)|untimed|sin medir)\s+(wait=(?:(\d+)s|none)|auto)\s+\S")


def parse_plan(plan_out):
    """sixtykit --plan's output: {key: (phase, kind, wait)}: kind "guided" or "auto", wait in seconds or None."""
    plan, phase = {}, None
    for line in plan_out.splitlines():
        m = re.match(r"^\s+\[(\w+)\]", line)
        if m:
            phase = m.group(1)
        m = PLAN_RE.match(line)
        if m:
            plan[m.group(1)] = (phase, "auto" if m.group(2) == "auto" else "guided", int(m.group(3)) if m.group(3) else None)
    return plan


def parse_run(out):
    """A run's output: the steps as run, in order: [(key, phase, [(key, wait or None) of its prompts])], the prompts
    outside any step, and the phase banners. A step's prompts are the ones between its "-- [key]" line and the next
    step or phase; the optional question before the last step (check_heard) is outside any."""
    lines = out.splitlines()
    steps, loose, banners, cur = [], [], [], None
    for i, line in enumerate(lines):
        m = re.match(r"^=== \[(\w+)\]", line)
        if m:
            banners.append((m.group(1), line))
            cur = None
            continue
        m = re.match(r"^-- \[([a-z0-9._-]+)\]", line)
        if m:
            cur = (m.group(1), banners[-1][0] if banners else None, [])
            steps.append(cur)
            continue
        if line.startswith(">>>") and i + 1 < len(lines) and WAITS_RE.match(lines[i + 1]):
            w = WAITS_RE.match(lines[i + 1])
            p = (w.group(2), int(w.group(1)) if w.group(1) else None)
            (cur[2] if cur is not None and p[0] != "end.heard" else loose).append(p)
    return steps, loose, banners


def check_phases(tag, out, plan_out, gated=True):
    """The run's phases and steps against its plan. gated: the run has a guided group whose first prompt watches for a
    change (an SL 2's or SL 3's run has none: every prompt of theirs is a typed answer)."""
    plan = parse_plan(plan_out)
    steps, loose, banners = parse_run(out)
    check(plan and "== [plan]" not in out and not any(k.endswith(".gate") for k, _ in loose + [p for _, _, pr in steps for p in pr]),
          f"{tag} no plan and no gate in the run (sixtykit --plan has {len(plan)} steps)")
    order = [b for b, _ in banners]
    check(order == [p for p in PHASES if p in order] and len(set(order)) == len(order), f"{tag} the phases run in order ({', '.join(order)})")
    auto = [line for b, line in banners if b == "auto"]
    check(auto and re.search(r"\(\S+ \d+ (?:min|s)\)$", auto[0]), f"{tag} the automatic checks say how long they take: {auto[0][len('=== [auto] '):] if auto else '-'}")
    first_guided = next((i for i, (k, ph, _) in enumerate(steps) if plan.get(k, (None, None))[1] == "guided" and ph != "start"), None)
    late = [k for k, ph, _ in steps[first_guided:] if k not in plan] if first_guided is not None else ["no guided step"]
    check(not late, f"{tag} no automatic step runs after the first guided one, except those the plan names"
          + (f" (not: {late[:4]})" if late else f" ({sum(1 for k, _, _ in steps[first_guided:] if plan[k][1] == 'auto')} named)"))
    prompting = [k for k, ph, pr in steps if pr and (k not in plan or plan[k][1] == "auto")]
    check(not prompting, f"{tag} no automatic step prompts" + (f" (not: {prompting[:4]})" if prompting else ""))
    misplaced = [k for k, ph, _ in steps if k in plan and plan[k][0] != ph]
    check(not misplaced, f"{tag} each step runs in the phase the plan gives it" + (f" (not: {misplaced[:4]})" if misplaced else ""))
    # Each guided group's first prompt is its gate: if it watches for a change, it waits the gate wait.
    gates, longer, seen = [], [], set()
    for k, ph, pr in steps:
        for pk, w in pr:
            first = ph in ("mac", "mixer", "phys") and ph not in seen
            seen.add(ph)
            if first and w is not None:
                gates.append(f"{pk} {w} s")
                if w != GATE_WAIT:
                    longer.append(f"{pk}: the {ph} group's first prompt waits {w} s, not {GATE_WAIT}")
            elif k in plan and w is not None and (plan[k][2] is None or w > plan[k][2]):
                longer.append(f"{k}: {pk} {w} s, plan {plan[k][2]}")
    check((gates or not gated) and not longer, f"{tag} each guided group's first prompt that watches for a change waits {GATE_WAIT} s ({', '.join(gates) or 'none watches'}), "
          "and no other waits longer than the plan says for its step" + (f" (not: {longer[:3]})" if longer else ""))
    return plan, steps


def check_format_mutations(run, plan):
    """The prompt and phase checks, each first seen to fail on a broken copy of a Sixty-Eight run's output."""
    def fails(text):
        before = len(FAILS)
        with contextlib.redirect_stdout(io.StringIO()):
            check_prompts("mutant:", text)
            check_phases("mutant:", text, plan)
        got = FAILS[before:]
        del FAILS[before:]
        return got
    quit_ = "Quit Serato DJ Pro and any other app using the mixer, then press Return. [Return when done; x and Return if you can't do this]"
    replug = "(waits up to 300 s for the change; phys.idle.replug)"
    broken = {
        "a bracket block before the instruction": run.replace(">>> " + quit_, ">>> [PROMPT start.quit wait=none] " + quit_, 1),
        "no second line": run.replace("\n    (waits for your answer; start.quit)", "", 1),
        "the second line translated": run.replace(replug, "(espera hasta 300 s el cambio; phys.idle.replug)", 1),
        "a wait under 300 s": run.replace(replug, "(waits up to 120 s for the change; phys.idle.replug)", 1),
        "the two lines run together": run.replace(quit_ + "\n    (waits", quit_ + "    (waits", 1),
        "the plan printed in the run": run.replace("=== [start]", "== [plan] The run\n== [plan] end\n=== [start]", 1),
        "a gate before a group": run.replace("=== [mixer]", "\n>>> Ready?\n    (waits up to 900 s for the change; mixer.gate)\n=== [mixer]", 1),
        "the physical group's first prompt not at the gate wait": run.replace("(waits up to 900 s for the change; phys.idle.unplug)",
                                                                           "(waits up to 300 s for the change; phys.idle.unplug)", 1),
        "a later prompt at the gate wait": run.replace(replug, "(waits up to 900 s for the change; phys.idle.replug)", 1),
    }
    missed = [what for what, text in broken.items() if text == run or not fails(text)]
    check(not missed and not fails(run), f"the prompt and phase checks fail on each of {len(broken)} broken copies of a run's output"
          + (f" (missed: {missed})" if missed else ""))


def check_zip(model, zpath, schema, init, private, skipped_keys):
    validate = load("kitschema").validate
    z = zipfile.ZipFile(zpath)
    top = zpath.stem
    names = z.namelist()
    res = json.loads(z.read(f"{top}/results.json"))
    tag = f"{model}:"
    errors = validate(res, schema)
    check(not errors, f"{tag} results.json matches the schema" + (f" ({'; '.join(errors[:5])})" if errors else ""))
    files = sorted(n[len(top) + 1:] for n in names if not n.endswith("/"))
    check(files == sorted(res["files"]), f"{tag} the results' file list is the zip's")
    check(not any("/." in n for n in names), f"{tag} the kit's own state file isn't in the zip")
    check(res["simulated"] is True and res["config"]["model_key"] == model, f"{tag} the results say simulated, for this model")
    # The run's times (tools/timings.sh reads them): the whole run, at least its steps' total, and the time from the first
    # step for the tester to the last, within it; the summary's Time line gives both.
    run, box = res.get("run_seconds"), res.get("at_box_seconds")
    total = sum(st["seconds"] for st in res["steps"])
    want = (f"Time: {run / 60:.1f} min in all; {box / 60:.1f} min of it with the {MODEL_TITLE[model]}."
            if run is not None and box is not None else None)
    summary = z.read(f"{top}/summary.txt").decode()
    diag = [n for n in names if n.endswith("diagnostic.txt") and "/captures/" not in n]
    check(diag and all(re.search(r"\n== Run time\n\d+\.\d\d s\n\n== end\n$", z.read(n).decode()) for n in diag),
          f"{tag} the diagnostic in the results ends with its run time, as sixtydiag's does ({', '.join(n[len(top) + 1:] for n in diag)})")
    check(want and 0 < box < run and run >= total - 0.05 * len(res["steps"]) and want in summary.splitlines(),
          f"{tag} results.json has run_seconds ({run}, the steps' total {total:.1f}) and at_box_seconds ({box}), and summary.txt's Time line says them")
    # The time at the mixer starts at the first change the tester makes, after the first prompt for them: the prompt's
    # time and the wait to that change are apart, and the three fit in the run.
    prompt, wait = res.get("at_box_prompt_seconds"), res.get("at_box_wait_seconds")
    check(prompt is not None and wait is not None and box is not None and 0 < prompt and 0 <= wait and prompt + wait + box <= run + 0.2,
          f"{tag} results.json has at_box_prompt_seconds ({prompt}) and at_box_wait_seconds ({wait}), and prompt + wait + at the mixer fit in the run")
    check(res["config"].get("serato_deck_numbering"), f"{tag} the tester's Serato deck numbering is in the config")
    last = {"sixty-one": "1.20", "sixty-two": "2.53", "sixty-two-z": "2.53", "sixty-four": "1.11", "sixty-eight": "1.40"}[model]
    check(res["config"].get("firmware_mode", "").startswith("running firmware") and res["config"].get("firmware_rane_last") == last
          and re.fullmatch(r"\d+\.\d\d", res["config"].get("firmware", "")) and re.fullmatch(r"[0-9a-f]{8}", res["config"].get("firmware_build_stamp", "")),
          f"{tag} the firmware in the config: version, build stamp, mode, and Rane's last for the model ({last})"
          + ("" if res["config"].get("firmware_mode", "").startswith("running firmware") else
             f" (config: {[res['config'].get(k) for k in ('firmware', 'firmware_build_stamp', 'firmware_mode', 'firmware_rane_last')]})"))
    # The driver's host (SYS-09): found at the start, by name, and watched by the survival checks.
    cfg, recs = res["config"], res["records"]
    check(cfg.get("driver_host") == "own" and cfg.get("driver_host_name") == "Core Audio Driver (SixtyDevice.driver)"
          and recs["SYS-09"]["status"] == "answered" and recs["SYS-09"]["value"]["host"]["host"] == "own",
          f"{tag} the driver's host is in the config and answers SYS-09 ({cfg.get('driver_host')}: {cfg.get('driver_host_name')})")
    # FMT-03 from the driver's log: no assumption line in the simulation, so 0 non-finite samples, answered.
    fmt = (recs["FMT-03"]["value"] or {}).get("driver_log") or {}
    check(recs["FMT-03"]["status"] == "answered" and fmt.get("nonfinite_samples") == 0 and fmt.get("lines") == []
          and fmt.get("streams", 0) >= fmt.get("streams_the_kit_started", 0) > 0 and fmt.get("samples_seen") is None
          and "No \"capture: assumption broken\" line" in z.read(f"{top}/captures/driver-log-capture.txt").decode(),
          f"{tag} FMT-03 answered from the driver's log: 0 non-finite samples in {fmt.get('streams')} streams, and the evidence says no line")
    # LAT-02 from the driver's status: how often input was late, lost or damaged during the 30 s glitch test, never in the simulation.
    drops = (recs["LAT-02"]["value"] or {}).get("dropouts") or {}
    check(drops.get("input_late") == 0 and drops.get("input_lost") == 0 and drops.get("input_damaged") == 0,
          f"{tag} LAT-02 gives how often input was late, lost or damaged during the glitch test, never ({drops})")
    # USB-06: macOS's counts for the USB ports, at the start and the end: here a connection more for each replug.
    ports = (recs["USB-06"]["value"] or {}).get("ports") or {}
    conns = [int(re.search(r"^port of mixer, .*: connections (\d+),", (ports.get(w) or [""])[0]).group(1)) if ports.get(w) else None for w in ("start", "end")]
    check(recs["USB-06"]["parts"].get("ports") == "answered" and None not in conns and conns[1] > conns[0] and ports.get("same") is False,
          f"{tag} USB-06 has the ports' counts at the start and the end, the replugs a connection more each ({conns})")
    # ... and the disconnects in the driver's log: all from replugs the steps asked for, so nothing is asked about.
    un = (recs["USB-06"]["value"] or {}).get("unplugged") or {}
    check(un.get("disconnects", 0) >= 2 and un["disconnects"] == un.get("expected") and "tester_unplugged_it" not in un,
          f"{tag} USB-06 has only the disconnects the steps asked for, and nobody is asked about them ({un})")
    # The mid-stream replug always runs in the simulation; the model swap only with a second model.
    watched = {q: recs[q]["value"][p] for q, p in (("SYS-05", "streaming"), ("SYS-06", "swap")) if (recs[q]["value"] or {}).get(p)}
    check("SYS-05" in watched and all(w.get("driver_host") == "own" and w.get("driver_host_survived") is True
                                      and w.get("coreaudiod_survived") is True for w in watched.values()),
          f"{tag} the survival checks watch the driver's host and coreaudiod ({', '.join(watched)})")
    # Every question: its record and status.
    recs = res["records"]
    ids = [q for q, _ in doc_questions()]
    check(set(ids) == set(recs), f"{tag} a record for every question in OPEN-QUESTIONS.md ({len(recs)})")
    bad = [q for q, k in doc_questions() if k in "un" and not (recs[q]["status"] == "not-asked" and len(recs[q]["notes"]) > len("not asked: "))]
    check(not bad, f"{tag} unsafe and none questions are not-asked, with their reason" + (f" (not: {bad})" if bad else ""))
    asked = [q for q, k in doc_questions() if k in "ag"]
    na = [q for q in asked if recs[q]["status"] == "not-asked" and "applies to" not in recs[q]["notes"]]
    check(not na, f"{tag} every auto and guided question that applies is asked" + (f" (not: {na})" if na else ""))
    failed = [q for q in recs if recs[q]["status"] == "failed"]
    check(not failed, f"{tag} nothing failed in the simulation" + (f" ({failed})" if failed else ""))
    for q in skipped_keys:
        if q in recs and "applies to" not in recs[q]["notes"]:
            check(recs[q]["status"] in ("skipped", "partial") and "skipped" in json.dumps(recs[q]),
                  f"{tag} the scripted skip shows in {q} ({recs[q]['status']})")
    missing = [e for r in recs.values() for e in r["evidence"] if f"{top}/{e}" not in names]
    check(not missing, f"{tag} every record's evidence is in the zip" + (f" (missing: {sorted(set(missing))[:5]})" if missing else ""))
    # Nothing private, in any text in the zip.
    home, users, serials = private
    text = "\n".join(z.read(n).decode("utf-8", "replace") for n in names if n.endswith((".txt", ".json")))
    leaks = [s for s in [home, "/Users/", "SIMULATED-SERIAL-0042", "-1234567"] if s in text]
    leaks += [u for u in users if re.search(r"(?<![A-Za-z0-9])" + re.escape(u) + r"(?![A-Za-z0-9])", text)]
    leaks += ["the Mac's serial or UUID" for s in serials if s in text]
    check(not leaks, f"{tag} nothing private in the results" + (f" (found {len(leaks)})" if leaks else ""))
    # The diagnostic, in the results, so an issue needs only the zip.
    check(any(re.fullmatch(re.escape(top) + r"/(SIMULATED-)?diagnostic\.txt", n) for n in names),
          f"{tag} the diagnostic is in the results")
    # Everything sent, read again here.
    sent = z.read(f"{top}/captures/sent.txt").decode().splitlines()
    wrong = []
    n = 0
    for line in sent:
        if line.startswith("#"):
            continue
        f = line.split()
        if len(f) < 3:
            continue
        n += 1
        via, b = f[1], bytes(int(x, 16) for x in f[2:])
        if via == "sixh" and b[0] in (0x01, 0x0A, 0x13, 0x45) and len(b) == 1:
            continue
        if via == "sixh" and b[0] == 0x41 and b[5:6] and len(b) == 6 + b[5] and midi_allowed(b[6:], model, init):
            continue
        if via == "coremidi" and midi_allowed(b, model, init):
            continue
        wrong.append(line)
    check(n > 0 and not wrong, f"{tag} the kit sent only what it may ({n} sends)" + (f"; not: {wrong[:3]}" if wrong else ""))
    check_programs(tag, z, top)
    return res


# AGENTS.md, "Safety first", for what testers run: no flasher, in any form, not even its read-only --check. The kit and
# the diagnostic never run sixtyflash, and run sixtydump only on its read-only paths.
# The only lines of theirs that may name sixtyflash: the installed-payload presence lists, which test that each
# file exists, each with the line that shows it is one (the function it is in, or the loop body after it).
FLASH_PRESENCE = {
    "tools/kit/backend_real.m": ('@"/usr/local/bin/sixtypanel", @"/usr/local/bin/sixtydump", @"/usr/local/bin/sixtyflash",',
                                 "static NSArray *kit_payload_paths(void) {", "before"),
}
# The diagnostic names no flasher: it lists the installed tools by a glob of them all ("$TOOLS/$SLUG"*), which takes in
# a sixtyflash installed from the source. A glob run would run sixtyflash unseen, so the glob may stand only in the
# presence loop, followed by its existence test; and the flasher's name from tools/device.sh, $FLASHER, not at all.
DIAG = "tools/kit/sixtydiag.sh"
DIAG_GLOB_RE = re.compile(r'\$\{?TOOLS\}?/\$\{?SLUG\}?"?\*')
DIAG_PRESENCE = ('for p in "${OURS[@]}" "$TOOLS/$SLUG"*; do', "[ -e \"$p\" ] && printf '  present: %s\\n' \"$p\"")
# How the payload paths are used: only to test that each exists.
PAYLOAD_USE = "for (NSString *p in kit_payload_paths()) paths[p] = @([fm fileExistsAtPath:p]);"
# The kit starts programs in one place only, kit_run_program, which records each.
LAUNCH_RE = re.compile(r"\[NSTask (?:new|alloc|launchedTask)|posix_spawn|\bsystem\(|\bpopen\(|\bexec[lv]p?e?\(|\bfork\(")
LAUNCH_OK = ("tools/kit/kit.m", "NSTask *t = [NSTask new];")   # in kit_launch, which kit_run_program and kit_start_program share
# sixtydump's options: those that only read, and --save-table, which writes the table to a file (only to a temp dir).
DUMP_READ = {"--help", "-h", "--image"}
TEMP_RE = re.compile(r"""^["']?(\$\{?TMPDIR|/tmp/|/private/tmp/|\$\(mktemp|\$tmp\b|\$TMP\b)""")


def flasher_sources():
    """The kit's sources and the diagnostic, as {path: text}."""
    files = sorted((ROOT / "tools" / "kit").glob("*.[mh]")) + [ROOT / DIAG]
    return {str(f.relative_to(ROOT)): f.read_text() for f in files}


def dump_args_problems(where, args):
    """sixtydump's arguments, as tokens: only read-only options, and --save-table only to a temp dir."""
    bad, i = [], 0
    while i < len(args):
        a = args[i]
        if a == "--save-table":
            if i + 1 >= len(args) or not TEMP_RE.match(args[i + 1]):
                bad.append(f"{where}: sixtydump --save-table to a path outside a temp dir")
            i += 2
            continue
        if a == "--image":
            i += 2
            continue
        if a.startswith("-") and a not in DUMP_READ:
            bad.append(f"{where}: sixtydump {a}, not a read-only option")
        i += 1
    return bad


def flasher_static(sources):
    """Problems with what the sources run, against "no flasher runs" (the comment above FLASH_PRESENCE)."""
    bad = []
    for path, text in sources.items():
        lines = text.splitlines()
        sh = path.endswith(".sh")
        for n, line in enumerate(lines):
            where, code = f"{path}:{n + 1}", line.strip()
            # The diagnostic: its glob of the installed tools only in its presence loop, tested and not run; no $FLASHER.
            if path == DIAG and DIAG_GLOB_RE.search(line):
                if code != DIAG_PRESENCE[0]:
                    bad.append(f"{where}: globs the installed tools outside the presence loop")
                elif n + 1 >= len(lines) or lines[n + 1].strip() != DIAG_PRESENCE[1]:
                    bad.append(f"{where}: the presence loop isn't followed by its existence test")
            if path == DIAG and re.search(r"\$\{?FLASHER\b", line):
                bad.append(f"{where}: names the flasher, $FLASHER")
            # sixtyflash: only on its presence-list line, in its presence list.
            if re.search(r"sixtyflash", line, re.I):
                allowed = FLASH_PRESENCE.get(path)
                if not allowed or code != allowed[0]:
                    bad.append(f"{where}: names sixtyflash outside the installed-payload presence list")
                elif allowed[2] == "after" and (n + 1 >= len(lines) or lines[n + 1].strip() != allowed[1]):
                    bad.append(f"{where}: the presence list isn't followed by its existence test")
                elif allowed[2] == "before" and next((x.strip() for x in reversed(lines[:n]) if x.startswith("static ")), None) != allowed[1]:
                    bad.append(f"{where}: the presence list isn't in {allowed[1]}")
            # Programs start only in kit_run_program.
            if not sh and LAUNCH_RE.search(line) and (path, code) != LAUNCH_OK:
                bad.append(f"{where}: starts a program outside kit_run_program")
            if not sh and "kit_payload_paths()" in line and code != PAYLOAD_USE:
                bad.append(f"{where}: uses the payload paths for something other than testing they exist")
            # sixtydump: run with read-only arguments only.
            if "sixtydump" not in line or (FLASH_PRESENCE.get(path) or ("",))[0] == code:
                continue
            if sh:
                if code.startswith("#"):
                    continue
                for m in re.finditer(r"""["']?[$\w{}./-]*/sixtydump["']?(?!["']? \])""", line):
                    rest = re.split(r"\s*(?:[;|&)]|\bthen\b|\bfi\b|\belse\b)", line[m.end():], maxsplit=1)[0]
                    args = [a for a in rest.split() if not re.match(r"^\d*[<>]", a)]
                    bad += dump_args_problems(where, args)
            elif re.search(r"kit_run_program\(|kit_start_program\(|\brun\(|NSTask|arguments", line):
                bad += dump_args_problems(where, re.findall(r'@"([^"]*)"', line.split("sixtydump", 1)[1]))
    return bad


def flasher_record(lines):
    """Problems in a run's record of the programs it started (captures/programs.txt): none is a flasher, or
    names one; sixtydump only with read-only arguments."""
    bad = []
    for line in lines:
        if line.startswith("#") or not line.strip():
            continue
        m = re.match(r"^t=\S+ (.+?) (\[.*\])$", line)
        if not m:
            bad.append(f"not a record: {line}")
            continue
        path, args = m.group(1), json.loads(m.group(2))
        if any(re.search(r"(^|/)sixtyflash$", x, re.I) for x in [path] + args):
            bad.append(f"ran a flasher: {line}")
        if path.endswith("/sixtydump"):
            bad += dump_args_problems("run", args)
    return bad


def check_no_flasher():
    """No flasher runs, statically, each check first seen to fail on a broken copy of the sources."""
    src = flasher_sources()
    problems = flasher_static(src)
    check(not problems, "no flasher runs: the kit names sixtyflash only in its presence list, the diagnostic names no flasher and globs "
          "the installed tools only to test they exist, programs start only through kit_run_program, and sixtydump runs read-only"
          + (f" (not: {problems[:3]})" if problems else ""))
    real, diag = "tools/kit/backend_real.m", DIAG
    broken = {
        "a run() of sixtyflash --check": (real, src[real] + '\n    run(@"/usr/local/bin/sixtyflash", @[ @"--check" ]);\n'),
        "an NSTask outside kit_run_program": ("tools/kit/steps.m", src["tools/kit/steps.m"] + "\n    NSTask *t = [NSTask new];\n"),
        "a posix_spawn": ("tools/kit/steps.m", src["tools/kit/steps.m"] + "\n    posix_spawn(&pid, path, NULL, NULL, argv, environ);\n"),
        "sixtydiag running sixtyflash --check": (diag, src[diag] + '\n    "$TOOLS/sixtyflash" --check 2>&1\n'),
        "the presence list run, not tested": (diag, src[diag].replace(DIAG_PRESENCE[1], '"$p" --version')),
        "the installed tools' glob run": (diag, src[diag] + '\n    for t in "$TOOLS/$SLUG"*; do "$t" --check; done\n'),
        "sixtydiag running $FLASHER --check": (diag, src[diag] + '\n    "$TOOLS/$FLASHER" --check 2>&1\n'),
        "the payload paths run": (real, src[real].replace(PAYLOAD_USE, "for (NSString *p in kit_payload_paths()) run(p, @[]);")),
        "sixtydump --save-table to the home folder": (diag, src[diag].replace('"$TOOLS/sixtydump" 2>&1', '"$TOOLS/sixtydump" --save-table ~/table.bin 2>&1')),
        "sixtydump with an option that isn't read-only": (diag, src[diag].replace('"$TOOLS/sixtydump" 2>&1', '"$TOOLS/sixtydump" --write 2>&1')),
        "the kit running sixtydump --save-table": (real, src[real] + '\n    run(@"/usr/local/bin/sixtydump", @[ @"--save-table", @"/Users/x/t.bin" ]);\n'),
    }
    missed = [what for what, (path, text) in broken.items() if text == src[path] or not flasher_static({**src, path: text})]
    fine = {**src, diag: src[diag].replace('"$TOOLS/sixtydump" 2>&1', '"$TOOLS/sixtydump" --save-table "$TMPDIR/t.bin" 2>&1')}
    check(not missed and not flasher_static(fine) and DIAG_PRESENCE[0] in src[diag],
          f"no flasher runs: the static check fails on each of {len(broken)} broken copies, and passes sixtydump --save-table to a temp dir"
          + (f" (missed: {missed})" if missed else ""))
    crafted = ["t=1.0 /usr/local/bin/sixtyflash []", 't=1.0 /usr/bin/arch ["-x86_64","/usr/local/bin/sixtyflash","--check"]',
               't=1.0 /usr/local/bin/sixtydump ["--save-table","/Users/x/t.bin"]']
    caught = [c for c in crafted if flasher_record([c])]
    check(len(caught) == len(crafted) and not flasher_record(['t=1.0 /usr/bin/zip ["-qrX","a.zip","a"]']),
          f"no flasher runs: the run-time check fails on each of {len(crafted)} crafted records of a flasher or a sixtydump write, and passes zip")


def check_programs(tag, z, top):
    """No flasher runs, at run time: the run's record of the programs it started, which ends with the zip."""
    lines = z.read(f"{top}/captures/programs.txt").decode().splitlines()
    ran = [line for line in lines if line.startswith("t=")]
    problems = flasher_record(lines)
    check(ran and ran[-1].split()[1] == "/usr/bin/zip" and not problems,
          f"{tag} no flasher runs: the programs it started are recorded ({', '.join(sorted({line.split()[1] for line in ran}))}), "
          "and none is or names a flasher" + (f" (not: {problems[:3]})" if problems else ""))


def check_language_and_time():
    """The kit's language from UI_LANG, and the download's time for the kit against the plans: the Sixty-Four's plan
    adds up to the 18 minutes #8's run took, as the texts say (and nothing about the other models), and every other
    model's plan names its untimed steps."""
    def plan(model, lang):
        env = {k: v for k, v in os.environ.items() if k != "UI_LANG"}
        if lang is not None:
            env["UI_LANG"] = lang
        return run_kit([str(KIT), "--plan", model], capture_output=True, text=True, check=True, env=env).stdout
    langs = {lang: ("En total:" in out, "In all:" in out) for lang in (None, "en", "es", "es_ES", "fr")
             for out in [plan("sixty-one", lang)]}
    check(langs == {None: (False, True), "en": (False, True), "es": (True, False), "es_ES": (False, True), "fr": (False, True)},
          "the kit speaks Spanish only with UI_LANG=es, English with it unset, en, es_ES or fr" + ("" if all(
              v == (k == "es", k != "es") for k, v in langs.items()) else f" ({langs})"))
    secs = lambda n, unit: int(n) * (60 if unit == "min" else 1)
    plans = {model: plan(model, None) for model in MODELS}
    m = re.search(r"about (\d+) (min|s) of your time; about (\d+) (min|s) of automatic", plans["sixty-four"])
    total = round((secs(m.group(1), m.group(2)) + secs(m.group(3), m.group(4))) / 60) if m else None
    untimed = {model: "With no time of their own" in out for model, out in plans.items()}
    # README.md's two halves, English and then Spanish, each its own text (docs/LOCALISATION.md, "The instructions").
    english, _, spanish = (ROOT / "README.md").read_text(encoding="utf-8").partition("\n## 🇪🇸 Español\n")
    texts = {"README.md's English half": english, "README.md's Spanish half": spanish}
    texts.update((n, (ROOT / "Installer" / n).read_text(encoding="utf-8")) for n in ("Test-Kit.command", "Diagnostic-Capture.command"))
    said = {n: bool(re.search(r"(about|unos)\s+18\s+min\s+(on|en)\s+(a|un)\s+Sixty-Four\b", t))
               and not re.search(r"not\s+yet\s+t[i]med|sin\s+cronom", t)
            for n, t in texts.items()}
    check(total == 18 and untimed == {model: model != "sixty-four" for model in MODELS} and all(said.values()),
          f"the Sixty-Four's plan adds up to #8's 18 min ({total}), as " + ", ".join(texts) + " say"
          + ("" if all(said.values()) else f" (not said in: {[n for n, v in said.items() if not v]})")
          + f"; every other model's plan names its untimed steps ({untimed})")


def results_zip(folder, stem):
    """The zip a run wrote into folder, stem-<date>.zip, whatever the date: a run that crosses midnight names it by the
    day it started, so the date is matched as any date, never as today's taken before the run (the kit's clock is the
    Mac's, not the test's). A path that doesn't exist if there is none, or more than one."""
    found = sorted(pathlib.Path(folder).glob(f"{stem}-[0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9].zip"))
    return found[0] if len(found) == 1 else pathlib.Path(folder) / f"{stem}-<no single zip>.zip"


def run_sim(model, answers, out, env=None):
    """A simulated run with these answers into out, as make kittest runs every other."""
    ans = pathlib.Path(out) / "answers.json"
    ans.write_text(json.dumps(answers))
    return run_kit([str(KIT), "--simulate", model, "--answers", str(ans), "--out", str(out)],
                   capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300, env=env)


def check_one_file(date):
    """Every way a run can go leaves one file to attach, and says so: a run whose driver never has a device for the
    mixer, one that stops early, and one with no mixer at all; and a mixer connected only once the kit asks."""
    validate = load("kitschema").validate
    schema = json.loads((ROOT / "tools" / "kit" / "results.schema.json").read_text())
    prompts = lambda out: re.findall(r"^    \(waits [^;]*; ([a-z0-9._-]+)\)$", out, re.M)
    # The driver never picks the mixer up: only the steps that need no driver run, and the zip holds the diagnostic
    # and the driver's log.
    with tempfile.TemporaryDirectory() as tmp:
        r = run_sim("sixty-four", {"sim.driver_device": "never"}, tmp)
        zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-sixty-four")
        tag = "no driver device:"
        if check(r.returncode == 1 and zpath.exists(), f"{tag} the run ends with its zip written (exit {r.returncode})"):
            z, top = zipfile.ZipFile(zpath), zpath.stem
            res = json.loads(z.read(f"{top}/results.json"))
            errors = validate(res, schema)
            check(not errors, f"{tag} results.json matches the schema" + (f" ({'; '.join(errors[:3])})" if errors else ""))
            names = z.namelist()
            check(f"{top}/diagnostic.txt" in names and f"{top}/driver-log.txt" in names and z.read(f"{top}/driver-log.txt").strip(),
                  f"{tag} the zip holds the diagnostic and the driver's log")
            failed = [c["name"] for c in res["validation"] if c["result"] == "fail"]
            check(failed == ["the driver has a device for the mixer"], f"{tag} the one failed check is the driver's device ({failed})")
            st = {x["key"]: x["status"] for x in res["steps"]}
            ran = sorted(k for k, v in st.items() if v == "done")
            want = sorted(["start", "nocable.usb_registry", "nocable.name_match", "end.pre_install", "end.usb", "end.diagnostic"])
            check(ran == want, f"{tag} only the steps that need no driver ran ({', '.join(ran)})")
            asked = prompts(r.stdout)
            check(asked == ["start.quit"], f"{tag} the tester is asked nothing that needs the driver ({asked[:5]})")
            check("Done, without the driver" in r.stdout and f"attach {zpath}" in r.stdout, f"{tag} the last lines say why, and to attach the zip")
            check_prompts(tag, r.stdout)
            check_results(tag, r.stdout)
        else:
            print(r.stdout[-2000:], r.stderr[-2000:])
    # Another app streamed through the mixer before the run (#8): the driver keeps that stream's frame counts after it
    # stops and counts the kit's first stream from 0, so the stream-start check must see the counts rise all the same.
    with tempfile.TemporaryDirectory() as tmp:
        r = run_sim("sixty-four", {"sim.earlier_stream_s": 283}, tmp)
        zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-sixty-four")
        tag = "an earlier stream before the run:"
        if check(r.returncode == 0 and zpath.exists(), f"{tag} the run finishes, its zip written"):
            res = json.loads(zipfile.ZipFile(zpath).read(f"{zpath.stem}/results.json"))
            rec = res["records"]["START-01"]
            failed = [c["name"] for c in res["validation"] if c["result"] == "fail"]
            check(rec["status"] == "answered" and 0 <= rec["value"]["start"]["counters_rose_after_s"] < 1 and not failed,
                  f"{tag} START-01 answered, the counts seen to rise from 0, no check fails" + (f" ({failed[:3]})" if failed else ""))
        else:
            print(r.stdout[-2000:], r.stderr[-2000:])
    # The mixer connected only once the kit asks: the run goes on as usual.
    with tempfile.TemporaryDirectory() as tmp:
        r = run_sim("sixty-one", {"sim.usb": "late"}, tmp)
        zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-sixty-one")
        tag = "mixer connected late:"
        if check(r.returncode == 0 and zpath.exists(), f"{tag} the run finishes, its zip written"):
            res = json.loads(zipfile.ZipFile(zpath).read(f"{zpath.stem}/results.json"))
            check(prompts(r.stdout)[:1] == ["start.plug"] and r.stdout.index("start.plug") < r.stdout.index("What to expect"),
                  f"{tag} the kit asks for the mixer first, before the intro")
            failed = [c["name"] for c in res["validation"] if c["result"] == "fail"]
            check(not failed, f"{tag} no check fails" + (f" ({failed[:3]})" if failed else ""))
            check_prompts(tag, r.stdout)
        else:
            print(r.stdout[-2000:], r.stderr[-2000:])
    # No mixer ever: the diagnostic instead, named on the last lines.
    with tempfile.TemporaryDirectory() as tmp:
        r = run_sim("sixty-one", {"sim.usb": "late", "start.plug": "nobody"}, tmp)
        diag = sorted(pathlib.Path(tmp).glob("rane-sixty-diagnostic-SIMULATED-*.txt"))
        zips = sorted(pathlib.Path(tmp).glob("*.zip"))
        tag = "no mixer:"
        if check(r.returncode == 1 and len(diag) == 1 and not zips, f"{tag} the kit saves the diagnostic instead of a zip (exit {r.returncode})"):
            check(diag[0].read_text().startswith("Rane Sixty-series diagnostic") and f"attach {diag[0]}" in r.stdout,
                  f"{tag} the file is the diagnostic, and the last lines say to attach it")
            why = r.stdout.find("No Sixty-series mixer is connected.")
            check(0 <= why < r.stdout.find("Taking the diagnostic instead") < r.stdout.find(f"attach {diag[0]}"),
                  f"{tag} before the diagnostic's wait, the kit says it is taking it, and how long it takes")
            check_prompts(tag, r.stdout)
        else:
            print(r.stdout[-2000:], r.stderr[-2000:])
    # A safety stop (the mixer not plugged back in), then the run carried on: the stop leaves a zip with the
    # diagnostic, and the second session finishes the run without the stop.
    with tempfile.TemporaryDirectory() as tmp:
        r = run_sim("sixty-eight", {"phys.idle.replug": "x"}, tmp)
        zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-sixty-eight")
        tag = "a safety stop:"
        if check(r.returncode == 1 and zpath.exists(), f"{tag} the run stops with its zip written (exit {r.returncode})"):
            z, top = zipfile.ZipFile(zpath), zpath.stem
            res = json.loads(z.read(f"{top}/results.json"))
            st = {x["key"]: x["status"] for x in res["steps"]}
            failed = [c["name"] for c in res["validation"] if c["result"] == "fail"]
            check(failed == ["a Sixty-series mixer, running its firmware, alone on USB"] and st["end.diagnostic"] == "done"
                  and st["phys.replug_stream"] == "not-run" and f"{top}/diagnostic.txt" in z.namelist() and f"{top}/driver-log.txt" in z.namelist(),
                  f"{tag} the stop is the one failed check; the steps after it not run but the diagnostic; the zip holds it and the driver's log")
            check("Stopped early" in r.stdout and f"attach {zpath}" in r.stdout and "run Test-Kit.command again" in r.stdout,
                  f"{tag} the last lines say it stopped, to attach the zip, and how to carry on")
            check_results(tag, r.stdout)
            r2 = run_sim("sixty-eight", {}, tmp)
            tag = "carried on after a stop:"
            if check(r2.returncode == 0 and "(carrying on)" in r2.stdout, f"{tag} the second session carries on with the run"):
                res = json.loads(zipfile.ZipFile(zpath).read(f"{top}/results.json"))
                st = {x["key"]: x["status"] for x in res["steps"]}
                failed = [c["name"] for c in res["validation"] if c["result"] == "fail"]
                asked = prompts(r2.stdout)
                check(not failed and st["end.analysis"] == "done" and st["phys.replug_stream"] == "done" and "start.quit" not in asked,
                      f"{tag} it finishes from where it stopped, its zip rewritten without the stop" + (f" ({failed[:3]})" if failed else ""))
            else:
                print(r2.stdout[-2000:], r2.stderr[-2000:])
        else:
            print(r.stdout[-2000:], r.stderr[-2000:])


def box_table(box):
    return json.loads((ROOT / "tools" / "kit" / "boxes" / f"{box}.json").read_text())


def capture_steps(box, cable=False):
    """The steps of a box's table whose results come from the capture: {key: its question IDs}; with the loopback cable
    in, those that measure through it too."""
    return {s["key"]: [q for q in s["ids"].split(",") if q] for s in box_table(box)["steps"]
            if s.get("capture") == "always" or (cable and s.get("capture") == "cable")}


def step_blocks(out):
    """A run's output by step: {key: its lines}, a "-- <n> steps: a, b" block given to each of its keys."""
    blocks, cur = {}, None
    for line in out.splitlines():
        m = re.match(r"^-- \[([a-z0-9._-]+)\]", line) or re.match(r"^-- \d+ (?:steps|pasos): (.*)$", line)
        if m:
            cur = [line]
            for k_ in re.split(r",\s*", m.group(1)):
                blocks[k_] = cur
            continue
        if line.startswith("=== "):
            cur = None
        elif cur is not None:
            cur.append(line)
    return blocks


MIC_WHY = "macOS has refused the microphone"


def check_mic_refused(model, date, box="sixty", extra=None, cable=False):
    """A run in which macOS has refused the kit the microphone (sim.mic, refused or refused_at_prompt): each step that
    measures the capture ends SKIP with the reason, none of its questions' parts is answered from silence, no check it
    makes passes, the config and a check say so, and the tester is told how to put it right. cable: with the loopback
    cable in (--leave-out listening), so the steps that measure through it count too."""
    want = capture_steps(box, cable)
    with tempfile.TemporaryDirectory() as tmp:
        ans = pathlib.Path(tmp) / "answers.json"
        ans.write_text(json.dumps(dict({"sim.mic": "refused"}, **(extra or {}))))
        args = [str(KIT), "--simulate", model, "--answers", str(ans), "--out", tmp]
        if cable:
            (pathlib.Path(tmp) / "leave-out").write_text("listening\n")
            args += ["--leave-out", str(pathlib.Path(tmp) / "leave-out")]
        r = run_kit(args, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300)
        tag = (f"{model}, the microphone refused{' (' + ', '.join(f'{k}: {v}' for k, v in extra.items()) + ')' if extra else ''}"
               f"{', the loopback cable in' if cable else ''}:")
        zips = list(pathlib.Path(tmp).glob("*.zip"))
        if not check(r.returncode == 0 and zips, f"{tag} the run finishes, its zip written"):
            print(r.stdout[-2000:], r.stderr[-2000:])
            return
        top = zips[0].stem
        res = json.loads(zipfile.ZipFile(zips[0]).read(f"{top}/results.json"))
        blocks = step_blocks(r.stdout)
        ran = {k_: b for k_, b in blocks.items() if k_ in want}
        unskipped = [k_ for k_, b in ran.items() if not any(l.startswith("    SKIP  ") and MIC_WHY in l for l in b)]
        passed = [f"{k_}: {l.strip()[:60]}" for k_, b in ran.items() for l in b if l.startswith("    PASS  ")]
        check(set(ran) == set(want) and not unskipped,
              f"{tag} each step that measures the capture ({len(want)}) ends SKIP, saying macOS refused the microphone"
              + (f" (not: {unskipped[:4]}; not seen: {sorted(set(want) - set(ran))[:4]})" if unskipped or set(ran) != set(want) else ""))
        check(not passed, f"{tag} no check a step that measures the capture makes passes" + (f" (passed: {passed[:3]})" if passed else ""))
        recs = res["records"]
        # A skipped step's part is named for it; a step set aside keeps its own parts' names, each skipped with the reason.
        silent = [f"{q} {k_}" for k_, qs in want.items() for q in qs
                  if recs[q]["parts"].get(k_) != "skipped" and not (k_ not in recs[q]["parts"] and MIC_WHY in recs[q]["notes"]
                                                                     and "answered" not in recs[q]["parts"].values())]
        check(not silent, f"{tag} no question is answered from the silent capture: each such step's part is skipped, named for it"
              + (f" (not: {silent[:4]})" if silent else ""))
        mic = [c for c in res["validation"] if "microphone" in c["name"].lower()]
        check(res["config"].get("microphone") == "refused" and len(mic) == 1 and mic[0]["result"] == "fail" and MIC_WHY in mic[0]["detail"],
              f"{tag} the config says the microphone was refused, and one check names it" + (f" ({mic})" if len(mic) != 1 else ""))
        again = [k_ for k_ in re.findall(r"; ([a-z0-9._-]+\.again)\)$", r.stdout, re.M)]
        check(not again, f"{tag} the tester isn't asked to check a set-up again for a capture macOS silenced" + (f" (asked: {again})" if again else ""))
        told = [l for l in r.stdout.splitlines() if "Privacy & Security → Microphone" in l and not l.startswith("    ")]
        check(len(told) == 1, f"{tag} the tester is told once how to allow it ({len(told)} times)")
        check_prompts(tag, r.stdout)
        check_results(tag, r.stdout)


def check_mic_question():
    """macOS hasn't been told about the microphone (sim.mic: undecided): the kit asks in its first step, waits for the answer,
    and measures as usual once it is allowed; refused or not answered, each step that measures the capture is skipped, and
    nothing is answered or passed from silence. A first start that fails is tried again (sim.start_fails)."""
    want = capture_steps("sixty")

    def run(tag, answers):
        with tempfile.TemporaryDirectory() as tmp:
            ans = pathlib.Path(tmp) / "a.json"
            ans.write_text(json.dumps(answers))
            r = run_kit([str(KIT), "--simulate", "sixty-two", "--answers", str(ans), "--out", tmp], capture_output=True, text=True,
                               stdin=subprocess.DEVNULL, timeout=300)
            z = results_zip(pathlib.Path(tmp), "rane-sixty-results-sixty-two")
            if not check(r.returncode == 0 and z.exists(), f"{tag} the run finishes, its zip written"):
                return None, None, None
            check_prompts(tag, r.stdout)
            check_results(tag, r.stdout)
            res = json.loads(zipfile.ZipFile(z).read(f"{z.stem}/results.json"))
            return r.stdout, res, [l for l in r.stdout.splitlines() if l.startswith(">>> When macOS asks about the microphone")]

    # Allowed at the question: asked once, in the first step, and every stream then starts at once.
    tag = "the microphone, undecided then allowed:"
    out, res, asked = run(tag, {"sim.mic": "undecided"})
    if out:
        c = res["config"]
        check(len(asked) == 1 and "s for the change; start.microphone)" in out, f"{tag} asked once, in the start step ({len(asked)} times)")
        check(c.get("microphone") == "allowed" and c.get("microphone_question", {}).get("answered") is True, f"{tag} the config has the answer ({c.get('microphone')}, {c.get('microphone_question')})")
        st = res["records"]["START-01"]["value"]["start"]["starts"]
        check(len(st) == 1 and st[0]["error"] is None and st[0]["seconds"] < 5, f"{tag} the first stream starts at once ({st})")
        check(res["records"]["CH-06"]["status"] == "answered" and not any("microphone" in v["name"].lower() for v in res["validation"]), f"{tag} the captures are measured")

    # Refused at the question, or never answered: nothing measured from silence.
    for name, answers, state, why in (("refused", {"sim.mic": "undecided_refused"}, "refused", MIC_WHY),
                                      ("not answered", {"sim.mic": "undecided", "start.microphone": "nobody"}, "undecided", "macOS's question about the microphone wasn't answered")):
        tag = f"the microphone, undecided then {name}:"
        out, res, asked = run(tag, answers)
        if not out:
            continue
        c = res["config"]
        check(len(asked) == 1 and c.get("microphone") == state and c["microphone_question"]["answered"] is (state == "refused"),
              f"{tag} asked once, and the config has it ({len(asked)} times, {c.get('microphone')}, {c.get('microphone_question')})")
        blocks = step_blocks(out)
        bad = [k_ for k_ in want if k_ in blocks and not any(l.startswith("    SKIP  ") and why in l for l in blocks[k_])]
        passed = [k_ for k_ in want if any(l.startswith("    PASS  ") for l in blocks.get(k_, []))]
        check(not bad and not passed, f"{tag} each step that measures the capture ends SKIP with the reason" + (f" (not: {bad[:4]}; passed: {passed[:4]})" if bad or passed else ""))
        fails = [v for v in res["validation"] if "microphone" in v["name"].lower()]
        check(len(fails) == 1 and fails[0]["result"] == "fail" and why in fails[0]["detail"], f"{tag} one check names it ({len(fails)})")
        told = [l for l in out.splitlines() if "Privacy & Security → Microphone" in l and not l.startswith("    ")]
        check(len(told) == 1, f"{tag} the tester is told once how to allow it ({len(told)} times)")
        if state == "undecided":
            check(res["records"]["START-01"]["status"] == "skipped" and "0x10004003" not in out, f"{tag} no stream is started, to wait on macOS ({res['records']['START-01']['status']})")

    # A start CoreAudio gives up on, as #13's first was: named in words, and tried again.
    for n, status in ((1, "answered"), (2, "failed")):
        tag = f"a stream's start fails {n} time{'s' if n > 1 else ''}:"
        out, res, _ = run(tag, {"sim.start_fails": n})
        if out:
            r, v = res["records"]["START-01"], res["records"]["START-01"]["value"]["start"]
            check(r["parts"]["start"] == status and len(v["starts"]) == 2 and "0x10004003" in v["starts"][0]["error"] and "microphone" in v["starts"][0]["error"]
                  and v["starts"][0]["seconds"] >= 180, f"{tag} both starts are recorded, the error in words ({r['parts']['start']}, {len(v['starts'])} starts)")
            check((res["records"]["CAP-02"]["parts"].get("early_read") == "answered") == (n == 1), f"{tag} the early read is judged only with a stream")


def check_bpm():
    """SERATO-07: the kit gets the mixer to follow Serato's BPM, then compares the two. Only a match answers it: the mixer's own
    120.00, or a mixer that never leaves its manual source, doesn't, and a track near 120 is asked for again."""
    for model, answers, status, result, asked in (
            ("sixty-two", {}, "answered", "matched", ["", ".source", ".flexfx", ".source2", ".now", ".off"]),
            ("sixty-four", {}, "answered", "matched", ["", ".source", ".flexfx", ".source2", ".now", ".off"]),
            ("sixty-eight", {}, "answered", "matched", ["", ".flexfx", ".star", ".now", ".off"]),
            ("sixty-two", {"sim.bpm": "manual"}, "partial", "never reached S", ["", ".source", ".flexfx", ".source2", ".tap", ".source3", ".off"]),
            ("sixty-eight", {"sim.bpm": "manual"}, "partial", "the asterisk never flashed", ["", ".flexfx", ".star", ".off"]),
            ("sixty-two", {"sim.bpm": "own"}, "partial", "on S but not matched", ["", ".source", ".flexfx", ".source2", ".now", ".off"]),
            ("sixty-eight", {"sim.bpm": "own"}, "partial", "the asterisk flashed but not matched", ["", ".flexfx", ".star", ".now", ".off"]),
            ("sixty-two", {"serato.bpm": "119.6"}, "answered", "matched", ["", ".other", ".source", ".flexfx", ".source2", ".now", ".off"]),
            ("sixty-two", {"serato.bpm": "120", "serato.bpm.other": "121,0"}, "partial", "not compared", ["", ".other"]),
            ("sixty-two", {"sim.bpm": "own", "serato.bpm.now": "120.4"}, "partial", "not compared", ["", ".source", ".flexfx", ".source2", ".now", ".off"]),
            ("sixty-two", {"serato.bpm": "x"}, "skipped", None, [""])):
        tag = f"{model}'s BPM {answers or ''}:"
        with tempfile.TemporaryDirectory() as tmp:
            r = run_sim(model, answers, tmp)
            z = results_zip(pathlib.Path(tmp), f"rane-sixty-results-{model}")
            if not check(r.returncode == 0 and z.exists(), f"{tag} the run finishes, its zip written"):
                continue
            rec = json.loads(zipfile.ZipFile(z).read(f"{z.stem}/results.json"))["records"]["SERATO-07"]
        keys = re.findall(r"; serato\.bpm([a-z0-9.]*)\)$", r.stdout, re.M)
        v = (rec["value"] or {}).get("bpm") or {}
        check(rec["parts"]["bpm"] == status and (result is None or v.get("result") == result), f"{tag} {status}, {result} ({rec['parts']['bpm']}, {v.get('result')})")
        check(keys == asked, f"{tag} what it asks, in order ({keys})")
        if result == "matched":
            check(v["mixer_before"]["bpm"] == 98.1 and v["mixer_before"]["source_byte"] == 0 and v["mixer_after"]["bpm"] == 128 and v["mixer_after"]["source_byte"] == 1
                  and v["serato_bpm_now"] == 128.2 and v["difference_bpm"] == 0.2 and v["buttons_pressed"], f"{tag} both BPMs, before and after, and the buttons are recorded")


def check_corrections():
    """What #13's run recorded wrongly or not at all: where a pair is heard, asked with the main meter and put right before the
    step ends (CH-01); the USB insert with no answer and no signal (CH-05); full speed through a hub that isn't USB 1.1
    (USB-05); and the input counts before an unplug apart from what the unplug made (SYS-05)."""
    def run(model, answers):
        with tempfile.TemporaryDirectory() as tmp:
            r = run_sim(model, answers, tmp)
            z = results_zip(pathlib.Path(tmp), f"rane-sixty-results-{model}")
            if not check(r.returncode == 0 and z.exists(), f"{model} {answers}: the run finishes, its zip written"):
                return r.stdout, None
            return r.stdout, json.loads(zipfile.ZipFile(z).read(f"{z.stem}/results.json"))["records"]
    out, recs = run("sixty-two", {"out.pair4": "none", "out.pairs.check": "7", "out.pair4.again": "main", "out.pairs.check2": "3", "out.pair2.again": "x",
                                  "sim.input_lost": 2})
    if recs:
        v = recs["CH-01"]["value"]["pairs"]
        check(v["USB Insert Out"]["answer"] == "main" and v["USB Insert Out"]["first_answer"] == "none" and recs["CH-01"]["status"] == "answered",
              f"an output pair's answer is put right before the step ends, its first kept ({v['USB Insert Out']})")
        check(v["Deck 2 Out"]["answer"].startswith("2 ") and "first_answer" not in v["Deck 2 Out"], f"asked again and not answered, a pair keeps its answer ({v['Deck 2 Out']})")
        check('7-8: "none"' in out and '7-8: "main"' in out and out.count("the main meter") >= len(v), "the pairs' prompts name the main meter, and the check gives the answers as they stand")
        c = recs["SYS-05"]["value"]["streaming"]["input_counts"]
        check(c["before_the_unplug"] == {"late": 0, "lost": 2, "damaged": 0} and c["after_the_replug"]["lost"] == 0 and len(c["log_lines"]) == 1,
              f"the input counts before an unplug are apart from what the unplug made ({c})")
        check(recs["CH-05"]["parts"]["insert"] == "answered", "the USB insert, answered")
    for answers, want in (({"out.insert.heard": "x", "sim.insert": "none"}, "partial"), ({"out.insert.heard": "main meter"}, "answered")):
        _, recs = run("sixty-two", answers)
        if recs:
            v = recs["CH-05"]["value"]["insert"]
            check(recs["CH-05"]["parts"]["insert"] == want, f"the USB insert, {v['answer']!r} with {v['inputs_with_signal']}: {want} (got {recs['CH-05']['parts']['insert']})")
    for answers, want in (({"phys.usb11.unplug": "ok"}, "skipped"), ({"phys.usb11.unplug": "ok", "sim.usb11": "yes"}, "answered")):
        _, recs = run("sixty-one", answers)
        if recs:
            v = recs["USB-05"]["value"]["full_speed"]
            check(recs["USB-05"]["parts"]["full_speed"] == want, f"a hub with the link at speed {v['registry_speed']}: full speed is {want} (got {recs['USB-05']['parts']['full_speed']})")


def check_left_out():
    """A run names what it left out at its end, and the next offers to do only that: a run of its own, with its own zip, that asks
    the tester for nothing else, Serato opened and quit round its steps."""
    skip = {"serato.dvs1": "x", "serato.dvs2": "x", "in.channel1": "x", "in.channel2": "x"}
    for es in (False, True):
        tag = f"what a run leaves out, in {'Spanish' if es else 'English'}:"
        with tempfile.TemporaryDirectory() as tmp:
            def run(answers):
                ans = pathlib.Path(tmp) / "a.json"
                ans.write_text(json.dumps(answers))
                env = {**os.environ, "UI_LANG": "es" if es else "en"}
                r = run_kit([str(KIT), "--simulate", "sixty-two", "--answers", str(ans), "--out", tmp], capture_output=True, text=True,
                                   stdin=subprocess.DEVNULL, timeout=300, env=env)
                zips = sorted(pathlib.Path(tmp).glob("*.zip"), key=lambda p: p.stat().st_mtime_ns)
                res = json.loads(zipfile.ZipFile(zips[-1]).read(f"{zips[-1].stem}/results.json"))
                return r.stdout, {x["key"]: x["status"] for x in res["steps"]}, res["records"], len(zips)
            said, ask = ("Sin hacer: ", "; start.left)") if es else ("Not done: ", "; start.left)")
            out, _, recs, _ = run(skip)
            line = next((l for l in out.splitlines() if l.startswith(said)), "")
            check(ask not in out and line and recs["SERATO-02"]["status"] == "skipped", f"{tag} the first run offers nothing, and ends by naming them ({line[:160]})")
            check_prompts(tag, out)
            out, steps, recs, n = run({**skip, "start.left": "y", "serato.dvs2": "y", "serato.dvs1": "y"})
            check(ask in out and n == 2, f"{tag} the next offers to do only those, in a zip of its own ({n} zips)")
            check_prompts(tag, out)
            ran = {k for k, v in steps.items() if v == "done"}
            check({"start", "serato.open", "serato.dvs", "serato.quit", "in.channels", "end.analysis", "end.diagnostic", "midi.device"} <= ran
                  and not ran & {"serato.controls", "serato.bpm", "loop.setup", "loop.glitch", "out.pairs", "midi.controls", "phys.replug", "phys.sleep"},
                  f"{tag} that run does them, with Serato opened and quit, and asks for nothing else (ran {sorted(ran)})")
            check(recs["SERATO-02"]["status"] == "answered" and recs["CH-01"]["status"] == "skipped" and recs["CH-01"]["notes"].startswith("not in this run"), f"{tag} what it did is answered, and the rest says it wasn't in this run ({recs['SERATO-02']['status']}, {recs['CH-01']['notes']!r})")
            out, steps, _, n = run({})
            check(ask in out and steps["loop.setup"] == "done" and n == 3, f"{tag} with a no, the run after is a whole one")


def check_heard():
    """Where the tester heard of the project: asked once, before the offer to uninstall, as no test. The answer is in results.json
    and on one line of the summary, as typed less its control characters, up to 300 characters; a skip leaves nothing, and a run that ends early or has nobody there isn't asked."""
    awkward = "a friend's \"DJ\" forum: ¿dónde? \\ 100% %@ %s\t\x1b[31mred\x07\u2028next {box} ñ"
    kept = "a friend's \"DJ\" forum: ¿dónde? \\ 100% %@ %s[31mrednext {box} ñ"
    def run(answers, model="sixty-two", tmp=None):
        r = run_sim(model, answers, tmp)
        z = results_zip(pathlib.Path(tmp), f"rane-sixty-results-{model}")
        if not check(r.returncode in (0, 1) and z.exists(), f"where they heard of it, {list(answers)}: the run finishes, its zip written"):
            return r.stdout, {}, ""
        z = zipfile.ZipFile(z)
        top = z.namelist()[0].split("/")[0]
        return r.stdout, json.loads(z.read(f"{top}/results.json")), z.read(f"{top}/summary.txt").decode()
    with tempfile.TemporaryDirectory() as tmp:
        out, res, summary = run({"end.heard": awkward}, tmp=tmp)
        lines = [l for l in re.split("[\n\r\u2028\u2029\x85]", summary) if l.startswith("Heard about the project: ")]
        check(res.get("heard_about") == kept, f"where they heard of it: in results.json as typed, less its control characters ({res.get('heard_about')!r})")
        check(lines == ["Heard about the project: " + kept] and not re.search("[\x00-\x09\x0b-\x1f]", summary)
              and "Everything here is in results.json" in summary, "where they heard of it: one line of the summary, with nothing that breaks it")
        check(out.count("; end.heard)") == 1 and out.index("; end.heard)") < out.index("; end.uninstall)")
              and "Return to skip.\n    (waits for your answer; end.heard)" in out, "where they heard of it: asked once, before the offer to uninstall")
        check_prompts("where they heard of it:", out)
        check_results("where they heard of it:", out)
    # Left out by name, as validate does.
    for word, asked in (("listening\nheard\n", 0), ("listening\n", 1)):
        with tempfile.TemporaryDirectory() as tmp:
            ans, leave = pathlib.Path(tmp) / "a.json", pathlib.Path(tmp) / "leave-out"
            ans.write_text("{}")
            leave.write_text(word)
            r = run_kit([str(KIT), "--simulate", "sixty-two", "--answers", str(ans), "--out", tmp, "--leave-out", str(leave)],
                               capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300)
            check(r.returncode == 0 and r.stdout.count("; end.heard)") == asked, f"where they heard of it, leaving out {word.split()}: {'asked' if asked else 'not asked'}")
    # Test-Kit.command gives the kit the file validate writes beside it, and nothing where there is none.
    for leave in (False, True):
        with tempfile.TemporaryDirectory() as tmp:
            top = pathlib.Path(tmp).resolve()
            (top / "tools" / "kit").mkdir(parents=True)
            shutil.copy(ROOT / "Installer" / "Test-Kit.command", top)
            stub = top / "tools" / "kit" / "sixtykit"
            stub.write_text('#!/bin/bash\necho "args: [$*]"\n')
            stub.chmod(0o755)
            if leave:
                (top / "tools" / "kit" / "leave-out").write_text("heard\n")
            r = subprocess.run(["/bin/bash", str(top / "Test-Kit.command")], capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=60)
            want = f"args: [--leave-out {top}/tools/kit/leave-out]" if leave else "args: []"
            check(want in r.stdout, f"Test-Kit.command, {'a' if leave else 'no'} leave-out file: {want.replace(str(top), '...')}")
    # Typed at the terminal, as the real kit reads it (the answer "nobody"): a long line is one answer, cut short, and its rest
    # doesn't answer the next prompt.
    for typed, want in (("w" * 3000 + "\n", "w" * 300 + "..."), ("\n", None), ("  \t\n", None), ("caf\u00e9\n".encode("latin-1"), "caf\u00e9")):
        with tempfile.TemporaryDirectory() as tmp:
            ans = pathlib.Path(tmp) / "a.json"
            ans.write_text(json.dumps({"end.heard": "nobody"}))
            run_kit([str(KIT), "--simulate", "sixty-two", "--answers", str(ans), "--out", tmp], input=typed if isinstance(typed, bytes) else typed.encode(),
                           stdout=subprocess.DEVNULL, timeout=300)
            z = results_zip(pathlib.Path(tmp), "rane-sixty-results-sixty-two")
            got = json.loads(zipfile.ZipFile(z).read(f"{z.stem}/results.json")).get("heard_about") if z.exists() else "no zip"
            check(got == want, f"where they heard of it, {len(typed)} bytes typed: {'as typed' if want else 'Return alone skips it'} (got {str(got)[:20]!r})")
    for answers, asked in (({}, 1), ({"end.heard": "x"}, 1), ({"phys.idle.unplug": "nobody"}, 0), ({"sim.driver_device": "never"}, 0)):
        with tempfile.TemporaryDirectory() as tmp:
            out, res, summary = run(answers, tmp=tmp)
            check(out.count("; end.heard)") == asked and "heard_about" not in res and "Heard about" not in summary
                  and not any("heard" in v["name"].lower() for v in res.get("validation", [])),
                  f"where they heard of it, {answers or 'skipped with Return'}: {'asked once' if asked else 'not asked'}, and nothing recorded")


# The SL boxes' tables: their models, and the words their prompts may use in capitals outside a label (Serato's deck
# modes, the SL 4's thru).
SL_BOXES = ["sl2", "sl3", "sl4"]
SL_CAPS_OK = CAPS_OK | {"REL", "ABS", "INT", "THRU", "OFF", "PHONO"}
# What an SL box's run may run of its panel: its read-only commands (KitRun's panel:).
SL_PANEL_OK = {"status", "stream", "watch", "--version"}


def check_box_run(box, r, zpath, schema, private, tag, cable=False, es=False):
    """An SL box's simulated run: its zip and results against the schema and its table, nothing failed, every prompt in
    the shared format with its result lines, the phases as its plan gives them, each control a prompt names quoted as its
    table's panel prints it, only its panel's read-only commands run, no flasher among the programs, nothing private."""
    if not check(r.returncode == 0 and zpath.exists(), f"{tag} the simulated run finishes and writes {zpath.name}"):
        print(r.stdout[-2000:], r.stderr[-2000:])
        return None
    t = box_table(box)
    validate = load("kitschema").validate
    z, top = zipfile.ZipFile(zpath), zpath.stem
    names = z.namelist()
    res = json.loads(z.read(f"{top}/results.json"))
    errors = validate(res, schema)
    check(not errors, f"{tag} results.json matches the schema" + (f" ({'; '.join(errors[:5])})" if errors else ""))
    check(sorted(n[len(top) + 1:] for n in names if not n.endswith("/")) == sorted(res["files"]), f"{tag} the results' file list is the zip's")
    check(res["simulated"] is True and res["config"]["model_key"] == box and res["config"].get("loopback_cable") is cable
          and res["config"].get("tester_language") == ("es" if es else "en"),
          f"{tag} the results say simulated, for this box, with the loopback cable {'in' if cable else 'out'}, in {'Spanish' if es else 'English'}")
    recs = res["records"]
    qs = {q[0]: q for q in t["questions"]}
    check(set(recs) == set(qs), f"{tag} a record for every question in its table ({len(recs)})")
    bad = [q for q, row in qs.items() if (row[1] in "un" or (row[1] == "s" and not recs[q]["steps"]))
           and not (recs[q]["status"] == "not-asked" and len(recs[q]["notes"]) > len("not asked: "))]
    check(not bad, f"{tag} unsafe, none and unasked special questions are not-asked, with their reason" + (f" (not: {bad})" if bad else ""))
    na = [q for q, row in qs.items() if row[1] in "ag" and recs[q]["steps"] and recs[q]["status"] == "not-asked"]
    check(not na, f"{tag} every auto and guided question a step answers is asked" + (f" (not: {na})" if na else ""))
    failed = [q for q in recs if recs[q]["status"] == "failed"] + [c["name"] for c in res["validation"] if c["result"] == "fail"]
    check(not failed, f"{tag} nothing failed in the simulation" + (f" ({failed[:3]})" if failed else ""))
    missing = [e for rec in recs.values() for e in rec["evidence"] if f"{top}/{e}" not in names]
    check(not missing, f"{tag} every record's evidence is in the zip" + (f" (missing: {sorted(set(missing))[:5]})" if missing else ""))
    diag = [n for n in names if re.fullmatch(re.escape(top) + r"/diagnostic\.txt", n)]
    check(diag and re.search(r"\n== Run time\n\d+\.\d\d s\n\n== end\n$", z.read(diag[0]).decode()), f"{tag} the diagnostic is in the results, ending with its run time")
    # Only the panel's read-only commands, and nothing sent to the box any other way.
    sent = [line for line in z.read(f"{top}/captures/sent.txt").decode().splitlines() if line.startswith("t=")]
    wrong = [line for line in sent if line.split()[1] != "panel" or line.split()[2] not in SL_PANEL_OK]
    check(sent and not wrong, f"{tag} the kit ran only the panel's read-only commands ({len(sent)}: "
          + ", ".join(sorted({line.split()[2] for line in sent})) + ")" + (f"; not: {wrong[:3]}" if wrong else ""))
    check_programs(tag, z, top)
    home, users, serials = private
    text = "\n".join(z.read(n).decode("utf-8", "replace") for n in names if n.endswith((".txt", ".json")))
    leaks = [s for s in [home, "/Users/"] if s in text] + [u for u in users if re.search(r"(?<![A-Za-z0-9])" + re.escape(u) + r"(?![A-Za-z0-9])", text)]
    check(not leaks, f"{tag} nothing private in the results" + (f" (found {len(leaks)})" if leaks else ""))
    check_prompts(tag, r.stdout)
    check_results(tag, r.stdout)
    env = dict(os.environ, UI_LANG="es") if es else {k: v for k, v in os.environ.items() if k != "UI_LANG"}
    plan_out = run_kit([str(KIT), "--plan", box], capture_output=True, text=True, check=True, env=env).stdout
    check_phases(tag, r.stdout, plan_out, gated=box == "sl4" and not cable)
    # Each control a prompt or the plan names: quoted, as its table's panel prints it; no placeholder left unfilled.
    printed = {p["label"] for p in t["panel"]}
    texts = tester_texts(plan_out + r.stdout)
    unknown = sorted({f"{w}: '{q}'" for w, s in texts for q in QUOTED_RE.findall(s) if q not in printed})
    caps = sorted({f"{w}: {c}" for w, s in texts for c in re.findall(r"\b[A-Z]{2,}\b", QUOTED_RE.sub("", s)) if c not in SL_CAPS_OK})
    holes = [w for w, s in texts if re.search(r"\{[a-z_:]+(: none on the [^}]*)?\}", s)]
    check(not unknown and not caps and not holes, f"{tag} every control a prompt names is quoted as its panel prints it ("
          + ", ".join(sorted(printed)) + ")" + (f" (not: {(unknown + caps + holes)[:4]})" if unknown or caps or holes else ""))
    return res


# Serato's deck numbering, per box (kit_serato_numbering): asked only of a box whose Serato offers it, four decks; the
# others record why not. Each numbering answer: the config's value, and where the SL 4's prompts put Serato's decks 1-2
# and 3-4 among the mixer's channels, in English and Spanish.
NUMBERING_FIXED = {"sl2": "two decks: no numbering to choose", "sl3": "three decks: no numbering to choose"}
NUMBERING_SL4 = {
    "a": ("a: decks 1-2 leftmost pair, 3-4 rightmost pair", "the leftmost pair of your mixer's channels",
          "the rightmost pair of your mixer's channels", "el par de canales de la izquierda de tu mezclador"),
    "b": ("b: decks 1-2 centre pair, 3-4 outer pair", "the centre pair of your mixer's channels",
          "the outer pair of your mixer's channels", "el par central de canales de tu mezclador"),
    "?": ("don't know", "the leftmost or the centre pair of your mixer's channels, as Serato is set",
          "the rightmost or the outer pair of your mixer's channels, as Serato is set",
          "el par de canales de la izquierda o el central de tu mezclador, según cómo esté Serato"),
}


def check_box_numbering():
    """Serato's deck numbering in the SL boxes' runs: the SL 4 asks it, once, before its first prompt about Serato's decks,
    and each answer (a, b, ?) puts that prompt's decks 1-2 and its decks 3-4 on the pairs of the mixer's channels it
    says, in the config and the record too; the SL 2 and SL 3 record why there is nothing to ask, and don't ask."""
    schema = json.loads((ROOT / "tools" / "kit" / "results.schema.json").read_text())
    private = private_strings()
    runs = [("sl4", n, lang) for n in NUMBERING_SL4 for lang in ("en",)] + [("sl4", "b", "es"), ("sl2", None, "en"), ("sl3", None, "en")]
    for box, n, lang in runs:
        with tempfile.TemporaryDirectory() as tmp:
            args = [str(KIT), "--simulate", box, "--out", tmp]
            if n:
                ans = pathlib.Path(tmp) / "answers.json"
                ans.write_text(json.dumps({"guided.serato.numbering": n}))
                args += ["--answers", str(ans)]
            env = dict(os.environ, UI_LANG="es") if lang == "es" else {k: v for k, v in os.environ.items() if k != "UI_LANG"}
            r = run_kit(args, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300, env=env)
            zpath = results_zip(pathlib.Path(tmp), f"rane-{box}-results-{box}")
            tag = f"{box} deck numbering{' ' + n if n else ''} ({lang}):"
            res = check_box_run(box, r, zpath, schema, private, tag, es=lang == "es")
            if not res:
                continue
            lines = r.stdout.splitlines()
            keys = [prompt_key(lines, i) for i, line in enumerate(lines) if line.startswith(">>>")]
            texts = {prompt_key(lines, i): line[4:] for i, line in enumerate(lines) if line.startswith(">>>")}
            got = res["config"].get("serato_deck_numbering")
            if not n:
                check(not any("numbering" in (k or "") for k in keys) and got == NUMBERING_FIXED[box],
                      f"{tag} not asked, and the config says why: {got!r}")
                continue
            want, d12, d34, es12 = NUMBERING_SL4[n]
            asked = [k for k in keys if k == "guided.serato.numbering"]
            first = keys.index("guided.serato") if "guided.serato" in keys else -1
            check(len(asked) == 1 and keys.index("guided.serato.numbering") < first
                  and ("¿Qué numeración de decks usa Serato?" if lang == "es" else "Which deck numbering is Serato set to?")
                  in texts["guided.serato.numbering"]
                  and ("de tu mezclador" if lang == "es" else "of your mixer's channels") in texts["guided.serato.numbering"],
                  f"{tag} asked once, before the first prompt about Serato's decks, of the mixer's channels ({len(asked)} times)")
            check(got == want, f"{tag} the config's serato_deck_numbering is {want!r} ({got!r})")
            if lang == "es":
                check(es12 in texts.get("guided.serato", ""), f"{tag} the decks' prompt puts decks 1-2 on {es12!r}")
                continue
            more = (res["records"]["SERATO-01"]["value"] or {}).get("serato", {}).get("more", [])
            check(d12 in texts.get("guided.serato", "") and d34 in texts.get("guided.serato.decks34", ""),
                  f"{tag} the prompts put decks 1-2 on {d12!r} and decks 3-4 on {d34!r}")
            line34 = next((m for m in more if m.startswith("Decks 3 and 4 at launch")), "")
            v = (res["records"]["SERATO-01"]["value"] or {}).get("serato", {})
            check(d34.replace("your mixer", "the mixer") in line34 and d12.replace("your mixer", "the mixer") == v.get("decks_1_2_on"),
                  f"{tag} the record puts each answer on its pair: {v.get('decks_1_2_on')!r}; {line34!r}")


def check_which_model():
    """The kit's question whether a Sixty-Two is a Z, answered no, yes and not at all: the model the results give, and that
    with no answer they say the Z isn't known, in the config and the tag ingest.py drafts, and the run goes on as for a no."""
    schema = json.loads((ROOT / "tools" / "kit" / "results.schema.json").read_text())
    validate = load("kitschema").validate
    unknown, prompts = "a Sixty-Two Z or not: not known", {}
    for name, answer, model, variant in (("no", "n", "sixty-two", None), ("no answer", None, "sixty-two", unknown), ("yes", "y", "sixty-two-z", None)):
        tag = f"is it a Sixty-Two Z, {name}:"
        with tempfile.TemporaryDirectory() as tmp:
            r = run_sim("sixty-two", {"start.z": answer}, tmp)
            zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-{model}")
            if not check(r.returncode == 0 and zpath.exists(), f"{tag} the run finishes, its zip written"):
                print(r.stdout[-2000:], r.stderr[-2000:])
                continue
            res = json.loads(zipfile.ZipFile(zpath).read(f"{zpath.stem}/results.json"))
            cfg, lines = res["config"], r.stdout.splitlines()
            prompts[name] = [prompt_key(lines, i) for i, line in enumerate(lines) if line.startswith(">>>")]
            check(not validate(res, schema) and (cfg["model"], cfg["model_key"], cfg.get("model_variant")) == (MODEL_TITLE[model], model, variant),
                  f"{tag} the results give a {cfg['model']}, {cfg.get('model_variant') or 'and nothing not known'}")
            ing = subprocess.run([sys.executable, "-I", str(ROOT / "tools" / "kit" / "ingest.py"), "--allow-simulated", str(zpath)], capture_output=True, text=True)
            want = f"[measured: {MODEL_TITLE[model]}" + (f" ({unknown})" if variant else "") + ", firmware"
            check(ing.returncode == 0 and want in ing.stdout, f"{tag} the drafted tag starts {want!r}")
    check(prompts.get("no") and prompts["no"][0] == "start.z" and prompts["no"] == prompts.get("no answer"),
          f"is it a Sixty-Two Z: asked first, and with no answer the run asks what it does for a no ({len(prompts.get('no', []))} prompts)")


def check_box_answers():
    """A yes or no question of the SL 4's Serato step and changeover with no answer, or one the kit can't read: the record
    says so, not what a "no" would; and with no question of the step answered, the step is skipped."""
    serato = ["guided.serato", "guided.serato.play", "guided.serato.decks34", "guided.serato.rate"]
    others = {"guided.serato": "rel rel", "guided.serato.play": "y", "guided.serato.decks34": "int thru"}
    co = "special.changeover."
    # Each case: its answers, the question's record, the step's part of it, the part's status, and what it must say.
    cases = [(f"the track playing, {name}", {**others, "guided.serato.rate": a}, "SERATO-01", "serato", "answered",
              lambda p, w=want: [m for m in p["value"]["more"] if m.startswith("SAMPLE RATE")] == [w])
             for name, a, want in (("no answer", None, "SAMPLE RATE: no answer"), ("an answer the kit can't read", "maybe", "SAMPLE RATE: no answer"),
                                   ("no", "n", "SAMPLE RATE: no track playing"))]
    cases += [("no answer to any question of the Serato step", dict.fromkeys(serato), "SERATO-01", "serato", "skipped",
               lambda p: "no answer" in p["notes"] and "more" not in p["value"]),
              ("a track played, but Serato had no stream on the box", {**others, "guided.serato.rate": "n", "sim.serato_stream": "none"}, "SERATO-01", "serato",
               "failed", lambda p: "opened no stream" in p["notes"] and p["value"]["track_clean"] == "yes"),
              ("the track playing answered no, and nothing else", {**dict.fromkeys(serato), "guided.serato.rate": "n"}, "SERATO-01", "serato", "answered",
               lambda p: p["value"]["more"] == ["SAMPLE RATE: no track playing"])]
    cases += [(f"the changeover's first track, {name}", {"sim.second_mac": "yes", co + "playing": a}, "PORT-04", "changeover", "skipped",
               lambda p, w=want: w in p["notes"] and (p["value"]["stopped_at"], p["value"]["back"]) == ("playing", "not asked"))
              for name, a, want in (("no answer", None, "skipped at playing"), ("no", "n", "the first track didn't play"))]
    for name, answers, q, part, status, says in cases:
        with tempfile.TemporaryDirectory() as tmp:
            ans = pathlib.Path(tmp) / "answers.json"
            ans.write_text(json.dumps(answers))
            r = run_kit([str(KIT), "--simulate", "sl4", "--answers", str(ans), "--out", tmp],
                               capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300)
            zpath = results_zip(pathlib.Path(tmp), "rane-sl4-results-sl4")
            if not check(r.returncode == 0 and zpath.exists(), f"sl4, {name}: the run finishes, its zip written"):
                print(r.stdout[-2000:], r.stderr[-2000:])
                continue
            rec = json.loads(zipfile.ZipFile(zpath).read(f"{zpath.stem}/results.json"))["records"][q]
            got = {"value": (rec["value"] or {}).get(part) or {}, "notes": rec["notes"]}
            try:
                ok = rec["status"] == status and says(got)
            except KeyError:
                ok = False
            check(ok, f"sl4, {name}: the record is {status} and says so" + ("" if ok else f" (got {rec['status']}: {got})"))


def check_boxes(date):
    """The SL boxes' tables, each simulated: in English, in Spanish, with the loopback cable in, and with the microphone
    refused at the first capture (so the step during which it comes has what it recorded set aside) and the cable in."""
    schema = json.loads((ROOT / "tools" / "kit" / "results.schema.json").read_text())
    private = private_strings()
    for box in SL_BOXES:
        for variant in ("en", "es", "cable"):
            with tempfile.TemporaryDirectory() as tmp:
                args = [str(KIT), "--simulate", box, "--out", tmp]
                if variant == "cable":
                    (pathlib.Path(tmp) / "leave-out").write_text("listening\n")
                    args += ["--leave-out", str(pathlib.Path(tmp) / "leave-out")]
                env = dict(os.environ, UI_LANG="es") if variant == "es" else {k: v for k, v in os.environ.items() if k != "UI_LANG"}
                r = run_kit(args, capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300, env=env)
                zpath = results_zip(pathlib.Path(tmp), f"rane-{box}-results-{box}")
                res = check_box_run(box, r, zpath, schema, private, f"{box} ({variant}):", cable=variant == "cable", es=variant == "es")
                if res and variant == "cable":
                    tone = res["records"]["SYS-01"]["parts"].get("guided.tone")
                    check(tone == "answered" and "the tone comes back through the loopback cable" in [c["name"] for c in res["validation"] if c["result"] == "pass"],
                          f"{box} (cable): with the loopback cable in, the tone is measured through it, not listened for ({tone})")
                if res and variant == "en":
                    st = {}
                    for rec in res["records"].values():
                        st[rec["status"]] = st.get(rec["status"], 0) + 1
                    print(f"      {box}: " + ", ".join(f"{n} {s}" for s, n in sorted(st.items())))
        check_mic_refused(box, date, box=box, extra={"sim.mic": "refused_at_prompt"}, cable=True)
    # The steps the SL rows run reach the box only through its panel's read-only commands.
    src = (ROOT / "tools" / "kit" / "steps_box.inc.m").read_text()
    cmds = set(re.findall(r'panel(?:Start)?:@\[ @"([^"]+)"', src))
    check(cmds and cmds <= SL_PANEL_OK, f"tools/kit/steps_box.inc.m runs only the panel's read-only commands ({', '.join(sorted(cmds))})")


def check_settings():
    """The settings the mixer reports, checked before a step that needs them (steps.m, settle): one the tester forgets is
    asked for alone, and only that one; x goes on without it; and a step with no source, or a control that didn't move,
    answers nothing."""
    def run(model, answers, es=False):
        """The run's output, the keys it prompted with, and its records."""
        with tempfile.TemporaryDirectory() as tmp:
            ans = pathlib.Path(tmp) / "a.json"
            ans.write_text(json.dumps(answers))
            r = run_kit([str(KIT), "--simulate", model, "--answers", str(ans), "--out", tmp], capture_output=True, text=True,
                               stdin=subprocess.DEVNULL, timeout=300, env={**os.environ, "UI_LANG": "es" if es else "en"})
            zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-{model}")
            if not zpath.exists():
                print(r.stdout[-2000:], r.stderr[-2000:])
                return r.stdout, [], {}
            lines = r.stdout.splitlines()
            keys = [prompt_key(lines, i) for i, line in enumerate(lines) if line.startswith(">>>")]
            return r.stdout, keys, json.loads(zipfile.ZipFile(zpath).read(f"{zpath.stem}/results.json"))["records"]

    def under(keys, *steps):
        return [k for k in keys if k and k.startswith(steps)]
    forgets = {"sim.forgets": ["input1", "fader1", "xfader", "filter1", "fader2"]}
    # Every fader starts down and every selector on 1, port A's USB position (the facts' defaults). The simulated Mac is on
    # port B of the Sixty-Two, so there the selector is wrong too. known: the selector's values are.
    for model, known, wrong in (("sixty-one", False, [("fader1", 0, "up")]), ("sixty-two", True, [("input1", 1, "usb"), ("fader1", 0, "up")]),
                                ("sixty-four", True, [("fader1", 0, "up")]), ("sixty-eight", False, [("fader1", 0, "up")])):
        out, keys, recs = run(model, forgets)
        got, put_right = under(keys, "loop.setup"), [f"loop.setup.{c}.{w}" for c, _, w in wrong]
        check(got == ["loop.setup"] + put_right and recs["CH-06"]["status"] == "answered",
              f"{model}: the loopback asks for what the mixer reports wrong alone ({', '.join(c for c, _, _ in wrong)}), then works (got {got})")
        put = (recs["CH-06"]["value"] or {}).get("setup", {}).get("put_right")
        check(put == [{"control": c, "found": v, "wanted": w} for c, v, w in wrong], f"{model}: the results say what was put right (got {put})")
        got = under(keys, "in.set")
        check(recs["CH-04"]["status"] == "answered" and "in.set.fader.fader1.down" in got and "in.set.eq.fader1.up" in got
              and "in.set.selector.input1.moved" in got, f"{model}: each move of the input settings the tester forgets is asked for alone"
              + (f" (got {got})" if recs["CH-04"]["status"] != "answered" else ""))
        got = [k for k in under(keys, "in.channel", "in.clip") if k.endswith(".analogue")]
        check(bool(got) == known, f"{model}: an input step asks for the selector's input " + (f"({got})" if known else "only where its values are known: not here"))
        for es in (False, True):
            # Every one of these prompts in both languages: a tone that never comes back, a source that never plays.
            o, k_, r_ = run(model, {**forgets, "sim.tone": "lost", "sim.source": "none"}, es)
            tag = f"{model}, {'Spanish' if es else 'English'}, all going wrong:"
            check_prompts(tag, o)
            check_labels(tag, model, o)
            check_results(tag, o)
            check(under(k_, "loop.setup") == ["loop.setup"] + put_right + ["loop.setup.again"] and r_["CH-06"]["status"] == "failed",
                  f"{tag} the tone doesn't come back with everything reported right: asked to check once more, then failed (got {under(k_, 'loop.setup')})")
            check(r_["CH-03"]["parts"]["sources"] == "skipped" and r_["CH-04"]["parts"]["moves"] == "skipped" and r_["FMT-02"]["parts"]["clip"] == "skipped"
                  and {"in.channel1.again", "in.set.base.again", "in.clip.again"} <= set(k_) and "in.set.fader" not in k_,
                  f"{tag} with no source each input step asks once more, then answers nothing (CH-03 {r_['CH-03']['parts']}, CH-04 {r_['CH-04']['parts']}, "
                  f"FMT-02 {r_['FMT-02']['parts']})")
    # What hwtest asks for (sixtykit --check-loopback): the first setting that is wrong, one line, or nothing.
    def loopback(model, at, **answers):
        with tempfile.TemporaryDirectory() as tmp:
            ans = pathlib.Path(tmp) / "a.json"
            ans.write_text(json.dumps({"sim.at": at, **answers}))
            r = subprocess.run([str(KIT), "--simulate", model, "--answers", str(ans), "--check-loopback"], capture_output=True, text=True, timeout=60, cwd=tmp)
            return (r.returncode, r.stdout, [p.name for p in pathlib.Path(tmp).iterdir()])
    for model in ("sixty-one", "sixty-two", "sixty-four", "sixty-eight"):
        right = {"input1": 1, "fader1": 127, "xfader": 64, "filter1": 64, "fader2": 0, "fader3": 0, "fader4": 0}
        got = loopback(model, right)
        check(got == (0, "", ["a.json"]), f"{model}: --check-loopback: all right: nothing printed, no file written (got {got})")
        for name, v, says in ((("fader1", 0, "is down"), ("fader2", 90, "is up"), ("filter1", 0, "FILTER"))
                              + ((("input1", 2, "isn't on the position"),) if model in ("sixty-two", "sixty-four") else ())
                              + ((("xfader", 0, "rossfader"),) if model in ("sixty-one", "sixty-two") else ())):
            code, out, _ = loopback(model, {**right, name: v})
            what, bar, do = out.strip().partition("|")
            check(code == 0 and out.count("\n") == 1 and out.count("|") == 1 and says in what and do.endswith(".") and "{" not in out,
                  f"{model}: --check-loopback, {name} at {v}: {out.strip()}")
        got = loopback(model, {**right, "fader1": 0}, **{"sim.dump": "never"})
        check(got[:2] == (0, ""), f"{model}: --check-loopback, the mixer doesn't answer: nothing printed (got {got[:2]})")
    # x to the fader: the tone is tried all the same, and the set-up isn't asked about again.
    _, keys, recs = run("sixty-two", {"sim.forgets": ["fader1"], "loop.setup.fader1.up": "x"})
    check(under(keys, "loop.setup") == ["loop.setup", "loop.setup.fader1.up"] and recs["CH-06"]["status"] == "failed",
          f"x to the fader's prompt: the tone is tried, and the set-up isn't asked about again (got {under(keys, 'loop.setup')}, {recs['CH-06']['status']})")
    # The USB AUX level: up before the question, and with x no question and no answer.
    _, keys, recs = run("sixty-two", {})
    check(under(keys, "out.aux") == ["out.aux.aux.some", "out.aux"], f"the USB AUX level is turned up before the question about it (got {under(keys, 'out.aux')})")
    _, keys, recs = run("sixty-two", {"out.aux.aux.some": "x"})
    check(under(keys, "out.aux") == ["out.aux.aux.some"] and recs["CH-05"]["parts"]["aux"] == "skipped",
          f"with the USB AUX level left at 0, nothing is asked or answered (got {under(keys, 'out.aux')}, {recs['CH-05']['parts']})")
    # Another knob's wobble isn't the control moving; nor does it get into a control that did.
    _, keys, recs = run("sixty-two", {"midi.ctl.eq1": "jitter"})
    c = recs["MIDI-01"]["value"]["controls"]
    check(c["eq1"] == "skipped" and [m["number"] for m in c["filter1"]["raw"]] == [65],
          f"a knob that only wobbles doesn't end another control's step (eq1 {c['eq1'] if isinstance(c['eq1'], str) else c['eq1']['raw']})")


def check_pad_byte():
    """The SL 2's pad byte, read from the driver's log after a stream: with no stream there was nothing to log."""
    for stream, want in ((True, "answered"), (False, "skipped")):
        with tempfile.TemporaryDirectory() as tmp:
            ans = pathlib.Path(tmp) / "a.json"
            ans.write_text(json.dumps({} if stream else {"sim.stream": "none"}))
            run_kit([str(KIT), "--simulate", "sl2", "--answers", str(ans), "--out", tmp], capture_output=True, text=True,
                           stdin=subprocess.DEVNULL, timeout=300)
            zpath = results_zip(pathlib.Path(tmp), "rane-sl2-results-sl2")
            recs = json.loads(zipfile.ZipFile(zpath).read(f"{zpath.stem}/results.json"))["records"]
            got = [r["parts"]["log"] for r in recs.values() if "log" in (r.get("parts") or {})]
            check(got == [want], f"sl2: the capture's pad byte, {'after a stream' if stream else 'with no stream'}: {got}")


def check_no_host(diag):
    """With no process of its own the driver isn't loaded, whatever other drivers have, and coreaudiod is never taken for it:
    driver-host.sh, the diagnostic, and the kit's record."""
    ours, other = "Core Audio Driver (SixtyDevice.driver)", "Core Audio Driver (Other.driver)"
    a = diag.index("probe_host() {")
    fn = diag[a:diag.index("\n}\n", a) + 3]
    with tempfile.TemporaryDirectory() as tmp:
        # A stand-in pgrep: $HOSTS are the hosts' names, each one's pid its line; coreaudiod always runs, as pid 88.
        pg = pathlib.Path(tmp) / "pgrep"
        pg.write_text('#!/bin/bash\n[ "$1" = -x ] && { [ "$2" = coreaudiod ] && echo 88; exit; }\nprintf "%s\\n" "$HOSTS" | grep -nE -- "$2" | cut -d: -f1 | grep .\n')
        pg.chmod(0o755)
        for name, hosts, want in (("its own and another's", [other, ours], ("2", 0)), ("only another driver's", [other], ("", 1)), ("none at all", [], ("", 1))):
            env = {**os.environ, "HOSTS": "\n".join(hosts), "PATH": f"{tmp}:{os.environ['PATH']}"}
            r = subprocess.run([str(ROOT / "tools" / "latency" / "driver-host.sh"), "SixtyDevice.driver"], capture_output=True, text=True, env=env)
            check((r.stdout.strip(), r.returncode) == want, f"driver-host.sh, host processes: {name}: pid '{r.stdout.strip()}', exit {r.returncode}")
            procs = "".join(f" {n} 01:02:03 {h}\n" for n, h in enumerate(hosts, 1)) + " 88 03:04:05 /usr/sbin/coreaudiod\n"
            r = subprocess.run(["/bin/bash", "-c", ". tools/device.sh\nprocesses() { printf '%s' \"$PROCS\"; }\n" + fn + "probe_host"],
                               capture_output=True, text=True, cwd=ROOT, env={**os.environ, "PROCS": procs})
            line = next((x for x in r.stdout.splitlines() if x.startswith("driver_host: ")), "")
            check(line == (f"driver_host: {ours}, pid 2, running for 01:02:03" if ours in hosts else "driver_host: none (the driver isn't loaded)"),
                  f"sixtydiag, host processes: {name}: {line or r.stderr[-200:]}")
        ans = pathlib.Path(tmp) / "a.json"
        ans.write_text(json.dumps({"sim.host": "none"}))
        run_kit([str(KIT), "--simulate", "sixty-two", "--answers", str(ans), "--out", tmp], capture_output=True, text=True,
                       stdin=subprocess.DEVNULL, timeout=300)
        zpath = results_zip(pathlib.Path(tmp), "rane-sixty-results-sixty-two")
        res = json.loads(zipfile.ZipFile(zpath).read(f"{zpath.stem}/results.json"))
        rec = res["records"]["SYS-09"]
        check(rec["parts"]["host"] == "failed" and "isn't running the driver" in rec["notes"] and res["config"]["driver_host"] == "none",
              f"no host process: the kit's SYS-09 is {rec['parts']['host']}, and says so")


def check_serato_stream():
    """Serato's answers about its decks, with no stream of Serato's on the mixer: kept, but the questions aren't answered."""
    for model, qs in (("sixty-two", ("SERATO-02", "API-01")), ("sixty-four", ("SERATO-03",))):
        for stream in (True, False):
            with tempfile.TemporaryDirectory() as tmp:
                ans = pathlib.Path(tmp) / "a.json"
                ans.write_text(json.dumps({} if stream else {"sim.serato_stream": "none"}))
                run_kit([str(KIT), "--simulate", model, "--answers", str(ans), "--out", tmp], capture_output=True, text=True,
                               stdin=subprocess.DEVNULL, timeout=300)
                zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-{model}")
                recs = json.loads(zipfile.ZipFile(zpath).read(f"{zpath.stem}/results.json"))["records"]
                for q in qs:
                    part = {"SERATO-02": "decks", "API-01": "serato", "SERATO-03": "audio_device"}[q]
                    got, said = recs[q]["parts"][part], "opened no stream" in recs[q]["notes"]
                    check((got, said) == (("answered", False) if stream else ("failed", True)) and recs[q]["value"][part],
                          f"{model}: {q}, Serato with {'a' if stream else 'no'} stream on the mixer: {got}")


def check_ended_early():
    """A run the tester ends early (Ctrl-C, the window closed) still makes its zip, and can be carried on; Ctrl-C twice ends it
    at once; and the log stream the kit starts never outlives it."""
    seconds = 100000 + os.getpid()   # the stand-in for the log stream: a sleep nothing else on the Mac runs

    def streaming():
        return subprocess.run(["/usr/bin/pgrep", "-f", f"^/bin/sleep {seconds}$"], capture_output=True, text=True).stdout.split()

    def start(tmp, answers):
        ans = pathlib.Path(tmp) / "a.json"
        ans.write_text(json.dumps({"sim.log_stream": seconds, **answers}))
        return subprocess.Popen([str(KIT), "--simulate", "sixty-two", "--answers", str(ans), "--out", tmp], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                stderr=subprocess.STDOUT, text=True)

    def until(p, text):
        """The run's output up to the line holding text."""
        out = ""
        for line in p.stdout:
            out += line
            if text in line:
                break
        return out
    for sig in (signal.SIGINT, signal.SIGHUP):
        with tempfile.TemporaryDirectory() as tmp:
            tag = f"ended by {sig.name} at a prompt:"
            p = start(tmp, {"out.pair2": "nobody"})
            out = until(p, "; out.pair2)")
            was = streaming()
            p.send_signal(sig)
            rest, _ = p.communicate(timeout=120)
            zpath = results_zip(pathlib.Path(tmp), "rane-sixty-results-sixty-two")
            check(len(was) == 1 and not streaming(), f"{tag} the log stream ran, and stopped with the kit (running at the prompt: {len(was)})")
            if not check(p.returncode == 1 and zpath.exists() and "Stopped early" in whole_lines(rest), f"{tag} the zip is made, and the kit says it stopped early (exit {p.returncode})"):
                print(rest[-2000:])
                continue
            WIDE.extend(too_wide(out + rest))
            check_results(tag, whole_lines(out + rest))
            z = zipfile.ZipFile(zpath)
            res = json.loads(z.read(f"{zpath.stem}/results.json"))
            st = {x["key"]: x["status"] for x in res["steps"]}
            check(res["records"]["MIDI-01"]["status"] == "answered" and st.get("out.pairs") == "not-run" and st.get("end.diagnostic") == "done"
                  and f"{zpath.stem}/driver-log.txt" in z.namelist(),
                  f"{tag} what was found, the diagnostic and the driver's log are in it, and the step under way isn't done ({st.get('out.pairs')})")
            p = start(tmp, {})
            again = whole_lines(p.communicate(timeout=300)[0])
            res = json.loads(zipfile.ZipFile(zpath).read(f"{zpath.stem}/results.json"))
            check(p.returncode == 0 and "start.resume" in again and "-- [out.pairs]" in again and "-- [midi.controls]" not in again
                  and res["records"]["CH-01"]["status"] == "answered", f"{tag} run again, it carries on from that step (exit {p.returncode})")
            check(not streaming(), f"{tag} a run that finishes stops its log stream too")
    with tempfile.TemporaryDirectory() as tmp:
        p = start(tmp, {"out.pair2": "nobody", "sim.slow_stop": "yes"})
        until(p, "; out.pair2)")
        p.send_signal(signal.SIGINT)
        until(p, "Ending the run")
        p.send_signal(signal.SIGINT)
        p.communicate(timeout=120)
        check(p.returncode == 130 and not streaming() and not list(pathlib.Path(tmp).glob("*.zip")),
              f"Ctrl-C twice ends the kit at once, with no zip, and stops its log stream (exit {p.returncode})")


def main():
    if not KIT.exists():
        check(False, "sixtykit is built (make kit)")
        return 1
    # 1. The question table against the document.
    doc = doc_questions()
    kit = [line.split("\t") for line in subprocess.run([str(KIT), "--list-ids"], capture_output=True, text=True, check=True).stdout.splitlines()]
    check([q for q, _ in doc] == [k[0] for k in kit], f"the kit's questions are OPEN-QUESTIONS.md's, in order ({len(doc)})")
    kinds = {k[0]: k[1] for k in kit}
    diff = [q for q, kind in doc if kinds.get(q) != kind]
    check(not diff, "each question is classed as the document classes it" + (f" (not: {diff})" if diff else ""))
    # The labels no drawing shows: each a PANEL question's, which a step asks.
    unconfirmed = panel_unconfirmed()
    steps_of = {k[0]: k[2] for k in kit}
    orphan = [f"{m} {lid}" for m, labels in unconfirmed.items() for lid, ids in labels.items()
              if not ids or any(not i.startswith("PANEL-") or steps_of.get(i, "-") == "-" for i in ids)]
    check(unconfirmed and not orphan, f"every label no drawing shows names a PANEL question that a step asks "
          f"({sum(len(v) for v in unconfirmed.values())} labels)" + (f" (not: {orphan[:3]})" if orphan else ""))
    nostep = [k[0] for k in kit if k[1] in "ag" and k[2] == "-"]
    check(not nostep, "every auto and guided question has a step" + (f" (none for {nostep})" if nostep else ""))
    wrong = [k[0] for k in kit if k[1] in "un" and (k[2] != "-" or not k[3])]
    check(not wrong, "every unsafe and none question has a reason and no step" + (f" (not: {wrong})" if wrong else ""))
    counts = {c: sum(1 for _, k in doc if k == c) for c in "agun"}
    print(f"      {len(doc)} questions: {counts['a']} auto, {counts['g']} guided, {counts['u']} unsafe, {counts['n']} none")
    # 2. The safety gate.
    st = subprocess.run([str(KIT), "--self-test"], capture_output=True, text=True)
    check(st.returncode == 0 and "PASS" in st.stdout, "sixtykit --self-test")
    check_no_flasher()
    # 3. A simulated run per model.
    schema = json.loads((ROOT / "tools" / "kit" / "results.schema.json").read_text())
    inits = init_strings()
    private = private_strings()
    answers = {"midi.ctl.cue1": "x", "serato.bpm": "x"}
    skipped = ["MIDI-01", "SERATO-07"]
    date = datetime.date.today().isoformat()
    with tempfile.TemporaryDirectory() as tmp:
        ans = pathlib.Path(tmp) / "answers.json"
        ans.write_text(json.dumps(answers))
        for model in MODELS:
            out = pathlib.Path(tmp) / model
            out.mkdir()
            r = run_kit([str(KIT), "--simulate", model, "--answers", str(ans), "--out", str(out)],
                               capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300)
            zpath = results_zip(out, f"rane-sixty-results-{model}")
            if not check(r.returncode == 0 and zpath.exists(), f"{model}: the simulated run finishes and writes {zpath.name}"):
                print(r.stdout[-2000:], r.stderr[-2000:])
                continue
            res = check_zip(model, zpath, schema, inits[model], private, skipped)
            check_prompts(f"{model}:", r.stdout)
            check_results(f"{model}:", r.stdout)
            # The controls end on their own: each midi.ctl prompt watches for the change, with no Return to press, and
            # every control the simulated tester moved (all but cue1, which it can't) is captured. The record source,
            # set in a menu that may send nothing, ends with Return.
            out_lines = r.stdout.splitlines()
            ctl = [(prompt_key(out_lines, i), out_lines[i], out_lines[i + 1]) for i, line in enumerate(out_lines)
                   if line.startswith(">>>") and (prompt_key(out_lines, i) or "").startswith("midi.ctl.")]
            # Every wait ends its instruction with the keys that skip it ("[x and Return to skip]"): not a Return to end the step.
            ctl = [(k_, p.replace(" [x and Return to skip]", "").replace(" [x y Retorno para saltarlo]", ""), w) for k_, p, w in ctl]
            entered = [p[4:50] for k_, p, w in ctl
                       if not (("Return" in p and "for your answer" in w) if k_ == "midi.ctl.recsource" else ("Return" not in p and "for the change" in w))]
            moved = res["records"]["MIDI-01"]["value"]["controls"] if res else {}
            empty = [n for n, v in moved.items() if n not in ("cue1", "recsource") and not (isinstance(v, str) and v.startswith("not asked"))
                     and not (isinstance(v, dict) and v.get("raw"))]
            check(ctl and not entered and moved and not empty,
                  f"{model}: each control step ({len(ctl)}) waits for the control, with no Return (the record source with Return), and captures what it sent"
                  + (f" (not: {(entered + empty)[:3]})" if entered or empty else ""))
            plan_out = run_kit([str(KIT), "--plan", model], capture_output=True, text=True, check=True).stdout
            check_names(f"{model}:", plan_out + r.stdout)
            check_labels(f"{model}:", model, plan_out + r.stdout)
            want = {f"panel.{lid}" for lid in panel_unconfirmed().get("sixty-two" if model == "sixty-two-z" else model, {})}
            lines = r.stdout.splitlines()
            asked = {k for i, line in enumerate(lines) if line.startswith(">>>") for k in [prompt_key(lines, i)] if k and k.startswith("panel.")}
            check(want == asked, f"{model}: the tester is asked to read each label no drawing shows ({', '.join(sorted(want)) or 'none left'})"
                  + (f" (asked: {sorted(asked)})" if want != asked else ""))
            plan, steps = check_phases(f"{model}:", r.stdout, plan_out)
            if model == "sixty-eight":
                check_format_mutations(r.stdout, plan_out)
            guided = [k for k, (ph, kind, _) in plan.items() if kind == "guided" and ph != "start"]
            print(f"      {model}: {sum(1 for k, ph, _ in steps if ph == 'auto')} automatic steps first, then {len(guided)} guided "
                  f"({', '.join(f'{p} {sum(1 for k in guided if plan[k][0] == p)}' for p in ('mac', 'mixer', 'phys', 'finish'))}), "
                  f"{sum(1 for k in plan if plan[k][1] == 'auto')} automatic named in the plan")
            st = {}
            for rec in res["records"].values():
                st[rec["status"]] = st.get(rec["status"], 0) + 1
            v = res["validation"]
            print(f"      {model}: " + ", ".join(f"{n} {s}" for s, n in sorted(st.items())) +
                  f"; checks {sum(c['result'] == 'pass' for c in v)} pass, {sum(c['result'] == 'fail' for c in v)} fail, "
                  f"{sum(c['result'] == 'skip' for c in v)} skip")
            check(not any(c["result"] == "fail" for c in v), f"{model}: every check of what is built passes in the simulation")
    # 3b. Nobody at the physical steps: the group's first prompt, which watches for the unplug, sees nothing.
    with tempfile.TemporaryDirectory() as tmp:
        ans = pathlib.Path(tmp) / "answers.json"
        ans.write_text(json.dumps({"phys.idle.unplug": "nobody"}))
        r = run_kit([str(KIT), "--simulate", "sixty-eight", "--answers", str(ans), "--out", tmp],
                           capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300)
        zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-sixty-eight")
        tag = "nobody at the mixer:"
        if check(r.returncode == 0 and zpath.exists(), f"{tag} a run with nobody at the physical steps finishes, its zip written"):
            plan_out = run_kit([str(KIT), "--plan", "sixty-eight"], capture_output=True, text=True, check=True).stdout
            check_prompts(tag, r.stdout)
            check_names(tag, plan_out + r.stdout)
            check_labels(tag, "sixty-eight", plan_out + r.stdout)
            plan, steps = check_phases(tag, r.stdout, plan_out)
            top = zpath.stem
            res = json.loads(zipfile.ZipFile(zpath).read(f"{top}/results.json"))
            recs, st = res["records"], {s["key"]: s["status"] for s in res["steps"]}
            prompted = [pk for k, ph, pr in steps for pk, _ in pr if ph in ("phys", "finish")]
            check(prompted == ["phys.idle.unplug"], f"{tag} after the physical group's first prompt, nothing prompts"
                  + (f" (prompted: {prompted[:4]})" if prompted != ["phys.idle.unplug"] else ""))
            skipped = {q: recs[q] for q in ("SYS-04", "SYS-07", "SYS-03")}
            check(all(r["status"] == "skipped" and "nobody at the mixer" in r["notes"] for r in skipped.values())
                  and recs["CH-01"]["status"] != "skipped",
                  f"{tag} the physical steps' questions say skipped, nobody at the mixer, and the mixer's group ran (" + ", ".join(f"{q} {r['status']}" for q, r in skipped.items()) + f", CH-01 {recs['CH-01']['status']})")
            check(st.get("phys.replug_stream") == "not-run" and st.get("end.uninstall") == "not-run"
                  and st.get("end.analysis") == "done" and st.get("serato.open") == "done" and st.get("loop.glitch") == "done",
                  f"{tag} the guided steps after it not run; the Mac's and the mixer's groups and the whole run's analysis done")
            failed = [q for q, rec in recs.items() if rec["status"] == "failed"] + [c["name"] for c in res["validation"] if c["result"] == "fail"]
            check(not failed, f"{tag} nothing failed" + (f" ({failed[:3]})" if failed else ""))
        else:
            print(r.stdout[-2000:], r.stderr[-2000:])
    # 3b1. The settings the mixer reports, and the steps that need a source or a move.
    check_settings()
    check_ended_early()
    check_serato_stream()
    check_pad_byte()
    # 3b2. macOS refuses the kit the microphone (sim.mic: refused): every capture is silence, so no step that measures one
    # may pass a check or record an answer; each skips, saying why, and the run goes on.
    check_mic_refused("sixty-eight", date)
    # ... and refused only as the loopback's set-up captures (a "Don't Allow" left until then): that step's results are set
    # aside, and the tester isn't asked to check the set-up again.
    check_mic_refused("sixty-four", date, extra={"sim.mic": "refused_at_answer:loop.setup"})
    # ... and not told yet: the kit has it ask, and waits for the answer.
    check_mic_question()
    # 3b2b. The mixer's BPM against Serato's (SERATO-07).
    check_bpm()
    # 3b2c. Answers put right, and what isn't an answer.
    check_corrections()
    # 3b2d. What a run left out, done alone by the next.
    check_left_out()
    # 3b2e. Where the tester heard of the project.
    check_heard()
    # 3b3. The SL boxes' tables, simulated; and Serato's deck numbering in each.
    check_boxes(date)
    check_box_numbering()
    check_box_answers()
    check_which_model()
    # 3c. FMT-03 with the driver's line: the simulation logs it at the first stream's stop (sim.nonfinite).
    with tempfile.TemporaryDirectory() as tmp:
        ans = pathlib.Path(tmp) / "answers.json"
        ans.write_text(json.dumps({"sim.nonfinite": "3"}))
        r = run_kit([str(KIT), "--simulate", "sixty-two", "--answers", str(ans), "--out", tmp],
                           capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300)
        zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-sixty-two")
        if check(r.returncode == 0 and zpath.exists(), "FMT-03 with the driver's line: the run finishes, its zip written"):
            z, top = zipfile.ZipFile(zpath), zpath.stem
            rec = json.loads(z.read(f"{top}/results.json"))["records"]["FMT-03"]
            fmt = (rec["value"] or {}).get("driver_log") or {}
            ev = z.read(f"{top}/captures/driver-log-capture.txt").decode()
            check(rec["status"] == "answered" and fmt.get("nonfinite_samples") == 3 and fmt.get("streams_with_nonfinite") == 1
                  and (fmt.get("samples_seen") or 0) > 3 and len(fmt.get("lines", [])) == 1
                  and "capture: assumption broken: 3 of " in fmt["lines"][0] and fmt["lines"][0] in ev,
                  f"FMT-03 with the driver's line: answered, 3 non-finite of {fmt.get('samples_seen')} samples in 1 of {fmt.get('streams')} streams, "
                  "the line in the record and its evidence")
        else:
            print(r.stdout[-2000:], r.stderr[-2000:])
    # 3c0. The changeover between two DJs: whole, with a "no" and a control that still comes here, cut short, and declined.
    q = ["first_heard", "plays_on_as_it_connects", "plays_on_as_serato_opens", "both_heard", "marked_in_use", "controls_follow", "plays_on_as_first_leaves"]
    whole = ["ready", "setup", "first_heard", "connect", "plays_on_as_it_connects", "plays_on_as_serato_opens", "both_heard", "marked_in_use",
             "controls_follow", "leave.unplug", "plays_on_as_first_leaves", "quit", "leave.replug", "end"]
    for name, model, answers, prompts, status, result, note in (
            ("whole", "sixty-two", {"sim.second_mac": "yes"}, whole, "answered", "pass", ""),
            ("whole", "sixty-four", {"sim.second_mac": "yes"}, whole, "answered", "pass", ""),
            ("a no", "sixty-four", {"sim.second_mac": "yes", "phys.change.plays_on_as_it_connects": "n", "sim.controls_here": "yes"}, whole, "answered", "fail", ""),
            ("nothing heard", "sixty-four", {"sim.second_mac": "yes", "phys.change.first_heard": "n"}, ["ready", "setup", "first_heard", "quit"], "skipped", None,
             "the first Mac's track wasn't heard"),
            ("no answer about the track", "sixty-four", {"sim.second_mac": "yes", "phys.change.first_heard": None}, ["ready", "setup", "first_heard", "quit"],
             "skipped", None, "no answer about the first Mac's track"),
            ("not unplugged", "sixty-two", {"sim.second_mac": "yes", "phys.change.leave.unplug": "x"},
             [p for p in whole if p not in ("plays_on_as_first_leaves", "leave.replug")], "partial", "skip", ""),
            ("declined", "sixty-four", {"phys.change.ready": "n"}, ["ready"], "skipped", None, "the tester answered no"),
            ("no second Mac", "sixty-four", {}, ["ready"], "skipped", None, "not run: no answer")):
        with tempfile.TemporaryDirectory() as tmp:
            ans = pathlib.Path(tmp) / "answers.json"
            ans.write_text(json.dumps(answers))
            r = run_kit([str(KIT), "--simulate", model, "--answers", str(ans), "--out", tmp],
                               capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300)
            zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-{model}")
            tag = f"the changeover, {name} ({model}):"
            if not check(r.returncode == 0 and zpath.exists(), f"{tag} the run finishes, its zip written"):
                print(r.stdout[-2000:], r.stderr[-2000:])
                continue
            z, top = zipfile.ZipFile(zpath), zpath.stem
            res = json.loads(z.read(f"{top}/results.json"))
            rec, lines = res["records"]["SERATO-08"], r.stdout.splitlines()
            got = [k_[len("phys.change."):] for i, line in enumerate(lines) if line.startswith(">>>") for k_ in [prompt_key(lines, i)]
                   if k_ and k_.startswith("phys.change.")]
            check(got == prompts and rec["status"] == status, f"{tag} {len(prompts)} prompts in order, the record {status}"
                  + (f" (got {got}, {rec['status']})" if got != prompts or rec["status"] != status else ""))
            if note:
                check(note in rec["notes"], f"{tag} the record's notes say {note!r}" + ("" if note in rec["notes"] else f" (got {rec['notes']!r})"))
            checks = [c["result"] for c in res["validation"] if c["name"].startswith("two DJs change over")]
            check(checks == ([result] if result else []), f"{tag} the check says {result or 'nothing'}" + (f" (got {checks})" if checks != ([result] if result else []) else ""))
            check_prompts(tag, r.stdout)
            check_names(tag, r.stdout)
            check_labels(tag, model, r.stdout)
            if status in ("answered", "partial"):
                v = rec["value"]["changeover"]
                want = {n: None if n not in prompts else answers.get(f"phys.change.{n}") != "n" for n in q}
                ch = 117 if model == "sixty-two" else 118
                knobs = [(m["cc"], m["after_the_turn"]) for m in v["knob_messages"]]
                here = v["control_messages_here_while_the_other_macs_turned"]
                check({n: v[n] for n in q} == want and knobs == [(ch, True)] and here == (1 if "sim.controls_here" in answers else 0),
                      f"{tag} each answer, the knob's message (CC {ch}) and {here} control message(s) of the other Mac's channel here"
                      + (f" ({v})" if {n: v[n] for n in q} != want or knobs != [(ch, True)] else ""))
                cap = z.read(f"{top}/captures/changeover.txt").decode()
                check(" 49 " in cap and "hidi:" not in cap, f"{tag} the second Mac's arrival is captured, and none of the mixer's MIDI")
            # A second Mac left on the mixer, or Serato left open, would spoil the steps after it.
            after = {s_["key"]: s_["status"] for s_ in res["steps"]}
            check(after.get("phys.sl_box") == "done" and after.get("end.diagnostic") == "done", f"{tag} the steps after it run")
    # 3c1. The Sixty-Four's beat clock is no answer. With its clock running and no state dump (sim.dump), and the clock
    # passed on to CoreMIDI too (sim.beat_clock_send), every check that waits for the dump fails; with the dump as well,
    # each passes and only the dump's own reports are counted.
    for name, answers in (("clock and no state dump", {"sim.dump": "never", "sim.beat_clock_send": "on"}),
                          ("clock and the state dump", {"sim.beat_clock_send": "on"})):
        with tempfile.TemporaryDirectory() as tmp:
            ans = pathlib.Path(tmp) / "answers.json"
            ans.write_text(json.dumps(answers))
            r = run_kit([str(KIT), "--simulate", "sixty-four", "--answers", str(ans), "--out", tmp],
                               capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300)
            zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-sixty-four")
            tag = f"{name}:"
            if not check(r.returncode == 0 and zpath.exists(), f"{tag} the run finishes, its zip written"):
                print(r.stdout[-2000:], r.stderr[-2000:])
                continue
            z, top = zipfile.ZipFile(zpath), zpath.stem
            res = json.loads(z.read(f"{top}/results.json"))
            dumps = "sim.dump" not in answers
            rec = {q: res["records"][q]["value"] or {} for q in ("START-03", "START-04", "MIDI-01", "MIDI-05", "MIDI-09", "LAT-03", "SYS-01", "SYS-03", "SYS-04")}
            clock = rec["MIDI-09"]["to_host"]["f8_bytes"]
            check(clock > 1000, f"{tag} the mixer's clock ran the whole time ({clock} F8s)")
            v = {c["name"]: (c["result"], c["detail"]) for c in res["validation"]}
            for c in ("the mixer answers the state request (F0 17 04 F7)", "MIDI through CoreMIDI, both ways", "the mixer after the Mac sleeps"):
                check(v[c][0] == ("pass" if dumps else "fail"), f"{tag} '{c}' {'passes' if dumps else 'fails'} ({v[c][0]}: {v[c][1]})")
            # How many of each wait's requests were answered.
            got = {"START-03": rec["START-03"]["replug"]["answered"], "LAT-03 through CoreMIDI": rec["LAT-03"]["round_trip"]["answered"],
                   "SYS-01": rec["SYS-01"]["coremidi_round_trip"]["answered_of_10"], "SYS-03": int(rec["SYS-03"]["after_restart"]["coremidi_answered"]),
                   "SYS-04 after the wake": int(rec["SYS-04"]["sleep"]["answered_after_driver_check"])}
            check(all(n > 0 for n in got.values()) if dumps else not any(got.values()) and rec["START-04"]["after_connect"]["first_answered_s"] is None,
                  f"{tag} {'every wait is answered' if dumps else 'no wait takes the clock for an answer'} ({got})")
            # The reports counted are the dump's: as many as the evidence file has with a message in them.
            lines = [l.split("hidi: ", 1)[1].split() for l in z.read(f"{top}/captures/state-dump.txt").decode().splitlines() if "hidi: " in l]
            real = sum(any(int(b, 16) < 0xF8 for b in l) for l in lines)
            n = (rec["MIDI-01"]["state_dump"]["reports"], rec["START-03"]["dump_after_0x36"]["reports"])
            check(n == (real, real) and len(lines) > real and (real > 0) == dumps,
                  f"{tag} the state dump's reports are counted without the clock's ({n[0]} and {n[1]}, of {len(lines)} in all, {real} with a message)")
            each = {e["sent"]: e["reports"] for e in rec["MIDI-05"]["each_alone"]}
            check(each.pop("f0 17 04 f7") == real and not any(each.values()),
                  f"{tag} MIDI-05 counts no report after a message the mixer answers with nothing ({each})")
    # 3c1b. SYS-01 follows the MIDI driver's line about lost notifications (sim.safety_net): failed in that part with
    # the line from this driver, answered with none or with an older driver's, left in the log from before an install.
    for said, want in (("now", "failed"), ("older", "answered"), ("none", "answered")):
        with tempfile.TemporaryDirectory() as tmp:
            ans = pathlib.Path(tmp) / "answers.json"
            ans.write_text(json.dumps({"sim.safety_net": said}))
            r = run_kit([str(KIT), "--simulate", "sixty-four", "--answers", str(ans), "--out", tmp],
                               capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300)
            zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-sixty-four")
            tag = f"the safety net's line, {said}:"
            if not check(r.returncode == 0 and zpath.exists(), f"{tag} the run finishes, its zip written"):
                print(r.stdout[-2000:], r.stderr[-2000:])
                continue
            z, top = zipfile.ZipFile(zpath), zpath.stem
            rec = json.loads(z.read(f"{top}/results.json"))["records"]["SYS-01"]
            line = "safety-net read" in z.read(f"{top}/driver-log.txt").decode()
            got = (rec["parts"]["no_safety_net"], rec["status"], rec["value"]["no_safety_net"]["safety_net_line"])
            check(got == (want, "answered" if want == "answered" else "partial", want == "failed") and line == (said != "none"),
                  f"{tag} SYS-01's part is {want} ({got}; the line {'is' if line else 'is not'} in the log)")
    # 3c1c. HS-05's is_the_answer and PORT-01's location_differs_from_A follow what the mixer does: the handshake's answer
    # comes first, or the state dump's BPM sysex does (sim.bpm_sysex); the two jacks are two USB locations, or one
    # (sim.usb_location).
    for name, answers, want in (("the answer first, two locations", {}, (True, True)),
                                ("the BPM sysex first, one location", {"sim.bpm_sysex": "on", "sim.usb_location": "same"}, (False, False))):
        with tempfile.TemporaryDirectory() as tmp:
            r = run_sim("sixty-four", answers, tmp)
            zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-sixty-four")
            if not check(r.returncode == 0 and zpath.exists(), f"{name}: the run finishes, its zip written"):
                print(r.stdout[-2000:], r.stderr[-2000:])
                continue
            recs = json.loads(zipfile.ZipFile(zpath).read(f"{zpath.stem}/results.json"))["records"]
            jacks = recs["PORT-01"]["value"]["jacks"]
            got = (recs["HS-05"]["value"]["after_init"]["is_the_answer"], jacks["B"]["location_differs_from_A"])
            check(got == want and jacks["A"]["location_differs_from_A"] is None,
                  f"{name}: is_the_answer and location_differs_from_A are {want} (got {got})")
    # 3c1c2. USB-06 on a macOS that keeps no counts for its USB ports (sim.ports): skipped, saying so.
    with tempfile.TemporaryDirectory() as tmp:
        r = run_sim("sixty-one", {"sim.ports": "none"}, tmp)
        zpath = results_zip(pathlib.Path(tmp), "rane-sixty-results-sixty-one")
        if check(r.returncode == 0 and zpath.exists(), "no counts for the USB ports: the run finishes, its zip written"):
            rec = json.loads(zipfile.ZipFile(zpath).read(f"{zpath.stem}/results.json"))["records"]["USB-06"]
            check(rec["parts"]["ports"] == "skipped" and "ports: no counts at the start: this macOS gives no counts for them" in rec["notes"],
                  f"no counts for the USB ports: USB-06's part is skipped, with that reason (got {rec['parts']}, {rec['notes']!r})")
        else:
            print(r.stdout[-2000:], r.stderr[-2000:])
    # 3c1c3. USB-06's question: asked once, at the end, only where the driver's log has a disconnect no step accounts for, and
    # each answer kept. A Mac that cuts its ports' power in sleep, or two models swapped, isn't one. Nobody is asked where
    # nobody is there or the kit has stopped, and a run carried on after the stop asks then.
    def unplugged(model, answers, es=False, out=None):
        """The run's USB-06 part, its status and notes, and how often the question was asked; its first line."""
        with tempfile.TemporaryDirectory() as tmp:
            out = out or tmp
            ans = pathlib.Path(tmp) / "a.json"
            ans.write_text(json.dumps(answers))
            r = run_kit([str(KIT), "--simulate", model, "--answers", str(ans), "--out", str(out)], capture_output=True, text=True,
                               stdin=subprocess.DEVNULL, timeout=300, env={**os.environ, "UI_LANG": "es" if es else "en"})
            zpath = results_zip(pathlib.Path(out), f"rane-sixty-results-{model}")
            if not zpath.exists():
                return r.stdout[-2000:] + r.stderr[-2000:]
            rec = json.loads(zipfile.ZipFile(zpath).read(f"{zpath.stem}/results.json"))["records"]["USB-06"]
            check_prompts(f"USB-06's question ({model}, {answers}):", r.stdout)
            v = (rec["value"] or {}).get("unplugged") or {}
            asked = re.findall(r"^>>> (.*)\n    \(waits for your answer; end\.unplugged\)$", r.stdout, re.M)
            return rec["parts"]["unplugged"], v.get("disconnects", 0) - v.get("expected", 0), v.get("tester_unplugged_it", "not asked"), len(asked), (asked or [""])[0], rec["notes"]
    en = "Did you unplug the mixer? It was disconnected during the test. "
    es_ = "¿Has desconectado el mezclador? Se desconectó durante la prueba. "
    for what, model, answers, es, want in (
            ("one drop, unplugged", "sixty-one", {"sim.drops": 1, "end.unplugged": "y"}, False, ("answered", 1, True, 1, en)),
            ("two drops, not unplugged", "sixty-four", {"sim.drops": 2, "end.unplugged": "n"}, False, ("answered", 2, False, 1, en)),
            ("one drop, no answer, in Spanish", "sixty-one", {"sim.drops": 1, "end.unplugged": None}, True, ("partial", 1, None, 1, es_)),
            ("a sleep that cuts the ports' power", "sixty-one", {"sim.sleep": "unpowered"}, False, ("answered", 0, "not asked", 0, "")),
            ("two DJs changing over", "sixty-two", {"sim.second_mac": "yes"}, False, ("answered", 0, "not asked", 0, "")),
            ("a USB 1.1 hub", "sixty-one", {"phys.usb11.unplug": "ok"}, False, ("answered", 0, "not asked", 0, "")),
            ("nobody at the mixer", "sixty-one", {"sim.drops": 1, "phys.idle.unplug": "nobody"}, False, ("partial", 1, None, 0, "")),
            ("a log that can't be read", "sixty-one", {"sim.log": "unreadable"}, False, ("skipped", 0, "not asked", 0, "")),
            ("no driver device", "sixty-one", {"sim.driver_device": "never"}, False, ("skipped", 0, "not asked", 0, ""))):
        got = unplugged(model, answers, es)
        check(got[:4] == want[:4] and got[4].startswith(want[4]), f"USB-06's question: {what}: {want[:4]}" + ("" if got[:4] == want[:4] else f" (got {got})"))
    with tempfile.TemporaryDirectory() as tmp:
        first = unplugged("sixty-one", {"sim.drops": 1, "phys.idle.replug": "x"}, out=tmp)
        second = unplugged("sixty-one", {"end.unplugged": "n"}, out=tmp)
        check(first[:4] == ("partial", 1, None, 0) and "the kit had stopped" in first[5] and second[:4] == ("answered", 1, False, 1),
              f"USB-06's question: a safety stop doesn't ask, and the run carried on asks of the stopped session's drop (got {first}, {second})")
    # 3c1d. A system log that can't be read (sim.log) isn't one with nothing in it: what SYS-01 and FMT-03 read in it isn't
    # known. And the diagnostic says so in each section that reads it, with a stand-in for `log show` that refuses.
    with tempfile.TemporaryDirectory() as tmp:
        r = run_sim("sixty-four", {"sim.log": "unreadable"}, tmp)
        zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-sixty-four")
        if check(r.returncode == 0 and zpath.exists(), "a log that can't be read: the run finishes, its zip written"):
            recs = json.loads(zipfile.ZipFile(zpath).read(f"{zpath.stem}/results.json"))["records"]
            got = (recs["SYS-01"]["parts"]["no_safety_net"], recs["SYS-01"]["value"]["no_safety_net"]["safety_net_line"], recs["FMT-03"]["parts"]["driver_log"])
            check(got == ("partial", None, "partial"), f"a log that can't be read: SYS-01's and FMT-03's parts from it are partial, not answered (got {got})")
        else:
            print(r.stdout[-2000:], r.stderr[-2000:])
        diag = (ROOT / DIAG).read_text()
        parts = [diag[diag.index(a):diag.index("\n}\n", diag.index(a)) + 3] for a in ("syslog() {", "probe_host_log() {")]
        lines = [l for l in diag.splitlines() if re.match(r"(driver_lines|probe_log)\(\) \{ ", l)]
        code = "\n".join([". tools/device.sh; . tools/facts.sh; SINCE=", parts[0].replace("/usr/bin/log show", "refuse")] + lines
                          + [parts[1], "refuse() { echo 'Could not open the log' >&2; return 64; }", 'DRIVER_LINES=$(driver_lines); probe_log; probe_host_log'])
        out = subprocess.run(["/bin/bash", "-c", code], capture_output=True, text=True, cwd=ROOT).stdout
        check(out == "(the system log couldn't be read: Could not open the log)\n" * 2,
              f"sixtydiag: a log that can't be read: the driver's log section and the host's each say so ({out!r})")
        # A log that reads but names no host process: the host's section says it found none.
        code = code.replace("refuse() { echo 'Could not open the log' >&2; return 64; }", "refuse() { :; }")
        out = subprocess.run(["/bin/bash", "-c", code], capture_output=True, text=True, cwd=ROOT).stdout
        check(out.endswith("no host process found in the driver's log\n") and "couldn't be read" not in out,
              f"sixtydiag: a log that names no host: the host's section finds none in it ({out!r})")
    # 3c2. Serato still running after the tester's Return: the kit says so and asks again, at the start and after the
    # Serato steps, until it has quit (sim.serato_stays: how many Returns each prompt takes).
    with tempfile.TemporaryDirectory() as tmp:
        ans = pathlib.Path(tmp) / "answers.json"
        ans.write_text(json.dumps({"sim.serato_stays": {"start.quit": 1, "serato.quit": 2}}))
        r = run_kit([str(KIT), "--simulate", "sixty-eight", "--answers", str(ans), "--out", tmp],
                           capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300)
        zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-sixty-eight")
        tag = "Serato still running:"
        if check(r.returncode == 0 and zpath.exists(), f"{tag} the run finishes, its zip written"):
            check_prompts(tag, r.stdout)
            asked = {key: len(re.findall(rf"^    \(waits for your answer; {re.escape(key)}\)$", r.stdout, re.M))
                     for key in ("start.quit", "serato.quit")}
            still = r.stdout.count(">>> Serato DJ Pro is still running. Quit it")
            check(asked == {"start.quit": 2, "serato.quit": 3} and still == 3,
                  f"{tag} asked again while it runs: start.quit {asked['start.quit']} times, serato.quit {asked['serato.quit']}, "
                  f"'still running' {still} (want 2, 3, 3)")
            check("what it sends the mixer may show" not in r.stdout, f"{tag} once it has quit, no warning that it still runs")
        else:
            print(r.stdout[-2000:], r.stderr[-2000:])
    # 3c3. Serato DJ Pro found by its bundle ID, not by its name (sim.serato_copies, sim.serato_opened): the kit opens the
    # 2.5.5 copy and says which and where, in English and Spanish, the prompt asks the person to open it only if macOS
    # didn't (sim.serato_open), and SERATO-01 names the copy that ran; another version opened
    # skips the Serato questions with no question asked, and still asks to quit it; no 2.5.5 skips before any prompt,
    # with the versions found.
    renamed = [{"version": "5.1.0", "path": "/Applications/Serato DJ Pro.app"},
               {"version": "2.5.5", "path": "/Applications/_Serato DJ Pro 2.5.5.app"}]
    for name, answers, lang in (
            ("renamed 2.5.5", {"sim.serato_copies": renamed}, "en"),
            ("renamed 2.5.5, macOS doesn't open it", {"sim.serato_copies": renamed, "sim.serato_open": "no"}, "en"),
            ("renamed 2.5.5, in Spanish", {"sim.serato_copies": renamed}, "es"),
            ("2.5.5 in a folder in ~", {"sim.serato_copies": [{"version": "2.5.5", "path": "~/Old Serato/Serato DJ Pro.app"}]}, "en"),
            ("another version opened", {"sim.serato_copies": renamed, "sim.serato_opened": "5.1.0"}, "en"),
            ("no 2.5.5", {"sim.serato_copies": renamed[:1]}, "en"),
            ("another version opened, Sixty-Four", {"sim.serato_copies": renamed, "sim.serato_opened": "5.1.0"}, "en")):
        model = "sixty-four" if name.endswith("Sixty-Four") else "sixty-eight"
        with tempfile.TemporaryDirectory() as tmp:
            ans = pathlib.Path(tmp) / "answers.json"
            ans.write_text(json.dumps(answers))
            env = {k: v for k, v in os.environ.items() if k != "UI_LANG"}
            if lang == "es":
                env["UI_LANG"] = "es"
            r = run_kit([str(KIT), "--simulate", model, "--answers", str(ans), "--out", tmp],
                               capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300, env=env)
            zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-{model}")
            tag = f"Serato by bundle ID, {name}:"
            if not check(r.returncode == 0 and zpath.exists(), f"{tag} the run finishes, its zip written"):
                print(r.stdout[-2000:], r.stderr[-2000:])
                continue
            check_prompts(tag, r.stdout)
            res = json.loads(zipfile.ZipFile(zpath).read(f"{zpath.stem}/results.json"))
            recs = res["records"]
            # The summary's Time line, in the run's language (docs/PHRASES.md, section 2).
            time_re = (rf"Tiempo: \d+\.\d min en total; \d+\.\d min de ellos con el {MODEL_TITLE[model]}\." if lang == "es"
                       else rf"Time: \d+\.\d min in all; \d+\.\d min of it with the {MODEL_TITLE[model]}\.")
            tline = [l for l in zipfile.ZipFile(zpath).read(f"{zpath.stem}/summary.txt").decode().splitlines()
                     if l.startswith(("Time:", "Tiempo:"))]
            check(len(tline) == 1 and re.fullmatch(time_re, tline[0]), f"{tag} summary.txt's Time line is in the run's language"
                  + (f" ({tline})" if not (len(tline) == 1 and re.fullmatch(time_re, tline[0])) else f": {tline[0]}"))
            asked = {key for key in ("serato.open", "serato.offer", "serato.numbering", "serato.quit")
                     if re.search(rf"^    \(waits for your answer; {re.escape(key)}\)$", r.stdout, re.M)}
            # Each part's notes lead with its name ("serato: ..."); HS-07 and SERATO-03 are the Sixty-Four's only.
            qs = ("SERATO-01", "HS-07", "SERATO-03") if model == "sixty-four" else ("SERATO-01",)
            notes = {q: (recs[q]["status"], recs[q]["notes"].split(": ", 1)[-1]) for q in qs}
            versions = res["config"].get("serato_version")
            if name.startswith("renamed"):
                # The kit opens the copy, and says which; the person opens it only if macOS doesn't (Ben, 2026-12-17).
                said = "Abriendo _Serato DJ Pro 2.5.5 desde Aplicaciones." if lang == "es" else "Opening _Serato DJ Pro 2.5.5 from Applications."
                want = (">>> Open _Serato DJ Pro 2.5.5 from Applications now, with the mixer connected." if "doesn't open" in name
                        else ">>> _Serato DJ Pro 2.5.5 se está abriendo, con el mezclador conectado." if lang == "es"
                        else ">>> _Serato DJ Pro 2.5.5 is opening, with the mixer connected.")
                want = said + "\n" in r.stdout and want
                check(want and want in r.stdout and asked >= {"serato.open", "serato.offer", "serato.quit"}
                      and notes["SERATO-01"] == ("answered", "Serato DJ Pro 2.5.5 at /Applications/_Serato DJ Pro 2.5.5.app")
                      and versions == "5.1.0, 2.5.5",
                      f"{tag} the kit says which copy it opens, the prompt names it ('{(want or '')[4:40]}...'), SERATO-01 the copy that ran, the config both versions "
                      f"({notes['SERATO-01']}, {versions!r})")
            elif name.startswith("2.5.5 in a folder"):
                want = ">>> Serato DJ Pro is opening, with the mixer connected."
                check("Opening Serato DJ Pro from ~/Old Serato.\n" in r.stdout and want in r.stdout
                      and notes["SERATO-01"] == ("answered", "Serato DJ Pro 2.5.5 at ~/Old Serato/Serato DJ Pro.app"),
                      f"{tag} the kit says where it opens it from, the home folder as ~, and SERATO-01 names it ({notes['SERATO-01']})")
            elif name.startswith("another version opened"):
                why = "Serato DJ Pro 5.1.0 was opened, not 2.5.5"
                check(all(n == ("skipped", why) for n in notes.values()) and asked == {"serato.open", "serato.quit"},
                      f"{tag} the Serato questions skipped, '{why}', none asked, and it is asked to quit ({sorted(asked)}, {notes})")
            else:
                why = "no copy of Serato DJ Pro 2.5.5 on this Mac (found: 5.1.0)"
                check(all(n == ("skipped", why) for n in notes.values()) and not asked & {"serato.open", "serato.offer", "serato.quit"},
                      f"{tag} skipped before any prompt, '{why}' ({sorted(asked)}, {notes['SERATO-01']})")
    # 3c4. Every path leaves the tester one file to attach (Ben, 2026-12-07: "simple and foolproof").
    check_one_file(date)
    # 3d. The language, and the kit's time as the download gives it.
    check_language_and_time()
    check_columns()
    # 4. The ingest helper on a simulated zip: every question shown, a [measured] tag drafted, nothing changed.
    with tempfile.TemporaryDirectory() as tmp:
        ans = pathlib.Path(tmp) / "answers.json"
        ans.write_text("{}")
        run_kit([str(KIT), "--simulate", "sixty-four", "--answers", str(ans), "--out", tmp],
                       capture_output=True, stdin=subprocess.DEVNULL, timeout=300)
        zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-sixty-four")
        watched = [p for p in sorted((ROOT / "docs").glob("*.md")) + [ROOT / "plugin" / "SixtyModels.h"]]
        before = {p: p.read_bytes() for p in watched}
        ingest = [sys.executable, "-I", str(ROOT / "tools" / "kit" / "ingest.py")]
        refused = subprocess.run(ingest + [str(zpath)], capture_output=True, text=True)
        check(refused.returncode == 1 and "simulated" in refused.stdout, "ingest refuses a simulated run without --allow-simulated")
        r = subprocess.run(ingest + [str(zpath), "--allow-simulated", "--issue", "123"], capture_output=True, text=True)
        shown = re.findall(r"^([A-Z]+-\d\d)  ", r.stdout, re.M)
        check(r.returncode == 0 and shown == [q for q, _ in doc_questions()], f"ingest shows every question, in the document's order ({len(shown)})")
        check("[measured: Sixty-Four, firmware 1.11, macOS 27.0.1, Apple silicon (Mac14,2), USB port A, connected directly" in r.stdout
              and "issue #123]" in r.stdout and "used in: " in r.stdout, "ingest drafts the [measured] tag and names where each answer goes")
        check(all(p.read_bytes() == before[p] for p in watched), "ingest changes no file")
        bad = pathlib.Path(tmp) / "bad.zip"
        with zipfile.ZipFile(zpath) as zin, zipfile.ZipFile(bad, "w") as zout:
            for n in zin.namelist():
                data = zin.read(n)
                if n.endswith("/results.json"):
                    j = json.loads(data)
                    j["records"]["USB-01"]["status"] = "probably"
                    data = json.dumps(j).encode()
                zout.writestr(n, data)
        r = subprocess.run(ingest + [str(bad), "--allow-simulated"], capture_output=True, text=True)
        check(r.returncode == 1 and "schema" in r.stdout, "ingest refuses a results.json that doesn't match the schema")
    # A run against a debug driver's simulator: SIMULATED everywhere, and refused by ingest. A run against a replay
    # in it: SIMULATED REPLAY everywhere, and refused by ingest even with --allow-simulated.
    for flag, prefix, stamp, what in (("--driver-simulator", "SIMULATED-", "SIMULATED", "the driver's simulator"),
                                      ("--driver-replay", "SIMULATED-REPLAY-", "SIMULATED REPLAY", "a replay in the driver's simulator")):
        with tempfile.TemporaryDirectory() as tmp:
            ans = pathlib.Path(tmp) / "answers.json"
            ans.write_text("{}")
            r = run_kit([str(KIT), "--simulate", "sixty-eight", flag, "--answers", str(ans), "--out", tmp],
                               capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300)
            zpath = results_zip(pathlib.Path(tmp), f"rane-sixty-results-{prefix}sixty-eight")
            if not check(r.returncode == 0 and zpath.exists(), f"{what}: the run finishes and writes {zpath.name}"):
                print(r.stdout[-2000:], r.stderr[-2000:])
                continue
            z = zipfile.ZipFile(zpath)
            top = zpath.stem
            res = json.loads(z.read(f"{top}/results.json"))
            errors = load("kitschema").validate(res, schema)
            check(not errors and res["simulated"] is True and res["config"].get("simulator", "").startswith(stamp + ":"),
                  f"{what}: results.json matches the schema, says simulated, and its config's simulator is stamped {stamp}")
            check(all(rec["notes"].startswith(stamp + ":") for rec in res["records"].values()),
                  f"{what}: every record's notes start {stamp}")
            check(z.read(f"{top}/summary.txt").split(b"\n")[0].find(stamp.encode() + b":") > 0, f"{what}: the summary's first line says {stamp}")
            others = [n[len(top) + 1:] for n in z.namelist() if not n.endswith("/") and n[len(top) + 1:] not in ("results.json", "summary.txt")]

            def headed(n):
                data = z.read(f"{top}/{n}")
                if n.endswith(".wav"):
                    return data[36:40] == b"LIST" and stamp.encode() + b":" in data[:400]
                if n.endswith(".json"):
                    return data.startswith(b'{\n  "SIMULATED" : "' + stamp.encode() + b":") and bool(json.loads(data))
                return data.startswith(b"# " + stamp.encode() + b":")
            misnamed = [n for n in others if not os.path.basename(n).startswith(prefix)]
            unheaded = [n for n in others if not headed(n)]
            check(others and not misnamed and not unheaded, f"{what}: every other file ({len(others)}) is named {prefix} and headed {stamp}"
                  + (f" (not: {(misnamed + unheaded)[:4]})" if misnamed or unheaded else ""))
            failed = [q for q, rec in res["records"].items() if rec["status"] == "failed"] + [c["name"] for c in res["validation"] if c["result"] == "fail"]
            check(not failed, f"{what}: the run is otherwise as the kit's simulation's: nothing failed" + (f" ({failed})" if failed else ""))
            # Against a simulated mixer only what the driver can carry is run, and the kit acts it out itself with
            # sixtysim's commands (the loopback's fader, each control): only the start is asked. A replay plays a
            # tester's reports, so there the loopback and the controls are still asked. Serato can't find it (no USB
            # device), it has no cable, panel, meters or sockets, and an install would replace the debug driver:
            # those steps are skipped, saying why.
            lines = r.stdout.splitlines()
            keys = [k for i, line in enumerate(lines) if line.startswith(">>>") for k in [prompt_key(lines, i)] if k]
            replay = flag != "--driver-simulator"
            asked = [k for k in keys if not (k.startswith("start.") or (replay and (k == "loop.setup" or k.startswith("midi.ctl"))))]
            sk, ph, ch = res["records"]["SERATO-01"], res["records"]["SYS-04"], res["records"]["CH-01"]
            check(keys and not asked and sk["status"] == ph["status"] == ch["status"] == "skipped" and "no USB device" in sk["notes"]
                  and "no USB device" in ph["notes"] and "mixer itself" in ch["notes"],
                  f"{what}: only the start{', the loopback and the controls' if replay else ''} asked ({len(keys)} prompts); Serato, "
                  f"the physical and the panel-and-meter steps are skipped, saying why" + (f" (asked: {asked[:4]})" if asked else ""))
            check_results(f"{what}:", r.stdout)
            if not replay:
                # The Sixty-Eight: the loopback's fader, each control, its four selectors and its FLEXFX buttons.
                moved = res["records"]["MIDI-01"]["value"]["controls"]
                empty = [n for n, v in moved.items() if not (isinstance(v, dict) and v.get("raw")) and not str(v).startswith("not asked")]
                said = [line for line in lines if re.match(r"^    ([a-z0-9]+: )?sent [a-z]", line)]
                check(moved and not empty and res["records"]["CH-06"]["status"] == "answered" and len(said) == 1 + sum(isinstance(v, dict) for v in moved.values()) + 4 + 1,
                      f"{what}: the kit moves the loopback's fader and each control itself ({len(said)} lines saying so), and captures "
                      f"what each sent" + (f" (not: {empty[:3]})" if empty else ""))
            refused = subprocess.run(ingest + [str(zpath)], capture_output=True, text=True)
            if flag == "--driver-simulator":
                check(refused.returncode == 1 and "simulated run" in refused.stdout and "sixtysim" in refused.stdout,
                      "ingest refuses a run against the driver's simulator, naming it")
            else:
                allowed = subprocess.run(ingest + [str(zpath), "--allow-simulated"], capture_output=True, text=True)
                check(refused.returncode == 1 and allowed.returncode == 1 and "replay" in allowed.stdout and "[measured" not in allowed.stdout,
                      "ingest refuses a run against a replay, even with --allow-simulated, and drafts no tag")

    # 4b. The run-through's answer limit: honoured against the driver's simulator, ignored otherwise. The terminal
    # stays open (a pipe nobody writes), so only the limit can end the wait.
    with tempfile.TemporaryDirectory() as tmp:
        ans = pathlib.Path(tmp) / "answers.json"
        ans.write_text(json.dumps({"start.quit": "nobody"}))
        env = dict(os.environ, SIXTYKIT_ASK_WAIT="1")
        tag = "the run-through's answer limit:"
        for flag in ("--driver-simulator", None):
            rfd, wfd = os.pipe()
            try:
                r = run_kit([str(KIT), "--simulate", "sixty-eight"] + ([flag] if flag else []) + ["--answers", str(ans), "--out", tmp],
                                   capture_output=True, text=True, stdin=rfd, timeout=300 if flag else 10, env=env)
                out, finished = r.stdout, r.returncode == 0
            except subprocess.TimeoutExpired as e:
                out, finished = whole_lines(e.stdout.decode() if isinstance(e.stdout, bytes) else e.stdout or ""), False
            finally:
                os.close(rfd)
                os.close(wfd)
            lines = out.splitlines()
            at = next((i for i, line in enumerate(lines) if line == "    (waits for your answer; start.quit)"), None)
            late = at is not None and at + 1 < len(lines) and lines[at + 1] == "    (no answer within 1 s: the run goes on as if x was typed)"
            if flag:
                check(finished and late, f"{tag} against the driver's simulator, start.quit's wait runs out after 1 s, says so after the prompt, and the run finishes")
                check_prompts(tag, out)
            else:
                check(not finished and at is not None and not late and "no answer within" not in out,
                      f"{tag} without the driver's simulator, start.quit still waits for the person")

    # 5. The diagnostic, run whole with stand-ins: its sections, and nothing private.
    home, users, serials = private
    diag = (ROOT / DIAG).read_text()
    helpers = lambda t: t[t.index("# Serato DJ Pro's copies on this Mac"):t.index("\n}\n", t.index("serato_from() {")) + 3]
    check_no_host(diag)
    check(helpers(diag) == helpers((ROOT / "tools" / "validate.sh").read_text()), "sixtydiag: its Serato helpers are tools/validate.sh's")
    # Each model's product ID, product string and firmware, as plugin/SixtyModels.h has them [inferred: canned answers].
    canned = {"sixty-one": (17, "Rane SIXTY-ONE", "Sixty-One", "1.20"), "sixty-two": (9, "Rane SIXTY-TWO", "Sixty-Two", "2.53"),
              "sixty-four": (23, "Rane Sixty-Four", "Sixty-Four", "1.11"), "sixty-eight": (4, "Rane SIXTY-EIGHT", "Sixty-Eight", "1.40")}
    # Stand-ins put in a copy of the diagnostic before its report, after its own definitions: the registry (but the Mac's
    # serial, which the scrub must still read), the USB plane, the processes, the system log by its predicate, Serato's
    # copies, and the installed tools' folder; the kit is a stand-in beside it, as in the download.
    standins = r"""
ioreg() { case "$*" in *IOPlatformExpertDevice*) command ioreg "$@" ;; *"-c IOUSBHostDevice "*) printf '%s' "$S_DEVICE" ;; *"-c IOUSBHostInterface "*) printf '%s' "$S_IFACE" ;; esac; }
usb_tree() { printf '%s' "$S_PLANE"; }
processes() { printf '  123 03:04:05 /usr/sbin/coreaudiod\n 1890 01:02:03 Core Audio Driver (SixtyDevice.driver)\n 1891 01:02:03 Core Audio Driver (Other.driver)\n'; }
serato_copies() { printf '2.5.5\t/Applications/Serato DJ Pro.app\n'; }
syslog() {
    case $1 in
        'subsystem == "com.rane.sixty"')
            printf '2026-12-03 10:00:00.000 Df com.apple.audio.Core-Audio-Driver-Service.helper[1890:1fac7] (SixtyDevice) [com.rane.sixty:HAL] [SIXTY] %s USB connected\n' "$S_PROD"
            printf '2026-12-03 10:00:01.000 Df MIDIServer[124:457] [com.rane.sixty:MIDI] read from %s/Library on %s for %s\n' "$HOME" "$(hostname -s)" "$(id -un)" ;;
        'process == "MIDIServer"') printf '2026-12-03 10:00:02.000 Df MIDIServer[124:458] SixtyFourMidiDriver: not loaded (SIMULATED)\n' ;;
        *)
            # The host's own line and a refusal that names it; the same two from a program given its pid later, which
            # mustn't be kept; and a line that shows a search of every process's messages for refusals, which takes minutes.
            printf '%s\n' 'Timestamp               Ty Process[PID:TID]' \
                '2026-12-03 10:00:00.500 E  com.apple.audio.Core-Audio-Driver-Service.helper[1890:1fac8] (IOKit) IOServiceOpen returned 0x0 (SIMULATED)' \
                '2026-12-03 09:00:00.500 E  otherapp[1890:2b] usb OTHER-LINE' \
                '2026-12-03 10:00:00.600 E  kernel[0:3c] (Sandbox) Sandbox: com.apple.audio.(1890) deny(1) REFUSED' \
                '2026-12-03 09:00:00.600 E  kernel[0:3c] (Sandbox) Sandbox: otherapp(1890) deny(1) OTHER-REFUSED'
            case $1 in *'((processID == 0 OR process == "sandboxd") AND eventMessage CONTAINS "Sandbox" AND (eventMessage CONTAINS "(1890)"))'*) ;;
                *) echo 'com.apple.audio.Core-Audio-Driver-Service.helper[1890:1] EVERY-PROCESS-SEARCHED' ;; esac ;;
    esac
}
TOOLS=$S_TOOLS
"""
    tools = {"sixtypanel": """case $1 in --version) echo 'sixtypanel 0.0.0' ;; status) printf '  Model         : %s\\n  Firmware Ver  : %s\\n  Serial Number : XYZ123\\n  USB Port      : A\\n' "$S_PROD" "$S_FW" ;;
                 channels) echo '  Out 1-2: USB 1-2' ;; esac""",
             "sixtydump": """[ $# = 0 ] || exit 2
printf '%-17s 1cc5:%04x, bcdDevice 0x0100 (running firmware)\\nfirmware version  %s (build stamp 5f1e2210); Rane'"'"'s 2.0.0b3 driver carries %s\\n' "$S_NAME" "$S_PID" "$S_FW" "$S_FW"; exit 0""",
             "sixtykit": """[ "$1" = --probe ] || exit 2
printf 'driver_device: yes (product ID 0x%04x)\\naudio_device:\\n  rate: 48000\\nmidi_device:\\n  manufacturer: Rane\\n  other_devices: 2\\n' "$S_PID"; exit 0"""}
    heads = ["== Firmware (read-only: bcdDevice, and 0x01 through the driver)", "== The Mac", "== Installed", "== The mixer on USB (registry)",
             "== The USB path to the mixer (registry)", "== sixtypanel", "== The driver's host process", "== Serato DJ Pro", "== sixtypanel channels",
             "== sixtydump", "== The driver's audio and MIDI devices", "== Rane's MIDI plug-ins (SYS-08)",
             "== The driver's log, last 24 hours", "== The driver's host: its errors, its USB lines and sandbox refusals, last 24 hours", "== Run time", "== end"]
    with tempfile.TemporaryDirectory() as tmp:
        top = pathlib.Path(tmp) / "download"
        (top / "tools" / "kit").mkdir(parents=True)
        (top / "bin").mkdir()
        for f in ("device.sh", "facts.sh"):
            (top / "tools" / f).write_text((ROOT / "tools" / f).read_text())
        at = diag.index("\nreport() {")
        (top / "tools" / "kit" / "sixtydiag.sh").write_text(diag[:at] + standins + diag[at:])
        for name, body in tools.items():
            f = (top / "tools" / "kit" / name) if name == "sixtykit" else (top / "bin" / name)
            f.write_text("#!/bin/bash\n" + body + "\n")
            f.chmod(0o755)
        for model, (pid, prod, name, fw) in canned.items():
            out = pathlib.Path(tmp) / model
            env = {**os.environ, "S_PID": str(pid), "S_PROD": prod, "S_NAME": name, "S_FW": fw, "S_TOOLS": str(top / "bin"),
                   "S_DEVICE": f'+-o {prod}@01120000  <class IOUSBHostDevice, id 4>\n    "idProduct" = {pid}\n    "idVendor" = 7365\n    "bcdDevice" = 256\n'
                               f'    "kUSBProductString" = "{prod}"\n    "kUSBSerialNumberString" = "XYZ123"\n    "Device Speed" = 2\n',
                   "S_IFACE": f'+-o {prod}@3  <class IOUSBHostInterface, id 5>\n    "idProduct" = {pid}\n    "idVendor" = 7365\n    "bInterfaceNumber" = 3\n'
                              '    "bInterfaceClass" = 3\n    "bNumEndpoints" = 2\n',
                   "S_PLANE": f'+-o Root  <class IORegistryEntry, id 1>\n  +-o XHCI@00  <class AppleT8122USBXHCI, id 2>\n    +-o {prod}@01  <class IOUSBHostDevice, id 4>\n'
                              f'        "idVendor" = 7365\n        "idProduct" = {pid}\n        "Device Speed" = 2\n        "locationID" = 17956864\n'}
            r = subprocess.run(["/bin/bash", str(top / "tools" / "kit" / "sixtydiag.sh"), "--out", str(out)],
                               capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=120, env=env)
            files = list(out.glob("rane-sixty-diagnostic-*.txt")) if out.exists() else []
            if not check(r.returncode == 0 and len(files) == 1 and "\nDrag it into your GitHub issue.\n" in r.stdout,
                         f"sixtydiag {model}: writes one rane-sixty-diagnostic-<date>-<time>.txt, and says to drag it into the issue"):
                print(r.stdout[-1000:], r.stderr[-1000:])
                continue
            text = files[0].read_text()
            missing = [h for h in heads if h not in text]
            check(not missing, f"sixtydiag {model}: every section" + (f" (missing: {missing})" if missing else ""))
            first = text.split("\n== ")[1] if "\n== " in text else ""
            check(first.startswith("Firmware") and "(running firmware)" in first and f"firmware version  {fw} (build stamp" in first,
                  f"sixtydiag {model}: the firmware first, with the mode and the version 0x01 gave ({fw})")
            usb = text.split("== The mixer on USB (registry)", 1)[-1].split("\n== ", 1)[0]
            check(f'"idProduct" = {pid}' in usb and '"kUSBSerialNumberString" = "other"' in usb and "XYZ123" not in text
                  and '"bInterfaceNumber" = 3' in usb and "driver_device: yes" in text,
                  f"sixtydiag {model}: the mixer and its interface from the registry, its serial as other, and the kit's probe beside it")
            host = text.split("== The driver's host: its errors", 1)[-1].split("\n== ", 1)[0]
            check(re.search(r"^host pids: 1890 *$", host, re.M) is not None and "(SIMULATED)" in host,
                  f"sixtydiag {model}: the driver's host is found from its log lines (host pids: 1890), and its events listed")
            check(re.search(r" REFUSED$", host, re.M) is not None and "OTHER" not in host and "EVERY-PROCESS" not in host,
                  f"sixtydiag {model}: the host's refusals too, asked only of the kernel and sandboxd, and no line from a program given its pid")
            leaks = [x for x in [home, "/Users/"] if x in text]
            leaks += [u for u in users if re.search(r"(?<![A-Za-z0-9])" + re.escape(u) + r"(?![A-Za-z0-9])", text)]
            leaks += ["serial" for x in serials if x in text]
            check(not leaks and "<private>" in text and "~/Library" in text,
                  f"sixtydiag {model}: the planted home path, user and host name are scrubbed" + (f" (found {len(leaks)})" if leaks else ""))
    # 5b. The diagnostic's USB path, from a canned USB plane in place of ioreg's: a Sixty-Four through a hub, by the hub's IDs
    # and not its name, on a current macOS; and on macOS 12 to 15, as on a 2010 MacBook Air with macOS 12.7.6, the legacy
    # classes: the mixer an AppleUSBDevice in one of the EHCI root hub's ports, the controller from the root hub's name.
    a = diag.index("probe_usb_path() {")
    fn = diag[a:diag.index("\n}\n", a) + 3]
    planes = {
        "now": "+-o Root  <class IORegistryEntry, id 1>\n  +-o XHCI@00  <class AppleT8142USBXHCI, id 2>\n"
               "    +-o A Named Hub@01  <class IOUSBHostDevice, id 3>\n    |   \"idVendor\" = 1507\n    |   \"idProduct\" = 1552\n"
               "    |   \"Device Speed\" = 2\n    |   \"bDeviceClass\" = 9\n    |   \"locationID\" = 1048576\n"
               "      +-o Rane Sixty-Four@02  <class IOUSBHostDevice, id 4>\n          \"idVendor\" = 7365\n          \"idProduct\" = 23\n"
               "          \"Device Speed\" = 2\n          \"locationID\" = 1179648\n",
        "12": "+-o Root  <class IORegistryEntry, id 1>\n  +-o AppleUSBEHCI Root Hub Simulation@24000000  <class AppleUSBRootHubDevice, id 2>\n"
              "  | +-o FaceTime Camera (Built-in)@24600000  <class AppleUSBDevice, id 3>\n  |       \"idVendor\" = 1452\n  |       \"idProduct\" = 34064\n"
              "  | +-o Rane Sixty-Four@24100000  <class AppleUSBDevice, id 4>\n  |       \"idProduct\" = 23\n  |       \"bDeviceClass\" = 0\n"
              "  |       \"locationID\" = 605028352\n  |       \"Device Speed\" = 2\n  |       \"idVendor\" = 7365\n",
    }
    got = {}
    for k, tree in planes.items():
        code = "\n".join([". tools/device.sh", ". tools/facts.sh", "usb_tree() { printf '%s' \"$TREE\"; }", fn, "probe_usb_path"])
        got[k] = subprocess.run(["/bin/bash", "-c", code], capture_output=True, text=True, cwd=ROOT, env={**os.environ, "TREE": tree}).stdout
    want_now = ("mixer: 1cc5:0017, high speed (480 Mb/s), location ID 0x00120000\npath: through 1 hub, the mixer's side first\n"
                "  hub 1: 05e3:0610, high speed (480 Mb/s), location ID 0x00100000\ncontroller: AppleT8142USBXHCI\n")
    if not check(got["now"] == want_now, "sixtydiag: the USB path: the hub by its IDs, not its name, and the controller"):
        print(repr(got["now"]))
    want_12 = ("mixer: 1cc5:0017, high speed (480 Mb/s), location ID 0x24100000\npath: direct, in one of the Mac's own USB ports\n"
               "controller: AppleUSBEHCI\n")
    if not check(got["12"] == want_12, "sixtydiag: the USB path on macOS 12 to 15: the legacy classes, the controller from the root hub's name"):
        print(repr(got["12"]))
    # 5c. macOS's counts for those ports (--ports): the mixer's and each hub's, found by location ID, and no other port's; a
    # count this macOS doesn't have left out; no statistics at all, or no mixer: said so.
    a = diag.index("probe_usb_ports() {")
    fn = diag[a:diag.index("\n}\n", a) + 3]
    path = ("mixer: 1cc5:0017, high speed (480 Mb/s), location ID 0x00132000\npath: through 1 hub, the mixer's side first\n"
            "  hub 1: 05e3:0610, high speed (480 Mb/s), location ID 0x00130000\ncontroller: X\n")

    def port(loc, stats):
        return (f"+-o port@{loc:08x}  <class AppleUSB20HubPort, id 9>\n      \"locationID\" = {loc}\n"
                + (f"      \"port-statistics\" = {{{stats}}}\n" if stats else ""))
    blocks = (port(0x00130000, '"kPortStatPowerStateTime"={"kPowerStateOff"="0ms (0%)"},"kPortStatConnectCount"=7')
              + port(0x00131000, '"kPortStatConnectCount"=99')
              + port(0x00132000, '"kPortStatOverCurrentCount"=3,"kPortStatEOF2ViolationCurrentConnectCount"=88,"kPortStatConnectCount"=4,'
                                 '"kPortStatAddressFailureCount"=2,"kPortStatEnumerationFailureCount"=1'))
    want = ("port of mixer, location ID 0x00132000: connections 4, failed enumerations 1, failed addresses 2, overcurrents 3\n"
            "port of hub 1, location ID 0x00130000: connections 7\n")
    for what, usb, ports, expect in (
            ("the mixer's port and the hub's, by location ID", path, blocks, want),
            ("ports with no statistics", path, port(0x00132000, ""), "this macOS gives no counts for them\n"),
            ("a macOS without the ports' class", path, "", "this macOS gives no counts for them\n"),
            ("no mixer", "no mixer on USB\n", blocks, "not on USB\n")):
        code = "\n".join(["probe_usb_path() { printf '%s' \"$USB\"; }", "usb_ports() { printf '%s' \"$PORTS\"; }", fn, "probe_usb_ports"])
        out = subprocess.run(["/bin/bash", "-c", code], capture_output=True, text=True, cwd=ROOT, env={**os.environ, "USB": usb, "PORTS": ports}).stdout
        check(out == expect, f"sixtydiag: macOS's counts for the USB ports: {what}" + ("" if out == expect else f" (got {out!r})"))
    print("kittest: " + ("PASS" if not FAILS else f"FAIL ({len(FAILS)})"))
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
