"""Local bridge stand: checks either simulator's window.FreedomApp without VPN or a real account.

GET  /                 test page: exercises window.FreedomApp and shows what came back
POST /api/auth/login   stub hermes login: any non-empty login/password gets a token
POST /report           the page's results, printed as one JSON line

Usage: python3 stand.py [port]   (default 8765; see README.md for pointing the apps at it)
Only listens on 127.0.0.1. Passwords are never printed, only whether one arrived.
"""
import json
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

PAGE = (Path(__file__).parent / "page.html").read_bytes()
logins = 0


def log(kind, payload):
    print(json.dumps({"event": kind, **payload}, ensure_ascii=False), flush=True)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, format, *args):  # noqa: A002 - keep stdout to our JSON lines
        del format, args

    def _body(self):
        length = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(length) if length else b""
        try:
            return json.loads(raw or b"{}")
        except json.JSONDecodeError:
            return {"_raw": raw.decode("utf-8", "replace")}

    def _send(self, status, body, content_type="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body).encode()
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        log("get", {"path": self.path, "ua": self.headers.get("User-Agent", "")[:80]})
        if self.path.split("?")[0] == "/":
            self._send(200, PAGE, "text/html; charset=utf-8")
        else:
            self._send(404, {"message": "not found"})

    def do_POST(self):
        global logins
        body = self._body()
        if self.path == "/api/auth/login":
            login, password = body.get("login"), body.get("password")
            # Never print the password; only whether one arrived.
            log("login", {"login": login, "password_present": bool(password),
                          "content_type": self.headers.get("Content-Type")})
            if not login or not password:
                self._send(401, {"success": False, "message": "Wrong login or password"})
                return
            logins += 1
            self._send(200, {"success": True, "token": f"stub-token-{logins}"})
        elif self.path == "/report":
            log("report", body)
            self._send(200, {"ok": True})
        else:
            self._send(404, {"message": "not found"})


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    log("ready", {"port": port})
    ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
