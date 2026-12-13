import contextlib
import io
import json
import unittest
from unittest.mock import patch
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
import coach
import tab_hints
import usage


class HintTests(unittest.TestCase):
    def test_references_and_billing(self):
        source = "https://example.org/song"
        reply = {
            "output": [
                {"type": "web_search_call"},
                {"type": "web_search_call"},
                {
                    "type": "message",
                    "content": [
                        {
                            "type": "output_text",
                            "text": "Possible capo on 2.",
                            "annotations": [
                                {"type": "url_citation", "url": link, "title": "Tab"}
                                for link in [
                                    source,
                                    source,
                                    "file:///test",
                                    "javascript:alert(0)",
                                ]
                            ],
                        }
                    ],
                },
            ],
            "usage": {"input_tokens": 500, "output_tokens": 100},
        }

        def respond(request, timeout):
            body = json.loads(request.data)
            self.assertEqual(body["max_tool_calls"], 2)
            self.assertFalse(body["store"])
            self.assertEqual(
                json.loads(body["input"]), {"title": "Track", "artist": "Artist"}
            )
            self.assertEqual(body["tools"], [{"type": "web_search"}])
            self.assertNotIn("mock-key", str(body))
            return io.BytesIO(json.dumps(reply).encode())

        with (
            patch.object(coach.urllib.request, "urlopen", respond),
            contextlib.redirect_stderr(io.StringIO()),
        ):
            meter = usage.Meter()
            result = tab_hints.lookup("Track", "Artist", "mock-key", meter)
        self.assertEqual(result["sources"], [{"title": "Tab", "url": source}])
        self.assertIn("capo on 2", tab_hints.context(result))
        self.assertEqual(meter.total["searches"], 2)
        self.assertEqual(meter.total["nanoUSD"], 28_000_000)

    def test_no_citations_or_search_failure(self):
        with patch.object(
            coach,
            "respond",
            return_value=[
                {
                    "type": "message",
                    "content": [{"type": "output_text", "text": "No source"}],
                }
            ],
        ):
            self.assertEqual(
                tab_hints.context(tab_hints.lookup("T", "A", "mock", usage.Meter())), ""
            )
        with patch.object(coach, "respond", side_effect=TimeoutError()):
            self.assertEqual(
                tab_hints.lookup("T", "A", "mock", usage.Meter())["sources"], []
            )
        self.assertEqual(tab_hints.context(None), "")


if __name__ == "__main__":
    unittest.main()
