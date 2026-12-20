"""Check the optional MCP tool and the local skill's shared geometry."""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Agent"))
from anyscribble.scripts.pen import stroke_window


rows = [
    {"event": "down", "seconds": 1, "edit": {"start": {"_0": "arrow", "_1": {"x": .9, "y": .4}}}},
    {"event": "move", "seconds": 1.2, "edit": {"move": {"_0": [{"x": .6, "y": .1}, {"x": .2, "y": .6}]}}},
    {"event": "up", "seconds": 1.3},
    {"event": "undo", "seconds": 2},
    {"event": "down", "seconds": 3, "tool": "pen", "x": .1, "y": .3},
    {"event": "up", "seconds": 3.2, "x": .2, "y": .9},
    {"event": "up", "seconds": 3.4, "x": .4, "y": .7},
    {"event": "down", "seconds": 4, "x": .5, "y": .3},
    {"event": "cancel", "seconds": 4.1},
]
all_items = stroke_window(rows, 0, 5)["entries"]
assert all_items == [
    [1, 1.3, "arrow", (.9, .4), (.2, .6), [.2, .1, .9, .6]],
    [2, "undo"],
    [3, 3.4, "pen", (.1, .3), (.4, .7), [.1, .3, .4, .9]],
    [4.1, "cancel"],
]
assert stroke_window(rows, 1.1, 2)["entries"] == all_items[:1]
assert stroke_window(rows, 5, 6)["entries"] == []
assert stroke_window(rows * 7, 0, 5)["next_offset"] == 24
assert stroke_window(rows * 7, 0, 5, 24)["entries"] == all_items
print("PASS desktop direction, Practice lifts, cancel, overlap, pagination")
