"""Offline catalog lookup. Only structured musical facts may enter model prompts."""

from pathlib import Path
import json
import re
import hashlib
from Catalog import scan
import lesson
import unicodedata

UNAVAILABLE = "Cannot read the local tabs. Check your folders in Settings and rescan."


def index():
    return lesson.ROOT / "LocalTabs.jsonl"


def status():
    try:
        with index().open() as f:
            return json.loads(next(f))
    except FileNotFoundError:
        return dict(folders=[], count=0, skipped=0, unreadable=0)
    except (OSError, ValueError, StopIteration):
        raise ValueError(UNAVAILABLE) from None


def clean(name):
    text = unicodedata.normalize("NFKD", name.casefold())
    text = "".join(c for c in text if not unicodedata.combining(c))
    text = re.sub(
        r"\b(?:official (?:music )?(?:video|audio|lyrics?)|lyric video|music video|(?:19|20)\d\d remaster(?:ed)?|remaster(?:ed)?(?: (?:19|20)\d\d)?|hd|4k|hq)\b",
        " ",
        text,
    )
    return " ".join(text.split())


def key(name):
    return "".join(
        c for c in name.removeprefix("the ").replace("&", "and") if c.isalnum()
    )


def artists(name):
    name = re.sub(r"(?:\s*-\s*topic|vevo| official(?: channel)?)$", "", name).strip()
    names = {key(name)}
    if name.count(",") == 1:
        last, first = name.split(",")
        names.add(key(first.strip() + " " + last.strip()))
    if name.endswith("(the)"):
        names.add(key(name[:-5]))
    return names - {"", "youtube", "localrecording", "unknown"}


def titles(name):
    simple = re.sub(r"[\(\[][^)\]]*[\)\]]", "", name).strip()
    shorter = re.split(
        r"\s+(?:live (?:at|in|from|on)|live$|unplugged$)|-live\b", simple, 1
    )[0]
    result = {key(shorter): 1, key(simple): 2, key(name): 4}
    result.pop("", None)
    return result


def identities(title, artist):
    title = clean(title)
    by = artists(clean(artist))
    pairs = [(title, by)]
    for match in re.finditer(r"(?:\s+[-–—|:]\s+|[–—]|\s+by\s+)", title):
        a, b = title[: match.start()], title[match.end() :]
        pairs.extend([(b, artists(a)), (a, artists(b)), (a, by)])
    part = re.sub(r"\s*-\s*topic$", "", clean(artist))
    if part and title.startswith(part + " "):
        pairs.append((title[len(part) :].strip(), by))
    return [(titles(t), names) for t, names in pairs if names and t]


def aliases(row):
    yield row["title"], row["artist"]
    for f in row["files"]:
        parts = re.split(r"\s+-\s*", Path(f).stem, 1)
        if len(parts) == 2:
            yield parts[1], parts[0]


def tokens(row):
    values = set()
    for t, a in aliases(row):
        names = titles(clean(t))
        by = artists(clean(a))
        values.update(names)
        values.update(by)
        values.update(b + n for b in by for n in names)
    return "|" + "|".join(sorted(values)) + "|"


def current(item):
    for path in item["paths"]:
        p = Path(path)
        try:
            if p.resolve() != p or not p.is_file():
                continue
            with p.open("rb") as f:
                if hashlib.file_digest(f, "sha256").hexdigest() == item["id"]:
                    return True
        except OSError:
            continue
    return False


def read(mode, values=()):
    rows = []
    try:
        with index().open() as f:
            info = json.loads(next(f))
            if any(not Path(root).is_dir() for root in info["folders"]):
                raise ValueError(UNAVAILABLE)
            for line in f:
                terms, record = line.split("\t", 1)
                if mode == "search" and values[0] not in terms:
                    continue
                if mode == "title" and not any("|" + t + "|" in terms for t in values):
                    continue
                if mode == "id" and not record.startswith(
                    '{"id":' + json.dumps(values[0]) + ","
                ):
                    continue
                item = json.loads(record)
                if mode == "files":
                    rows.extend(
                        p
                        for p in item["paths"]
                        if Path(p).suffix.lower() in {".gp3", ".gp4", ".gp5"}
                    )
                    continue
                row = scan.describe(item)
                row["source"] = item
                rows.append(row)
                if mode == "search" and len(rows) == 120:
                    break
    except FileNotFoundError:
        return []
    except (OSError, ValueError, KeyError, StopIteration):
        raise ValueError(UNAVAILABLE) from None
    return rows


