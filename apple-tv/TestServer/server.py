"""Stands in for Home Assistant in the Apple TV tests.

Gives the answers a real Home Assistant (with made-up calendars) gave, and
like it, answers 404 to a wrong token. Prints the link to connect with.
"""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import re

HERE = Path(__file__).parent / "answers"
TOKEN = "test-token"
SIMPLE = {"data": "data.json", "photos": "photos.json"}


class Handler(BaseHTTPRequestHandler):
    def answer(self, status, body=b"{}", kind="application/json"):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def handle_one(self, method):
        m = re.match(r"/api/eink_calendar/kitchen_calendar/([a-z]+)(/[^?]*)?", self.path)
        if not m or self.headers.get("X-Eink-Token") != TOKEN:
            return self.answer(404)
        what, rest = m[1], m[2] or ""
        if method == "POST":
            return self.answer(200 if re.fullmatch(r"/[^/]+/(done|gone)", rest) else 404)
        if what in SIMPLE:
            return self.answer(200, (HERE / SIMPLE[what]).read_bytes())
        if what == "meal" and rest == "/p1":
            return self.answer(200, (HERE / "meal.json").read_bytes())
        if what == "photo":
            return self.answer(200, (HERE / "photo.jpg").read_bytes(), "image/jpeg")
        return self.answer(404)

    def do_GET(self):
        self.handle_one("GET")

    def do_POST(self):
        self.handle_one("POST")


ThreadingHTTPServer(("0.0.0.0", 8099), Handler).serve_forever()
