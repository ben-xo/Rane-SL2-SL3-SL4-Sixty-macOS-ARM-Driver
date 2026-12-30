# SPDX-License-Identifier: GPL-3.0-or-later
"""gen-boxes.py: the test kit's box tables (tools/kit/boxes/<box>.json) as one C header (python3 -I).

    python3 -I tools/kit/gen-boxes.py OUT.h DEFAULT_BOX BOX.json...

Each box's table is its models, its questions, its steps as rows, its facts and the texts that name it:
  box, slug, repo     its key ("sixty", "sl2"), its name in file names (rane-<slug>-results-...), its GitHub repository
  timed_model         the model its steps' times come from (none: no run has timed one)
  driver              bundle, subsystem, plist, panel, diag: the installed driver's, its log's, its panel's, its diagnostic's
                      (diag: a path, or a file name the kit looks for beside itself, as in the download's tools/kit/)
  usb                 vendor, alternate_ids, updater_bcd, firmware ("bcdDevice" or "name"), serial_all
  models              key, title, pid, api, prefix, ask (the question that tells it from a model with its product ID)
  panel               the controls its prompts name, each id, label (as printed), en, es, source; null: the
                      simulator's panel data (the Sixty-series, labels.m)
  phases, texts       each phase's title and each KitTextId's text, {"en", "es"}
  simulator_skips     the reasons a row's against_simulator names
  sections            names for the sections its steps give
  questions           [id, kind, models, reason], its docs/OPEN-QUESTIONS.md's rows in order
  steps               its rows, in the order a run takes them: key, section, ids, models, run (the function that runs it),
                      en, es, phase, kind, est (seconds, or "untimed"), wait, wait_only, after, plan_en, plan_es,
                      capture ("always", or "cable": only with the loopback cable in), no_driver, against_simulator,
                      args (the row's own facts, for a function that serves several boxes)
  sim                 the kit's own simulation of the box, where the simulator's facts don't cover it (kit_sim_backend)
  comment             for a person reading the table: the evidence for its times and choices
The header defines kKitBoxes and kKitNBoxes, the default box first, and is included at the end of tools/kit/steps.m,
where every row's step function is in scope; no JSON is parsed at run time except a row's own "args" (kit_step_args)
and a box's "sim". The texts a box must give are the KitTextId names between kit.h's ">>> kit texts" and
"<<< kit texts" markers. It refuses a table with a missing or unknown field, a step that names a question its box
hasn't, a phase out of order, or a Sixty-series model order other than the one its steps' bits (KitModels, kit.h)
assume. Exit status: 0 written; 1 a table is wrong; 2 bad arguments.
"""
import json
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
PHASES = ["start", "auto", "mac", "mixer", "phys", "finish"]
PHASE_C = {"start": "KitPhaseStart", "auto": "KitPhaseAuto", "mac": "KitPhaseMac", "mixer": "KitPhaseMixer",
           "phys": "KitPhasePhysical", "finish": "KitPhaseFinish"}
CAPTURE_C = {None: "KitCaptureNone", "always": "KitCaptureAlways", "cable": "KitCaptureCable"}
# The order the Sixty-series' steps name its models in (kit.h, KitModels: KM61 = 1 ... KM68 = 16).
SIXTY_ORDER = ["sixty-one", "sixty-two", "sixty-two-z", "sixty-four", "sixty-eight"]
BOX_KEYS = {"box", "slug", "repo", "timed_model", "driver", "usb", "models", "panel", "phases", "texts", "simulator_skips",
            "sections", "questions", "steps", "sim", "comment"}
STEP_KEYS = {"key", "section", "ids", "models", "run", "en", "es", "phase", "kind", "est", "wait", "wait_only", "after",
             "plan_en", "plan_es", "capture", "no_driver", "against_simulator", "args", "comment"}
ERRORS = []


def err(where, what):
    ERRORS.append(f"{where}: {what}")


def c_str(s):
    """A C string literal: JSON's escapes are C's, UTF-8 as it is, and no trigraph."""
    if s is None:
        return "NULL"
    return json.dumps(s, ensure_ascii=False).replace("??", "?\\?")


def text_ids():
    src = (ROOT / "tools" / "kit" / "kit.h").read_text()
    block = src[src.index(">>> kit texts"):src.index("<<< kit texts")]
    return re.findall(r"^\s*KT_([A-Z_]+),", block, re.M)


def bits(box, models, where, none_left=False):
    """A models field: "all", or a list of the box's model keys, as the bit set. none_left: a question's may be empty, once
    every model it is about has answered it."""
    keys = [m["key"] for m in box["models"]]
    if models == "all":
        return (1 << len(keys)) - 1
    if not isinstance(models, list) or not (models or none_left):
        err(where, f"models must be \"all\" or a list of {keys}")
        return 0
    b = 0
    for m in models:
        if m not in keys:
            err(where, f"no model {m} in {box['box']}")
        else:
            b |= 1 << keys.index(m)
    return b


