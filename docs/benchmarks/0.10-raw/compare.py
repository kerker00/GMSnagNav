"""Prints before/after Markdown tables of two GMSnagNav benchmark result files.

Usage: python3 compare.py <before.json> <after.json> [size]

Each cell names the range over the shapes wide, balanced and folders at one size (10,000 by
default), before and after; the deep shape has a column of its own. Cells are medians in
milliseconds, drop hover rows per pointer movement, as in tables.py.
"""

import json
import re
import sys

from tables import normalized

TREES = ["wide", "balanced", "folders"]


def medians(path):
    data = json.load(open(path))
    values = {}
    for record in data["records"]:
        median = record.get("medianMilliseconds")
        positions = re.match(r"(\d+) (targets|positions)", record.get("note") or "")
        if median is not None and record["operation"].startswith("drop hover") and positions:
            median /= int(positions.group(1))
        key = (record["shape"], record["size"], record["expansion"], normalized(record["operation"]))
        values[key] = "timeout" if record["timedOut"] else median
    return values


def number(value):
    if value is None:
        return "–"
    if value == "timeout":
        return "timeout"
    if value < 10:
        return f"{value:.2f}"
    if value < 1000:
        return f"{value:.0f}"
    return f"{value / 1000:.1f} s"


def span(values):
    present = [value for value in values if value is not None]
    if not present:
        return "–"
    if "timeout" in present:
        return "timeout"
    low, high = min(present), max(present)
    return number(low) if number(low) == number(high) else f"{number(low)}–{number(high)}"


def main():
    before, after = medians(sys.argv[1]), medians(sys.argv[2])
    size = int(sys.argv[3]) if len(sys.argv) > 3 else 10000
    keys = sorted({(k[2], k[3]) for k in after if k[1] == size}, key=lambda k: (k[1], k[0]))
    print(f"| Operation | Expansion | Trees before | Trees after | Deep before | Deep after |")
    print("|---|---|---:|---:|---:|---:|")
    for expansion, operation in keys:
        trees = [(s, size, expansion, operation) for s in TREES]
        deep = ("deep", size, expansion, operation)
        row = [
            span(before.get(k) for k in trees), span(after.get(k) for k in trees),
            number(before.get(deep)), number(after.get(deep)),
        ]
        if all(cell == "–" for cell in row):
            continue
        print(f"| {operation} | {expansion} | " + " | ".join(row) + " |")


main()
