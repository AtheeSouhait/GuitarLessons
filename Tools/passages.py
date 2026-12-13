"""Bounded passage scheduling and deterministic joins in recording seconds."""

from collections import deque
from concurrent.futures import FIRST_COMPLETED, ThreadPoolExecutor, wait
import json
import math
import random
from coach import RateLimit
import time

OVERLAP = 0.8


def bounds(index, count, duration):
    return duration * index / count, duration * (index + 1) / count


def grip(event):
    return sorted((n["string"], n["fret"]) for n in event["notes"])


def join(left, right, boundary, shared):
    # Align at a common attack, then take exactly one rendition of that
    # attack. Cutting by time alone can lose a note or repeat it after jitter.
    before = [e for e in left if e["time"] < boundary]
    after = [e for e in right if e["time"] >= boundary]
    review = False
    if shared:
        candidates = []
        for i in range(len(left) - 1, -1, -1):
            a = left[i]
            if a["time"] < boundary - OVERLAP:
                break
            if a["time"] >= boundary + OVERLAP:
                continue
            for j, b in enumerate(right):
                if b["time"] >= boundary + OVERLAP:
                    break
                delta = abs(a["time"] - b["time"])
                if delta <= 0.075 and grip(a) == grip(b):
                    cost = delta * 4 + abs(a["time"] - boundary)
                    candidates.append((cost, i, j))
        if candidates:
            _, i, j = min(candidates)
            a, b = left[i], right[j]

            def fingers(event):
                return {n["string"]: n.get("finger") for n in event["notes"]}

            review = fingers(a) != fingers(b) or a.get("attack") != b.get("attack")
            # Keep a continuous run on either side of the common anchor.
            use_left = a["time"] < boundary
            if a["evidence"] != b["evidence"]:
                rank = {"uncertain": 0, "inferred": 1, "visible": 2}
                use_left = rank.get(a["evidence"], 0) > rank.get(b["evidence"], 0)
            anchor = a if use_left else b
            before = left[:i]
            after = right[j + 1 :]
            if before and before[-1]["time"] >= anchor["time"]:
                anchor = a
            if after and after[0]["time"] <= anchor["time"]:
                anchor = b
            if (not before or before[-1]["time"] < anchor["time"]) and (
                not after or anchor["time"] < after[0]["time"]
            ):
                before = before + [anchor]
            else:
                before = [e for e in left if e["time"] < boundary]
                after = [e for e in right if e["time"] >= boundary]
                review = True
        elif any(abs(e["time"] - boundary) < OVERLAP for e in left[-24:] + right[:24]):
            # No agreement. Use one reading across the middle of the overlap,
            # cutting in the largest nearby gap shared by the two readings.
            times = sorted(
                {e["time"] for e in left + right if abs(e["time"] - boundary) < 0.6}
            )
            times = [boundary - 0.6] + times + [boundary + 0.6]
            _, cut = max(
                (b - a - 0.35 * abs((b + a) / 2 - boundary), (b + a) / 2)
                for a, b in zip(times, times[1:])
            )
            before = [e for e in left if e["time"] < cut]
            after = [e for e in right if e["time"] >= cut]
            if not any(
                abs(e["time"] - boundary) < 0.6 for e in before[-1:] + after[:1]
            ):
                # Both estimates straddled the chosen cut. Preserve an attack
                # rather than dropping the entire overlap.
                near = [e for e in left if abs(e["time"] - boundary) < 0.6]
                if not near:
                    near = [e for e in right if abs(e["time"] - boundary) < 0.6]
                before += near
            review = True
    if before and after:
        a, b = before[-1], after[0]
        gap = b["time"] - a["time"]
        if not shared and gap < 0.035 and grip(a) == grip(b):
            after = after[1:]
            review = True
        x, y = [[n["fret"] for n in e["notes"] if n["fret"] > 0] for e in (a, b)]
        if gap - a["duration"] > 3.5 or (
            x and y and gap < 0.18 and abs(min(x) - min(y)) > 5
        ):
            review = True
    return before + after, review


def stitch(parts, duration):
    events = []
    tips = []
    reviews = []
    count = len(parts)
    for index, part in enumerate(parts):
        left, right = bounds(index, count, duration)
        hits, cues = part["events"], part["tips"]
        if index:
            events, review = join(
                events, hits, left, part["overlap"] and parts[index - 1]["overlap"]
            )
            if review:
                reviews.append(left)
        else:
            events = hits[:]
        tips.extend(t for t in cues if left <= t["time"] < right)
    for t in reviews:
        tips.append(
            dict(
                time=t,
                headline="Check this transition",
                body="The two passages may disagree here. Compare the tab with the recording and edit any missed notes or shifts.",
                chord="",
            )
        )
    if any(a["time"] >= b["time"] for a, b in zip(events, events[1:])):
        raise ValueError("Passage timing conflict. Check the saved passages.")
    return events, sorted(tips, key=lambda v: v["time"]), reviews