def summary(song, track):
    tuning = track.get("tuning", [])
    if (
        track.get("partial")
        or not track.get("attacks")
        or len(tuning) != 6
        or track.get("percussion")
    ):
        return ""
    if not all(type(n) is int and 20 <= n <= 96 for n in tuning):
        return ""
    if re.search(
        r"\b(?:bass|basse|bajo|vocals?|voice|voix|piano|keys|drums?|violin|violon|synth|flute|strings)\b",
        track["name"],
        re.I,
    ):
        return ""
    pitches = "C C# D D# E F F# G G# A A# B".split()
    parts = [
        "Open strings 1–6: " + " ".join(pitches[n % 12] for n in tuning),
        f"capo {track.get('capo', 0)}",
    ]
    tempo = song.get("tempo", 0)
    if type(tempo) is int and 20 <= tempo <= 320:
        parts.append(f"{tempo} bpm")
    parts.append(
        f"{round(100 * track['singles'] / track['attacks'])}% single-note attacks"
    )
    for field, label in [
        ("frets", "common frets"),
        ("chords", "chord labels"),
        ("shapes", "frequent shapes (low to high, x silent)"),
    ]:
        if track.get(field):
            parts.append(label + " " + ", ".join(map(str, track[field])))
    if track.get("order"):
        parts.append("recurring string order (1 highest) " + track["order"])
    return "; ".join(parts) + "."


def display(row):
    tracks = []
    for i, track in enumerate(row["tracks"]):
        kind = (
            "incomplete file"
            if track.get("partial")
            else "percussion"
            if track["percussion"]
            else f"{track['notes']} notes"
        )
        label = f"{i + 1}. {track['name'] or 'Track'} · {kind}"
        tracks.append(dict(index=i, name=label, usable=bool(summary(row, track))))
    return dict(
        id=row["id"],
        title=row["title"],
        artist=row["artist"],
        version=row["files"][0],
        tracks=tracks,
    )


def browse(query):
    term = key(clean(query))
    return [display(row) for row in read("search", [term])] if term else []


def lookup(title, artist, selected=None, track_index=-1):
    if selected:
        rows = read("id", [selected])
        if len(rows) != 1:
            raise ValueError("The selected version is unavailable. Choose another tab.")
        matches = [(10, rows[0])]
    else:
        pairs = identities(title, artist)
        terms = sorted({t for names, _ in pairs for t in names}, key=len, reverse=True)[
            :16
        ]
        matches = []
        for row in read("title", terms):
            rank = 0
            for t, a in aliases(row):
                by = artists(clean(a))
                names = titles(clean(t))
                for wanted, artist_names in pairs:
                    if not artist_names & by:
                        continue
                    for shared in wanted.keys() & names.keys():
                        rank = max(rank, wanted[shared] + names[shared])
            if rank:
                matches.append((rank, row))
    best = None
    for rank, row in matches:
        for i, track in enumerate(row["tracks"]):
            if selected and i != track_index:
                continue
            hints = summary(row, track)
            if not hints:
                continue
            guitar = 24 <= track.get("program", -1) <= 31 or bool(
                re.search(r"guit|gtr|acoust|nylon|rhythm|finger", track["name"], re.I)
            )
            variant = clean(row["files"][0])
            specific = any(
                v in variant and v not in clean(title)
                for v in ("live", "solo", "unplugged", "winterland", "acoust", "cover")
            )
            secondary = bool(
                re.search(r"overdub|doubl|backing|harmony|fill", track["name"], re.I)
            )
            # Prefer a named performance when an upload identifies the venue.
            version_words = set(re.findall(r"[a-z0-9]+", variant)) - set(
                re.findall(r"[a-z0-9]+", clean(row["title"] + " " + row["artist"]))
            )
            venue = len({w for w in version_words if len(w) > 3 and w in clean(title)})
            score = (
                venue,
                rank,
                not specific,
                guitar,
                not secondary,
                track["attacks"],
                row["id"],
            )
            if best is None or score > best[0]:
                best = score, row, i, hints
    if best:
        _, row, i, hints = best
        if not current(row["source"]):
            raise ValueError(
                "The tab changed or moved. Rescan your folders in Settings."
            )
        return dict(
            origin="library",
            match=row["files"][0] + " · " + display(row)["tracks"][i]["name"],
            summary=hints,
            sources=[],
        )
    if selected:
        raise ValueError("Choose a playable six-string track.")
    return None
