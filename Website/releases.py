"""Use the release highlights from the Mac updater on the public website."""
from datetime import date
from html import escape
import json
from pathlib import Path
import re
import subprocess


def release_notes(button, public_version=None):
    base = Path(__file__).resolve().parent
    releases = json.loads((base / "releases.json").read_text())
    if public_version and releases[0]["version"] != public_version:
        raise ValueError("The latest entry in Website/releases.json must match the Mac download")
    result = [f"""<article class="doc releases">
<div class="release-intro"><h1>Release notes</h1>{button}</div>
<p>On version 0.17? Download the latest app once. After that, you can
<a href="/support/#update-guitar-lessons">update inside Guitar Lessons</a>.</p>"""]
    previous = None
    for entry in releases:
        version = entry["version"]
        if not re.fullmatch(r"\d+(?:\.\d+)+", version):
            raise ValueError("Expected a numeric Mac version")
        number = tuple(map(int, version.split(".")))
        if previous and number >= previous:
            raise ValueError("List each release once, newest first")
        released = date.fromisoformat(entry["date"])
        notes = (base.parent / "Release" / f"{version}.md").read_text()
        # The first bullet list is shared with Sparkle. Omit installer and policy paragraphs.
        highlights = next((block for block in notes.split("\n\n") if block.startswith("- ")), None)
        if not highlights:
            raise ValueError(f"Missing release highlights in Release/{version}.md")
        body = subprocess.check_output(["pandoc", "-f", "gfm", "-t", "html5", "--wrap=none"],
                                       input=highlights, text=True)
        latest = '<span class="latest">Latest</span>' if previous is None else ""
        result.append(f"""<section id="v{version}" aria-labelledby="title-{version}">
<div class="release-meta"><a href="#v{version}" aria-label="Link to version {version}">v{version}</a>{latest}
<time datetime="{released}">{released:%B} {released.day}, {released.year}</time></div>
<div><h2 id="title-{version}">{escape(entry['title'])}</h2>
{body}</div></section>""")
        previous = number
    return "\n".join(result) + "</article>"
