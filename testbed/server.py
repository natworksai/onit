"""Serves the form, and writes what is saved to /tmp/saved.json."""
import json
import http.server
from pathlib import Path

PAGES = {"/": "page.html", "/send": "send.html", "/slow": "slow.html", "/more": "more.html", "/linked": "linked.html"}


class Handler(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        page = PAGES.get(self.path.split("?")[0])
        body = Path(__file__).with_name(page).read_bytes() if page else b""
        self.send_response(200 if body else 404)
        self.send_header("content-type", "text/html; charset=utf-8")
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        data = json.loads(self.rfile.read(int(self.headers["content-length"])))
        Path("/tmp/saved.json").write_text(json.dumps(data, indent=1))
        self.send_response(204)
        self.end_headers()

    def log_message(self, *args):
        pass


http.server.ThreadingHTTPServer(("127.0.0.1", 8123), Handler).serve_forever()
