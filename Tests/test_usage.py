import contextlib
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
import coach
from usage import Meter, price


def example():
    return {
        "usage": {
            "input_tokens": 12000,
            "input_tokens_details": {
                "cached_tokens": 4000,
                "cache_write_tokens": 7000,
                "cache_write_tokens_details": {
                    "ttl_30m_tokens": 5000,
                    "ttl_12h_tokens": 2000,
                },
            },
            "output_tokens": 500,
            "output_tokens_details": {"reasoning_tokens": 340},
        }
    }


class UsageTests(unittest.TestCase):
    def test_no_double_count(self):
        bill = price(example())
        # 1000 ordinary, 4000 reads, 5000 short and 2000 long writes, 500 output (incl. reasoning).
        self.assertEqual(bill["nanoUSD"], 119_600_000)
        self.assertEqual(bill["inputTokens"] + bill["outputTokens"], 12500)
        self.assertEqual(bill["reasoning"], 340)

    def test_per_call_threshold(self):
        def cost(n):
            return price({"usage": {"input_tokens": n, "output_tokens": 10}})["nanoUSD"]

        self.assertEqual(cost(272000), 272000 * 8000 + 10 * 40000)
        self.assertEqual(cost(272001), 272001 * 16000 + 10 * 60000)
        item = example()
        del item["usage"]["input_tokens_details"]["cache_write_tokens_details"]
        self.assertEqual(price(item)["write30"], 7000)
        self.assertEqual(
            price({"service_tier": "priority", **item})["nanoUSD"],
            2 * price(item)["nanoUSD"],
        )

    def test_resume_and_incomplete(self):
        with (
            tempfile.TemporaryDirectory() as directory,
            contextlib.redirect_stderr(io.StringIO()),
        ):
            root = Path(directory)
            m = Meter(root)
            m.start()
            m.finish(example())
            self.assertFalse(Meter(root).total["partial"])
            m.start()
            resumed = Meter(root)
            self.assertTrue(resumed.total["partial"])
            resumed.start()
            resumed.finish(example())
            self.assertEqual(resumed.total["nanoUSD"], 239_200_000)
            resumed.finish({"usage": None})
            self.assertEqual(resumed.total["responses"], 2)
            self.assertTrue(resumed.total["partial"])

    def test_actual_response_path(self):
        result = {**example(), "output": [{"type": "message"}]}
        with contextlib.redirect_stderr(io.StringIO()) as feedback:
            m = Meter()
            for _ in range(2):
                with patch.object(
                    coach.urllib.request,
                    "urlopen",
                    return_value=io.BytesIO(json.dumps(result).encode()),
                ):
                    self.assertEqual(
                        coach.respond(
                            {"input": "private example"}, "mock-key", meter=m
                        ),
                        result["output"],
                    )
        self.assertEqual(m.total["nanoUSD"], 239_200_000)
        self.assertEqual(m.total["responses"], 2)
        self.assertNotIn("mock-key", feedback.getvalue())
        self.assertNotIn("private example", feedback.getvalue())

    def test_legacy_checkpoint(self):
        with (
            tempfile.TemporaryDirectory() as tmp,
            contextlib.redirect_stderr(io.StringIO()),
        ):
            root = Path(tmp)
            (root / "map.json").write_text("{}")
            m = Meter(root)
            m.start()
            m.finish(example())
            self.assertTrue(m.total["partial"])


if __name__ == "__main__":
    unittest.main()
