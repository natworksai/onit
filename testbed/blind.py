#!/usr/bin/env python3
"""A driver that can't read any window, as an older one is with a very full window. The rest goes to the real one, REAL."""
import json, os, subprocess, sys

real = subprocess.Popen([os.environ["REAL"], *sys.argv[1:]], stdin=subprocess.PIPE, stdout=sys.stdout.buffer)
for line in sys.stdin.buffer:
    call = json.loads(line)
    if call.get("params", {}).get("name") == "get_window_state":
        with open("/tmp/blind.log", "a") as log:
            log.write(json.dumps(call["params"]["arguments"]) + "\n")
        failed = {"isError": True, "content": [{"type": "text", "text": "timed out"}], "structuredContent": {"code": "timeout"}}
        os.write(1, (json.dumps({"jsonrpc": "2.0", "id": call["id"], "result": failed}) + "\n").encode())
        continue
    real.stdin.write(line)
    real.stdin.flush()
real.stdin.close()
real.wait()
