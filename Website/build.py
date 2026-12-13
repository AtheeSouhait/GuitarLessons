"""Build the static site. Include a private Mac build only on explicit request."""
import argparse
from pathlib import Path
import html
import shutil
import subprocess
from package_mac import package

base = Path(__file__).resolve().parent
out = base.parent / "build" / "Website"
out.mkdir(exist_ok=True, parents=True)
parser = argparse.ArgumentParser()
parser.add_argument("--local-app", action="store_true", help="Package the Mac app for local testing only")
args = parser.parse_args()
mac = package(out.parent) if args.local_app else None
if mac:
    filename = mac["filename"]
    shutil.copyfile(out.parent / filename, out / filename)
    (out / (filename + ".sha256")).write_text(f"{mac['sha256']}  {filename}\n")
    button = f'''<a class="download" href="/{filename}" download>Download for Mac <span aria-hidden="true">↓</span></a>
    <p class="fine">Version {mac['version']} · {mac['size']} · Apple silicon · macOS {mac['minimum']}+<br>
    Private preview · <a href="/support/#install">Installation</a> · <a href="/terms/">Terms</a> · <a href="/privacy/">Privacy</a></p>'''
    instructions = f"""## Install

[Download Guitar Lessons {mac['version']} for Mac](/{filename}) · {mac['size']} · [SHA-256 checksum](/{filename}.sha256)

This private preview targets Apple silicon and macOS {mac['minimum']} or later. The app has a local signature. Apple has not notarized it. If macOS blocks the app, use the web study until the notarized build is available.

1. Open **{filename}**.
2. Drag **Guitar Lessons** to **Applications**. Eject the disk image.
3. Open **Guitar Lessons** from Applications. Skip key setup to play **First Light**.
"""
else:
    button = '<p class="fine">The Mac app is in private testing.</p>'
    instructions = "The Mac app is in private testing."
# Do not leave an older installer or a private package in the static build.
for previous in [*out.glob("Guitar-Lessons-*-arm64.dmg"), *out.glob("Guitar-Lessons-*-arm64.dmg.sha256")]:
    if not mac or previous.name not in (filename, filename + ".sha256"):
        previous.unlink()
for asset in ("icon.png", "style.css", "player.js", "navigation.js", "first-light.glesson", "_headers",
              "edition.json", "minimal.glesson", "lesson.schema.json", "validate.py"):
    shutil.copyfile(base / "assets" / asset, out / asset)

if mac:
    with (out / "_headers").open("a") as rules:
        rules.write(f"""/{filename}
  Content-Type: application/x-apple-diskimage
  Content-Disposition: attachment; filename="{filename}"
  Cache-Control: private, no-store
/{filename}.sha256
  Content-Type: text/plain
""")

def page(path, name, body):
    target = out / path
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(name)} · Guitar Lessons</title><link rel="icon" href="/icon.png">
<meta name="description" content="Practise an original fingerpicking study. Follow the guitar fretboard, slow down and loop one bar.">
<link rel="stylesheet" href="/style.css"><script defer src="/navigation.js"></script></head><body>
<header><a class="brand" href="/"><img alt="" width="43" height="43" src="/icon.png">Guitar Lessons</a>
<nav aria-label="Main"><a href="/#practice">How to play</a><details class="developers">
<summary>Developers</summary><div>
<a href="/developers/lessons/v1/">Lesson file format</a>
<a href="/developers/protocol/v1/">Peer protocol</a>
</div></details><a href="/support/">Support</a></nav></header>
<main>{body}</main>
<footer><span>created by Eran Shir</span><nav aria-label="More"><a href="https://github.com/eranshir/GuitarLessons">GitHub</a><a href="/developers/protocol/v1/">Protocol</a><a href="/community/">Community</a><a href="/privacy/">Privacy</a><a href="/terms/">Terms</a></nav></footer>
</body></html>""")

page("index.html", "First Light", (base / "home.html").read_text().replace("<!-- MAC_DOWNLOAD -->", button))
for route, file, name in (
    ("support","support.md","Support"),("privacy","privacy.md","Privacy policy"),
    ("terms","terms.md","Terms of service"),("community","community.md","Community"),
    ("developers/lessons/v1","lessons.md","Lesson file format"),
    ("developers/protocol/v1","../Network/PROTOCOL.md","Community protocol")
):
    md = (base / file).read_text().replace("<!-- INSTALL -->", instructions)
    if file.endswith("PROTOCOL.md"):
        md = md.replace("See \x60score.js\x60 for the reference encoding and \x60test.js\x60 for a loopback example.",
                        "See also the [portable lesson file](/developers/lessons/v1/).")
    md = md.replace(chr(96) + "Website/assets/edition.json" + chr(96), "[edition.json](/edition.json)")
    body = subprocess.check_output(["pandoc", "-f", "gfm", "-t", "html5", "--syntax-highlighting=none"], input=md, text=True)
    page(route + "/index.html", name, '<article class="doc">' + body + '</article>')
page("404.html", "Page missing", '<article class="doc"><h1>Page missing</h1><a href="/">Play First Light →</a></article>')
