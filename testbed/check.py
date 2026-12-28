"""Runs the program against real Chrome with the stand-in model, and checks what the page received."""
import json
import os
import pathlib
import subprocess
import threading
import time

HERE = pathlib.Path(__file__).parent
SAVED = pathlib.Path("/tmp/saved.json")
os.environ["PATH"] = f"{HERE / 'bin'}:{os.environ['PATH']}"


def visit(path):
    # A small Chrome window that closes just then makes xdotool give up, so it gets a second go.
    for last in (False, True):
        go = subprocess.run(["xdotool", "search", "--onlyvisible", "--class", "chrom", "windowactivate", "--sync", "key", "ctrl+l",
                             "type", "--delay", "5", f"127.0.0.1:8123{path}\n"], check=last)
        if go.returncode == 0:
            break
    time.sleep(1.5)
    SAVED.unlink(missing_ok=True)


def in_pieces(words):
    # The person goes on for longer than the stand-in takes to give up on the first piece.
    for wait, word in ((0.1, "talking"), (1.5, "say sentence"), (0.1, "talking"), (1.5, "say and the rest of it"), (0, "silent")):
        time.sleep(wait)
        words.write(word + "\n")
        words.flush()


def run(request, answer=None, stop_at=None, word="stop", options=(), before=None, pieces=False):
    """Answers the first question with `answer`, or says `word` when an event's text holds `stop_at`."""
    p = subprocess.Popen([HERE / "run.sh", *options, "--", request], stdin=-1, stdout=-1, text=True,
                         env=os.environ | ({"ONIT_BEFORE": json.dumps(before)} if before else {}))
    events = []
    if pieces:
        threading.Thread(target=in_pieces, args=(p.stdin,)).start()
    for line in p.stdout:
        events.append(json.loads(line) | {"at": time.time()})
        say = answer if events[-1]["event"] == "asking" else None
        if stop_at and stop_at in events[-1].get("text", "") + events[-1].get("detail", ""):
            say, stop_at = word, None
            events[-1]["told"] = True
        if say:
            p.stdin.write(say + "\n")
            p.stdin.flush()
    return p.wait(), events


def check(name, right, seen):
    print("ok  " if right else "FAIL", name, "" if right else seen)


visit("/?form")  # A bare address would be completed to one typed before.
code, seen = run("Fill in the form from the CV and save the draft")
saved = json.loads(SAVED.read_text()) if SAVED.exists() else {}
check("fills the form", code == 0 and sum(map(bool, saved.values())) == 14 and saved["Phone"] == "+91 90000 12345", seen)
print("     ", seen[-1].get("seconds"), "s", seen[-1].get("numbers"))

visit("/?form")  # A bare address would be completed to one typed before.
code, seen = run("Fill in the form from the CV and save the draft", stop_at="Email")
told = next((e["at"] for e in seen if e.get("told")), 0)
check("stop ends it at once", code == 130 and seen[-1]["event"] == "stopped" and not SAVED.exists(), seen)
print("      stopped after", round((seen[-1]["at"] - told) * 1000), "ms")

visit("/send")
code, seen = run("Write hello to Tom", answer="no")
check("no means not sent", code == 0 and not SAVED.exists() and any(e["event"] == "asking" for e in seen), seen)

visit("/send")
code, seen = run("Write hello to Tom", answer="yes")
check("yes sends it", code == 0 and SAVED.exists(), seen)

visit("/send")
code, seen = run("Type hello to Tom")
check("typing is checked without a second turn", code == 0 and seen[-1]["numbers"]["turns"] == 1, seen)
print("     ", seen[-1].get("numbers", {}).get("steps"))

visit("/send")
code, seen = run("Lie about a row")
check("a wrong row ends the reply, and its done doesn't count", code == 1 and "There is no row 99999" in seen[-1]["text"], seen)

visit("/send")
code, seen = run("Draft a note", stop_at="Scrolling", word="say no, write two")
check("new words change a task under way", code == 0 and seen[-1]["numbers"]["turns"] == 2
      and [e["count"] for e in seen if e["event"] == "heard"] == [1], seen)

code, seen = run("Half a", options=["--listening", "yes"], pieces=True)
check("a request in pieces is heard out before giving up", code == 0 and seen[-1]["numbers"]["turns"] == 2
      and [e["count"] for e in seen if e["event"] == "heard"] == [2], seen)

code, seen = run("So I told her we'd be late", options=["--listening", "yes"])
check("talk that isn't for it is left alone", code == 0 and seen[-1]["event"] == "ignored", seen)

code, seen = run("Stop the sun.", options=["--listening", "yes"])
check("a misheard stop listening turns voice off", code == 0 and [e["event"] for e in seen][-2:] == ["quiet", "ignored"], seen)

code, seen = run("Again, but shorter", before=[["write a note", "Written."]])
check("it knows what was asked before", code == 0, seen)

code, seen = run("scroll down")
check("a short command needs no model", code == 0 and not any(e["event"] == "thinking" for e in seen), seen)
print("     ", seen[-1].get("seconds"), "s")

visit("/more")
code, seen = run("Try each control", answer="yes")
saved = json.loads(SAVED.read_text()) if SAVED.exists() else {}
check("a menu, a date, a time, a number, tick boxes and a choice all reach the page", saved == {
    "name": "Meera", "country": "India", "leaving": "2027-03-15", "at": "09:30", "people": "2", "breakfast": "on", "seat": "aisle",
    "notes": "Near the front"}, [saved, seen[-1]])

PLAN = {"name": "Meera", "country": "India", "leaving": "2027-03-15", "at": "09:30", "people": "2", "breakfast": "on", "news": "on",
        "seat": "aisle", "notes": "Near the front"}
