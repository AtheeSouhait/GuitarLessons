"""Generate and verify the Sparkle feed from the stapled, release-checked image."""
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

root = Path(__file__).resolve().parents[1]
bin_dir = root / "build/update/sdk/bin"
bundle = "com.eranshir.GuitarLessons"
ns = "{http://www.andymatuschak.org/xml-namespaces/sparkle}"
image = Path(sys.argv[1]).resolve(strict=True)
target = Path(sys.argv[2])
version = re.fullmatch(r"Guitar-Lessons-(\d+(?:\.\d+)+)-arm64\.dmg", image.name)[1]
prefix = f"https://github.com/eranshir/GuitarLessons/releases/download/v{version}/"

with tempfile.TemporaryDirectory() as name:
    staging = Path(name)
    shutil.copyfile(image, staging / image.name)
    notes = root / "Release" / (version + ".md")
    html = subprocess.check_output(["pandoc", "-f", "gfm", "-t", "html", notes])
    (staging / image.with_suffix(".html").name).write_bytes(html)
    subprocess.run([bin_dir / "generate_appcast", "--account", bundle,
                    "--download-url-prefix", prefix, "--embed-release-notes", staging], check=True)
    feed = staging / "appcast.xml"
    channel = ET.parse(feed).find("channel")
    if channel.findtext(ns + "bundleIdentifier") != bundle or len(channel.findall("item")) != 1:
        raise ValueError("Unexpected feed identifier or item count")
    item = channel.find("item")
    enclosure = item.find("enclosure")
    if (item.findtext(ns + "shortVersionString") != version
            or not item.findtext(ns + "version", "").isdigit()
            or enclosure.get("url") != prefix + image.name
            or int(enclosure.get("length")) != image.stat().st_size):
        raise ValueError("The update does not match the installer")
    verify = [bin_dir / "sign_update", "--account", bundle, "--verify"]
    subprocess.run([*verify, feed], check=True)
    subprocess.run([*verify, image, enclosure.attrib[ns + "edSignature"]], check=True)
    target.write_bytes(feed.read_bytes())
    print("Verified signed feed and installer for Guitar Lessons", version)
