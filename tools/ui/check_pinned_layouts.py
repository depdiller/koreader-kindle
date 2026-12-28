#!/usr/bin/env python3
"""Exercise the opt-in pinned dictionary using the desktop highlight runner."""

import argparse
import json
import math
import os
from pathlib import Path
import subprocess
import sys
import tempfile

TOOLS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(TOOLS))

import display_trace
import ui_test
from delivery.desktop.vocabulary import write_dictionaries
from ui.observations.evidence import require
from ui.observations.reader_geometry import png_digest, read_trace


STAGES = (
    "reader", "stock", "settings", "preview", "ordinary", "pinned", "hold", "second",
    "expanded", "compact", "folded", "again", "reopen", "translated", "phrase", "missing", "unpin", "repin", "return",
)
DICTIONARIES = (
    ("coast", "Coastal terms", "m", [(b"Anchorage", b"A sheltered place for ships.")]),
    ("verbs", "English verbs", "h", [(b"starts", b"<p>Begins a process or activity.</p>")]),
)


def run(args: argparse.Namespace) -> None:
    command = [
        sys.executable, "-B", str(TOOLS / "ui_test.py"), "--cycles", "1",
        "--appimage", str(args.appimage), "--profile", args.profile, "--menu", args.menu,
        "--output", str(args.output), "--timeout", str(args.timeout),
    ]
    command.extend(["--worktree"] if args.worktree else ["--ref", args.ref])
    if args.distribution_zip:
        command.extend(["--distribution-zip", str(args.distribution_zip)])
    if args.avoid_flashing_ui:
        command.append("--avoid-flashing-ui")

    with tempfile.TemporaryDirectory(prefix="pinned-layouts-") as directory:
        root = Path(directory).resolve()
        epub = root / "selection.epub"
        ui_test.write_selection_epub(epub)
        write_dictionaries(root, DICTIONARIES)
        env = os.environ.copy()
        require("KINDLE_ACCEPT_GROUP" not in env, "Run this scenario separately from acceptance groups")
        # highlight.lua takes a post-cycle script through this existing hook.
        env.update(
            KINDLE_VOCABULARY_SCENARIO=str(ui_test.ASSETS / "pinned-layouts.lua"),
            KINDLE_SELECTION_EPUB=str(epub),
            STARDICT_DATA_DIR=str(root / "data/dict"),
        )
        subprocess.run(command, env=env, check=True)


def geometry(events: dict, width: int, height: int, dpi: int) -> int:
    panels = {name: tuple(map(int, data)) for name, *data in events["panel"]}
    require(tuple(row[0] for row in events["panel"]) == (
        "pinned", "hold", "second", "expanded", "compact", "folded", "again", "reopen", "repin",
    ), "Missing or duplicate panel measurements")
    minimum = math.ceil(9.6 * dpi / 25.4)
    compact = panels["pinned"][1]
    require(minimum < compact < height / 2, "Compact panel occupies too much of the page")
    for name, (y, h, reserve, page) in panels.items():
        require(0 < y < height and y + h == height, f"Bad bottom alignment at {name}")
        require(page == panels["pinned"][3], f"Page changed at {name}")
        if name == "expanded":
            require(h > compact and reserve == compact, "Expansion must overlay the compact viewport")
        elif name in ("folded", "again"):
            require(h == reserve == minimum, f"Expected just the header at {name}")
        else:
            require(h == reserve == compact, f"Unstable compact height at {name}")

    boxes = {name: tuple(map(float, data)) for name, *data in events["target"]}
    for name in ("Pin", "Expand", "Shrink", "Unpin", "Pin again", "Close pinned"):
        x, y, w, h = boxes[name]
        require(min(w, h) >= minimum and min(x, y) >= 0 and x + w <= width and y + h <= height,
                f"Clipped or undersized control: {name}")
    require(boxes["Expand"][0] == boxes["Shrink"][0] and boxes["Expand"][1] > boxes["Shrink"][1],
            "Size control did not follow the header on the same axis")
    return panels["hold"][0]


