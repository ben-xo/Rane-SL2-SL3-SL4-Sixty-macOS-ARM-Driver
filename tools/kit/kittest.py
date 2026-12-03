# SPDX-License-Identifier: GPL-3.0-or-later
"""kittest.py: the test kit, checked with no mixer (make kittest; run with python3 -I).

1. The kit's question table is docs/OPEN-QUESTIONS.md's: the same IDs in the same order, each classed the
   same; every auto and guided question has a step that answers it, and every unsafe and none one a reason
   and no step. So a question added to the document and not to the kit fails here.
2. sixtykit --self-test: its safety gate.
3. sixtykit --simulate, for each model, non-interactively, with scripted answers (one guided step skipped):
   - it finishes and writes rane-sixty-results-<model>-<date>.zip;
   - results.json matches tools/kit/results.schema.json, and its file list is the zip's;
   - every question has a record: unsafe and none ones "not-asked" with their reason, the rest asked
     unless they don't apply to the model; the scripted skip recorded as skipped; nothing failed; every
     record's evidence is in the zip;
   - nothing private: no home path, user name, host name, the Mac's serial, the simulated mixer's own
     serial or the MIDI device's unique ID;
   - everything the kit sent (captures/sent.txt) is, by this file's own reading, what the kit may send:
     the queries 0x01, 0x0a, 0x13, 0x45 alone, and the model's init_midi_string, its messages, the halves
     of F0 17 04 F7, and on the Sixty-Four the handshake request's format.
   - every prompt is in the shared format (AGENTS.md, "Testing"): each line starting ">>>" matches
     PROMPT_RE and is followed by its hint line, indented; and every wait is 300 s or more, or none.
4. tools/kit/ingest.py on a simulated zip: it refuses it without --allow-simulated, and with it shows every
   question in the document's order, drafts the [measured] tag and names each "Used in", changes no file,
   and refuses a results.json that breaks the schema.
   Then a run standing in for a debug driver's simulated mixer (sixtykit --simulate sixty-eight
   --driver-simulator, as the kit sees sixtysim's): its zip is named SIMULATED; results.json says simulated and
   names the simulator in its config; every record's notes start SIMULATED; every other file's name starts
   SIMULATED- and its header says so (a text file's first line, a JSON file's first key, a WAV file's comment);
   and ingest refuses it, naming the simulator.
5. sixtydiag --simulate, for each model: the report has every section, and the home path, user and host
   names planted in its simulated log are scrubbed.
Nothing here opens a device: the simulations stand in for the mixer, the driver, CoreAudio and CoreMIDI.
Prints PASS or FAIL for each check and exits 1 if any failed.
"""
import datetime
import importlib.util
import json
import os
import pathlib
import re
import socket
import subprocess
import sys
import tempfile
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
KIT = ROOT / "sixtykit"
MODELS = ["sixty-one", "sixty-two", "sixty-two-z", "sixty-four", "sixty-eight"]
FAILS = []
# The shared prompt format: the marker line (its hint follows, indented).
PROMPT_RE = re.compile(r"^>>> \[PROMPT [a-z0-9._-]+ wait=([0-9]+s|none)\] .+$")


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
    """Every prompt in a run's output in the shared format, with its hint, and no wait for a person under 300 s.
    Returns the prompts, as (line number, key, wait)."""
    lines = out.splitlines()
    prompts, bad, nohint, short = [], [], [], []
    for i, line in enumerate(lines):
        if not line.startswith(">>>"):
            continue
        m = PROMPT_RE.match(line)
        if not m:
            bad.append(line)
            continue
        key = line.split()[2]
        prompts.append((i, key, m.group(1)))
        if i + 1 >= len(lines) or not re.match(r"^    \S", lines[i + 1]):
            nohint.append(key)
        if m.group(1) != "none" and int(m.group(1)[:-1]) < 300:
            short.append(f"{key} {m.group(1)}")
    check(prompts and not bad, f"{tag} every prompt is in the shared format ({len(prompts)} prompts)" + (f" (not: {bad[:2]})" if bad else ""))
    check(not nohint, f"{tag} every prompt is followed by its hint line" + (f" (not: {nohint[:3]})" if nohint else ""))
    check(not short, f"{tag} every prompt waits 300 s or more, or without limit" + (f" (not: {short[:3]})" if short else ""))
    return prompts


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
    check(res["config"].get("serato_deck_numbering"), f"{tag} the tester's Serato deck numbering is in the config")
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
    return res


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
    nostep = [k[0] for k in kit if k[1] in "ag" and k[2] == "-"]
    check(not nostep, "every auto and guided question has a step" + (f" (none for {nostep})" if nostep else ""))
    wrong = [k[0] for k in kit if k[1] in "un" and (k[2] != "-" or not k[3])]
    check(not wrong, "every unsafe and none question has a reason and no step" + (f" (not: {wrong})" if wrong else ""))
    counts = {c: sum(1 for _, k in doc if k == c) for c in "agun"}
    print(f"      {len(doc)} questions: {counts['a']} auto, {counts['g']} guided, {counts['u']} unsafe, {counts['n']} none")
    # 2. The safety gate.
    st = subprocess.run([str(KIT), "--self-test"], capture_output=True, text=True)
    check(st.returncode == 0 and "PASS" in st.stdout, "sixtykit --self-test")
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
            r = subprocess.run([str(KIT), "--simulate", model, "--answers", str(ans), "--out", str(out)],
                               capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300)
            zpath = out / f"rane-sixty-results-{model}-{date}.zip"
            if not check(r.returncode == 0 and zpath.exists(), f"{model}: the simulated run finishes and writes {zpath.name}"):
                print(r.stdout[-2000:], r.stderr[-2000:])
                continue
            res = check_zip(model, zpath, schema, inits[model], private, skipped)
            check_prompts(f"{model}:", r.stdout)
            st = {}
            for rec in res["records"].values():
                st[rec["status"]] = st.get(rec["status"], 0) + 1
            v = res["validation"]
            print(f"      {model}: " + ", ".join(f"{n} {s}" for s, n in sorted(st.items())) +
                  f"; checks {sum(c['result'] == 'pass' for c in v)} pass, {sum(c['result'] == 'fail' for c in v)} fail, "
                  f"{sum(c['result'] == 'skip' for c in v)} skip")
            check(not any(c["result"] == "fail" for c in v), f"{model}: every check of what is built passes in the simulation")
    # 4. The ingest helper on a simulated zip: every question shown, a [measured] tag drafted, nothing changed.
    with tempfile.TemporaryDirectory() as tmp:
        ans = pathlib.Path(tmp) / "answers.json"
        ans.write_text("{}")
        subprocess.run([str(KIT), "--simulate", "sixty-four", "--answers", str(ans), "--out", tmp],
                       capture_output=True, stdin=subprocess.DEVNULL, timeout=300)
        zpath = pathlib.Path(tmp) / f"rane-sixty-results-sixty-four-{date}.zip"
        watched = [p for p in sorted((ROOT / "docs").glob("*.md")) + [ROOT / "plugin" / "SixtyModels.h", ROOT / "PLAN.md"]]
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
    # A run against a debug driver's simulator: SIMULATED everywhere, and refused by ingest.
    with tempfile.TemporaryDirectory() as tmp:
        ans = pathlib.Path(tmp) / "answers.json"
        ans.write_text("{}")
        r = subprocess.run([str(KIT), "--simulate", "sixty-eight", "--driver-simulator", "--answers", str(ans), "--out", tmp],
                           capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=300)
        zpath = pathlib.Path(tmp) / f"rane-sixty-results-SIMULATED-sixty-eight-{date}.zip"
        if check(r.returncode == 0 and zpath.exists(), f"the driver's simulator: the run finishes and writes {zpath.name}"):
            z = zipfile.ZipFile(zpath)
            top = zpath.stem
            res = json.loads(z.read(f"{top}/results.json"))
            errors = load("kitschema").validate(res, schema)
            check(not errors and res["simulated"] is True and "SIMULATED" in res["config"].get("simulator", ""),
                  "the driver's simulator: results.json matches the schema, says simulated, and names the simulator")
            check(all(rec["notes"].startswith("SIMULATED") for rec in res["records"].values()),
                  "the driver's simulator: every record's notes start SIMULATED")
            check(z.read(f"{top}/summary.txt").split(b"\n")[0].find(b"SIMULATED") > 0, "the driver's simulator: the summary's first line says SIMULATED")
            others = [n[len(top) + 1:] for n in z.namelist() if not n.endswith("/") and n[len(top) + 1:] not in ("results.json", "summary.txt")]

            def headed(n):
                data = z.read(f"{top}/{n}")
                if n.endswith(".wav"):
                    return data[36:40] == b"LIST" and b"SIMULATED" in data[:400]
                if n.endswith(".json"):
                    return data.startswith(b'{\n  "SIMULATED" : "SIMULATED') and bool(json.loads(data))
                return data.startswith(b"# SIMULATED")
            misnamed = [n for n in others if not os.path.basename(n).startswith("SIMULATED-")]
            unheaded = [n for n in others if not headed(n)]
            check(others and not misnamed and not unheaded, f"the driver's simulator: every other file ({len(others)}) is named and headed SIMULATED"
                  + (f" (not: {(misnamed + unheaded)[:4]})" if misnamed or unheaded else ""))
            failed = [q for q, rec in res["records"].items() if rec["status"] == "failed"] + [c["name"] for c in res["validation"] if c["result"] == "fail"]
            check(not failed, "the driver's simulator: the run is otherwise as the kit's simulation's: nothing failed" + (f" ({failed})" if failed else ""))
            refused = subprocess.run(ingest + [str(zpath)], capture_output=True, text=True)
            check(refused.returncode == 1 and "simulated run" in refused.stdout and "sixtysim" in refused.stdout,
                  "ingest refuses a run against the driver's simulator, naming it")
        else:
            print(r.stdout[-2000:], r.stderr[-2000:])

    # 5. The diagnostic, simulated: its sections, and nothing private.
    home, users, serials = private
    with tempfile.TemporaryDirectory() as tmp:
        for model in ["sixty-one", "sixty-two", "sixty-four", "sixty-eight"]:
            out = pathlib.Path(tmp) / model
            r = subprocess.run(["bash", str(ROOT / "tools" / "sixtydiag.sh"), "--simulate", model, "--out", str(out)],
                               capture_output=True, text=True, stdin=subprocess.DEVNULL, timeout=120)
            files = list(out.glob("rane-sixty-diagnostic-*.txt")) if out.exists() else []
            if not check(r.returncode == 0 and len(files) == 1, f"sixtydiag {model}: writes one rane-sixty-diagnostic-<date>-<time>.txt"):
                print(r.stdout[-1000:], r.stderr[-1000:])
                continue
            text = files[0].read_text()
            heads = ["== The Mac", "== Installed", "== Sixty-series USB devices (registry)", "== sixtypanel", "== sixtydump",
                     "== The driver's audio and MIDI devices", "== Serato DJ Pro", "== Rane's MIDI plug-ins (SYS-08)",
                     "== The driver's log, last 30 minutes", "== end"]
            check(all(h in text for h in heads) and "SIMULATED" in text, f"sixtydiag {model}: every section, marked simulated")
            leaks = [x for x in [home, "/Users/"] if x in text]
            leaks += [u for u in users if re.search(r"(?<![A-Za-z0-9])" + re.escape(u) + r"(?![A-Za-z0-9])", text)]
            leaks += ["serial" for x in serials if x in text]
            check(not leaks and "<private>" in text and "~/Library" in text,
                  f"sixtydiag {model}: the planted home path, user and host name are scrubbed" + (f" (found {len(leaks)})" if leaks else ""))
    print("kittest: " + ("PASS" if not FAILS else f"FAIL ({len(FAILS)})"))
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
