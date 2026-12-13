import json
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
import coach
import lesson

bundle = (
    Path(__file__).resolve().parents[1] / "build/Guitar Lessons.app/Contents/Resources"
)
if bundle.exists():
    lesson.HERE = bundle


class MusicTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.media = Path(cls.tmp.name) / "notes.mp4"
        subprocess.run(
            [
                lesson.FF,
                "-v",
                "error",
                "-f",
                "lavfi",
                "-i",
                "testsrc2=size=320x180:rate=24:duration=3",
                "-f",
                "lavfi",
                "-i",
                "aevalsrc=0.45*sin(2*PI*(220+110*floor(t))*t):d=3:s=22050",
                "-c:v",
                "libx264",
                "-c:a",
                "aac",
                str(cls.media),
            ],
            check=True,
        )
        cls.request = {
            "start": 0.1,
            "end": 2.9,
            "media": str(cls.media),
            "video": True,
            "notes": [],
            "tuning": ["E"],
            "question": "Help",
            "key": "test",
        }

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def test_no_tab(self):
        if not (lesson.HERE / "nmp.mlmodelc").exists():
            self.skipTest("No local Basic Pitch model")
        with patch.object(lesson, "ROOT", Path(self.tmp.name)):
            draft = lesson.create({"media": self.media})
            path = Path(lesson.save(draft))
            self.assertTrue(path.is_file())
            self.assertGreaterEqual(len(draft["events"]), 2)
            self.assertEqual(len(draft["wave"]), 480)
            self.assertEqual(draft["mode"], "Estimated notes")

    def test_clip_limits(self):
        clip = coach.Passage(self.request)
        base = {
            "type": "video_read_call",
            "video_id": "passage",
            "call_id": "x",
            "start_seconds": 0,
            "end_seconds": 2,
            "modalities": ["frames", "audio"],
            "frames": {"fps": 2, "size": {"width": 160, "height": 90}},
        }
        out = clip.read(base)["output"]
        self.assertEqual(len(out["frames"]), 4)
        self.assertTrue(out["audio"]["audio_url"].startswith("data:audio/wav;base64,"))
        for override in [
            {"start_seconds": -1},
            {"video_id": "other"},
            {"start_seconds": 4},
            {"frames": {"fps": 1000, "size": {"width": 160, "height": 80}}},
        ]:
            self.assertIsInstance(clip.read({**base, **override})["output"], str)
        with self.assertRaises(ValueError):
            coach.Passage({**self.request, "end": 16})

    def test_mock_video(self):
        def answer(body, key, meter=None):
            self.assertFalse(body["store"])
            self.assertNotIn(str(self.media), json.dumps(body))
            self.assertEqual(body["tools"][0]["execution"], "client")
            k = len(body["input"])
            if k == 1:
                return [{"type": "video_metadata_call", "call_id": "a"}]
            if k == 3:
                self.assertAlmostEqual(
                    body["input"][-1]["output"]["duration_seconds"], 2.8
                )
                return [
                    {
                        "type": "video_read_call",
                        "video_id": "passage",
                        "call_id": "x",
                        "start_seconds": 0,
                        "end_seconds": 2,
                        "modalities": ["audio"],
                    }
                ]
            self.assertIn("audio", body["input"][-1]["output"])
            return [
                {
                    "type": "message",
                    "content": [{"type": "output_text", "text": "Test cue"}],
                }
            ]

        with patch.object(coach, "respond", answer):
            self.assertEqual(coach.teach(self.request), "Test cue")

    def test_stream_coaching_uses_tab_only(self):
        def answer(body, key, meter):
            self.assertNotIn("tools", body)
            content = body["input"][0]["content"]
            self.assertEqual([item["type"] for item in content], ["input_text"])
            self.assertIn("No recording", content[0]["text"])
            return [
                {
                    "type": "message",
                    "content": [{"type": "output_text", "text": "Hold the grip."}],
                }
            ]

        with (
            patch.object(coach, "respond", answer),
            patch.object(coach, "Passage", side_effect=AssertionError),
        ):
            self.assertEqual(
                coach.teach({**self.request, "media": ""}), "Hold the grip."
            )

    def test_mock_audio_lesson(self):
        cue = {"time": 0, "headline": "Start", "body": "Count the beats."}

        def answer(body, key, meter=None):
            self.assertEqual(body["input"][0]["content"][0]["type"], "input_audio")
            return [
                {
                    "type": "message",
                    "content": [{"type": "output_text", "text": json.dumps([cue])}],
                }
            ]

        with patch.object(coach, "respond", answer):
            output = coach.teach({**self.request, "whole": True, "video": False})
            self.assertEqual(output[0]["headline"], "Start")
        for data in [[cue], [], [cue, cue], [{**cue, "time": -1}]]:
            with self.assertRaises(ValueError):
                coach.parse_tips(json.dumps(data), 120)

    def test_guitar_pro(self):
        if not os.environ.get("TEST_GP"):
            self.skipTest("Supply TEST_GP for a private integration test")
        tab = Path(os.environ["TEST_GP"])
        _song, _track, tuning, beats, _sections, bars = lesson.read_score(tab, 0)
        self.assertGreater(len(beats), 3)
        self.assertGreater(len(tuning), 3)
        self.assertGreaterEqual(len(bars), 1)
        if os.environ.get("TEST_MEDIA"):
            d = lesson.create({"media": os.environ["TEST_MEDIA"], "tab": tab})
            times = [e["time"] for e in d["events"]]
            self.assertEqual(times, sorted(times))
            self.assertLessEqual(times[-1], d["duration"])
            self.assertTrue(d["tips"])
            if os.environ.get("TEST_REFERENCE"):
                ref = json.loads(Path(os.environ["TEST_REFERENCE"]).read_text())
                delta = abs(lesson.np.array(times) - [e["time"] for e in ref["events"]])
                print(
                    "Absolute difference in seconds, median / p90 / maximum",
                    lesson.np.percentile(delta, [50, 90, 100]),
                )
                self.assertLess(lesson.np.median(delta), 0.2)
                self.assertLess(lesson.np.percentile(delta, 90), 0.8)


if __name__ == "__main__":
    unittest.main()
