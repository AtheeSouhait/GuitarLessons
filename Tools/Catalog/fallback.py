"""Try a second parser for files without an alphaTab track list."""

import gzip
import io
from unittest.mock import patch
from guitarpro.gp3 import GP3File
import json
import sys
from pathlib import Path
import guitarpro


def inspect(path):
    data = Path(path).read_bytes()
    if data.startswith(b"\x1f\x8b"):
        data = gzip.decompress(data)
    partial = False
    try:
        score = guitarpro.parse(io.BytesIO(data), encoding="latin-1")
    except Exception:
        # Track headers precede all measures. A truncated file can still have
        # an intact directory. Never use it to infer notes or playability.
        with patch.object(GP3File, "readMeasures", lambda *_: None):
            score = guitarpro.parse(io.BytesIO(data), encoding="latin-1")
        partial = True
    tracks = []
    for t in score.tracks:
        notes = [
            n
            for bar in t.measures
            for v in bar.voices
            for b in v.beats
            for n in b.notes
        ]
        sizes = [
            len(b.notes)
            for bar in t.measures
            for v in bar.voices
            for b in v.beats
            if b.notes
        ]
        tracks.append(
            dict(
                name=t.name,
                percussion=t.isPercussionTrack,
                program=t.channel.instrument,
                partial=partial,
                notes=len(notes),
                attacks=len(sizes),
                singles=sizes.count(1),
                tuning=[s.value for s in t.strings],
                capo=t.offset,
            )
        )
    return dict(
        artist=score.artist, title=score.title, tempo=score.tempo, tracks=tracks
    )


if __name__ == "__main__":
    records = {}
    for h, p in json.load(sys.stdin).items():
        try:
            records[h] = inspect(p)
        except Exception:
            continue
    print(json.dumps(records))
