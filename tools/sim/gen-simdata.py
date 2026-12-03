#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""gen-simdata.py SIMDATA.json OUT.h — the simulated mixer's facts (tools/sim/simdata.json) as a C header.

The debug driver's simulator (plugin/SixtySim.m), sixtysim and the test kit's simulation
(tools/kit/backend_sim.m) all include the header, so the JSON is the one place the facts are kept: no JSON
is parsed inside coreaudiod. The Makefile runs this at build time, into build/gen/SixtySimData.h.

The file is checked strictly: every fact this script knows must be there with a value of its type, an
evidence tag the file defines and at least one docs/OPEN-QUESTIONS.md ID; nothing it doesn't know may be.
Exits 1, saying what is wrong, if it isn't so.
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
    "port_sysex": "byte",
    "handshake_reply_ms": "ms",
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
CONTROL_KEYS = {"name", "class", "type", "number", "default", "step", "midi_channel", "models", "tag", "ids", "what"}
CLASSES = ["fader", "xfader", "knob", "switch", "button"]
MODELS = ["sixty-one", "sixty-two", "sixty-four", "sixty-eight"]
ID_RE = re.compile(r"^[A-Z]+-[0-9]{2}$")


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


def main():
    if len(sys.argv) != 3:
        die("usage: gen-simdata.py SIMDATA.json OUT.h")
    raw = open(sys.argv[1], "rb").read()
    data = json.loads(raw)
    if set(data) != {"about", "schema_version", "tags", "facts", "controls"} or data["schema_version"] != 1:
        die("the file's top level must be about, schema_version (1), tags, facts and controls")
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
    w("    const char *tag, *ids, *what;")
    w("} SimdataControl;")
    w("static const SimdataControl kSimdataControls[] __attribute__((unused)) = {")
    for c in data["controls"]:
        ms = "," + ",".join(c.get("models", MODELS)) + ","
        status = "0xB0" if c["type"] == "cc" else "0x90"
        w(f"    {{ {c_str(c['name'])}, SIMDATA_{c['class'].upper()}, {status}, {c['number']}, {c.get('step', 1)}, {c.get('default', 0)}, "
          f"{c.get('midi_channel', 0)}, {c_str(ms)}, {c_str(c['tag'])}, {c_str(', '.join(c['ids']))}, {c_str(c['what'])} }},")
    w("};")
    w(f"#define SIMDATA_NCONTROLS {len(data['controls'])}")
    w("")
    w("#endif")
    with open(sys.argv[2], "w") as fh:
        fh.write("\n".join(out) + "\n")


if __name__ == "__main__":
    main()
