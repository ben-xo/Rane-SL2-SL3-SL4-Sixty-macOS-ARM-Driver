# SPDX-License-Identifier: GPL-3.0-or-later
"""ingest.py: read a tester's results zip and show a maintainer what it answers (python3 -I).

    python3 -I tools/kit/ingest.py rane-sixty-results-<model>-<date>.zip [--issue N] [--id ID ...]
                                   [--allow-simulated]

For each question in docs/OPEN-QUESTIONS.md, in the document's order and under its headings: the record's
status, value, evidence and notes; where the answer goes (the row's "Used in": the docs and code to change);
and, for an answer, a draft of its [measured] tag with the test configuration (model, firmware, macOS, Apple
silicon or Intel, the USB port and hub depth, the driver build), never the tester's details. It also lists
the checks of what is built.

It only reads: the zip, the document and the schema (tools/kit/results.schema.json, checked first). It
changes no file: the maintainer makes each change, citing the issue (docs/COMMUNITY-TESTING.md, section 7).
A simulated run is refused unless --allow-simulated, which make kittest uses: the kit's own simulation
(sixtykit --simulate), and a run against a debug driver's simulated mixer (sixtysim, docs/SIMULATOR.md), whose
results say "simulated": true and name the simulator in their config. A run against a replay of another run's
results in that simulator (sixtysim replay, its config's simulator stamped SIMULATED REPLAY) is always refused,
--allow-simulated or not: its config holds the replayed run's facts, and must never be drafted into a tag.
Exit status: 0 shown; 1 the zip can't be read or doesn't match the schema; 2 bad arguments.
"""
import argparse
import importlib.util
import json
import pathlib
import re
import sys
import zipfile

ROOT = pathlib.Path(__file__).resolve().parents[2]


