# SPDX-License-Identifier: GPL-3.0-or-later
"""gen-schema.py: tools/kit/results.schema.json as a C string, for sixtysim's replay (tools/sim/replay.m), which
checks a results zip against it with no repository to read it from (python3 -I tools/sim/gen-schema.py IN OUT).
The file must be JSON; every byte that isn't printable ASCII is written as an octal escape."""
import json
import sys

src, out = sys.argv[1], sys.argv[2]
data = open(src, "rb").read()
json.loads(data)
body = "".join(chr(b) if 32 <= b < 127 and b not in (ord('"'), ord("\\"), ord("?")) else f"\\{b:03o}" for b in data)
with open(out, "w") as f:
    f.write("/* Generated from tools/kit/results.schema.json by tools/sim/gen-schema.py: don't edit. */\n")
    f.write(f'static const char kResultsSchemaJSON[] = "{body}";\n')
