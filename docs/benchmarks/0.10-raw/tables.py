"""Prints the Markdown tables of a GMSnagNav benchmark result file.

Usage: python3 tables.py gmsnagnav-benchmark-<layer>-<platform>.json

Cells are medians in milliseconds. Drop hover rows are divided by the number of hover
positions, so they show the cost of one pointer movement. "many" rows name the number of
selected or dragged elements in parentheses.
"""

import json
import re
import sys

SHAPES = ["wide", "deep", "balanced", "folders"]
SIZES = [1000, 10000, 50000]


def number(value):
    if value < 10:
        return f"{value:.2f}"
    if value < 100:
        return f"{value:.1f}"
    return f"{value:.0f}"


def normalized(operation):
    if re.fullmatch(r"select \d+", operation) and operation != "select 1":
        return "select many"
    match = re.fullmatch(r"drop hover, (\d+|many) dragged", operation)
    if match and match.group(1) != "1":
        return "drop hover per position, many dragged"
    if operation == "drop hover, 1 dragged":
        return "drop hover per position, 1 dragged"
    return operation


def cell(record):
    if record["timedOut"]:
        return "timeout"
    median = record.get("medianMilliseconds")
    if median is None:
        return "–"
    operation = record["operation"]
    positions = re.match(r"(\d+) (targets|positions)", record.get("note") or "")
    if operation.startswith("drop hover") and positions:
        median /= int(positions.group(1))
    text = number(median)
    count = re.fullmatch(r"select (\d+)|drop hover, (\d+) dragged", operation)
    if normalized(operation) != operation and count and (count.group(1) or count.group(2)) != "1":
        text += f" ({count.group(1) or count.group(2)})"
    return text


def tables(path):
    data = json.load(open(path))
    lines = [
        f"{data['layer']}, {data['device']}, {data['operatingSystem']}, "
        f"{data['configuration']}, commit {data['commit']}, median of {data['runs']} runs (ms)"
    ]
    for shape in SHAPES:
        records = [r for r in data["records"] if r["shape"] == shape]
        if not records:
            continue
        lines += ["", f"**{shape.capitalize()}**", ""]
        lines += ["| Operation | Expansion | 1,000 | 10,000 | 50,000 |", "|---|---|---:|---:|---:|"]
        order, grid = [], {}
        for record in records:
            key = (normalized(record["operation"]), record["expansion"])
            if key not in order:
                order.append(key)
            grid[(key, record["size"])] = cell(record)
        for key in order:
            cells = " | ".join(grid.get((key, size), "") for size in SIZES)
            lines.append(f"| {key[0]} | {key[1]} | {cells} |")
    return "\n".join(lines)


if __name__ == "__main__":
    print(tables(sys.argv[1]))
