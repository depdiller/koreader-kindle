#!/usr/bin/env python3
"""Compare selection menus and page restoration on the two checked archives."""

import argparse
import csv
import hashlib
import json
import math
from pathlib import Path
import struct
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ui_test import APPIMAGE_SHA256, PROFILES
from ui import compare_renders
from ui.check_pencil_repair import describe


CASES = {"actions-and-order": ("defaults",), "refresh-and-clear": ("defaults", "quiet")}
ORACLE = "selection-parity-v1"
FIXTURES = ("tools/ui_test.py", "tools/ui/highlight.lua")
ACTIONS = ("hl.dict", "hl.translate", "hl.lighten", "hl.note", "hl.search", "hl.copy", "hl.ai")
READER_PNG = ("highlight-reader-before.png", "highlight-reader-after.png")
DISPATCH = ("lookupDict", "translate", "saveHighlightFormatted", "addNote",
            "onHighlightSearch", "clipboard", "menu")


def inspect(directory, scenario):
    metadata = json.loads((directory / "profile.json").read_bytes())
    width, height, dpi = PROFILES[metadata["profile"]]
    if ((metadata["width"], metadata["height"], metadata["dpi"]) != (width, height, dpi)
            or metadata["appimage_sha256"] != APPIMAGE_SHA256[metadata["core"]][metadata["arch"]]
            or metadata["avoid_flashing_ui"] != (scenario == "quiet")
            or metadata["menu"] != ("defaults" if scenario == "defaults" else "four-actions")):
        raise ValueError(f"{directory}: wrong selection renderer, profile or settings")

    def read_table(name):
        with (directory / name).open(newline="", encoding="utf-8") as file:
            return list(csv.DictReader(file, delimiter="\t"))

    def box(row):
        x, y, w, h = (int(row[key]) for key in ("x", "y", "w", "h"))
        if min(x, y) < 0 or min(w, h) <= 0 or x + w > width or y + h > height:
            raise ValueError(f"{directory}: out-of-bounds paint or refresh rectangle")
        return x, y, w, h

    buttons = read_table("highlight-buttons.tsv")
    if tuple(row["action"] for row in buttons) != ACTIONS:
        raise ValueError(f"{directory}: unexpected selection toolbar order")
    rectangles = [box(row) for row in buttons]
    minimum = math.ceil(9.6 * dpi / 25.4)
    if any(min(w, h) < minimum for _, _, w, h in rectangles):
        raise ValueError(f"{directory}: toolbar has an undersized target")
    for left, right in zip(rectangles, rectangles[1:]):
        if left[0] + left[2] > right[0] or left[1] != right[1] or left[3] != right[3]:
            raise ValueError(f"{directory}: toolbar cells overlap or are misaligned")

    refresh = read_table("refresh.tsv")
    for row in refresh:
        box(row)
    if scenario == "quiet" and any(row["mode"] in ("flashui", "flashpartial") for row in refresh):
        raise ValueError(f"{directory}: a quiet selection requested a flashing update")

    if scenario == "defaults":
        dispatch = read_table("highlight-dispatch.tsv")
        expected = [{"action": action, "command": command, "payload": "Reader",
                     "parameter": "true" if command == "saveHighlightFormatted" else "nil"}
                    for action, command in zip(ACTIONS, DISPATCH)]
        if dispatch != expected:
            raise ValueError(f"{directory}: the toolbar dispatched different actions or payloads")
    if not {"open", "close", "ai-menu", "direct-close", "saved-highlight-delete"} <= {
            row["phase"] for row in refresh}:
        raise ValueError(f"{directory}: incomplete refresh sequence")

    frames = [(directory / name).read_bytes() for name in (*READER_PNG, "highlight.png")]
    for image in frames:
        if (len(image) < 33 or image[:16] != b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR"
                or struct.unpack(">II", image[16:24]) != (width, height)):
            raise ValueError(f"{directory}: invalid selection frame")
    if frames[0] != frames[1] or frames[0] == frames[2]:
        raise ValueError(f"{directory}: closing the selection did not restore the page")
    return metadata


def measure(directory, case):
    runs = {}
    revisions = {}
    for scenario in CASES[case]:
        inputs = [directory / scenario / side for side in ("base", "candidate")]
        profiles = [inspect(item, scenario) for item in inputs]
        comparison = compare_renders.compare(*inputs)
        recorded = {side: {key: profile[key] for key in ("source", "distribution_sha256")}
                    for side, profile in zip(("base", "candidate"), profiles)}
        if revisions and recorded != revisions:
            raise ValueError("Selection settings were exercised on different revisions or ZIPs")
        revisions = recorded
        runs[scenario] = comparison
    return {"oracle": ORACLE, "profile": runs["defaults"]["profile"], "revisions": revisions, "runs": runs}


def evidence_files(directory, case, side):
    essential = directory / "defaults" / side / "run.log"
    additional = []
    for scenario in CASES[case]:
        run = directory / scenario / side
        _, files = compare_renders.read_run(run, "selection")
        additional.extend([run / "profile.json", *(files[name] for name in sorted(files))])
        if scenario != "defaults":
            additional.append(run / "run.log")
    return essential, additional


def build_row(directory, case, root, harness):
    measured = measure(directory, case)
    comparison = directory / f"{case}.json"
    comparison.write_text(json.dumps(measured, indent=2) + "\n", encoding="utf-8")
    sha = hashlib.sha256()
    for path in FIXTURES:
        sha.update(hashlib.sha256((harness / path).read_bytes()).digest())

    def run(side):
        log, files = evidence_files(directory, case, side)
        profile = json.loads((log.parent / "profile.json").read_bytes())
        return {
            "status": "pass", "command_or_steps": "tools/ui_test.py --distribution-zip … selection fixture",
            "log": describe(log, root), "observables": [describe(path, root) for path in files],
            "distribution_sha256": profile["distribution_sha256"], "appimage_sha256": profile["appimage_sha256"],
            "koreader_version": profile["core"],
            "environment": f"Linux {profile['arch']}, SDL {profile['width']}x{profile['height']} at {profile['dpi']} DPI",
        }

    return {
        "contract": "selection.menus", "case": case, "profile": measured["profile"], "mode": "parity",
        "input": {"fixture_sha256": sha.hexdigest()}, "base": run("base"), "candidate": run("candidate"),
        "comparison": describe(comparison, root), "oracle_version": ORACLE,
        "normalization": ["refresh.tsv:elapsed_ms"], "allowed_deltas": [],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("case", choices=CASES)
    parser.add_argument("--evidence-root", type=Path, required=True)
    args = parser.parse_args()
    try:
        row = build_row(args.directory, args.case, args.evidence_root.resolve(strict=True),
                        Path(__file__).resolve().parents[2])
        print(json.dumps(row, indent=2, ensure_ascii=False))
    except (OSError, KeyError, ValueError) as error:
        parser.exit(1, f"Selection parity failed: {error}\n")


if __name__ == "__main__":
    main()
