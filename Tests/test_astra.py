import copy
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
import lesson
import coach
import astra
import youtube


def event(t):
    return {
        "time": t,
        "duration": 0.25,
        "chord": "E",
        "attack": "pluck",
        "evidence": "inferred",
        "notes": [
            {"string": 6, "fret": 0, "finger": 0, "pick": "p", "tech": ""},
            {"string": 3, "fret": 1, "finger": 1, "pick": "i", "tech": ""},
        ],
    }


def segment(start):
    hits = [event(start + i * 0.5) for i in range(8)]
    hits[3]["attack"] = "down"
    for n in hits[3]["notes"]:
        n["pick"] = "-"
    return {
        "events": hits,
        "tips": [
            {
                "time": start,
                "headline": "Pinch",
                "body": "Pick both strings together.",
                "chord": "E",
            }
        ],
        "rests": [],
    }


class TranscriptionTests(unittest.TestCase):
    def test_complete_recording_and_resume(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            patch.object(lesson, "ROOT", Path(tmp)),
            patch.object(astra, "SPAN", 4),
        ):
            media = Path(tmp) / "test.mp4"
            subprocess.run(
                [
                    lesson.FF,
                    "-v",
                    "error",
                    "-f",
                    "lavfi",
                    "-i",
                    "testsrc2=size=160x90:rate=8:duration=8",
                    "-f",
                    "lavfi",
                    "-i",
                    "sine=frequency=220:duration=8",
                    "-c:v",
                    "libx264",
                    "-c:a",
                    "aac",
                    str(media),
                ],
                check=True,
            )
            req = {
                "link": "https://youtu.be/one_Song-01?list=ignored",
                "key": "test-only-value",
                "workers": 1,
            }

            def download(identifier, folder):
                target = folder / "recording.mp4"
                shutil.copyfile(media, target)
                return target, {"title": "Unknown song", "artist": "Test"}

            calls = []

            def respond(body, key, timeout, meter):
                calls.append(body)
                meter.start()
                if len(calls) != 3:
                    meter.finish({"usage": {"input_tokens": 10, "output_tokens": 4}})
                self.assertEqual(key, req["key"])
                self.assertEqual(body["reasoning"]["effort"], "high")
                self.assertFalse(body["store"])
                self.assertNotIn(str(media), json.dumps(body))
                self.assertNotIn(req["key"], json.dumps(body))
                content = body["input"][0]["content"]
                self.assertEqual(content[1]["type"], "input_audio")
                self.assertTrue(any(c["type"] == "input_image" for c in content))
                if len(calls) == 1:
                    result = {
                        "part": "Acoustic",
                        "approach": "Fingerstyle",
                        "capo": 2,
                        "tuning": ["E", "B", "G", "D", "A", "E"],
                        "sections": [{"name": "Opening", "time": 0}],
                    }
                elif len(calls) == 2:
                    result = segment(0)
                elif len(calls) == 3:
                    raise ValueError("HTTP 429")
                else:
                    result = segment(0.8)
                return [
                    {
                        "type": "message",
                        "content": [
                            {"type": "output_text", "text": json.dumps(result)}
                        ],
                    }
                ]

            stages = []
            with (
                patch.object(coach, "respond", respond),
                patch.object(youtube, "download", side_effect=download) as fetch,
                patch.object(
                    lesson, "transcribe", side_effect=AssertionError("local fallback")
                ),
            ):
                with self.assertRaisesRegex(ValueError, "Passage 2"):
                    astra.create(req, stages.append)
                self.assertFalse((Path(tmp) / "Lessons").exists())
                self.assertFalse(list((Path(tmp) / "TemporaryMedia").iterdir()))
                path = astra.create(req, stages.append)
                self.assertEqual(fetch.call_count, 2)
            self.assertEqual(len(calls), 4)
            data = json.loads(Path(path).read_text())
            self.assertEqual(data["media"], "")
            self.assertEqual(data["videoID"], "one_Song-01")
            self.assertFalse(list((Path(tmp) / "TemporaryMedia").iterdir()))
            self.assertFalse((Path(tmp) / "Media").exists())
            self.assertTrue(media.exists())
            self.assertEqual(data["usage"]["responses"], 3)
            self.assertEqual(data["usage"]["inputTokens"], 30)
            self.assertTrue(data["usage"]["partial"])
            self.assertEqual(data["capo"], 2)
            self.assertEqual(len(data["events"]), 16)
            self.assertEqual(data["events"][8]["time"], 4)
            self.assertEqual(data["events"][3]["attack"], "down")
            self.assertEqual(data["events"][1]["notes"][1]["pick"], "i")
            self.assertTrue(any("2 of 2" in s for s in stages))
            for file in Path(tmp).rglob("*.json"):
                self.assertNotIn(req["key"], file.read_text())

    def test_bad_placements(self):
        for changes in [
            {"string": 6},
            {"string": 7},
            {"finger": 0},
            {"fret": 26},
            {"pick": "p"},
        ]:
            with self.subTest(changes=changes):
                data = segment(0)
                data["events"][0]["notes"][1].update(changes)
                with self.assertRaises(ValueError):
                    astra.validate_passage(data, 0, 0, 4, True)
        data = segment(0)
        data["events"][1]["time"] = 0
        with self.assertRaises(ValueError):
            astra.validate_passage(data, 0, 0, 4, True)

    def test_coverage(self):
        data = segment(0)
        with self.assertRaises(ValueError):
            astra.validate_passage(data, 0, 0, 15, True)
        data["rests"] = [{"start": 4, "end": 15}]
        data["events"][0]["evidence"] = "visible"
        events, _ = astra.validate_passage(copy.deepcopy(data), 0, 0, 15, False)
        self.assertEqual(events[0]["evidence"], "inferred")


if __name__ == "__main__":
    unittest.main()
