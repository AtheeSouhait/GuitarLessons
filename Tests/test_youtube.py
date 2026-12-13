import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
import lesson
import rhythm
import youtube


class YouTubeTests(unittest.TestCase):
    def test_links(self):
        for link in (
            "https://www.youtube.com/watch?v=one_Song-01&list=ignore&t=325",
            "https://youtu.be/one_Song-01?si=ignore",
            " https://m.youtube.com/shorts/one_Song-01 ",
            "https://music.youtube.com/watch?list=ignore&v=one_Song-01",
            "https://youtube.com/live/one_Song-01",
            "https://www.youtube.com/embed/one_Song-01",
        ):
            self.assertEqual(youtube.video_id(link), "one_Song-01")
        for link in (
            "file:///private",
            "https://youtube.com@fake.test/watch?v=one_Song-01",
            "https://youtube.com/playlist?list=one_Song-01",
            "https://youtu.be/one_Song-01/extra",
            "https://youtu.be/short",
            "https://youtube.com/watch?v=one_Song-01&v=one_Song-02",
            "https://open.spotify.com/track/one_Song-01",
            "--version",
        ):
            with self.assertRaises(ValueError):
                youtube.video_id(link)

    def test_shapes(self):
        for i, name in enumerate(lesson.NAMES):
            for suffix, third in [("", 4), ("m", 3)]:
                notes = rhythm.chord_notes(name + suffix)
                pitches = {
                    (rhythm.TUNING[n["string"] - 1] + n["fret"]) % 12 for n in notes
                }
                self.assertEqual(pitches, {i, (i + third) % 12, (i + 7) % 12})

    def test_import(self):
        # Only replace network access. Decode a real AAC file and save the result.
        t = np.arange(lesson.RATE * 2) / lesson.RATE
        audio = np.concatenate(
            [
                sum(
                    0.2 * np.sin(t * 2 * np.pi * 440 * 2 ** ((p - 69) / 12))
                    for p in pitches
                )
                for pitches in [[48, 52, 55], [43, 47, 50], [45, 48, 52], [41, 45, 48]]
            ]
        )
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(lesson, "ROOT", Path(tmp)),
        ):
            sample = Path(tmp) / "sample.m4a"
            subprocess.run(
                [
                    lesson.FF,
                    "-v",
                    "error",
                    "-f",
                    "f32le",
                    "-ar",
                    str(lesson.RATE),
                    "-ac",
                    "1",
                    "-i",
                    "-",
                    "-c:a",
                    "aac",
                    str(sample),
                ],
                input=audio.astype("<f4").tobytes(),
                check=True,
            )

            def download(identifier, folder):
                self.assertEqual(identifier, "one_Song-01")
                path = folder / "recording.m4a"
                shutil.copyfile(sample, path)
                return path, {"title": "No score", "artist": "Test"}

            with patch.object(youtube, "download", download):
                steps = []
                req = {"link": "https://youtu.be/one_Song-01?si=secret", "rhythm": True}
                path = Path(youtube.create(req, steps.append))
                data = json.loads(path.read_text())
                self.assertNotIn("secret", path.read_text())
                self.assertEqual(steps, ["transcribing"])
                self.assertEqual(data["title"], "No score")
                self.assertEqual(
                    [e["chord"] for e in data["events"]], ["C", "G", "Am", "F"]
                )
                for i, event in enumerate(data["events"]):
                    self.assertAlmostEqual(event["time"], i * 2, delta=0.25)
                self.assertEqual(len(data["tips"]), 4)
                self.assertEqual(data["media"], "")
                self.assertEqual(data["videoID"], "one_Song-01")
                self.assertTrue(sample.is_file())
                with patch.object(lesson, "save", side_effect=OSError("full")):
                    with self.assertRaises(OSError):
                        youtube.create(req)
                self.assertEqual(list((Path(tmp) / "TemporaryMedia").iterdir()), [])

    def test_failure_cleanup(self):
        def fail(identifier, folder):
            (folder / "unfinished.part").write_bytes(b"test")
            raise ValueError("unavailable")

        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(lesson, "ROOT", Path(tmp)),
            patch.object(youtube, "download", fail),
        ):
            with self.assertRaises(ValueError):
                youtube.create({"link": "https://youtu.be/one_Song-01"})
            self.assertFalse(list((Path(tmp) / "TemporaryMedia").iterdir()))
            self.assertFalse((Path(tmp) / "Lessons").exists())

    def test_interruption_cleanup_and_sweep(self):
        def fixture(identifier, folder):
            target = folder / "recording.mp4"
            target.write_bytes(b"fixture")
            return target, {}

        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(lesson, "ROOT", Path(tmp)),
            patch.object(youtube, "download", fixture),
        ):
            with self.assertRaises(KeyboardInterrupt):
                with youtube.recording("one_Song-01") as (source, _):
                    abandoned = source.parent.parent / "job-abandoned"
                    abandoned.mkdir()
                    (abandoned / ".active").touch()
                    unrelated = source.parent.parent / "job-unknown"
                    unrelated.mkdir()
                    youtube.sweep()
                    self.assertFalse(abandoned.exists())
                    self.assertTrue(source.exists())
                    self.assertTrue(unrelated.exists())
                    raise KeyboardInterrupt
            self.assertFalse(source.parent.exists())
            with youtube.recording("one_Song-01") as (source, _):
                youtube.cleanup_current()
                self.assertFalse(source.exists())

    def test_silence(self):
        with self.assertRaises(ValueError):
            rhythm.chords(np.zeros(lesson.RATE), 1)


if __name__ == "__main__":
    unittest.main()
