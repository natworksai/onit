#!/usr/bin/env python3
"""A driver as it is with Safari's menus, dates and times. Setting a menu takes long, fails and leaves its list open. A
click opens it too. AM or PM has no name, and shows PM while the time is still empty. Its items can't be
clicked, and it closes when the app comes to the front, but the arrow keys and Return work. The open list catches everything
else until it is closed. A part of a date says it was set and isn't, and takes only the first of several characters that
come at once. The rest goes to the real one, REAL. /tmp/menu.json holds
whether the list is open and how much it caught."""
import json, os, re, subprocess, sys, threading, time

real = subprocess.Popen([os.environ["REAL"], *sys.argv[1:]], stdin=subprocess.PIPE, stdout=subprocess.PIPE)
OPTIONS = ["Choose one", "France", "India", "Japan"]
FIRST = 900
state = {"open": False, "shown": OPTIONS[0], "caught": 0, "half": False}
menu = {}
parts = set()


def answers():
    for line in real.stdout:
        reply = json.loads(line)
        data = (reply.get("result") or {}).get("structuredContent") or {}
        if data.get("tree_markdown"):
            parts.clear()
            half = "AM" if state["half"] else "PM"
            data["tree_markdown"] = re.sub(r'(\] spin button) "AM/PM[^"]*" value="[^"]*"', rf'\1 = "{half}"', data["tree_markdown"])
            parts.update(re.findall(r'\[(\d+)\] spin button (?!"People)', data["tree_markdown"]))
            found = re.search(r'\[(\d+)\] combo ?box "Country"', data["tree_markdown"], re.I)
            if found:
                menu.update(at=found[1])
                tree = data["tree_markdown"].replace(found[0], f'[{found[1]}] AXPopUpButton "Country" = "{state["shown"]}"')
                if state["open"]:
                    tree += "\n" + "\n".join(f'- [{FIRST + i}] menu item "{name}"' for i, name in enumerate(OPTIONS))
                data["tree_markdown"] = tree
        os.write(1, json.dumps(reply).encode() + b"\n")


def answer(call, text, **more):
    with open("/tmp/menu.json", "w") as out:
        json.dump({name: state[name] for name in ("open", "shown", "caught")}, out)
    os.write(1, json.dumps({"jsonrpc": "2.0", "id": call["id"], "result": {"content": [{"type": "text", "text": text}], **more}}).encode() + b"\n")


threading.Thread(target=answers).start()
for line in sys.stdin.buffer:
    call = json.loads(line)
    tool, given = call.get("params", {}).get("name"), call.get("params", {}).get("arguments", {})
    field = str(given.get("element_token", "")).split(":")[-1]
    if tool == "click" and field == menu.get("at") and not state["open"]:
        state["open"] = True
        answer(call, "ok", structuredContent={})
        continue
    if tool == "set_value" and field == menu.get("at"):
        time.sleep(2.5)
        state["open"] = True
        answer(call, "The menu exposed no options even after it was opened, so nothing was selected.", isError=True,
               structuredContent={"code": "option_not_found"})
        continue
    if tool == "set_value" and field in parts:
        answer(call, "ok", structuredContent={})
        continue
    if tool == "type_text" and given.get("text") == "AM":
        state["half"] = True
    if tool == "type_text" and field in parts and not given.get("delay_ms"):
        given["text"] = given["text"][:1]
        line = json.dumps(call).encode() + b"\n"
    if state["open"] and tool == "click" and field.isdigit() and int(field) >= FIRST:
        if given.get("delivery_mode") == "foreground":
            state["open"] = False
            answer(call, "An attached sheet blocks this element.", isError=True, structuredContent={"code": "stale_element_token"})
            continue
        answer(call, "It is an item of a menu that names no window.", isError=True, structuredContent={
            "code": "element_outside_target_window", "effect": "refused", "escalation": {"recommended": "foreground"}})
        continue
    if state["open"] and tool in ("click", "set_value", "type_text", "press_key", "scroll", "invoke_menu"):
        if tool == "press_key" and given["key"] == "escape":
            state["open"] = False
        elif tool == "press_key" and given["key"] in ("up", "down"):
            state["on"] = state.get("on", OPTIONS.index(state["shown"])) + (1 if given["key"] == "down" else -1)
        elif tool == "press_key" and given["key"] == "return":
            state.update(open=False, shown=OPTIONS[state.pop("on", OPTIONS.index(state["shown"]))])
        else:
            state["caught"] += 1
        answer(call, "ok", structuredContent={})
        continue
    real.stdin.write(line)
    real.stdin.flush()
real.stdin.close()
real.wait()