MAX_RETRIES = 4


class Backoff:
    """One throttle for the song. Ten simultaneous refusals count as one burst."""

    def __init__(self, estimate):
        self.estimate = estimate
        self.ceiling = estimate.workers
        self.generation = self.strikes = self.successes = 0

    def limited(self, generation, error):
        now = self.estimate.clock()
        if generation == self.generation:
            self.generation += 1
            self.strikes = min(5, self.strikes + 1)
            self.successes = 0
            self.estimate.workers = max(1, self.estimate.workers // 2)
            delay = 4 * 2 ** (self.strikes - 1) + random.uniform(0, 1)
            self.estimate.ready_at = now + delay
        self.estimate.ready_at = max(self.estimate.ready_at, now + error.retry_after)

    def success(self, generation):
        if generation != self.generation:
            return
        self.successes += 1
        if self.successes >= max(3, self.estimate.workers):
            self.successes = 0
            self.strikes = max(0, self.strikes - 1)
            self.estimate.workers = min(self.ceiling, self.estimate.workers + 1)

    def delay(self):
        return (
            max(0, self.estimate.ready_at - self.estimate.clock())
            if self.estimate.ready_at
            else 0
        )

    def status(self):
        return f"Rate limit · Waiting {math.ceil(self.delay())} s · Resuming with {self.estimate.workers}"


def overview(call, estimate, progress, throttle):
    for attempt in range(MAX_RETRIES + 1):
        estimate.begin()
        try:
            result = call()
        except RateLimit as exc:
            if attempt == MAX_RETRIES:
                raise
            throttle.limited(throttle.generation, exc)
            estimate.publish()
            progress(throttle.status())
            time.sleep(throttle.delay())
            estimate.ready_at = 0
            progress("Retrying the song map…")
        else:
            estimate.finish("map")
            return result


def schedule(cache, count, workers, estimate, progress, analyse, write, throttle=None):
    parts = [None] * count
    pending = deque()
    for i in range(count):
        target = cache / f"part-{i}.json"
        if not target.exists():
            pending.append((i, None))
            continue
        saved = json.loads(target.read_text())
        if isinstance(saved, list):  # Existing serial checkpoints.
            saved = dict(events=saved[0], tips=saved[1], overlap=False)
        parts[i] = saved
    done = count - len(pending)
    active = {}
    failed = None
    throttle = throttle or Backoff(estimate)
    retries = [0] * count
    with ThreadPoolExecutor(max_workers=workers) as pool:
        while pending or active:
            delay = throttle.delay() if pending and not failed else 0
            if delay:
                progress(throttle.status())
                if not active:
                    time.sleep(delay)
                    estimate.ready_at = 0
                    delay = 0
            while (
                not delay and not failed and pending and len(active) < estimate.workers
            ):
                i, correction = pending.popleft()
                prior = parts[i - 1]["events"] if workers == 1 and i else []
                estimate.begin(i)
                future = pool.submit(analyse, i, correction, prior)
                active[future] = (i, correction, throttle.generation)
            if not active:
                break
            if failed:
                status = "Finishing active requests"
            elif delay:
                status = throttle.status()
            elif estimate.workers < workers:
                status = f"Reduced to {estimate.workers} at once"
            else:
                status = "Analysing both hands"
            progress(f"{status} · {done} of {count} ready · {len(active)} active")
            completed, _ = wait(
                active, timeout=delay or None, return_when=FIRST_COMPLETED
            )
            for future in completed:
                i, correction, generation = active.pop(future)
                try:
                    part = future.result()
                    write(cache / f"part-{i}.json", part)
                except Exception as exc:
                    if (
                        not failed
                        and isinstance(exc, RateLimit)
                        and retries[i] < MAX_RETRIES
                    ):
                        retries[i] += 1
                        throttle.limited(generation, exc)
                        pending.appendleft((i, correction))
                        estimate.finish("part", retry=True, index=i, learn=False)
                    elif (
                        not failed
                        and correction is None
                        and isinstance(exc, ValueError)
                        and not isinstance(exc, RateLimit)
                        and "HTTP" not in str(exc)
                    ):
                        progress(f"Rechecking passage {i + 1} of {count}")
                        pending.appendleft((i, str(exc)))
                        estimate.finish("part", retry=True, index=i)
                    else:
                        failed = failed or ValueError(
                            f"Passage {i + 1} of {count}. {exc} Retry to resume."
                        )
                    continue
                throttle.success(generation)
                parts[i] = part
                done += 1
                estimate.finish("part", index=i)
    if failed:
        raise failed
    progress(f"Joining {count} of {count} passages…")
    return parts