def load_schema_checker():
    spec = importlib.util.spec_from_file_location("kitschema", ROOT / "tools" / "kit" / "kitschema.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod.validate


def used_in(cell):
    """A "Used in" cell's places, each a file and what in it: split at ", " outside brackets and backticks."""
    places, cur, depth, tick = [], "", 0, False
    for i, ch in enumerate(cell):
        if ch == "`":
            tick = not tick
        elif not tick and ch in "()":
            depth += 1 if ch == "(" else -1
        if not tick and depth == 0 and cell[i:i + 2] == ", ":
            places.append(cur.strip())
            cur = ""
            continue
        cur += ch
    return [p.replace("`", "") for p in places + [cur.strip()] if p]


def questions(doc):
    """The document's rows, in order: {id, area, question, used_in, how, models}, by the tables' own headers."""
    rows, header, area = [], None, ""
    for line in doc.read_text().splitlines():
        if line.startswith("## "):
            area = line[3:].strip()
        if not line.startswith("|"):
            header = None
            continue
        cells = [c.strip() for c in line.strip().strip("|").split("|")]
        if cells[0] == "ID":
            header = cells
            continue
        if header and re.fullmatch(r"[A-Z]+-\d\d", cells[0]) and len(cells) >= len(header):
            row = dict(zip(header, cells))
            rows.append({"id": cells[0], "area": area, "question": row.get("Question", ""),
                         "used_in": used_in(row.get("Used in", "")),
                         "how": row.get("How a tester's run answers it", ""), "models": row.get("Models", "")})
    return rows


def measured_tag(cfg, issue):
    """The [measured] tag a fact from this run carries: the test configuration only."""
    hubs = cfg.get("hub_depth", 0)
    conn = "connected directly" if not hubs else f"through {hubs} hub{'s' if hubs != 1 else ''}"
    model = cfg.get("model", "?") + (f" ({cfg['model_variant']})" if cfg.get("model_variant") else "")
    parts = [model, f"firmware {cfg.get('firmware', '?')}", f"macOS {cfg.get('macos', '?')}",
             f"{cfg.get('arch', '?')} ({cfg.get('mac_model', '?')})", f"USB port {cfg.get('usb_port', '?')}, {conn}",
             f"driver {cfg.get('driver_version', '?')} {cfg.get('driver_build', '?')}", f"kit {cfg.get('kit_version', '?')}"]
    return "[measured: " + ", ".join(parts) + (f"; issue #{issue}" if issue else "") + "]"


def short(value, width=110):
    """A value in a few lines: scalars as key=value, a level down; the rest as compact JSON, cut."""
    if not isinstance(value, dict):
        text = json.dumps(value)
        return [text if len(text) <= width else text[:width - 3] + "..."]
    lines = []
    for part, v in value.items():
        if isinstance(v, dict):
            flat = ", ".join(f"{k}={json.dumps(x)}" for k, x in v.items() if not isinstance(x, (dict, list)))
            text = f"{part}: {flat}" if flat else f"{part}: {json.dumps(v)}"
        else:
            text = f"{part}: {json.dumps(v)}"
        lines.append(text if len(text) <= width else text[:width - 3] + "...")
    return lines


def main():
    ap = argparse.ArgumentParser(description="Show what a test kit results zip answers, with drafts of the [measured] tags. Changes nothing.")
    ap.add_argument("zip", type=pathlib.Path)
    ap.add_argument("--issue", help="the GitHub issue number, for the tags")
    ap.add_argument("--id", action="append", default=[], help="only these question IDs (repeatable)")
    ap.add_argument("--allow-simulated", action="store_true", help="show a simulated run's results (for make kittest)")
    ap.add_argument("--doc", type=pathlib.Path, default=ROOT / "docs" / "OPEN-QUESTIONS.md", help=argparse.SUPPRESS)
    args = ap.parse_args()

    # The zip's results.json, checked against the schema.
    try:
        z = zipfile.ZipFile(args.zip)
        name = next(n for n in z.namelist() if n.endswith("/results.json") and n.count("/") == 1)
        res = json.loads(z.read(name))
        files = set(z.namelist())
        top = name.split("/")[0]
    except (OSError, zipfile.BadZipFile, StopIteration, json.JSONDecodeError) as e:
        print(f"ingest: {args.zip} isn't a test kit results zip ({e or 'no results.json'})")
        return 1
    schema = json.loads((ROOT / "tools" / "kit" / "results.schema.json").read_text())
    errors = load_schema_checker()(res, schema)
    if errors:
        print("ingest: results.json doesn't match the schema:\n  " + "\n  ".join(errors[:20]))
        return 1
    if "REPLAY" in str(res["config"].get("simulator", "")):
        print("ingest: this is a run against a replay of another run's results in the simulator (sixtysim replay): "
              "never ingestible, with or without --allow-simulated")
        return 1
    if res["simulated"] and not args.allow_simulated:
        print(f"ingest: this is a simulated run ({res['config'].get('simulator') or 'sixtykit --simulate'}): its results are canned, not measured")
        return 1

    cfg = res["config"]
    tag = measured_tag(cfg, args.issue)
    print(f"{args.zip.name}{'  (SIMULATED: not measured)' if res['simulated'] else ''}")
    print(f"tag: {tag}")
    print(f"Serato DJ Pro {cfg.get('serato_version', '?')}, deck numbering: {cfg.get('serato_deck_numbering', 'not asked')} "
          "(a: decks 1-2 the leftmost pair of channels; b: 1-2 the centre pair): read the Serato answers through it")
    print("\nChecks of what is built:")
    for v in res["validation"]:
        print(f"  {v['result'].upper():4}  {v['name']}" + (f"  ({v['detail']})" if v["detail"] else ""))

    rows = questions(args.doc)
    recs = res["records"]
    unknown = sorted(set(recs) - {r["id"] for r in rows})
    area = None
    for row in rows:
        if args.id and row["id"] not in args.id:
            continue
        if row["area"] != area:
            area = row["area"]
            print(f"\n== {area}")
        rec = recs.get(row["id"])
        if not rec:
            print(f"\n{row['id']}  (no record: the kit run is older than this question)")
            continue
        print(f"\n{row['id']}  {rec['status'].upper()}  {row['question'][:150]}")
        if rec["status"] == "not-asked":
            print(f"  {rec['notes']}")
            continue
        if row["used_in"]:
            print("  used in: " + ", ".join(row["used_in"]))
        for line in short(rec["value"]) if rec["value"] is not None else []:
            print(f"  value  {line}")
        for line in rec["notes"].splitlines():
            print(f"  note   {line}")
        for e in rec["evidence"]:
            print(f"  file   {e}" + ("" if f"{top}/{e}" in files else "  (not in the zip)"))
        if rec["status"] in ("answered", "partial"):
            print(f"  draft  {row['id']}: {'' if rec['status'] == 'answered' else '(partly) '}<the answer, from the value above> {tag}")
    if unknown:
        print(f"\nRecords for questions the document no longer has: {', '.join(unknown)}")
    counts = {}
    for r in recs.values():
        counts[r["status"]] = counts.get(r["status"], 0) + 1
    print("\n" + ", ".join(f"{n} {s}" for s, n in sorted(counts.items())) + ". Nothing was changed: make each change by hand, citing the issue.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
