#!/usr/bin/env python3
"""Write the screenshots a "[shots]" CI run printed: gh api .../jobs/ID/logs | Tools/ShotsFromLog.py OUT_DIR"""
import base64, pathlib, re, sys

out = pathlib.Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
name, data = None, []
for line in sys.stdin:
    line = line.rstrip("\n").lstrip("\ufeff").split(" ", 1)[-1]
    if m := re.fullmatch(r"SHOT-BEGIN ([a-z0-9-]+)", line): name, data = m[1], []
    elif line == "SHOT-END" and name:
        (out / f"{name}.jpg").write_bytes(base64.b64decode("".join(data))); print(name); name = None
    elif name: data.append(line)
