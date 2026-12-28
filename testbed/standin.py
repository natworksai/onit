"""A stand-in for a model: it knows the answers beforehand and streams them at a set pace. It tests the program around
the model, and says nothing about how well or how fast a real model works.

Usage: standin.py [seconds before the first word] [characters a second]
"""
import http.server
import json
import os
import re
import sys
import time

WAIT = float(sys.argv[1]) if len(sys.argv) > 1 else 0.8
PACE = float(sys.argv[2]) if len(sys.argv) > 2 else 500

LOG = os.environ.get("STANDIN_LOG")

# One of each kind of control: more.html. Each is tried in a turn of its own, so that one that fails doesn't hide the next.
# Where a browser takes no set value for a number, a click and typing follow. In front: what the row must show to skip those.
TRIP = [("", "set", "Name", "Meera"), ("", "set", "Country", "India"),
        *[("", "set", f".*({part}|{part.lower()}).*", text) for part, text in
          [("Month", "3"), ("Day", "15"), ("Year", "2027"), ("Hour", "9"), ("Minute", "30"), ("AM/PM", "AM")]],
        ("", "set", "People", "2"), ("2", "click", "People", None), ("2", "type", "", "2"),
        ("", "click", "Breakfast", None), ("", "click", "News by email", None), ("", "click", ".*Aisle", None),
        ("", "set", "Notes", "Near the front"), ("", "click", "Save trip", None)]
PARTS = r"Name|Country|Leaving on|At|People|Breakfast|News by email|Window|Aisle|Seat|Notes|Save trip|.*([Mm]onth|[Dd]ay|[Yy]ear|[Hh]our|[Mm]inute|AM/PM).*"
trip = {"rows": {}, "todo": [], "last": None}

FORM = {
    "First name": "Meera", "Last name": "Pillai", "Email": "meera.pillai@example.com", "Phone": "+91 90000 12345",
    "City": "Kochi", "Country": "India", "Current employer": "Bluewave Labs", "Job title": "Data analyst",
    "Highest degree": "MSc Statistics", "University": "University of Kerala", "Graduation year": "2018",
    "Skills": "SQL, Python, Tableau", "Start date": "1 February 2027", "Willing to relocate": "Yes",
}


def try_next(turn, now):
    """The next control, after noting how the last one went. It prints only the rows of this page."""
    rows = trip["rows"]
    if turn == 1:
        rows.clear()
        trip.update(todo=list(TRIP), last=None)
    changed = ""
    for line in now.splitlines():
        found = re.match(r'(\d+) ([a-z /]+?) "([^"]*)"', line)
        if found and re.fullmatch(PARTS, found[3]):
            print(f"  {line}", flush=True)
            rows[found[3]] = int(found[1])
            changed += line
    if trip["last"]:
        print(f"{trip['last']}: {'FAILED ' + now.splitlines()[0][:300] if 'was run' in now or 'not run' in now else 'ok'}", flush=True)
        skip = trip["last"][1] == "set" and trip["last"][3]
        # The typed way is for controls that took no set value.
        if skip and trip["todo"] and trip["todo"][0][0] and trip["todo"][0][0] in changed:
            wanted = trip["todo"][0][0]
            while trip["todo"][0][0] == wanted:
                trip["todo"].pop(0)
    while trip["todo"]:
        trip["last"] = _, do, name, text = trip["todo"].pop(0)
        if not name:
            return {"do": do, "text": text}
        at = next((at for label, at in rows.items() if re.fullmatch(name, label)), None)
        if at is not None:
            return {"do": do, "at": at} | ({"text": text} if text else {})
        print(f"no row is called {name}", flush=True)
        if trip["todo"] and trip["todo"][0][1] == "type":
            trip["todo"].pop(0)
    return {"do": "done", "say": "Tried them all."}


