import json
import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
import astra
import coach
from test_astra import event


class FixTests(unittest.TestCase):
    def setUp(self):
        self.req = dict(
            key="fixture",
            start=17,
            end=20,
            left=0.3,
            right=2,
            events=[dict(event(1), bar=3)],
            capo=0,
            tuning=list("EBGDAE"),
            instruction="Use an open A bass.",
        )

    def test_tab_only(self):
        hit = event(1)
        hit["notes"][0]["string"] = 5

        def respond(body, key, timeout, meter):
            self.assertFalse(body["store"])
            self.assertEqual(key, "fixture")
            content = body["input"][0]["content"]
            self.assertEqual([p["type"] for p in content], ["input_text"])
            self.assertIn(self.req["instruction"], content[0]["text"])
            self.assertNotIn("fixture", json.dumps(body))
            meter.finish({"usage": {"input_tokens": 21, "output_tokens": 10}})
            text = json.dumps(dict(events=[hit], explanation="Changed the bass."))
            return [dict(type="message", content=[dict(type="output_text", text=text)])]

        with patch.object(coach, "respond", respond):
            result = astra.fix(self.req)
        self.assertEqual(result["events"][0]["bar"], 3)
        self.assertEqual(result["events"][0]["evidence"], "uncertain")
        self.assertEqual(result["events"][0]["notes"][0]["string"], 5)
        self.assertEqual(self.req["events"][0]["notes"][0]["string"], 6)

    def test_clip_and_validation(self):
        self.req.update(media="/fixture/test.mov", video=True)
        with patch.object(
            astra, "ask", return_value=dict(events=[event(1)], explanation="ok")
        ) as ask:
            astra.fix(self.req)
            self.assertEqual(
                ask.call_args.args[1:5], ("/fixture/test.mov", True, 17, 20)
            )
        bad = event(1)
        bad["notes"][1]["fret"] = 900
        for hits in ([bad], [event(2)], [event(1), event(0.4)]):
            with patch.object(
                astra, "ask", return_value=dict(events=hits, explanation="x")
            ):
                with self.assertRaises(ValueError):
                    astra.fix(self.req)
        with patch.object(astra, "ask") as ask:
            with self.assertRaises(ValueError):
                astra.fix(dict(self.req, end=40))
            ask.assert_not_called()