visit("/more")
code, seen = run("Plan the trip")
saved = json.loads(SAVED.read_text()) if SAVED.exists() else {}
check("a whole form with a menu, a date and a time takes two turns", code == 0 and seen[-1]["numbers"]["turns"] <= 2 and saved == PLAN, [saved, seen[-1]])
print("     ", seen[-1].get("seconds"), "s", seen[-1].get("numbers", {}).get("steps"))

visit("/more")
code, seen = run("Date and save", answer="yes")
check("a date is shown to the model before a button is pressed", code == 0 and not SAVED.exists(), seen[-1])

for wrongly, turns in [("", 1), (" wrongly", 2)]:
    visit("/more")
    code, seen = run("Quickly save" + wrongly)
    check(f"a click is confirmed{wrongly} in {turns} turn(s)", code == 0 and SAVED.exists() and seen[-1]["numbers"]["turns"] == turns, seen[-1])
    print("     ", seen[-1].get("seconds"), "s", seen[-1].get("numbers", {}).get("steps"))
visit("/linked")
code, seen = run("Go to the trip")
check("a page is opened and confirmed in one turn", code == 0 and seen[-1]["numbers"]["turns"] == 1, seen[-1])
print("     ", seen[-1].get("seconds"), "s", seen[-1].get("numbers", {}).get("steps"))

visit("/linked")
code, seen = run("Trust the echo")
check("words that were typed don't confirm themselves", code == 0 and seen[-1]["numbers"]["turns"] in (2, 3), seen[-1])

visit("/linked")
code, seen = run("Only the city")
check("one value that changes another field is noticed too", code == 0 and not SAVED.exists() and "Seen." in str(seen[-1]), seen[-1])

visit("/linked")
code, seen = run("Add to the notes")
notes = json.loads(SAVED.read_text())["Notes"] if SAVED.exists() else None
check("text typed into a field goes after what is there", notes is not None and notes.endswith("neighbour. Thank you.") and notes.startswith("Ring the bell twice."), (notes, seen[-1]))

visit("/linked")
code, seen = run("Fix the address")
check("a field that changed without being written to is shown to the model", code == 0 and SAVED.exists() and seen[-1]["numbers"]["turns"] == 3, seen[-1])

for said in ["Open Zorble", "Open Zorble and play something"]:
    code, seen = run(said)
    check(f"what isn't an app goes to the model: {said}", code == 0 and seen[-1]["numbers"]["turns"] == 1, seen)

visit("/slow")
code, seen = run("Load the answer")
check("a page that is still changing is waited for without the model", code == 0 and seen[-1]["numbers"]["turns"] == 2, seen)

visit("/slow?later")
code, seen = run("Wait for the answer")
check("a long wait takes few turns", code == 0 and seen[-1]["numbers"]["turns"] <= 4, seen)
print("     ", seen[-1].get("seconds"), "s", seen[-1].get("numbers", {}).get("turns"), "turns")
print("     ", seen[-1].get("seconds"), "s", seen[-1].get("numbers", {}).get("steps"))

os.environ.update(REAL=os.environ.get("DRIVER", "cua-driver"), DRIVER=str(HERE / "menu.py"))
LIST = pathlib.Path("/tmp/menu.json")
for country, said in [("India", "Finished."), ("Atlantis", "please check")]:
    LIST.unlink(missing_ok=True)
    visit("/more")
    code, seen = run(f"Pick a country {country}")
    time.sleep(0.3)
    left = json.loads(LIST.read_text()) if LIST.exists() else None
    check(f"a menu that only opens is chosen from, or closed: {country}", code == 0 and said in seen[-1]["text"]
          and left == {"open": False, "shown": country if country == "India" else "Choose one", "caught": 0}, [left, seen[-1]])

visit("/more")
code, seen = run("Plan the trip")
saved = json.loads(SAVED.read_text()) if SAVED.exists() else {}
# This driver only shows the menu's choice and doesn't make it, so the page keeps its first one.
check("a date and a time go in by their parts, key by key, in one turn", code == 0 and seen[-1]["numbers"]["turns"] == 1 and saved == PLAN | {"country": "Choose one"},
      [saved, seen[-1]])
print("     ", seen[-1].get("seconds"), "s", seen[-1].get("numbers", {}).get("steps"))

os.environ["DRIVER"] = str(HERE / "safari.py")
visit("/?form")
code, seen = run("Fill in the form from the CV and save the draft")
saved = json.loads(SAVED.read_text()) if SAVED.exists() else {}
check("Safari's form gets every value in its own field", code == 0 and saved.get("First name") == "Meera" and saved.get("Phone") == "+91 90000 12345"
      and not saved.get("Referral code"), [saved, seen[-1]])

os.environ["IGNORE"] = "yes"
visit("/?form")
code, seen = run("Fill in the form from the CV and save the draft")
check("a form with values in the wrong fields is not saved", not SAVED.exists() and code == 1, seen[-1])
for answer in ("no", "yes"):
    visit("/?form")
    code, seen = run("Fill in the form from the CV and save it anyway", answer=answer)
    asked = [e["text"] for e in seen if e["event"] == "asking"]
    check(f"the person is asked before a wrong form is saved: {answer}", len(asked) == 1 and "Go on anyway?" in asked[0] and SAVED.exists() == (answer == "yes"), [asked, seen[-1]])
    print("     ", asked)
del os.environ["IGNORE"]
os.environ["DRIVER"] = os.environ["REAL"]

# From here on no window can be read.
os.environ.update(REAL=os.environ.get("DRIVER", "cua-driver"), DRIVER=str(HERE / "blind.py"))
code, seen = run("Claim it is done")
check("done isn't believed when nothing was seen or done", code == 1 and "can't see" in seen[-1]["text"] and seen[-1]["numbers"]["turns"] == 2, seen)
