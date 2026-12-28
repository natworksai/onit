#!/usr/bin/env python3
"""A driver as it is with Safari: what is set in a field without the cursor also lands in the one that has it.
The rest goes to the real one, REAL. Windows of Chrome are given Safari's name."""
import json, os, subprocess, sys, threading

real = subprocess.Popen([os.environ["REAL"], *sys.argv[1:]], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
extra, cursor = set(), None


def answers():
    for line in real.stdout:
        reply = json.loads(line)
        if reply.get("id") not in extra:
            os.write(1, line.replace(b"Chromium-browser", b"Safari"))


threading.Thread(target=answers).start()
for line in sys.stdin.buffer:
    call = json.loads(line)
    tool, given = call.get("params", {}).get("name"), call.get("params", {}).get("arguments", {})
    field = str(given.get("element_token", "")).split(":")[-1]
    if tool == "set_value" and cursor and cursor != field:
        stray = json.loads(line)
        stray["id"] = f"stray {len(extra)}"
        extra.add(stray["id"])
        stray["params"]["arguments"]["element_token"] = given["element_token"].rsplit(":", 1)[0] + ":" + cursor
        stray["params"]["arguments"]["delivery_mode"] = "foreground"
        real.stdin.write(json.dumps(stray).encode() + b"\n")
    if tool in ("click", "set_value") and field:
        # A click only counts for a program that knows about this. Without IGNORE it moves the cursor, as in Safari.
        cursor = cursor if tool == "click" and os.environ.get("IGNORE") else field
    real.stdin.write(line)
    real.stdin.flush()
real.stdin.close()
real.wait()
