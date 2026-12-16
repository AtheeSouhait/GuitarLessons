"""Build the site. Keep all downloads opt-in."""
import argparse
from pathlib import Path
import html
import shutil
import subprocess
from package_mac import package
from releases import release_notes

base = Path(__file__).resolve().parent
out = base.parent / "build" / "Website"
parser = argparse.ArgumentParser()
downloads = parser.add_mutually_exclusive_group()
downloads.add_argument("--signed-app", type=Path, help="Verify a notarized disk image for local download")
downloads.add_argument("--github-release", type=Path, help="Verify locally and serve the same version from GitHub Releases")
downloads.add_argument("--local-app", action="store_true", help="Package the Mac app for local testing only")
parser.add_argument("--local-film", type=Path, help="Preview a private film.mp4 and film.jpg from this directory")
args = parser.parse_args()
if args.github_release:
    out = out.parent / "PublicWebsite"
    if out.exists() and any(out.iterdir()):
        parser.error("Use a fresh build/PublicWebsite folder for each release")
out.mkdir(exist_ok=True, parents=True)
if args.github_release and args.local_film:
    parser.error("Private films are for local previews only")
if args.local_film:
    if args.local_film.resolve() == out.resolve():
        parser.error("Keep the source film outside the generated site directory.")
    for filename in ("film.mp4", "film.jpg"):
        if not (args.local_film / filename).is_file():
            parser.error(f"Missing {filename} in the film directory")
image = args.signed_app or args.github_release
if image:
    from package_mac import verify_release
    mac = verify_release(image)
    if args.github_release:
        subprocess.run(["python3", base.parent / "Release/appcast.py", image.resolve(),
                        out / "appcast.xml"], check=True)
else:
    mac = package(out.parent) if args.local_app else None
runtime = "The sample and portable lessons work offline."
if args.local_app:
    runtime += " This development build requires a separate Python environment, media tools and Node.js."
elif image:
    runtime += " This download includes the tools for audio, Guitar Pro files and Community. You do not need to install them separately."

if mac:
    filename = mac["filename"]
    if not args.github_release:
        temp = out.parent / (filename + ".partial")
        shutil.copyfile(image or out.parent / filename, temp)
        target = out.parent / "preview-download" if image else out
        target.mkdir(exist_ok=True)
        temp.replace(target / filename)
    setup = "Installation" if image else "Preview setup"
    notice = ("Apple has notarized this download." if image else
              "The app has a local signature. Apple has not notarized it. If macOS blocks the app, wait for the notarized build or build the app from source.")
    (out / (filename + ".sha256")).write_text(f"{mac['sha256']}  {filename}\n")
    button = f'<a class="download" href="/{filename}" download>Download for Mac</a>'
    details = f'<p class="fine">Free · macOS {mac["minimum"]}+ · Apple silicon · {mac["size"]} · <a href="/support/#install">{setup}</a> · <a href="/release-notes/">Release notes</a></p>'
    instructions = f"""## Install

[Download Guitar Lessons {mac['version']} for Mac](/{filename}) · {mac['size']} · [SHA-256 checksum](/{filename}.sha256)

You need a Mac with Apple silicon and macOS {mac['minimum']} or later. {notice}

1. Open **{filename}**.
2. Drag **Guitar Lessons** to **Applications**. Eject the disk image.
3. Open **Guitar Lessons** from Applications. Skip key setup to play **First Light**.
"""
else:
    button = '<a class="download source" href="https://github.com/eranshir/GuitarLessons#build-on-a-mac" target="_blank" rel="noopener noreferrer">Build for Mac on GitHub ↗</a>'
    details = '<p class="fine">Free and open source · Mac installer in private testing</p>'
    instructions = "The Mac app is in private testing."
# Do not leave an older installer or a private package in the static build.
for previous in [*out.glob("Guitar-Lessons-*-arm64.dmg"), *out.glob("Guitar-Lessons-*-arm64.dmg.sha256")]:
    if not mac or (image and previous.suffix == ".dmg") or previous.name not in (filename, filename + ".sha256"):
        previous.unlink()
manifest = out / "download.json"
if image:
    import json
    manifest.write_text(json.dumps({"filename": filename, "bytes": image.stat().st_size,
                                     "source": "github" if args.github_release else "local"}))
else:
    manifest.unlink(missing_ok=True)
(out / "player.js").unlink(missing_ok=True)
for asset in ("icon.png", "style.css", "apple.svg", "guitar.webp", "lesson-view.jpg", "navigation.js", "metrics.js",
              "film.css", "film.js", "spanish-romance.glesson", "first-light.glesson", "_headers",
              "edition.json", "minimal.glesson", "lesson.schema.json", "validate.py"):
    shutil.copyfile(base / "assets" / asset, out / asset)

# Always restore the approved homepage film after an alternate local preview.
for name in ("film.jpg", "film.mp4"):
    shutil.copyfile((args.local_film or base / "assets") / name, out / name)

if args.github_release:
    headers = out / "_headers"
    headers.write_text(headers.read_text().replace("  X-Robots-Tag: noindex, nofollow\n", ""))
if mac:
    with (out / "_headers").open("a") as rules:
        rules.write(f"""/{filename}
  Content-Type: application/x-apple-diskimage
  Content-Disposition: attachment; filename="{filename}"
  Cache-Control: private, no-store
/{filename}.sha256
  Content-Type: text/plain
""")