def verify(output: Path, profile: str) -> dict:
    width, height, dpi = ui_test.PROFILES[profile]
    size = width, height
    metadata = json.loads((output / "profile.json").read_text(encoding="utf-8"))
    require((metadata["profile"], metadata["width"], metadata["height"], metadata["dpi"])
            == (profile, width, height, dpi), "Renderer profile mismatch")
    lines = (output / "run.log").read_text(errors="replace").splitlines()
    require(lines.count("KINDLE_UI_TEST_OK") == 1, "Missing or duplicate completion signal")

    events = read_trace(output / "pinned-layouts.tsv")
    expected = [("Anchorage",), ("Anchorage",), ("starts",), ("Anchorage",), ("the",), ("Anchorage",)]
    require(events.get("lookup") == expected, "Unexpected StarDict lookup sequence")
    require(events.get("settings") == [("off",), ("draft",), ("applied",)],
            "Missing settings transition")
    labels = [fields[0] for fields in events["target"]]
    for label in ("Show pin button", "Apply", "Pin", "Expand", "Shrink", "Close pinned"):
        require(labels.count(label) == 1, f"Missing or repeated tap on {label}")
    selected = [(kind, label) for kind, label, *_ in events["input"] if kind != "tap"]
    expected_gestures = [(kind, word) for word, in expected for kind in ("hold", "hold_release")]
    expected_gestures[8:8] = [("hold", "Anchorage"), ("hold_pan", "starts"), ("hold_release", "starts")]
    require(selected == expected_gestures, "Missing hold or release")
    for kind, label, x, y in events["input"]:
        require(kind in ("hold", "hold_pan", "hold_release", "tap")
                and 0 <= int(x) < width and 0 <= int(y) < height, f"Bad input at {label}")

    panel_top = geometry(events, width, height, dpi)
    frames = {name: png_digest(output / f"pin-{name}.png", size) for name in STAGES}
    windows = display_trace.read(output / "display.tsv", size, STAGES, ())
    for name, window in windows.items():
        require(window.residual == 0, f"{name}: {window.residual} stale pixels after refresh")
    for first, last in (("reader", "return"), ("folded", "again"), ("second", "compact")):
        require(frames[first] == frames[last] and windows[first].crc == windows[last].crc,
                f"Image changed between {first} and {last}")
    require(not windows["again"].frames, "Second clear repainted an already empty panel")
    for before, after in zip(STAGES, STAGES[1:]):
        if after != "again":
            require(frames[before] != frames[after], f"No visible transition to {after}")
    require(frames["stock"] != frames["ordinary"], "Enabling Pin did not change ordinary Dictionary")
    result = display_trace.summary(windows)
    result["hold_updates_touching_panel"] = sum(
        update.rect[1] + update.rect[3] > panel_top
        for frame in windows["hold"].frames for update in frame.updates
    )
    require(not result["hold_updates_touching_panel"], "Hold repainted an unchanged panel")
    for frame in windows["second"].frames:
        for update in frame.updates:
            require(update.rect[1] >= panel_top, f"Changing a word repainted the book: {update.rect}")
    return result


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--worktree", action="store_true")
    source.add_argument("--ref", default="HEAD")
    parser.add_argument("--appimage", type=Path)
    parser.add_argument("--distribution-zip", type=Path)
    parser.add_argument("--avoid-flashing-ui", action="store_true")
    parser.add_argument("--profile", required=True, choices=ui_test.PROFILES)
    parser.add_argument("--menu", choices=("four-actions", "defaults"), default="four-actions")
    parser.add_argument("--output", required=True, type=Path)
    parser.add_argument("--timeout", type=int, default=180)
    parser.add_argument("--verify-only", action="store_true", help="recheck existing output without launching KOReader")
    args = parser.parse_args()
    if not args.verify_only and not args.appimage:
        parser.error("--appimage is required for a native run")
    try:
        if not args.verify_only:
            run(args)
        result = verify(args.output, args.profile)
    except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
        parser.exit(1, f"Pinned layouts failed: {error}\n")
    print(f"Pinned layouts passed ({args.profile}): {json.dumps(result, sort_keys=True)}")


if __name__ == "__main__":
    main()
