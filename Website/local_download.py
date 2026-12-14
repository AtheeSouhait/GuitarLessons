"""Serve one signed preview image to the local Worker on loopback only."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re

directory = Path(__file__).resolve().parents[1] / "build"
manifest = json.loads((directory / "Website/download.json").read_text())
name = manifest["filename"]
if not re.fullmatch(r"Guitar-Lessons-\d+(?:\.\d+)+-arm64\.dmg", name) or manifest["source"] != "local":
    raise ValueError("Build a local signed preview first")
file = directory / "preview-download" / name
size = file.stat().st_size
if size != manifest["bytes"]:
    raise ValueError("Preview size changed")


class Download(BaseHTTPRequestHandler):
    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        if self.path != "/" + name:
            self.send_error(404)
            return
        start, end = 0, size - 1
        part = self.headers.get("Range")
        if part:
            match = re.fullmatch(r"bytes=(\d*)-(\d*)", part)
            if match and any(match.groups()):
                left, right = match.groups()
                start = int(left) if left else max(size - int(right), 0)
                if left and right:
                    end = min(end, int(right))
            else:
                start = size
            if start > end:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{size}")
                self.end_headers()
                return
        self.send_response(206 if part else 200)
        self.send_header("Content-Type", "application/x-apple-diskimage")
        self.send_header("Content-Disposition", f'attachment; filename="{name}"')
        self.send_header("Cache-Control", "private, no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.send_header("Content-Length", str(end - start + 1))
        if part:
            self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.end_headers()
        if self.command == "HEAD":
            return
        with file.open("rb") as src:
            src.seek(start)
            try:
                while src.tell() <= end:
                    chunk = src.read(min(256 * 1024, end + 1 - src.tell()))
                    if not chunk:
                        break
                    self.wfile.write(chunk)
            except (BrokenPipeError, ConnectionResetError):
                return


ThreadingHTTPServer(("127.0.0.1", 8883), Download).serve_forever()