def gen_box(box, n):
    name = re.sub(r"[^A-Za-z0-9]", "_", box["box"])
    where = f"boxes/{box['box']}.json"
    for k in box:
        if k not in BOX_KEYS:
            err(where, f"unknown field {k}")
    for k in ("box", "slug", "repo", "driver", "usb", "models", "phases", "texts", "questions", "steps"):
        if k not in box:
            err(where, f"no {k}")
    if ERRORS:
        return "", ""
    models = box["models"]
    if box["box"] == "sixty" and [m["key"] for m in models] != SIXTY_ORDER:
        err(where, f"the Sixty-series models must be in the order {SIXTY_ORDER} (kit.h, KitModels)")
    out = [f"/* {box['box']} */"]
    out.append(f"static const KitModelName kBox_{name}_models[{len(models)}];")
    # The questions.
    qids = set()
    rows = []
    for q in box["questions"]:
        qid, kind, mods, reason = (q + [None] * 4)[:4]
        qids.add(qid)
        if kind not in ("a", "g", "s", "u", "n"):
            err(where, f"{qid}: kind {kind}")
        if kind in ("u", "n") and not reason:
            err(where, f"{qid}: an unsafe or none question needs its reason")
        rows.append(f"    {{ {c_str(qid)}, '{kind}', {bits(box, mods, f'{where} {qid}', none_left=True)}, {c_str(reason)} }},")
    out.append(f"static const KitQuestion kBox_{name}_questions[] = {{\n" + "\n".join(rows) + "\n};")
    # The steps.
    rows, last_phase, seen = [], 0, set()
    skips = box.get("simulator_skips", {})
    for s in box["steps"]:
        sw = f"{where} step {s.get('key')}"
        for k in s:
            if k not in STEP_KEYS:
                err(sw, f"unknown field {k}")
        for k in ("key", "section", "ids", "models", "run", "en", "es", "phase", "kind", "est"):
            if k not in s:
                err(sw, f"no {k}")
        if any(k not in s for k in ("key", "phase", "run")):
            continue
        if s["key"] in seen:
            err(sw, "a second step with this key")
        seen.add(s["key"])
        ph = PHASES.index(s["phase"]) if s["phase"] in PHASES else -1
        if ph < 0:
            err(sw, f"phase {s['phase']}")
        elif ph < last_phase:
            err(sw, "out of its phase's order")
        last_phase = max(last_phase, ph)
        for qid in filter(None, s["ids"].split(",")):
            if qid not in qids:
                err(sw, f"names {qid}, which isn't in the box's questions")
        section = box.get("sections", {}).get(s["section"], s["section"])
        est = "KIT_UNTIMED" if s["est"] == "untimed" else str(int(s["est"]))
        skip = s.get("against_simulator")
        if skip is not None and skip not in skips:
            err(sw, f"against_simulator {skip} isn't in simulator_skips")
        cap = s.get("capture")
        if cap not in CAPTURE_C:
            err(sw, f"capture {cap}")
            cap = None
        fields = [
            f".key = {c_str(s['key'])}", f".section = {c_str(section)}", f".ids = {c_str(s['ids'])}",
            f".models = {bits(box, s['models'], sw)}", f".run = {s['run']}", f".en = {c_str(s['en'])}", f".es = {c_str(s['es'])}",
            f".phase = {PHASE_C.get(s['phase'], 'KitPhaseStart')}", f".kind = '{s['kind']}'", f".est = {est}",
        ]
        if s.get("wait"):
            fields.append(f".wait = {int(s['wait'])}")
        if s.get("wait_only"):
            fields.append(f".waitOnly = {bits(box, s['wait_only'], sw)}")
        if s.get("after"):
            fields.append(f".after = {c_str(s['after'])}")
        if s.get("plan_en") or s.get("plan_es"):
            fields.append(f".planEn = {c_str(s.get('plan_en'))}, .planEs = {c_str(s.get('plan_es'))}")
        if cap:
            fields.append(f".capture = {CAPTURE_C[cap]}")
        if s.get("no_driver"):
            fields.append(".noDriver = YES")
        if skip:
            fields.append(f".simSkip = {c_str(skips[skip])}")
        if s.get("args") is not None:
            fields.append(f".args = {c_str(json.dumps(s['args'], ensure_ascii=False, separators=(',', ':')))}")
        rows.append("    { " + ", ".join(fields) + " },")
    out.append(f"static const KitStep kBox_{name}_steps[] = {{\n" + "\n".join(rows) + "\n};")
    # The alternate product IDs, and the panel's labels where the table has them.
    alt = box["usb"].get("alternate_ids", [])
    out.append(f"static const uint16_t kBox_{name}_alt[] = {{ {', '.join(f'0x{a:04x}' for a in alt) or '0'} }};")
    panel = box.get("panel")
    if panel:
        prow = [f"    {{ {c_str(p['id'])}, {c_str(p['label'])}, {c_str(p['en'])}, {c_str(p['es'])}, {c_str(p.get('source'))} }},"
                for p in panel]
        out.append(f"static const KitPanelLabel kBox_{name}_panel[] = {{\n" + "\n".join(prow) + "\n};")
    # The texts: every one kit.h lists, and no other.
    ids = text_ids()
    texts = box["texts"]
    for t in ids:
        if t.lower() not in texts:
            err(where, f"no text {t.lower()}")
    for t in texts:
        if t.upper() not in ids:
            err(where, f"unknown text {t}")
    for ph in PHASES:
        if ph not in box["phases"]:
            err(where, f"no title for the phase {ph}")
    tx = ",\n".join(f"        [KT_{t}] = {{ {c_str((texts.get(t.lower()) or {}).get('en'))}, {c_str((texts.get(t.lower()) or {}).get('es'))} }}"
                    for t in ids)
    phs = ",\n".join(f"        [{PHASE_C[p]}] = {{ {c_str(box['phases'].get(p, {}).get('en'))}, {c_str(box['phases'].get(p, {}).get('es'))} }}"
                     for p in PHASES)
    drv, usb = box["driver"], box["usb"]
    entry = f"""    {{
        .key = {c_str(box['box'])}, .slug = {c_str(box['slug'])}, .repo = {c_str(box['repo'])},
        .timedModel = {c_str(box.get('timed_model'))},
        .driverBundle = {c_str(drv['bundle'])}, .subsystem = {c_str(drv['subsystem'])}, .driverPlist = {c_str(drv['plist'])},
        .panel = {c_str(drv['panel'])}, .diag = {c_str(drv['diag'])}, .serialAll = {c_str(usb.get('serial_all'))},
        .vendor = 0x{usb['vendor']:04x}, .updaterBcd = 0x{usb.get('updater_bcd', 0):04x}, .firmwareByName = {'YES' if usb.get('firmware') == 'name' else 'NO'},
        .altPids = kBox_{name}_alt, .nAltPids = {len(alt)},
        .models = kBox_{name}_models, .nModels = {len(models)},
        .questions = kBox_{name}_questions, .nQuestions = sizeof kBox_{name}_questions / sizeof kBox_{name}_questions[0],
        .steps = kBox_{name}_steps, .nSteps = sizeof kBox_{name}_steps / sizeof kBox_{name}_steps[0],
        .panelLabels = {f'kBox_{name}_panel' if panel else 'NULL'}, .nPanel = {len(panel or [])},
        .phases = {{
{phs}
        }},
        .texts = {{
{tx}
        }},
        .sim = {c_str(json.dumps(box['sim'], ensure_ascii=False, separators=(',', ':')) if box.get('sim') else None)},
    }},"""
    mrows = []
    for i, m in enumerate(models):
        ask = m.get("ask") or {}
        mrows.append(f"    {{ {c_str(m['key'])}, {c_str(m['title'])}, {1 << i}, 0x{m['pid']:04x}, {c_str(m.get('api'))}, {c_str(m.get('prefix'))}, "
                     f"{c_str(ask.get('en'))}, {c_str(ask.get('es'))}, &kKitBoxes[{n}] }},")
    tail = f"static const KitModelName kBox_{name}_models[{len(models)}] = {{\n" + "\n".join(mrows) + "\n};"
    return "\n".join(out) + "\n", (entry, tail)


