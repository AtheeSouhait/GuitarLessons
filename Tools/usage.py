"""Per-response GPT-6.3 Astra token accounting. Never store prompts or credentials."""

import json
import sys
from threading import Lock

# Published rates on 2026-12-12, in nanodollars per token.
# https://developers.openai.com/api/docs/models/gpt-6.3-astra
# https://developers.openai.com/api/docs/guides/prompt-caching
RATES = ((8000, 400, 10000, 20000, 40000), (16000, 800, 20000, 40000, 60000))


def empty():
    return dict(
        inputTokens=0,
        outputTokens=0,
        cached=0,
        write30=0,
        write12=0,
        reasoning=0,
        nanoUSD=0,
        responses=0,
        searches=0,
        partial=False,
    )


def count(group, field, default=0):
    n = group.get(field, default)
    if type(n) is not int or n < 0:
        raise ValueError("Invalid usage")
    return n


def price(reply):
    usage = reply.get("usage") or {}
    incoming = count(usage, "input_tokens", None)
    outgoing = count(usage, "output_tokens", None)
    inputs = usage.get("input_tokens_details") or {}
    cached = count(inputs, "cached_tokens")
    lifetimes = inputs.get("cache_write_tokens_details") or {}
    long = count(lifetimes, "ttl_12h_tokens")
    short = count(
        lifetimes, "ttl_30m_tokens", max(0, count(inputs, "cache_write_tokens") - long)
    )
    written = count(inputs, "cache_write_tokens", short + long)
    normal = incoming - cached - written
    reasoning = count(usage.get("output_tokens_details") or {}, "reasoning_tokens")
    if normal < 0 or short + long != written or reasoning > outgoing:
        raise ValueError("Inconsistent usage")
    rates = RATES[incoming > 272000]
    cost = sum(
        rate * tokens
        for rate, tokens in zip(rates, (normal, cached, short, long, outgoing))
    )
    # The app submits interactive Standard requests. Account for Fast if returned.
    if reply.get("service_tier") == "priority":
        cost *= 2
    return dict(
        inputTokens=incoming,
        outputTokens=outgoing,
        cached=cached,
        write30=short,
        write12=long,
        reasoning=reasoning,
        nanoUSD=cost,
        responses=1,
    )


class Meter:
    def __init__(self, folder=None):
        self.lock = Lock()
        self.pending = 0
        self.file = folder / "usage.json" if folder else None
        self.total = empty()
        if self.file and self.file.exists():
            self.total.update(json.loads(self.file.read_text()))
            self.publish()
        elif folder and (
            (folder / "map.json").exists() or any(folder.glob("part-*.json"))
        ):
            # The earlier app saved passage results without usage.
            self.total["partial"] = True
            self.publish()

    def persist(self, value):
        if self.file:
            temp = self.file.with_suffix(".tmp")
            temp.write_text(json.dumps(value))
            temp.replace(self.file)

    def start(self):
        # A stopped worker may never get a reply. Retain that uncertainty on resume.
        with self.lock:
            self.pending += 1
            self.persist({**self.total, "partial": True})

    def incomplete(self):
        with self.lock:
            self.pending = max(0, self.pending - 1)
            self.total["partial"] = True
            self.persist(self.total)
            self.publish()

    def finish(self, reply):
        with self.lock:
            self.pending = max(0, self.pending - 1)
            self.record(reply)

    def record(self, reply):
        # Web search tool calls cost $10 per 1,000, in addition to model tokens.
        searches = sum(
            item.get("type") == "web_search_call"
            for item in reply.get("output", []) or []
        )
        self.total["searches"] += searches
        self.total["nanoUSD"] += searches * 10_000_000
        try:
            charge = price(reply)
        except (TypeError, ValueError, AttributeError):
            self.total["partial"] = True
        else:
            for k, v in charge.items():
                self.total[k] += v
        self.persist(
            {**self.total, "partial": self.total["partial"] or self.pending > 0}
        )
        self.publish()

    def publish(self):
        sys.stderr.write("@usage " + json.dumps(self.total) + "\n")
        sys.stderr.flush()
