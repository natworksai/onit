#!/usr/bin/env python3
"""A driver as it is with a menu that takes no set value, as in Safari: setting one fails and leaves its list open, and
the open list catches everything else until it is closed. The rest goes to the real one, REAL. /tmp/menu.json holds
whether the list is open and how much it caught."""
import json, os, re, subprocess, sys, threading

real = subprocess.Popen([os.environ["REAL"], *sys.argv[1:]], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
OPTIONS = ["Choose one", "France", "India", "Japan"]
FIRST = 900
state = {"open": False, "shown": OPTIONS[0], "caught": 0}
menu = {}


def answers():
    for line in real.stdout:
        reply = json.loads(line)
        data = (reply.get("result") or {}).get("structuredContent") or {}
        if data.get("tree_markdown"):
            found = re.search(r'\[(\d+)\] combo ?box "Country"', data["tree_markdown"], re.I)
            if found:
                menu.update(at=found[1])
                tree = data["tree_markdown"].replace(found[0], f'{found[0]} = "{state["shown"]}"')
                if state["open"]:
                    tree += "\n" + "\n".join(f'- [{FIRST + i}] menu item "{name}"' for i, name in enumerate(OPTIONS))
                data["tree_markdown"] = tree
        os.write(1, json.dumps(reply).encode() + b"\n")


def answer(call, text, **more):
    with open("/tmp/menu.json", "w") as out:
        json.dump(state, out)
    os.write(1, json.dumps({"jsonrpc": "2.0", "id": call["id"], "result": {"content": [{"type": "text", "text": text}], **more}}).encode() + b"\n")


threading.Thread(target=answers).start()
for line in sys.stdin.buffer:
    call = json.loads(line)
    tool, given = call.get("params", {}).get("name"), call.get("params", {}).get("arguments", {})
    field = str(given.get("element_token", "")).split(":")[-1]
    if tool == "set_value" and field == menu.get("at"):
        state["open"] = True
        answer(call, "The menu exposed no options even after it was opened, so nothing was selected.", isError=True,
               structuredContent={"code": "option_not_found"})
        continue
    if state["open"] and tool in ("click", "set_value", "type_text", "press_key", "scroll", "invoke_menu"):
        if tool == "press_key" and given["key"] == "escape":
            state["open"] = False
        elif tool == "click" and field.isdigit() and int(field) >= FIRST:
            state.update(open=False, shown=OPTIONS[int(field) - FIRST])
        else:
            state["caught"] += 1
        answer(call, "ok", structuredContent={})
        continue
    real.stdin.write(line)
    real.stdin.flush()
real.stdin.close()
real.wait()
