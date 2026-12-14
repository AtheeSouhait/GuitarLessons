"""Package the locally signed Mac development app for loopback testing only."""
import hashlib
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile


def package(build):
    app = build / "Guitar Lessons.app"
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    version = info["CFBundleShortVersionString"]
    minimum = info["LSMinimumSystemVersion"]
    if info["CFBundleIdentifier"] != "com.eranshir.GuitarLessons" or not re.fullmatch(r"\d+(\.\d+)+", version):
        raise ValueError("Unexpected Mac build")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    for path in app.rglob("*"):
        if path.is_symlink() or path.suffix.lower() in {
            ".sqlite", ".db", ".gp", ".gp3", ".gp4", ".gp5", ".gpx", ".pem", ".p12", ".key",
            ".mp4", ".m4a", ".mp3", ".wav", ".mov", ".glesson", ".jsonl", ".pyc",
        } or path.name in {".env", "LocalData", "Lessons", "TemporaryMedia"}:
            raise ValueError(f"Unexpected app content: {path.name}")
    for binary in (contents / "MacOS/GuitarLessons", contents / "Resources/pitch"):
        if subprocess.check_output(["lipo", "-archs", binary], text=True).strip() != "arm64":
            raise ValueError("The preview requires Apple silicon binaries")
        metadata = subprocess.check_output(["xcrun", "vtool", "-show-build", binary], text=True)
        if not re.search(r"minos\s+" + re.escape(minimum) + r"\s", metadata):
            raise ValueError("The executable and Info.plist must target the same macOS version")
    filename = f"Guitar-Lessons-{version}-arm64.dmg"
    with tempfile.TemporaryDirectory(dir=build) as tmp:
        stage = Path(tmp) / "image"
        stage.mkdir()
        subprocess.run(["ditto", "--noextattr", "--norsrc", app, stage / app.name], check=True)
        (stage / "Applications").symlink_to("/Applications")
        image = Path(tmp) / filename
        subprocess.run(["hdiutil", "create", "-quiet", "-format", "UDZO", "-fs", "HFS+",
                        "-volname", "Guitar Lessons", "-srcfolder", stage, image], check=True)
        subprocess.run(["hdiutil", "verify", "-quiet", image], check=True)
        digest = hashlib.sha256(image.read_bytes()).hexdigest()
        size = f"{image.stat().st_size / 1_000_000:.1f} MB"
        image.replace(build / filename)
    return dict(filename=filename, version=version, size=size, minimum=minimum, sha256=digest)


def verify_release(image):
    """Only offer the verified app from the expected Apple developer team."""
    image = image.resolve(strict=True)
    name = image.name
    match = re.fullmatch(r"Guitar-Lessons-(\d+(?:\.\d+)+)-arm64\.dmg", name)
    if not match:
        raise ValueError("Expected a versioned Apple silicon installer")
    with image.open('rb') as stream:
        digest = hashlib.file_digest(stream, "sha256").hexdigest()
    if image.with_suffix('.dmg.sha256').read_text().strip() != f"{digest}  {name}":
        raise ValueError("Wrong release checksum")

    def run(*cmd):
        subprocess.run(cmd, check=True)

    def signed(path):
        run("codesign", "--verify", "--deep", "--strict", path)
        signature = subprocess.run(["codesign", "-dvvv", path], check=True, capture_output=True, text=True).stderr
        if not all(field in signature for field in ("TeamIdentifier=W62GK4TDP3", "Authority=Developer ID Application:", "Timestamp=")):
            raise ValueError("Expected a timestamped Guitar Lessons Developer ID signature")

    signed(image)
    run("xcrun", "stapler", "validate", image)
    run("spctl", "--assess", "--type", "open", "--context", "context:primary-signature", "-vv", image)
    run("hdiutil", "verify", "-quiet", image)
    with tempfile.TemporaryDirectory() as folder:
        mount = Path(folder) / "volume"
        mount.mkdir()
        run("hdiutil", "attach", "-quiet", "-readonly", "-nobrowse", "-mountpoint", mount, image)
        try:
            app = mount / "Guitar Lessons.app"
            signed(app)
            run("spctl", "--assess", "--type", "execute", "-vv", app)
            data = plistlib.loads((app / "Contents/Info.plist").read_bytes())
            minimum = data["LSMinimumSystemVersion"]
            if (data["CFBundleIdentifier"] != "com.eranshir.GuitarLessons" or
                    data["CFBundleShortVersionString"] != match[1] or not data.get("GLBundledRuntime")
                    or not re.fullmatch(r"\d+(\.\d+)+", minimum)):
                raise ValueError("Unexpected app in disk image")
            release = Path(__file__).resolve().parents[1] / "Release"
            run("python3", release / "check.py", app)
            run("python3", release / "audit.py", app)
        finally:
            run("hdiutil", "detach", "-quiet", mount)
    return dict(filename=name, version=match[1], size=f"{image.stat().st_size / 1_000_000:.1f} MB",
                minimum=minimum, sha256=digest)
