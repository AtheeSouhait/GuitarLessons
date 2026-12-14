"""Test a disposable local Worker. No account or deployment needed."""
import base64
from concurrent.futures import ThreadPoolExecutor
from contextlib import contextmanager
import http.client
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import signal
import socket
import subprocess
import tempfile
import time
import unittest

SITE = Path(__file__).parent
FILE = "/Guitar-Lessons-0.17-arm64.dmg"


@contextmanager
def server(folder, password=None):
    config = json.loads((SITE / "wrangler.jsonc").read_text())
    config["assets"]["directory"] = "./assets"
    (folder / "wrangler.jsonc").write_text(json.dumps(config))
    for name in ["worker.js", "report.js"]:
        shutil.copyfile(SITE / name, folder / name)
    assets = folder / "assets"
    assets.mkdir(exist_ok=True)
    (assets / FILE[1:]).write_bytes(b"test installer")
    (assets / "_headers").write_text(FILE + "\n  Content-Type: application/x-apple-diskimage\n")
    (assets / "film.mp4").write_bytes(b"0123456789")
    (assets / "404.html").write_text("missing")
    if password:
        (folder / ".dev.vars").write_text("REPORT_PASSWORD=" + password)
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = sock.getsockname()[1]
    origin = f"http://127.0.0.1:{port}"

    def request(path, method="GET", body=None, **headers):
        conn = http.client.HTTPConnection("127.0.0.1", port, timeout=5)
        try:
            conn.request(method, path, body, headers)
            response = conn.getresponse()
            return response.status, response.read().decode(), response.getheader("Cache-Control")
        finally:
            conn.close()

    def event(value, **headers):
        h = {"Origin": origin, "X-Lesson-Event": "1", **headers}
        return request("/_event", "POST", value, **h)[0]

    proc = subprocess.Popen(
        ["wrangler","dev","--local","--ip","127.0.0.1","--port",str(port)],
        env=dict(os.environ, WRANGLER_HIDE_BANNER="true", WRANGLER_SEND_METRICS="false"),
        cwd=folder, start_new_session=True, stdout=subprocess.DEVNULL,
    )
    try:
        for _ in range(120):
            try:
                request("/_stats")
                break
            except OSError:
                if proc.poll() is not None:
                    raise RuntimeError("Wrangler exited")
                time.sleep(.25)
        else:
            raise RuntimeError("Wrangler did not start")
        yield request, event
    finally:
        if proc.poll() is None:
            os.killpg(proc.pid, signal.SIGTERM)
        proc.wait(timeout=10)


class MetricTests(unittest.TestCase):
    def test_private_by_default(self):
        with tempfile.TemporaryDirectory() as d, server(Path(d)) as (get, _):
            self.assertEqual(get("/_stats")[0], 404)
            self.assertEqual(get("/film.mp4", Range="bytes=0-1")[:2], (206,"01"))
            self.assertEqual(get("/film.mp4", Range="bytes=7-")[:2], (206,"789"))
            self.assertEqual(get("/film.mp4", Range="bytes=-2")[:2], (206,"89"))
            self.assertEqual(get("/film.mp4", Range="bytes=12-")[0], 416)
            self.assertEqual(get("/film.mp4")[:2], (200,"0123456789"))

    def test_counts(self):
        password = secrets.token_hex(20)
        auth = "Basic " + base64.b64encode(("admin:" + password).encode()).decode()
        with tempfile.TemporaryDirectory() as d, server(Path(d), password) as (get, event):
            self.assertEqual(get("/_stats")[0], 401)
            self.assertEqual(get("/_stats", Authorization=auth[:-2]+"XX")[0], 401)
            self.assertIn("From film to download", get("/_stats", Authorization=auth)[1])
            self.assertEqual(event("served"), 400)
            self.assertEqual(event("mac_click", Origin="https://example.com"), 403)
            self.assertEqual(event("film", **{"Sec-GPC":"1"}), 204)
            self.assertEqual(event("view", DNT="1"), 204)
            self.assertEqual(event("x"*40), 413)
            self.assertEqual(get("/_event")[0], 405)
            self.assertEqual(get(FILE,"HEAD")[0], 200)
            self.assertEqual(get("/Guitar-Lessons-2-arm64.dmg")[0], 404)
            get(FILE, Range="bytes=3-6")
            get(FILE, **{"Sec-Purpose":"prefetch"})
            self.assertEqual(get(FILE)[1], "test installer")
            for name in ["view","film","finish","mac_click","film_click","finish_click"]:
                self.assertEqual(event(name), 204)
            with ThreadPoolExecutor(max_workers=4) as pool:
                self.assertEqual(list(pool.map(event, ["view"]*9)), [204]*9)
            for _ in range(30):
                code, html, cache = get("/_stats?days=1", Authorization=auth)
                values = re.findall("<strong>(.*?)</strong>",html)
                if values[:4] == ["1","10","1","10.0%"]:
                    break
                time.sleep(.1)
            self.assertEqual(code, 200)
            self.assertIn("no-store",cache)
            self.assertEqual(values[:4],["1","10","1","10.0%"])
            self.assertIn("Started the film</span><b>1 ",html)
            self.assertIn("Downloads started since tracking began</b> · 1",html)
            self.assertIn("Then clicked Download for Mac</span><b>1 ",html)
            self.assertNotIn(password,html)
        # Deliberately no test events are sent to a running preview or live website.


if __name__ == "__main__":
    unittest.main()
