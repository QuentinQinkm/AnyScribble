"""Compact geometry for a selected interval, without guessing what a stroke means."""
import argparse
import json
import math
from pathlib import Path
from uuid import UUID


def coalesce_lifts(rows):
    # Practice may emit several final Pencil samples with the same up label.
    pending = None
    for row in rows:
        if pending is not None:
            if row["event"] == "up" and "x" in pending and "x" in row:
                yield dict(pending, event="move")
            else:
                yield pending
            pending = None
        if row["event"] == "up":
            pending = row
        else:
            yield row
    if pending is not None:
        yield pending


def stroke_window(rows, start, end, offset=0):
    if not (math.isfinite(start) and math.isfinite(end) and 0 <= start < end and offset >= 0):
        raise ValueError("Use a valid time range and nonnegative offset")
    entries = []
    points = []
    for row in coalesce_lifts(rows):
        t, event = float(row["seconds"]), row["event"]
        edit = row.get("edit") or {}
        if event == "down":
            packet = edit.get("start", {})
            tool = packet.get("_0", row.get("tool", "pen"))
            first = packet.get("_1", row)
            points = [first] if "x" in first and "y" in first else []
            began = t
        elif event == "move" and points:
            if "move" in edit:
                points.extend(edit["move"]["_0"])
            elif "x" in row and "y" in row:
                points.append(row)
        elif event == "up" and points:
            if t >= start and began < end:
                if "x" in row and "y" in row:
                    points.append(row)
                xy = [(round(p["x"], 3), round(p["y"], 3)) for p in points]
                x, y = zip(*xy)
                entries.append([round(began, 3), round(t, 3), tool, xy[0], xy[-1],
                                [min(x), min(y), max(x), max(y)]])
            points = []
        elif event in {"clear", "cancel", "erase", "undo", "source", "space"}:
            if start <= t < end:
                entries.append([round(t, 3), event])
            if event != "erase":
                points = []
    limit = offset + 24
    return {"format": "seconds down/up, tool, start xy, end xy, bounds ltrb. Normalized top-left. Edits are time/event.",
            "entries": entries[offset:limit], "next_offset": limit if limit < len(entries) else None}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("take", type=UUID)
    parser.add_argument("start", type=float)
    parser.add_argument("end", type=float)
    parser.add_argument("--offset", type=int, default=0)
    args = parser.parse_args()
    root = Path.home() / "Library/Application Support/AnyScribble/Recordings"
    journal = root / f"Desktop-{str(args.take).upper()}.jsonl"
    if journal.is_symlink() or not journal.is_file():
        parser.error("No matching desktop journal. Use the selected take's timeline.")
    with journal.open() as f:
        result = stroke_window((json.loads(line) for line in f if line.strip()), args.start, args.end, args.offset)
    print(json.dumps(result, separators=(",", ":")))


if __name__ == "__main__":
    main()
