from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Tools"))
from analysis_time import Estimate


class TimeTests(unittest.TestCase):
    def test_estimate_uses_completed_work(self):
        with tempfile.TemporaryDirectory() as tmp:
            stages = []
            clock = iter([0, 80, 80, 140, 140, 200, 200, 260])
            timer = Estimate(tmp, stages.append, 2, True, False, lambda: next(clock))
            timer.begin()
            timer.finish("map")
            timer.begin()
            timer.finish("part", retry=True)
            timer.begin()
            timer.finish("part")
            timer.begin()
            timer.finish("part")
            self.assertEqual(
                stages, ["@eta 360", "@eta 270", "@eta 120", "@eta 60", "@eta 0"]
            )
            Estimate(tmp, stages.append, 1, False, False)
            self.assertEqual(stages[-1], "@eta 60")