# Keep the group invitation on the website so it can change independently of the signed app.
telegram = """<a class="telegram" href="https://t.me/+XlhBFs3GJyk5NmM0" target="_blank" rel="noopener noreferrer">
<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M21 3 3 10.5l7 3L21 3Zm0 0-4 18-7-7.5V19l3.25-2"/></svg>
Join us on Telegram <span aria-hidden="true">↗</span></a>"""

def page(path, name, body, description=None):
    body = body.replace("<!-- TELEGRAM -->", telegram)
    target = out / path
    target.parent.mkdir(parents=True, exist_ok=True)
    extra = ""
    if path == "index.html":
        extra = '<script src="/metrics.js" defer></script>'
        extra += '<link rel="stylesheet" href="/film.css"><script src="/film.js" defer></script>'
    description = description or ("Turn a song clip into a guitar lesson on your Mac with Astra 6.3. "
                                  "Get timed tabs and fingering, share lessons with other players and explore the open source code.")
    target.write_text(f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>{html.escape(name)} · Guitar Lessons</title><link rel="icon" href="/icon.png">
<meta name="description" content="{html.escape(description)}">
<link rel="stylesheet" href="/style.css"><script defer src="/navigation.js"></script>{extra}</head><body>
<header><a class="brand" href="/"><img alt="" width="43" height="43" src="/icon.png">Guitar Lessons</a>
<nav aria-label="Main"><a href="/#how">How it works</a><a href="/community/">Community</a><details class="developers">
<summary>Developers</summary><div>
<a href="/developers/lessons/v1/">Lesson file format</a>
<a href="/developers/protocol/v1/">Peer protocol</a>
</div></details><a href="/support/">Support</a></nav>
<a class="repo" href="https://github.com/eranshir/GuitarLessons" target="_blank" rel="noopener noreferrer">
<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 .4a12 12 0 0 0-3.8 23.38c.6.11.82-.26.82-.58v-2.28c-3.34.72-4.04-1.42-4.04-1.42-.55-1.39-1.34-1.76-1.34-1.76-1.09-.74.09-.73.09-.73 1.2.08 1.84 1.24 1.84 1.24 1.07 1.84 2.8 1.31 3.49 1 .1-.78.42-1.31.76-1.61-2.66-.3-5.46-1.34-5.46-5.95 0-1.31.47-2.39 1.24-3.23-.12-.3-.54-1.52.12-3.18 0 0 1.01-.32 3.3 1.23a11.47 11.47 0 0 1 6 0c2.29-1.55 3.3-1.23 3.3-1.23.66 1.66.24 2.88.12 3.18.77.84 1.24 1.92 1.24 3.23 0 4.62-2.81 5.64-5.48 5.94.43.38.81 1.11.81 2.24v3.33c0 .32.22.7.83.58A12 12 0 0 0 12 .4Z"/></svg>GitHub <span aria-hidden="true">↗</span></a></header>
<main>{body}</main>
<footer><span>created by Eran Shir</span><nav aria-label="More"><a href="https://drum-lessons.studio/" target="_blank" rel="noopener noreferrer">Drum Lessons ↗</a><a href="https://github.com/eranshir/GuitarLessons" target="_blank" rel="noopener noreferrer">GitHub</a><a href="/developers/protocol/v1/">Protocol</a><a href="/community/">Community</a><a href="/release-notes/">Release notes</a><a href="/privacy/">Privacy</a><a href="/terms/">Terms</a></nav></footer>
</body></html>""")

home = (base / "home.html").read_text().replace("<!-- MAC_DOWNLOAD -->", button)
page("index.html", "Learn guitar with Astra 6.3", home.replace("<!-- MAC_DETAILS -->", details))
page("release-notes/index.html", "Release notes",
     release_notes(button, mac["version"] if args.github_release else None),
     "See what changed in each version of Guitar Lessons for Mac and download the latest release.")
for route, file, name in (
    ("support","support.md","Support"),("privacy","privacy.md","Privacy policy"),
    ("terms","terms.md","Terms of service"),("community","community.md","Community"),
    ("developers/lessons/v1","lessons.md","Lesson file format"),
    ("developers/protocol/v1","../Network/PROTOCOL.md","Community protocol")
):
    md = (base / file).read_text().replace("<!-- INSTALL -->", instructions).replace("<!-- RUNTIME -->", runtime)
    if file.endswith("PROTOCOL.md"):
        md = md.replace("See \x60score.js\x60 for the reference encoding and \x60test.js\x60 for a loopback example.",
                        "See also the [portable lesson file](/developers/lessons/v1/).")
    md = md.replace(chr(96) + "Website/assets/edition.json" + chr(96), "[edition.json](/edition.json)")
    body = subprocess.check_output(["pandoc", "-f", "gfm", "-t", "html5", "--syntax-highlighting=none"], input=md, text=True)
    if route == "community":
        intro = """<section class="group-invite" aria-labelledby="group-title">
<div><h2 id="group-title">What are you playing?</h2>
<p>Ask about a tricky chord change, share a lesson you made or suggest a feature for Guitar Lessons.</p></div>
<!-- TELEGRAM -->
</section>
<h2>Share lessons in the Mac app</h2>"""
        body = body.replace("</h1>", "</h1>" + intro, 1)
    page(route + "/index.html", name, '<article class="doc">' + body + '</article>')
page("404.html", "Page missing", '<article class="doc"><h1>Page missing</h1><a href="/">Go to Guitar Lessons →</a></article>')
