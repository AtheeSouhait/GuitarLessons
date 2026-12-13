"""Local estimates in seconds. Retain no song names or identifiers."""

import json
import math
from heapq import heapify, heapreplace
import time
from pathlib import Path
from statistics import mean

# Starting estimates for the full-song model. Replace these with local observations.
DEFAULT = {"web": 20, "map": 90, "part": 135}


class Estimate:
    def __init__(
        self,
        root,
        progress,
        parts,
        needs_map,
        needs_web,
        clock=time.monotonic,
        workers=1,
    ):
        self.file = Path(root) / "AnalysisTimes.json"
        self.progress = progress
        self.clock = clock
        self.workers = workers
        self.ready_at = 0
        self.active = {}
        self.left = {"part": parts, "map": int(needs_map), "web": int(needs_web)}
        self.history = {k: [] for k in DEFAULT}
        try:
            stored = json.loads(self.file.read_text())
            for stage in DEFAULT:
                self.history[stage] = [
                    v
                    for v in stored.get(stage, [])[-20:]
                    if isinstance(v, (float, int)) and 1 <= v <= 1200
                ]
        except (OSError, ValueError, TypeError, AttributeError):
            pass
        self.current = []
        self.publish()

    def seconds(self, stage):
        recent = self.history[stage]
        typical = mean(recent) if recent else DEFAULT[stage]
        if stage == "part" and self.current:
            return mean(self.current[-5:]) * 0.75 + typical * 0.25
        return typical

    def publish(self):
        remaining = sum(self.seconds(k) * self.left[k] for k in ("web", "map"))
        # Project each busy slot separately. A completed request does not reset
        # the remaining time on the other workers.
        typical = self.seconds("part")
        slots = []
        if self.active:
            now = self.clock()
            slots = [max(0, typical - (now - start)) for start in self.active.values()]
        # Keep running requests on their own clocks during a shared cooldown.
        if len(slots) > self.workers:
            slots = sorted(slots)[-self.workers :]
        slots.extend([0] * (self.workers - len(slots)))
        if self.ready_at:
            delay = max(0, self.ready_at - self.clock())
            slots = [max(slot, delay) for slot in slots]
        heapify(slots)
        for _ in range(self.left["part"] - len(self.active)):
            heapreplace(slots, slots[0] + typical)
        remaining += max(slots)
        self.progress(f"@eta {math.ceil(remaining)}")

    def begin(self, index=None):
        if index is None:
            self.started = self.clock()
        else:
            self.active[index] = self.clock()

    def finish(self, stage, retry=False, index=None, learn=True):
        start = self.started if index is None else self.active.pop(index)
        elapsed = self.clock() - start
        if not retry:
            self.left[stage] -= 1
        if learn and 1 <= elapsed <= 1200:
            if stage == "part":
                self.current.append(elapsed)
            self.history[stage] = (self.history[stage] + [elapsed])[-20:]
            try:
                tmp = self.file.with_suffix(".tmp")
                tmp.write_text(json.dumps(self.history))
                tmp.replace(self.file)
            except OSError:
                pass
        self.publish()
