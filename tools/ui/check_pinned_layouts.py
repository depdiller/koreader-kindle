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
    "reader", "stock", "windows", "disabled", "only", "layout", "add", "moved", "settings", "detail", "preview",
    "ordinary", "pinned", "hold", "second",
    "expanded", "scrolled", "compact", "tapped", "again", "blank", "raised", "reopen", "translated",
    "phrase", "missing", "unpin", "repin", "rapid", "turned", "return",
)
PDF_STAGES = ("pdf-reader", "pdf", "other", "pdf-return")
DICTIONARIES = (
    ("coast", "Coastal terms", "m", [
        (b"Anchorage", b"A sheltered place for ships."), (b"begins", b"Sets out from port."),
    ]),
    ("verbs", "English verbs", "h", [
        (b"begins", b"<p>Starts an activity.</p>"),
        (b"starts", b"<p>Begins a process or activity.</p>"
         + b"".join(b"<p>Example %d. A new voyage starts at dawn.</p>" % i for i in range(1, 25))),
    ]),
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
        pdf = root / "selection.pdf"
        ui_test.write_selection_pdf(pdf)
        write_dictionaries(root, DICTIONARIES)
        env = os.environ.copy()
        require("KINDLE_ACCEPT_GROUP" not in env, "Run this scenario separately from acceptance groups")
        # highlight.lua takes a post-cycle script through this existing hook.
        env.update(
            KINDLE_VOCABULARY_SCENARIO=str(ui_test.ASSETS / "pinned-layouts.lua"),
            KINDLE_SELECTION_EPUB=str(epub),
            KINDLE_SELECTION_PDF=str(pdf),
            STARDICT_DATA_DIR=str(root / "data/dict"),
        )
        subprocess.run(command, env=env, check=True)


def geometry(events: dict, width: int, height: int, dpi: int) -> int:
    panels = {name: tuple(map(int, data)) for name, *data in events["panel"]}
    require(tuple(row[0] for row in events["panel"]) == (
        "pinned", "hold", "second", "expanded", "scrolled", "compact", "tapped", "again", "blank", "raised", "reopen", "repin", "rapid",
    ), "Missing or duplicate panel measurements")
    minimum = math.ceil(9.6 * dpi / 25.4)
    compact = panels["pinned"][1]
    require(minimum < compact < height / 2, "Compact panel occupies too much of the page")
    for name, (y, h, viewport, page) in panels.items():
        require(y == (0 if name == "raised" else height - h), f"Bad alignment at {name}")
        require(page == panels["pinned"][3] and viewport == height, f"Book moved at {name}")
        if name in ("expanded", "scrolled"):
            require(compact < h < height, "Expand did not increase article height")
        elif name != "raised":
            require(h == compact, f"Unstable compact height at {name}")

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
    expected = [("Anchorage",), ("Anchorage",), ("starts",), ("Anchorage",)]
    expected += [("Anchorage",), ("the",), ("Anchorage",)]
    expected += [("starts",), ("the",), ("Anchorage",), ("starts",)]
    require(events.get("lookup") == expected, "Unexpected StarDict lookup sequence")
    require(events.get("settings") == [("off",), ("draft",), ("applied",)],
            "Missing settings transition")
    labels = [fields[0] for fields in events["target"]]
    for label in ("Show pin button", "Apply", "Pin", "Expand", "Shrink", "Close pinned"):
        require(labels.count(label) == 1, f"Missing or repeated tap on {label}")
    selected = [(kind, label) for kind, label, *_ in events["input"] if kind.startswith("hold")]
    expected_gestures = [(kind, word) for word, in expected[:3] for kind in ("hold", "hold_release")]
    expected_gestures += [("hold", "starts"), ("hold_release", "starts")]
    expected_gestures += [("hold", "Anchorage"), ("hold_pan", "starts"), ("hold_release", "starts")]
    expected_gestures += [("hold", "Anchorage"), ("hold_release", "Anchorage")]
    require(selected == expected_gestures, "Missing hold or release")
    for kind, label, x, y in events["input"]:
        require(kind in ("hold", "hold_pan", "hold_release", "tap", "swipe")
                and 0 <= int(x) < width and 0 <= int(y) < height, f"Bad input at {label}")

    panel_top = geometry(events, width, height, dpi)
    frames = {name: png_digest(output / f"pin-{name}.png", size) for name in STAGES + PDF_STAGES}
    windows = display_trace.read(output / "display.tsv", size, STAGES, ())
    pdf = display_trace.read(output / "pdf/display.tsv", size, PDF_STAGES, ())
    windows.update({name: pdf[name] for name in PDF_STAGES})
    require(frames["pdf-reader"] == frames["pdf-return"], "PDF changed on closing the panel")
    require(frames["pdf"] != frames["other"], "Dictionary swipe did not change the PDF article")
    for name, window in windows.items():
        require(window.residual == 0, f"{name}: {window.residual} stale pixels after refresh")
    for first, last in (("reader", "return"), ("tapped", "again"), ("again", "blank"), ("tapped", "reopen"), ("second", "compact")):
        require(frames[first] == frames[last] and windows[first].crc == windows[last].crc,
                f"Image changed between {first} and {last}")
    require(not windows["again"].frames and not windows["blank"].frames, "Idle tap caused a repaint")
    for before, after in zip(STAGES, STAGES[1:]):
        if after not in ("again", "blank"):
            require(frames[before] != frames[after], f"No visible transition to {after}")
    require(frames["stock"] != frames["ordinary"], "Enabling Pin did not change ordinary Dictionary")
    result = display_trace.summary(windows)
    for name in ("pinned", "tapped", "second", "expanded", "scrolled", "compact", "rapid", "other"):
        for frame in windows[name].frames:
            require(all(u.mode not in ("flashui", "full") for u in frame.updates), f"Flash during {name}")
    result["hold_updates_touching_panel"] = sum(
        update.rect[1] + update.rect[3] > panel_top
        for frame in windows["hold"].frames for update in frame.updates
    )
    require(not result["hold_updates_touching_panel"], "Hold repainted an unchanged panel")
    for name in ("hold", "tapped"):
        marks = [u for frame in windows[name].frames for u in frame.updates if u.rect[1] < panel_top]
        require(len(marks) == 1, f"{name}: expected one update for adjacent words, got {marks}")
    for frame in windows["second"].frames:
        for update in frame.updates:
            require(update.rect[1] >= panel_top, f"Changing a word repainted the book: {update.rect}")
    for name in ("tapped", "rapid", "pdf-return"):
        for frame in windows[name].frames:
            for update in frame.updates:
                _, y, w, h = update.rect
                require(y >= min(panel_top, height * 0.6) or (w < width / 2 and h < height / 5),
                        f"{name} repainted outside the word and panel: {update.rect}")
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