def main():
    if len(sys.argv) < 4:
        print(__doc__, file=sys.stderr)
        return 2
    out, default, files = pathlib.Path(sys.argv[1]), sys.argv[2], sys.argv[3:]
    boxes = [json.loads(pathlib.Path(f).read_text()) for f in files]
    boxes.sort(key=lambda b: (b.get("box") != default, b.get("box")))
    if not boxes or boxes[0].get("box") != default:
        print(f"gen-boxes: no table for the default box {default}", file=sys.stderr)
        return 1
    heads, entries, tails = [], [], []
    for n, b in enumerate(boxes):
        h, rest = gen_box(b, n)
        heads.append(h)
        if rest:
            entries.append(rest[0])
            tails.append(rest[1])
    if ERRORS:
        for e in ERRORS:
            print("gen-boxes: " + e, file=sys.stderr)
        return 1
    text = ("/* Generated by tools/kit/gen-boxes.py from tools/kit/boxes/<box>.json: don't edit. Included at the end of\n"
            "   tools/kit/steps.m, where every row's step function is in scope. */\n\n"
            + "\n".join(heads)
            + "\nconst KitBox kKitBoxes[] = {\n" + "\n".join(entries) + "\n};\n"
            + "const size_t kKitNBoxes = sizeof kKitBoxes / sizeof kKitBoxes[0];\n\n"
            + "\n".join(tails) + "\n")
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(text)
    return 0


if __name__ == "__main__":
    sys.exit(main())
