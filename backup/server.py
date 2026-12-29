"""Private, append-only media storage. Bind only to the local HTTPS gateway."""
from contextlib import closing
import hashlib
import hmac
import json
import os
from pathlib import Path
import re
import shutil
import sqlite3
import tempfile
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from threading import Lock, BoundedSemaphore

ROOT = Path(os.environ.get("FP_ROOT", "/var/lib/fanpian-backup"))
QUOTA = 10_000_000_000
RESERVE = 8_000_000_000
PREFIX = "/fanpian-api/v1/"
WRITER = Lock()
SLOTS = BoundedSemaphore(8)


def connect():
    return sqlite3.connect(ROOT / "catalog.db")


def prepare():
    ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    with closing(connect()) as db, db:
        db.execute("""CREATE TABLE IF NOT EXISTS files (
          seq INTEGER PRIMARY KEY, id TEXT NOT NULL UNIQUE,
          meta TEXT NOT NULL, bytes INTEGER NOT NULL, sha TEXT NOT NULL)""")
        # Only remove our unfinished streams. Never erase a completed blob.
        for path in ROOT.glob("upload-*.part"):
            path.unlink()


class Handler(BaseHTTPRequestHandler):
    server_version = "FanPian"
    timeout = 90

    def log_message(self, *_):
        pass

    def reply(self, code, data=None):
        body = json.dumps(data, separators=(",", ":")).encode() if data is not None else b""
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if body:
            self.wfile.write(body)

    def handle_call(self):
        auth = self.headers.get("Authorization", "")
        if not auth.startswith("Bearer ") or not hmac.compare_digest(
            hashlib.sha256(auth[7:].encode()).hexdigest(), self.server.auth_hash
        ):
            return self.reply(401)
        if not SLOTS.acquire(False):
            return self.reply(503)
        try:
            if not self.path.startswith(PREFIX):
                return self.reply(404)
            route = self.path[len(PREFIX):]
            with closing(connect()) as db, db:
                page = re.fullmatch(r"list/([0-9]{1,16})", route)
                if page and self.command == "GET":
                    rows = db.execute(
                        "SELECT seq,id,meta,bytes FROM files WHERE seq>? ORDER BY seq LIMIT 256",
                        (int(page[1]),)
                    ).fetchall()
                    return self.reply(200, dict(used=self.used(db), quota=QUOTA, rows=rows))
                if not re.fullmatch("[0-9a-f]{64}", route):
                    return self.reply(404)
                if self.command == "PUT":
                    return self.upload(db, route)
                entry = db.execute("SELECT bytes,sha FROM files WHERE id=?", (route,)).fetchone()
                path = ROOT / route
                if not entry or not path.is_file() or path.stat().st_size != entry[0]:
                    return self.reply(404)
                self.send_response(200)
                self.send_header("Content-Type", "application/octet-stream")
                self.send_header("Cache-Control", "no-store")
                self.send_header("Content-Length", str(entry[0]))
                self.send_header("X-Content-SHA256", entry[1])
                self.end_headers()
                with path.open("rb") as src:
                    shutil.copyfileobj(src, self.wfile, 256 * 1024)
        except (ConnectionError, TimeoutError):
            pass
        finally:
            SLOTS.release()

    do_GET = do_PUT = handle_call

    @staticmethod
    def used(db):
        return db.execute("SELECT coalesce(sum(bytes),0) FROM files").fetchone()[0]

    def upload(self, db, key):
        size = self.headers.get("Content-Length", "")
        meta = self.headers.get("X-FP-Meta", "")
        if (not re.fullmatch("[1-9][0-9]{0,10}", size)
                or not re.fullmatch("[a-zA-Z0-9_-]{40,4096}", meta)
                or self.headers.get("Transfer-Encoding")):
            return self.reply(400)
        size = int(size)
        if not WRITER.acquire(False):
            return self.reply(423)
        try:
            if db.execute("SELECT 1 FROM files WHERE id=?", (key,)).fetchone():
                return self.reply(409)
            if self.used(db) + size > QUOTA or shutil.disk_usage(ROOT).free - size < RESERVE:
                return self.reply(507)
            digest = hashlib.sha256()
            tmp = tempfile.NamedTemporaryFile(dir=ROOT, prefix="upload-", suffix=".part", delete=False)
            try:
                with tmp:
                    remaining = size
                    while remaining:
                        chunk = self.rfile.read(min(remaining, 256 * 1024))
                        if not chunk:
                            return self.reply(400)
                        tmp.write(chunk)
                        digest.update(chunk)
                        remaining -= len(chunk)
                    tmp.flush()
                    os.fsync(tmp.fileno())
                # Unindexed files from a crash before commit can be replaced on retry.
                os.replace(tmp.name, ROOT / key)
                db.execute("INSERT INTO files(id,meta,bytes,sha) VALUES(?,?,?,?)",
                           (key, meta, size, digest.hexdigest()))
                db.commit()
            finally:
                Path(tmp.name).unlink(missing_ok=True)
            self.reply(201, dict(sha=digest.hexdigest()))
        finally:
            WRITER.release()


if __name__ == "__main__":
    os.umask(0o077)
    prepare()
    with ThreadingHTTPServer(("127.0.0.1", 18769), Handler) as server:
        server.auth_hash = (Path(os.environ["CREDENTIALS_DIRECTORY"]) / "auth.sha256").read_text().strip()
        assert re.fullmatch("[a-f0-9]{64}", server.auth_hash)
        server.serve_forever()
