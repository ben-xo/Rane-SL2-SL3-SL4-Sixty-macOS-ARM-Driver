#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""gen-simdata.py SIMDATA.json OUT.h — the simulated mixer's facts (tools/sim/simdata.json) as a C header.

The debug driver's simulator (plugin/SixtySim.m), sixtysim and the test kit's simulation
(tools/kit/backend_sim.m) all include the header, so the JSON is the one place the facts are kept: no JSON
is parsed inside coreaudiod. The Makefile runs this at build time, into build/gen/SixtySimData.h.

The file is checked strictly: every fact this script knows must be there with a value of its type, an
evidence tag the file defines and at least one docs/OPEN-QUESTIONS.md ID; nothing it doesn't know may be.
The panel (the text printed on each model's panel, from Rane's owner's manuals) is checked as strictly: each
label's keys, its evidence tag and page, one entry per channel where it has {n}, positions that the selector
prints, the procedures' {placeholders} naming labels the model has, and each control's label on every model
that has it. Exits 1, saying what is wrong, if it isn't so.
"""
import hashlib
import json
import re
import sys

# Each fact: its C type. A fact's macro is SIMDATA_<KEY>; an array's is kSimdata<Key>.
FACTS = {
    "reply_ms": "ms",
    "unknown_reply": "byte",
    "serial": "string",
    "build_stamp": ("bytes", 4),
    "port_speed": "byte",
    "boot_device": "byte",
    "report_header": ("bytes", 3),
    "reports_off_after_ms": "ms",
    "hidi_reply": "byte",
    "dump_spacing_ms": "ms",
    "beat_clock_ms": "ms",
    "port_sysex": "byte",
    "handshake_reply_ms": "ms",
    "handshake_reply_type": "byte",
    "handshake_nibbles": ("nibbles", 16),
    "challenge_reply": ("ascii", 8),
    "bridge_alone_reply": "byte",
    "one_port_index": "byte",
    "bit0_copy": "bool",
    "loop_route": "text",
    "loop_extra_frames": "frames",
    "tone_level_dbfs": "dbfs",
    "tone_hz": ("hz", 6),
    "midi_channel": "channel",
    "button_ms": "ms",
    "button_press": ("bytes", 2),
}
CONTROL_KEYS = {"name", "class", "type", "number", "default", "step", "midi_channel", "models", "panel", "tag", "ids", "what"}
CLASSES = ["fader", "xfader", "knob", "switch", "button"]
MODELS = ["sixty-one", "sixty-two", "sixty-four", "sixty-eight"]
ID_RE = re.compile(r"^[A-Z]+-[0-9]{2}$")
# The panel: each model's channels, a label's keys, its kinds and evidence tags, and a procedure's keys.
CHANNELS = {"sixty-one": 2, "sixty-two": 2, "sixty-four": 4, "sixty-eight": 4}
LABEL_KEYS = {"label", "kind", "positions", "analogue", "usb", "sends", "by", "rel", "under", "section", "at", "guess", "desc_en",
              "desc_es", "ids", "absent", "tag", "page", "src", "what"}
PER_CHANNEL = {"label", "by", "desc_en", "desc_es", "positions", "analogue", "usb"}
KINDS = ["heading", "fader", "crossfader", "knob", "selector", "switch", "button", "slider", "joystick", "meter", "display", "jack", "jacks"]
RELS = ["above", "under", "beside"]
PANEL_TAGS = {"read", "inferred", "unknown", "measured"}
PROCEDURE_KEYS = {"en", "es", "none_en", "none_es", "tag", "page"}
USB = "<USB> "


def die(msg):
    print(f"gen-simdata: {msg}", file=sys.stderr)
    sys.exit(1)


def c_str(s):
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def check_value(key, kind, v):
    def ints(n, lo, hi):
        return isinstance(v, list) and len(v) == n and all(isinstance(x, int) and not isinstance(x, bool) and lo <= x <= hi for x in v)

    def one(lo, hi):
        return isinstance(v, int) and not isinstance(v, bool) and lo <= v <= hi

    ok = {
        "ms": lambda: one(0, 60000),
        "byte": lambda: one(0, 255),
        "frames": lambda: one(0, 48000),
        "channel": lambda: one(1, 16),
        "dbfs": lambda: isinstance(v, (int, float)) and not isinstance(v, bool) and -120 <= v <= 0,
        "bool": lambda: isinstance(v, bool),
        "string": lambda: isinstance(v, str) and 0 < len(v) < 32 and v.isascii(),
        "text": lambda: isinstance(v, str) and v != "",
    }
    if isinstance(kind, tuple):
        what, n = kind
        good = {"bytes": lambda: ints(n, 0, 255), "nibbles": lambda: ints(n, 0, 15), "hz": lambda: ints(n, 20, 20000),
                "ascii": lambda: isinstance(v, str) and len(v) == n and v.isascii() and v.isprintable()}[what]()
    else:
        good = ok[kind]()
    if not good:
        die(f"fact {key}: {json.dumps(v)} isn't a {kind}")


def check_tagged(where, d, tags):
    if d.get("tag") not in tags:
        die(f"{where}: tag {d.get('tag')!r} isn't one of {sorted(tags)}")
    ids = d.get("ids")
    if not isinstance(ids, list) or not ids or not all(isinstance(i, str) and ID_RE.match(i) for i in ids):
        die(f"{where}: ids must be a list of docs/OPEN-QUESTIONS.md IDs")
    if not isinstance(d.get("what"), str) or not d["what"]:
        die(f"{where}: no 'what'")


def panel_value(v, n, nested):
    """A label's field for channel n (1-based): a list holds one per channel; nested says the field is itself a list."""
    if isinstance(v, list) and v and (isinstance(v[0], list) if nested else True):
        return v[n - 1]
    return v


def check_panel(panel, controls):
    """Every label, procedure and control's label, as the docstring says. Returns {model: {id: label}} with {n} filled
    in, and {model: {id: procedure}}."""
    if set(panel) != {"about", "tags", "models"} or set(panel["tags"]) != PANEL_TAGS or set(panel["models"]) != set(MODELS):
        die("panel: needs about, tags (read, inferred, unknown, measured) and models (one per model)")
    labels, procs = {}, {}
    for model, md in panel["models"].items():
        if set(md) != {"manual", "labels", "procedures"} or not md["manual"].startswith("Rane's "):
            die(f"panel {model}: needs manual (Rane's ... owner's manual), labels and procedures")
        nch, out = CHANNELS[model], {}
        for lid, e in md["labels"].items():
            where = f"panel {model} {lid}"
            if set(e) - LABEL_KEYS or e.get("tag") not in PANEL_TAGS or not (e.get("page") or e.get("src")):
                die(f"{where}: keys must be some of {sorted(LABEL_KEYS)}, with a panel tag and a page")
            per = "{n}" in lid
            if not re.match(r"^[a-z0-9_]+(\{n\})?(\.[a-z0-9_]+)*$", lid) or (per and not lid.startswith("channel{n}.")):
                die(f"{where}: bad id")
            for k in PER_CHANNEL & set(e):
                v, nested = e[k], k in ("positions", "analogue", "usb")
                deep = isinstance(v, list) and v and isinstance(v[0], list) and (k != "usb" or isinstance(v[0][0], list))
                if isinstance(v, list) and (deep if nested else True) and (not per or len(v) != nch):
                    die(f"{where}: {k} gives one per channel: {nch} on the {model}, and only for a {{n}} id")
            for n in range(1, nch + 1) if per else [0]:
                cid = lid.replace("{n}", str(n))
                f = {k: panel_value(v, n, k in ("positions", "analogue")) if k in PER_CHANNEL - {"usb"} else v for k, v in e.items()}
                if "usb" in e:
                    u = e["usb"]
                    f["usb"] = u[n - 1] if per and isinstance(u[0][0], list) else u
                if "absent" in f:
                    if set(f) - {"absent", "tag", "page", "src"}:
                        die(f"{where}: an absent control has only why (absent), tag and page")
                    out[cid] = f
                    continue
                lab = f.get("label")
                if not isinstance(lab, str) or f.get("kind") not in KINDS or f.get("rel", "above") not in RELS:
                    die(f"{where}: needs a label (a string), a kind of {KINDS}, and rel one of {RELS}")
                if lab == "?" and not (f.get("guess") and f.get("desc_en") and f.get("desc_es") and f.get("ids") and f["tag"] in ("unknown", "inferred")):
                    die(f"{where}: a label no drawing shows (?) needs guess, desc_en, desc_es, ids and an unknown or inferred tag")
                if lab != "?" and f["tag"] == "unknown":
                    die(f"{where}: only a ? label is unknown")
                if lab == "" and not (f.get("by") or f["kind"] in ("selector", "meter", "crossfader", "display")):
                    die(f"{where}: an unlabelled control is named by what is printed beside it (by)")
                for i in f.get("ids", []):
                    if not ID_RE.match(i):
                        die(f"{where}: ids must be docs/OPEN-QUESTIONS.md IDs")
                texts = [lab, f.get("by", ""), f.get("under", ""), f.get("section", ""), f.get("guess", "")] + f.get("positions", [])
                if any(USB.strip() in t and not (t.startswith(USB) and len(t) > len(USB)) for t in texts):
                    die(f"{where}: the USB symbol is written \"{USB}\" at the start of a label")
                pos = f.get("positions", [])
                if not set(f.get("analogue", [])) <= set(pos) or any(p not in pos or not 1 <= pair <= 4 or port not in ("", "A", "B")
                                                                     for p, pair, port in f.get("usb", [])):
                    die(f"{where}: analogue and usb positions must be among its positions, usb as [position, pair 1-4, port A, B or \"\"]")
                sends = f.get("sends", [])
                if "sends" in f and (len(sends) != len(pos) or not all(isinstance(v, int) and 0 <= v <= 127 for v in sends) or len(set(sends)) != len(sends)):
                    die(f"{where}: sends gives the value its CC sends at each of its positions, in their order")
                out[cid] = f
        labels[model] = out
        procs[model] = {}
        for pid, pr in md["procedures"].items():
            where = f"panel {model} procedure {pid}"
            if set(pr) - PROCEDURE_KEYS or pr.get("tag") not in PANEL_TAGS or not pr.get("page") or \
                    not ({"en", "es"} <= set(pr) or {"none_en", "none_es"} <= set(pr)):
                die(f"{where}: needs en and es (or none_en and none_es: why the model has no such step), a tag and a page")
            for text in (pr.get("en", ""), pr.get("es", "")):
                for ref in re.findall(r"\{([^}]*)\}", text):
                    ref = ref[2:] if ref.startswith("q:") else ref
                    rid = ref.replace("ch.", "channel1.", 1) if ref.startswith("ch.") else ref
                    if rid not in out or "absent" in out[rid]:
                        die(f"{where}: {{{ref}}} names no label the {model} has")
            procs[model][pid] = pr
    for c in controls:
        for m in c.get("models", MODELS):
            if "panel" in c:
                lid = c["panel"].replace("{n}", "1")
                if lid not in labels[m] or "absent" in labels[m][lid]:
                    die(f"control {c['name']}: its panel label {c['panel']} isn't the {m}'s")
    return labels, procs


def main():
    if len(sys.argv) != 3:
        die("usage: gen-simdata.py SIMDATA.json OUT.h")
    raw = open(sys.argv[1], "rb").read()
    data = json.loads(raw)
    if set(data) != {"about", "schema_version", "tags", "facts", "panel", "controls"} or data["schema_version"] != 1:
        die("the file's top level must be about, schema_version (1), tags, facts, panel and controls")
    tags = data["tags"]
    if set(tags) != {"read", "inferred", "measured", "sim"}:
        die("tags must define read, inferred, measured and sim")
    facts = data["facts"]
    missing, unknown = set(FACTS) - set(facts), set(facts) - set(FACTS)
    if missing or unknown:
        die(f"facts missing: {sorted(missing)}; facts this script doesn't know: {sorted(unknown)}")
    for key, kind in FACTS.items():
        f = facts[key]
        if set(f) != {"value", "tag", "ids", "what"}:
            die(f"fact {key}: needs exactly value, tag, ids and what")
        check_tagged(f"fact {key}", f, tags)
        check_value(key, kind, f["value"])
    names = set()
    for i, c in enumerate(data["controls"]):
        where = f"control {i} ({c.get('name')})"
        if set(c) - CONTROL_KEYS or not {"name", "class", "type", "number", "tag", "ids", "what"} <= set(c):
            die(f"{where}: keys must be {sorted(CONTROL_KEYS)}, with name, class, type, number, tag, ids and what")
        check_tagged(where, c, tags)
        if not re.match(r"^[a-z][a-z0-9-]*(\{n\})?$", c["name"]) or c["class"] not in CLASSES or c["type"] not in ("cc", "note"):
            die(f"{where}: bad name, class or type")
        if (c["class"] == "button") != (c["type"] == "note") or ("default" in c) == (c["type"] == "note"):
            die(f"{where}: buttons are notes, with no default; every other control is a CC with a default")
        for k, lo, hi in (("number", 0, 127), ("default", 0, 127), ("step", 1, 8), ("midi_channel", 1, 16)):
            if k in c and not (isinstance(c[k], int) and lo <= c[k] <= hi):
                die(f"{where}: {k} must be {lo}-{hi}")
        ms = c.get("models", MODELS)
        if not ms or any(m not in MODELS for m in ms):
            die(f"{where}: models must be some of {MODELS}")
        for m in ms:
            if (m, c["name"]) in names:
                die(f"{where}: two controls named {c['name']} on the {m}")
            names.add((m, c["name"]))
    labels, procs = check_panel(data["panel"], data["controls"])

    sha = hashlib.sha256(raw).hexdigest()[:12]
    out = []
    w = out.append
    w("/* SixtySimData.h: the simulated mixer's facts, generated by tools/sim/gen-simdata.py from")
    w(" * tools/sim/simdata.json. Do not edit: edit the JSON (docs/SIMULATOR.md says how). */")
    w("#ifndef SIXTY_SIMDATA_H")
    w("#define SIXTY_SIMDATA_H")
    w("#include <stdint.h>")
    w("")
    w(f"#define SIMDATA_SHA {c_str(sha)}   /* the first 12 hex digits of the JSON's SHA-256 */")
    w("")
    w("/* ---- The facts, one each (the list below gives every fact's evidence) ---- */")
    for key, kind in FACTS.items():
        f = facts[key]
        v = f["value"]
        name = key.upper()
        arr = "kSimdata" + "".join(p.capitalize() for p in key.split("_"))
        note = f"/* [{f['tag']}] {', '.join(f['ids'])} */"
        if kind == "text":
            continue
        if isinstance(kind, tuple):
            if kind[0] == "ascii":
                w(f"static const uint8_t {arr}[{len(v)}] __attribute__((unused)) = {{ {', '.join(str(ord(ch)) for ch in v)} }};   {note}")
            else:
                ctype = "uint16_t" if kind[0] == "hz" else "uint8_t"
                w(f"static const {ctype} {arr}[{len(v)}] __attribute__((unused)) = {{ {', '.join(str(x) for x in v)} }};   {note}")
        elif kind == "string":
            w(f"#define SIMDATA_{name} {c_str(v)}   {note}")
        elif kind == "bool":
            w(f"#define SIMDATA_{name} {1 if v else 0}   {note}")
        elif kind == "dbfs":
            w(f"#define SIMDATA_{name} ({float(v)})   {note}")
        else:
            w(f"#define SIMDATA_{name} {v}   {note}")
    w("")
    w("/* ---- Every fact, for listing (sixtysim facts, the simulator's log): its key, evidence tag, the")
    w("   questions it stands for, its value as the JSON gives it, and what it is ---- */")
    w("typedef struct { const char *key, *tag, *ids, *value, *what; } SimdataFact;")
    w("static const SimdataFact kSimdataFacts[] __attribute__((unused)) = {")
    for key in FACTS:
        f = facts[key]
        w(f"    {{ {c_str(key)}, {c_str(f['tag'])}, {c_str(', '.join(f['ids']))}, {c_str(json.dumps(f['value']))}, {c_str(f['what'])} }},")
    w("};")
    w(f"#define SIMDATA_NFACTS {len(FACTS)}")
    w("")
    w("/* ---- The controls: what each sends. A name with {n} is one control per channel of the model, n = 1 for")
    w("   the leftmost, its number n - 1 steps on. ---- */")
    w("enum { " + ", ".join(f"SIMDATA_{c.upper()} = {i + 1}" for i, c in enumerate(CLASSES)) + " };")
    w("typedef struct {")
    w("    const char *name;")
    w("    uint8_t cls;            /* SIMDATA_FADER ... SIMDATA_BUTTON */")
    w("    uint8_t status;         /* 0xB0 (a CC) or 0x90 (a note), on MIDI channel midi_channel */")
    w("    uint8_t number, step;   /* its CC or note number, for the leftmost channel; the step to the next */")
    w("    uint8_t def;            /* a CC's value at start, and in the state dump until it moves */")
    w("    uint8_t midi_channel;   /* 1-16; 0 = SIMDATA_MIDI_CHANNEL */")
    w("    const char *models;     /* \",sixty-one,sixty-two,\": the models that have it (the model table's uid) */")
    w("    const char *panel;      /* its label's id in kSimdataPanel (\"channel{n}.fader\"), or \"\" for none */")
    w("    const char *tag, *ids, *what;")
    w("} SimdataControl;")
    w("static const SimdataControl kSimdataControls[] __attribute__((unused)) = {")
    for c in data["controls"]:
        ms = "," + ",".join(c.get("models", MODELS)) + ","
        status = "0xB0" if c["type"] == "cc" else "0x90"
        w(f"    {{ {c_str(c['name'])}, SIMDATA_{c['class'].upper()}, {status}, {c['number']}, {c.get('step', 1)}, {c.get('default', 0)}, "
          f"{c.get('midi_channel', 0)}, {c_str(ms)}, {c_str(c.get('panel', ''))}, {c_str(c['tag'])}, {c_str(', '.join(c['ids']))}, "
          f"{c_str(c['what'])} }},")
    w("};")
    w(f"#define SIMDATA_NCONTROLS {len(data['controls'])}")
    w("")
    w("/* ---- The panel: the text printed on each model's panel (docs/SIMULATOR.md, \"The facts\"), one entry per")
    w("   control and channel. \"<USB> \" is Rane's printed USB symbol. ---- */")
    w("typedef struct {")
    w("    const char *model;              /* the model table's uid */")
    w("    const char *id;                 /* \"channel1.fader\": channel n counts from the left */")
    w("    const char *label;              /* as printed; \"\" nothing printed; \"?\" no drawing shows it; NULL: the model has none */")
    w("    const char *kind;               /* fader, knob, selector, button, ... */")
    w("    const char *positions;          /* a selector's or switch's positions as printed, \"|\" between them */")
    w("    const char *analogue;           /* the positions that pick an analogue input */")
    w("    const char *usb;                /* \"<position>=<pair>:<port>|...\": the position that plays USB playback pair <pair>")
    w("                                       (1 = channels 1-2) from the computer on port A, B, or either (empty) */")
    w("    const char *sends;              /* the value its CC sends at each position, in their order, \"|\" between them; \"\" not known */")
    w("    const char *by, *rel;           /* what is printed beside it, and where it is from that: above, under, beside */")
    w("    const char *under, *section;    /* the row heading it sits under; the section it is in */")
    w("    const char *at;                 /* front or rear; \"\" for the top */")
    w("    const char *guess;              /* for \"?\": the manual's own name for it */")
    w("    const char *desc_en, *desc_es;  /* for \"?\": what it is; for NULL: why the model has none */")
    w("    const char *ids;                /* the docs/OPEN-QUESTIONS.md questions that ask a tester for it */")
    w("    const char *tag, *src;          /* its evidence: read, inferred, unknown, measured; \"Rane's ... owner's manual, p. 10\" */")
    w("    const char *what;")
    w("} SimdataLabel;")
    w("static const SimdataLabel kSimdataPanel[] __attribute__((unused)) = {")
    for model in MODELS:
        manual = data["panel"]["models"][model]["manual"]
        for lid, f in labels[model].items():
            src = f.get("src") or f"{manual}, {f['page']}"
            if "absent" in f:
                w(f"    {{ {c_str(model)}, {c_str(lid)}, NULL, \"\", \"\", \"\", \"\", \"\", \"\", \"\", \"\", \"\", \"\", \"\", {c_str(f['absent'])}, \"\", \"\", "
                  f"{c_str(f['tag'])}, {c_str(src)}, \"\" }},")
                continue
            usb = "|".join(f"{p}={pair}:{port}" for p, pair, port in f.get("usb", []))
            w(f"    {{ {c_str(model)}, {c_str(lid)}, {c_str(f['label'])}, {c_str(f['kind'])}, {c_str('|'.join(f.get('positions', [])))}, "
              f"{c_str('|'.join(f.get('analogue', [])))}, {c_str(usb)}, {c_str('|'.join(str(v) for v in f.get('sends', [])))}, {c_str(f.get('by', ''))}, {c_str(f.get('rel', 'above' if f.get('by') else ''))}, "
              f"{c_str(f.get('under', ''))}, {c_str(f.get('section', ''))}, {c_str(f.get('at', ''))}, {c_str(f.get('guess', ''))}, "
              f"{c_str(f.get('desc_en', ''))}, {c_str(f.get('desc_es', ''))}, {c_str(', '.join(f.get('ids', [])))}, {c_str(f['tag'])}, {c_str(src)}, "
              f"{c_str(f.get('what', ''))} }},")
    w("};")
    w(f"#define SIMDATA_NPANEL {sum(len(v) for v in labels.values())}")
    w("")
    w("/* What a step asks of the tester on each model, its {placeholders} naming labels above ({ch.x}: the channel's");
    w("   own); none_en and none_es (and en NULL): why the model has no such step. */")
    w("typedef struct { const char *model, *id, *en, *es, *none_en, *none_es, *tag, *src; } SimdataProcedure;")
    w("static const SimdataProcedure kSimdataProcedures[] __attribute__((unused)) = {")
    for model in MODELS:
        manual = data["panel"]["models"][model]["manual"]
        for pid, pr in procs[model].items():
            en = c_str(pr["en"]) if "en" in pr else "NULL"
            es = c_str(pr["es"]) if "es" in pr else "NULL"
            w(f"    {{ {c_str(model)}, {c_str(pid)}, {en}, {es}, {c_str(pr.get('none_en', ''))}, {c_str(pr.get('none_es', ''))}, "
              f"{c_str(pr['tag'])}, {c_str(manual + ', ' + pr['page'])} }},")
    w("};")
    w(f"#define SIMDATA_NPROCEDURES {sum(len(v) for v in procs.values())}")
    w("")
    w("#endif")
    with open(sys.argv[2], "w") as fh:
        fh.write("\n".join(out) + "\n")


if __name__ == "__main__":
    main()
