"""Build a local index of user-selected folders. Never copy source scores."""

from concurrent.futures import ThreadPoolExecutor
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
EXTENSIONS = {".gp", ".gpx", ".gp3", ".gp4", ".gp5", ".gp6", ".gp7", ".gp8"}


def analyze(items):
    result = {}
    while items:
        lines = "".join(json.dumps([h, str(p)]) + "\n" for h, p in items)
        try:
            proc = subprocess.run(
                ["node", "--jitless", "--max-old-space-size=512", HERE / "analyze.mjs"],
                input=lines,
                text=True,
                capture_output=True,
                timeout=100,
            )
            output = proc.stdout
            if proc.returncode == 1 and not output and "ERR_MODULE" in proc.stderr:
                raise ValueError(
                    "Cannot start the Guitar Pro reader. Check the app installation."
                )
        except subprocess.TimeoutExpired as exc:
            output = (exc.stdout or b"").decode(errors="ignore")
        for line in output.splitlines():
            try:
                h, meta = json.loads(line)
                result[h] = meta
            except ValueError:
                continue
        items = [item for item in items if item[0] not in result]
        if items:
            # A malformed score can terminate the parser. Resume at the next file.
            result[items.pop(0)[0]] = {"tracks": []}
    return result


def recover(files):
    if not files:
        return {}
    try:
        proc = subprocess.run(
            [sys.executable, "-B", HERE / "fallback.py"],
            input=json.dumps(files),
            text=True,
            capture_output=True,
            timeout=40,
            check=True,
        )
        return json.loads(proc.stdout)
    except (subprocess.SubprocessError, ValueError):
        return {}


def inventory(roots):
    seen = set()
    files = {}
    skipped = 0

    def inaccessible(error):
        nonlocal skipped
        if error.filename in roots:
            raise ValueError(
                "Cannot read a tab folder. Reconnect it or remove it from Settings."
            )
        skipped += 1

    for root in roots:
        for base, dirs, names in os.walk(root, onerror=inaccessible):
            dirs[:] = sorted(d for d in dirs if not d.startswith("."))
            for name in sorted(names):
                p = Path(base) / name
                if (
                    name.startswith(".")
                    or p.suffix.lower() not in EXTENSIONS
                    or p in seen
                ):
                    continue
                seen.add(p)
                try:
                    if p.is_symlink() or not p.is_file():
                        continue
                    with p.open("rb") as f:
                        digest = hashlib.file_digest(f, "sha256").hexdigest()
                    files.setdefault(digest, []).append(str(p))
                except OSError:
                    skipped += 1
    return files, skipped


def update(index, folders, progress):
    from tab_library import tokens

    if not isinstance(folders, list) or any(
        not isinstance(p, str) or not Path(p).is_absolute() for p in folders
    ):
        raise ValueError("Choose a folder on this Mac.")
    roots = list(dict.fromkeys(str(Path(p).resolve()) for p in folders))
    progress("Checking Guitar Pro files…")
    files, skipped = inventory(roots)
    cache = {}
    if files and index.exists():
        try:
            with index.open() as src:
                next(src)
                for line in src:
                    _, record = line.split("\t", 1)
                    item = json.loads(record)
                    if item["id"] in files and item["meta"]["tracks"]:
                        cache[item["id"]] = item["meta"]
        except (ValueError, KeyError, StopIteration):
            cache.clear()

    todo = [(h, paths[0]) for h, paths in files.items() if h not in cache]
    if todo and not shutil.which("node"):
        raise ValueError("The Guitar Pro reader needs Node.js.")

    def report():
        progress(f"Reading tabs… {len(cache):,} of {len(files):,}")

    report()
    with ThreadPoolExecutor(max_workers=4) as pool:
        for group in pool.map(
            analyze, [todo[i : i + 300] for i in range(0, len(todo), 300)]
        ):
            cache.update(group)
            report()
    failed = {h: p for h, p in todo if not cache[h]["tracks"]}
    if failed:
        progress("Checking incomplete tabs…")
        cache.update(recover(failed))
    info = dict(
        folders=roots,
        count=len(files),
        skipped=skipped,
        unreadable=sum(
            not item["tracks"] or any(t.get("partial") for t in item["tracks"])
            for item in cache.values()
        ),
    )
    index.parent.mkdir(parents=True, exist_ok=True)
    # The first line holds settings. A small search prefix lets us decode
    # just the requested songs. Replace settings and search results together.
    with tempfile.TemporaryDirectory(dir=index.parent) as tmp:
        new = Path(tmp) / "index"
        with new.open("w") as out:
            new.chmod(0o600)
            print(json.dumps(info), file=out)
            for h, paths in files.items():
                item = dict(id=h, paths=paths, meta=cache[h])
                print(
                    tokens(describe(item)),
                    json.dumps(item, separators=(",", ":")),
                    sep="\t",
                    file=out,
                )
        new.replace(index)
    return info


def describe(item):
    files = list(dict.fromkeys(Path(p).name for p in item["paths"]))
    left, sep, right = Path(files[0]).stem.partition(" -")
    meta = item["meta"]
    return dict(
        id=item["id"],
        files=files,
        title=(meta.get("title") or "").strip() or (right if sep else left).strip(),
        artist=(meta.get("artist") or "").strip() or (left if sep else "").strip(),
        tempo=meta.get("tempo", 0),
        tracks=meta["tracks"],
    )
