import contextlib
import io
import json
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import patch
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
from test_astra import event
import astra
import lesson
import passages
from analysis_time import Estimate
from usage import Meter


def sample(t, fret=1):
    hit = event(t)
    hit["notes"][1]["fret"] = fret
    return hit


class PassageTests(unittest.TestCase):
    def test_jitter_on_both_sides(self):
        for a, b in ((3.98, 4.02), (4.02, 3.98)):
            left = [sample(3.75, 2), sample(a), sample(4.25, 3)]
            right = [sample(3.75, 2), sample(b), sample(4.25, 3)]
            joined, review = passages.join(left, right, 4, True)
            self.assertEqual([h["notes"][1]["fret"] for h in joined], [2, 1, 3])
            self.assertFalse(review)
        left = [sample(3.98)]
        right = [sample(4.02, 7)]
        joined, review = passages.join(left, right, 4, True)
        self.assertTrue(review)
        self.assertEqual(len(joined), 1)
        right = [sample(4.01)]
        right[0]["notes"][1]["finger"] = 3
        self.assertTrue(passages.join(left, right, 4, True)[1])
        self.assertTrue(
            passages.join([sample(3.95, 1)], [sample(4.07, 10)], 4, False)[1]
        )

    def test_parallel_requests_out_of_order(self):
        with (
            tempfile.TemporaryDirectory() as temp,
            contextlib.redirect_stderr(io.StringIO()),
        ):
            root = Path(temp)
            media = root / "sample.wav"
            media.write_bytes(b"fixture")
            requests = []
            completed = []
            barrier = threading.Barrier(3, timeout=3)

            def ask(key, path, video, start, end, prompt, schema, meter):
                meter.start()
                if schema is astra.MAP:
                    meter.finish({"usage": {"input_tokens": 10, "output_tokens": 5}})
                    return dict(
                        tuning=list("EBGDAE"),
                        capo=0,
                        part="guitar",
                        approach="fingerstyle",
                        sections=[dict(time=0, name="Verse")],
                    )
                requests.append((start, end))
                barrier.wait()
                time.sleep((10 - start) * 0.015)
                completed.append(start)
                hits = [
                    sample(i * 0.5 - start) for i in range(24) if start <= i * 0.5 < end
                ]
                meter.finish({"usage": {"input_tokens": 7, "output_tokens": 3}})
                return dict(
                    events=hits,
                    rests=[],
                    tips=[dict(time=1, headline="Thumb", body="Use thumb", chord="")],
                )

            stages = []
            with (
                patch.object(lesson, "ROOT", root),
                patch.object(astra, "SPAN", 4),
                patch.object(
                    lesson, "decode", return_value=(np.zeros(12 * 22050), False, 12)
                ),
                patch.object(astra, "ask", ask),
            ):
                path = astra.create(
                    dict(
                        media=str(media),
                        title="Demo",
                        artist="Test",
                        key="fake",
                        workers=3,
                    ),
                    stages.append,
                )
            data = json.loads(Path(path).read_text())
            self.assertEqual(sorted(requests), [(0, 4.8), (3.2, 8.8), (7.2, 12)])
            self.assertEqual(completed[0], 7.2)
            self.assertEqual(
                [round(e["time"], 3) for e in data["events"]],
                [i * 0.5 for i in range(24)],
            )
            self.assertEqual(len(data["tips"]), 3)
            self.assertEqual(data["usage"]["responses"], 4)
            self.assertEqual(data["usage"]["inputTokens"], 31)
            self.assertEqual(data["usage"]["nanoUSD"], 31 * 8000 + 14 * 40000)
            self.assertFalse(data["usage"]["partial"])
            self.assertIn("@eta 225", stages)
            self.assertTrue(any("3 active" in s for s in stages))

    def test_error_stops_dispatch_and_resume_skips_saved_parts(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            barrier = threading.Barrier(2, timeout=2)
            sent = []
            part = dict(events=[], tips=[], overlap=True)

            def analyse(i, correction, prior):
                sent.append(i)
                barrier.wait()
                if i == 0:
                    raise ValueError("HTTP 401")
                time.sleep(0.05)
                return part

            def run(fn, n):
                timer = Estimate(root, lambda _: None, n, False, False, workers=2)
                return passages.schedule(
                    root, 4, 2, timer, lambda _: None, fn, astra.write
                )

            with self.assertRaisesRegex(ValueError, "Passage 1"):
                run(analyse, 4)
            self.assertEqual(sorted(sent), [0, 1])
            self.assertTrue((root / "part-1.json").exists())
            sent.clear()

            def resume(i, *args):
                sent.append(i)
                return part

            self.assertEqual(len(run(resume, 3)), 4)
            self.assertEqual(sorted(sent), [0, 2, 3])

    def test_concurrent_usage_checkpoint(self):
        with (
            tempfile.TemporaryDirectory() as temp,
            contextlib.redirect_stderr(io.StringIO()),
        ):
            root = Path(temp)
            m = Meter(root)
            m.start()
            m.start()
            m.finish(dict(usage=dict(input_tokens=10, output_tokens=2)))
            self.assertTrue(Meter(root).total["partial"])
            m.finish(dict(usage=dict(input_tokens=15, output_tokens=4)))
            self.assertFalse(Meter(root).total["partial"])
            self.assertEqual(Meter(root).total["inputTokens"], 25)

    def test_clock_does_not_reset_busy_slots(self):
        with tempfile.TemporaryDirectory() as temp:
            stages = []
            now = [0]
            timer = Estimate(
                Path(temp),
                stages.append,
                6,
                False,
                False,
                clock=lambda: now[0],
                workers=3,
            )
            self.assertEqual(stages[-1], "@eta 270")
            for i in range(3):
                timer.begin(i)
            now[0] = 100
            timer.finish("part", index=0)
            self.assertEqual(stages[-1], "@eta 100")

    def test_rate_limit_reduces_concurrency_and_retries_once(self):
        with (
            tempfile.TemporaryDirectory() as temp,
            patch.object(passages.time, "sleep") as sleep,
        ):
            root = Path(temp)
            stages = []
            timer = Estimate(root, stages.append, 4, False, False, workers=2)
            barrier = threading.Barrier(2, timeout=2)
            calls = []

            def analyse(i, correction, prior):
                calls.append(i)
                if i < 2 and calls.count(i) == 1:
                    barrier.wait()
                    raise passages.RateLimit()
                return dict(events=[], tips=[], overlap=True)

            passages.schedule(root, 4, 2, timer, stages.append, analyse, astra.write)
            self.assertTrue(any("Resuming with 1" in s for s in stages))
            self.assertEqual(timer.workers, 2)
            self.assertEqual(sorted(calls), [0, 0, 1, 1, 2, 3])
            self.assertTrue(sleep.called)
            self.assertTrue(any("Rate limit" in msg for msg in stages))

    def test_ten_simultaneous_limits_share_one_cooldown(self):
        with (
            tempfile.TemporaryDirectory() as temp,
            patch.object(passages.time, "sleep") as sleep,
        ):
            root = Path(temp)
            stages = []
            timer = Estimate(
                root, stages.append, 10, False, False, workers=10, clock=lambda: 100
            )
            barrier = threading.Barrier(10, timeout=5)
            calls = [0] * 10

            def analyse(i, correction, prior):
                calls[i] += 1
                if calls[i] == 1:
                    barrier.wait()
                    raise passages.RateLimit(10 + i)
                return dict(events=[], tips=[], overlap=True)

            parts = passages.schedule(
                root, 10, 10, timer, stages.append, analyse, astra.write
            )
            self.assertEqual(len(parts), 10)
            self.assertEqual(calls, [2] * 10)
            sleep.assert_called_once_with(19)
            self.assertTrue(any("10 active" in s for s in stages))
            self.assertTrue(any("Resuming with 5" in s for s in stages))
            self.assertGreater(timer.workers, 5)
            self.assertEqual(stages[-2], "@eta 0")

    def test_progressive_backoff_and_retry_ceiling(self):
        with (
            tempfile.TemporaryDirectory() as temp,
            patch.object(passages.time, "sleep") as sleep,
            patch.object(passages.random, "uniform", return_value=0),
        ):
            root = Path(temp)
            stages = []
            timer = Estimate(
                root, stages.append, 1, False, False, clock=lambda: 10, workers=10
            )

            def analyse(*_):
                raise passages.RateLimit()

            with self.assertRaisesRegex(ValueError, "Retry to resume"):
                passages.schedule(
                    root, 1, 10, timer, stages.append, analyse, astra.write
                )
            self.assertEqual([c.args[0] for c in sleep.call_args_list], [4, 8, 16, 32])
            self.assertEqual(timer.workers, 1)
            for n in [5, 2, 1]:
                self.assertTrue(any(f"Resuming with {n}" in s for s in stages))
            self.assertFalse((root / "part-0.json").exists())

    def test_openai_retry_after_and_quota(self):
        import coach
        from urllib.error import HTTPError

        def attempt(code):
            body = io.BytesIO(json.dumps(dict(error=dict(code=code))).encode())
            error = HTTPError(
                "https://example.org", 429, "Slow down", {"Retry-After": "42"}, body
            )
            with patch.object(coach.urllib.request, "urlopen", side_effect=error):
                coach.respond({}, "example")

        with self.assertRaises(coach.RateLimit) as ctx:
            attempt("rate_limit_exceeded")
        self.assertEqual(ctx.exception.retry_after, 42)
        with self.assertRaisesRegex(ValueError, "spending limits") as ctx:
            attempt("credit_balance_exhausted")
        self.assertNotIsInstance(ctx.exception, coach.RateLimit)

    def test_overview_respects_server_delay(self):
        with (
            tempfile.TemporaryDirectory() as temp,
            patch.object(passages.time, "sleep") as sleep,
        ):
            root = Path(temp)
            stages = []
            timer = Estimate(
                root, stages.append, 10, True, False, clock=lambda: 10, workers=10
            )
            result = iter([None, {"part": "guitar"}])

            def request():
                plan = next(result)
                if not plan:
                    raise passages.RateLimit(30)
                return plan

            self.assertEqual(
                passages.overview(
                    request, timer, stages.append, passages.Backoff(timer)
                ),
                {"part": "guitar"},
            )
            sleep.assert_called_once_with(30)
            self.assertEqual(timer.workers, 5)
            self.assertIn("@eta 390", stages)
