"""Local-only tests for the two public fixtures. Requires Python 3.11+ and jsonschema 4."""
import base64
import hashlib
from html.parser import HTMLParser
import shutil
import sys
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
import zlib

ROOT = Path(__file__).resolve().parents[1]
ASSETS = ROOT / "Website" / "assets"


class InviteLinks(HTMLParser):
    def __init__(self):
        super().__init__()
        self.invites = []

    def handle_starttag(self, tag, attrs):
        attrs = dict(attrs)
        if tag == 'a' and 'telegram' in attrs.get('class', '').split():
            self.invites.append(attrs)


class WebsiteTests(unittest.TestCase):
    def check_invites(self, out):
        for page in ('index.html', 'community/index.html', 'support/index.html'):
            content = (out / page).read_text()
            self.assertNotIn('<!-- TELEGRAM -->', content)
            links = InviteLinks()
            links.feed(content)
            self.assertEqual(len(links.invites), 1, page)
            link = links.invites[0]
            self.assertEqual(link['href'], 'https://t.me/+XlhBFs3GJyk5NmM0')
            self.assertEqual(link['target'], '_blank')
            self.assertTrue({'noopener', 'noreferrer'} <= set(link['rel'].split()))
        self.assertIn('mailto:support@guitar-lessons.studio', (out / 'support/index.html').read_text())

    def test_navigation_and_private_download(self):
        # Work on a copy so running tests cannot replace a live local download.
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            shutil.copytree(ROOT / "Website", root / "Website",
                            ignore=shutil.ignore_patterns(".wrangler", "__pycache__"))
            (root / "Release").mkdir()
            for notes in (ROOT / "Release").glob("[0-9]*.md"):
                shutil.copyfile(notes, root / "Release" / notes.name)
            (root / "Network").mkdir()
            shutil.copyfile(ROOT / "Network/PROTOCOL.md", root / "Network/PROTOCOL.md")
            out = root / "build/Website"
            out.mkdir(parents=True)
            filename = "Guitar-Lessons-0.17-arm64.dmg"
            builder = root / "Website/build.py"
            (builder.parent / "package_mac.py").write_text(
                "def package(build):\n"
                f"    (build / '{filename}').write_bytes(b'fixture')\n"
                f"    return dict(filename='{filename}', version='0.17', size='7 B', "
                "minimum='14.0', sha256='test')\n"
            )
            subprocess.run([sys.executable, builder, "--local-app"], check=True)
            self.check_invites(out)
            self.assertIn(f'href="/{filename}" download>Download for Mac', (out / "index.html").read_text())
            self.assertEqual((out / "index.html").read_text().count('href="/' + filename + '" download'), 3)
            self.assertEqual((out / filename).read_bytes(), b"fixture")
            releases = (out / "release-notes/index.html").read_text()
            self.assertIn(f'href="/{filename}" download', releases)
            entries = json.loads((ROOT / "Website/releases.json").read_text())
            self.assertEqual(releases.count('class="latest"'), 1)
            self.assertEqual(releases.count('<section id="v'), len(entries))
            for entry in entries:
                self.assertIn(f'href="#v{entry["version"]}"', releases)
                self.assertIn(f'datetime="{entry["date"]}"', releases)
            self.assertLess(releases.index('id="v0.18"'), releases.index('id="v0.17"'))
            self.assertIn("Check for Updates", releases)
            self.assertIn("Link YouTube", releases)
            self.assertIn('id="update-guitar-lessons"', (out / "support/index.html").read_text())
            self.assertIn('href="/release-notes/"', (out / "index.html").read_text().split("<footer>")[0])
            self.assertIn(f"/{filename}", (out / "_headers").read_text())
            self.assertIn('id="install"', (out / "support/index.html").read_text())
            (root / "film.mp4").write_bytes(b"preview")
            (root / "film.jpg").write_bytes(b"poster")
            subprocess.run([sys.executable, builder, "--local-film", root], check=True)
            self.assertEqual((out / "film.mp4").read_bytes(), b"preview")
            self.assertIn('id="cinema"', (out / "index.html").read_text())
            self.assertIn('src="/metrics.js"', (out / "index.html").read_text())
            subprocess.run([sys.executable, builder], check=True)
            self.check_invites(out)
            home = (out / "index.html").read_text()
            for name in ("film.mp4", "film.jpg", "film.css", "film.js", "guitar.webp", "lesson-view.jpg"):
                self.assertEqual((out / name).read_bytes(), (ASSETS / name).read_bytes())
                self.assertIn('"/' + name + '"', home)
            self.assertIn('id="cinema"', home)
            self.assertIn('preload="none"', home)
            self.assertNotIn('player.js', home)
            self.assertNotIn('id="practice"', home)
            self.assertIn('target="_blank" rel="noopener noreferrer">View on GitHub', home)
            self.assertIn("Astra 6.3", home)
            self.assertIn("Free and open source", home)
            self.assertIn("Build for Mac on GitHub", home)
            self.assertIn('id="how"', home)
            self.assertNotIn('<!-- MAC_', home)
            self.assertIn('src="/metrics.js"', home)
            self.assertIn('/spanish-romance.glesson', (out / "_headers").read_text())
            self.assertFalse(list(out.glob("*.dmg*")))
            for page in out.rglob("*.html"):
                text = page.read_text()
                self.assertNotIn(filename, text)
                self.assertIn('href="/release-notes/"', text.split("<footer>")[1])
                self.assertEqual(text.count("<footer><span>created by Eran Shir</span>"), 1)
                self.assertIn('href="https://github.com/eranshir/GuitarLessons"', text)
                menu = text.split("<summary>Developers</summary>")[1].split("</details>")[0]
                self.assertIn('href="/developers/lessons/v1/">Lesson file format', menu)
                self.assertIn('href="/developers/protocol/v1/">Peer protocol', menu)
                self.assertIn('src="/navigation.js"', text)

    def test_examples(self):
        for name in ("first-light.glesson", "minimal.glesson", "spanish-romance.glesson"):
            result = subprocess.run(["python3", "validate.py", name], cwd=ASSETS, capture_output=True)
            self.assertEqual(result.returncode, 0, result.stderr)
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "wrong.glesson"
            doc = json.loads((ASSETS / "minimal.glesson").read_text())
            doc["score"]["events"][0]["notes"][0]["string"] = 7
            path.write_text(json.dumps(doc))
            result = subprocess.run(["python3", "validate.py", path], cwd=ASSETS, capture_output=True)
            self.assertIn(b"String outside tuning", result.stderr)

    def test_linked_lesson(self):
        from jsonschema import Draft202012Validator
        validator = Draft202012Validator(json.loads((ASSETS / "lesson.schema.json").read_text()))
        base = json.loads((ASSETS / "minimal.glesson").read_text())
        linked = dict(base, version=2, videoID="one_Song-01")
        validator.validate(linked)
        for bad in (dict(base, version=2), dict(linked, version=1), dict(linked, version=3),
                    dict(linked, videoID="https://youtu.be/one_Song-01"),
                    dict(linked, videoID="one_Song-0/"), dict(linked, videoID=None)):
            self.assertFalse(validator.is_valid(bad))

    def test_signed_fixture(self):
        packet = json.loads((ASSETS / "edition.json").read_text())
        h = packet["head"]
        body = base64.b64decode(packet["body"], validate=True)
        self.assertEqual(len(body), h["size"])
        self.assertEqual(hashlib.sha256(body).hexdigest(), h["digest"])
        raw = zlib.decompress(body, wbits=31)
        self.assertEqual(json.loads(raw), json.loads((ASSETS / "first-light.glesson").read_text())["score"])
        # Check byte compatibility of this Python zlib with the Node reference.
        self.assertEqual(zlib.compress(raw, wbits=31), body)
        fields = "v video title artist author level technique duration size digest key".split()
        metadata = json.dumps({k: h[k] for k in fields}, separators=(",", ":"))
        payload = b"guitar-lessons/v1\n" + metadata.encode()
        self.assertEqual(hashlib.sha256(payload).hexdigest(), h["id"])
        # RFC 8410 SubjectPublicKeyInfo prefix for the fixture's raw Ed25519 key.
        key = bytes.fromhex("302a300506032b6570032100") + base64.urlsafe_b64decode(h["key"] + "=")
        with tempfile.TemporaryDirectory() as directory:
            folder = Path(directory)
            (folder / "pub.der").write_bytes(key)
            (folder / "sig").write_bytes(base64.b64decode(h["signature"], validate=True))
            (folder / "data").write_bytes(payload)
            command = ["openssl", "pkeyutl", "-verify", "-rawin", "-pubin", "-keyform", "DER",
                       "-inkey", "pub.der", "-sigfile", "sig", "-in", "data"]
            subprocess.run(command, check=True, cwd=folder, capture_output=True)
            (folder / "data").write_bytes(payload + b"!")
            self.assertNotEqual(subprocess.run(command, cwd=folder, capture_output=True).returncode, 0)

if __name__ == "__main__":
    unittest.main()