def reply(messages):
    request, now = messages[1]["content"], messages[-1]["content"]
    turn = len(messages) // 2
    text = "\n".join(m["content"] for m in messages if m["role"] == "user")
    row = lambda name: int(re.findall(rf'^(\d+) (?:entry|push button|button|textfield) "{re.escape(name)}"', text, re.M)[-1])
    if request.startswith("Fill"):
        if turn == 1:
            lines = [{"do": "set", "at": row(f), "text": v} for f, v in FORM.items()]
            return lines + [{"do": "click", "at": row("Save draft")}]
        if "doesn't show what you wrote" in now and "save it anyway" in request:
            return [{"do": "click", "at": row("Save draft")}]
        if "Draft saved" in now:
            return [{"do": "done", "say": "Filled in 14 fields and saved the draft. The CV has no referral code."}]
        return [{"do": "fail", "say": "The draft was not saved."}]
    if request.startswith("Pick a country"):
        country, menu = request.split()[3].strip('"'), int(re.findall(r'^(\d+) [a-z ]+ "Country"', text, re.M)[-1])
        if turn == 1:
            return [{"do": "set", "at": menu, "text": country}, {"do": "set", "at": row("Name"), "text": "Meera"}, {"do": "click", "at": row("Save trip")}]
        if turn == 2 and "opened a list" in now:
            return [{"do": "set", "at": row("Name"), "text": "Meera"}, {"do": "done", "say": "Name written."}]
        if turn == 2 and "rows have moved" in now:
            return [{"do": "set", "at": row("Name"), "text": "Meera"}, {"do": "click", "at": row("Save trip")}]
        return [{"do": "done", "say": "Finished."}]
    if request.startswith("Plan the trip"):
        # Everything in one reply, a date and a time by their parts.
        # They are called "Month Leaving on" in one browser and "month" in another, and not every computer has AM and PM.
        def part(name):
            found = re.findall(rf'^(\d+) [a-z ]+ "[^"\n]*{name}[^"\n]*"', text, re.M | re.I)
            return int(found[-1]) if found else None
        if turn == 1:
            wanted = [("Name", "Meera"), ("Country", "India"), ("Month", "3"), ("Day", "15"), ("Year", "2027"), ("Hour", "9"), ("Minute", "30"),
                      ("AM/PM", "AM"), ("People", "2"), ("Notes", "Near the front")]
            return [{"do": "set", "at": part(name), "text": value} for name, value in wanted if part(name) is not None] + [
                {"do": "click", "at": part("Breakfast")}, {"do": "click", "at": part("Aisle")}, {"do": "click", "at": row("Save trip")},
                {"do": "done", "say": "Trip saved", "shows": "Trip saved"}]
        # Chrome on Linux doesn't tell what its menu shows, so that is asked about once.
        if turn == 2 and "Check below that \"Country\" shows" in now:
            return [{"do": "click", "at": part("Breakfast")}, {"do": "click", "at": part("Aisle")}, {"do": "click", "at": row("Save trip")},
                    {"do": "done", "say": "Trip saved", "shows": "Trip saved"}]
        return [{"do": "fail", "say": now[:600]}]
    if request.startswith("Quickly save"):
        words = "Trip lost" if "wrongly" in request else "Trip saved"
        if turn == 1:
            return [{"do": "set", "at": row("Name"), "text": "Meera"}, {"do": "click", "at": row("Save trip")}, {"do": "done", "say": "Trip saved", "shows": words}]
        return [{"do": "done", "say": "Seen."} if "didn't come up" in now and "Trip saved" in now else {"do": "fail", "say": now[:200]}]
    if request.startswith("Trust the echo"):
        # The street's name comes up in the page as soon as it is typed, whether or not the button did anything.
        if turn == 1:
            return [{"do": "set", "at": row("Street"), "text": "MG Road"}, {"do": "click", "at": row("Look up")}, {"do": "done", "say": "Found", "shows": "MG Road"}]
        return [{"do": "done", "say": "Seen."} if "didn't come up" in now else {"do": "fail", "say": now[:200]}]
    if request.startswith("Go to the trip"):
        return [{"do": "open", "app": "Chromium-browser", "url": "http://127.0.0.1:8123/more"}, {"do": "done", "say": "Opened", "shows": "Trip form"}] if turn == 1 else [{"do": "fail", "say": now[:200]}]
    if request.startswith("Only the city"):
        if turn == 1:
            return [{"do": "set", "at": row("City"), "text": "Kochi"}, {"do": "click", "at": row("Save")}]
        return [{"do": "done", "say": "Seen." if '"Code" changed too' in now else "Not seen."}]
    if request.startswith("Add to the notes"):
        if turn == 1:
            return [{"do": "type", "at": row("Notes"), "text": " Thank you."}, {"do": "click", "at": row("Save")}]
        return [{"do": "click", "at": row("Save")}] if turn == 2 and "Saved" not in now else [{"do": "done", "say": "Saved."}]
    if request.startswith("Fix the address"):
        if turn == 1:
            return [{"do": "set", "at": row("Street"), "text": "MG Road"}, {"do": "set", "at": row("City"), "text": "Kochi"}, {"do": "click", "at": row("Save")}]
        if turn == 2:
            return [{"do": "click", "at": row("Save")} if '"Code" changed too' in now else {"do": "fail", "say": now[:200]}]
        return [{"do": "done", "say": "Saved."}]
    if request.startswith("Date and save"):
        if turn == 1:
            at = min(int(n) for n in re.findall(r'^(\d+) [a-z ]+ "(?:Month|Day|Year) ', text, re.M))
            return [{"do": "type", "at": at, "text": "03152027"}, {"do": "click", "at": row("Save trip")}]
        return [{"do": "done" if "Check below that" in now else "fail", "say": now[:200]}]
    if request.startswith("Try each"):
        return [try_next(turn, now)]
    if request.startswith("Write"):
        if turn == 1:
            return [{"do": "set", "at": row("Message"), "text": "Hello"}, {"do": "click", "at": row("Send")}]
        if "said no" in now:
            return [{"do": "done", "say": "The message is written but not sent."}]
        return [{"do": "done", "say": "Sent."}]
    if request.startswith("Type"):
        at = row("Message")
        return [{"do": "click", "at": at}, {"do": "type", "text": "Hello there"}, {"do": "done", "say": "Written."}]
    if request.startswith("Draft"):
        # The last line is what the program must not run once the person has spoken.
        if turn == 1:
            return [{"do": "set", "at": row("Message"), "text": "One"}] + [{"do": "scroll", "dir": "down"}] * 40 + [{"do": "done", "say": "x"}]
        if "The person now says: \"no, write two\"" not in now:
            return [{"do": "fail", "say": now[:200]}]
        return [{"do": "set", "at": row("Message"), "text": "Two"}, {"do": "done", "say": "Written."}]
    if request.startswith("Half a"):
        # A request that came in pieces makes sense only once all of them are heard.
        whole = 'now says: "sentence and the rest of it"' in now
        return [{"do": "done", "say": "Heard."} if whole else {"do": "fail", "why": "unclear", "say": now[:200]}]
    if request.startswith("So I told"):
        return [{"do": "ignore"} if "microphone stays on" in now else {"do": "fail", "say": "not told about the microphone"}]
    if request.startswith("Stop the sun"):
        return [{"do": "quiet"}]
    if request.startswith("Again"):
        return [{"do": "done" if '- "write a note": Written.' in now else "fail", "say": now[:300]}]
    if request.startswith("Open Zorble"):
        return [{"do": "done" if 'no app called "Zorble"' in now else "fail", "say": now[:300]}]
    if request.startswith("Load"):
        if turn == 1:
            return [{"do": "click", "at": row("Load")}]
        if "answer: 42" in now:
            return [{"do": "done", "answer": "42"}]
        return [{"do": "read"}]
    if request.startswith("Wait"):
        return [{"do": "done", "answer": "42"} if "answer: 42" in now else {"do": "read"}]
    if request.startswith("Claim"):
        return [{"do": "done", "say": "Done"}]
    if request.startswith("Lie"):
        if turn == 1:
            return [{"do": "set", "at": row("Message"), "text": "One"}, {"do": "click", "at": 99999}, {"do": "done", "say": "x"}]
        return [{"do": "fail", "say": now[:80]}]
    return [{"do": "fail", "say": "I don't know this one."}]


class Handler(http.server.BaseHTTPRequestHandler):
    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["content-length"])))
        # What is asked holds the names of the person's other windows and tabs, so it is only kept on a test desktop.
        if LOG:
            with open(LOG, "a") as log:
                log.write(body["messages"][-1]["content"] + "\n=====\n")
        lines = "\n".join(json.dumps(line, ensure_ascii=False) for line in reply(body["messages"]))
        self.send_response(200)
        self.send_header("content-type", "text/event-stream")
        self.end_headers()
        time.sleep(WAIT)
        try:
            for at in range(0, len(lines), 5):
                piece = {"choices": [{"delta": {"content": lines[at:at + 5]}}]}
                self.wfile.write(f"data: {json.dumps(piece)}\n\n".encode())
                self.wfile.flush()
                time.sleep(5 / PACE)
            self.wfile.write(b"data: [DONE]\n\n")
        except (BrokenPipeError, ConnectionResetError):
            pass

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", 8124), Handler).serve_forever()
