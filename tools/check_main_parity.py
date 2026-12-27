#!/usr/bin/env python3
"""Compare the complete Vocabulary capture from two checked KindleHF archives."""

import argparse
import csv
import hashlib
import json
from pathlib import Path
import re

import ui_test


TABLES = {
    "capture-geometry.tsv": "screen x y w h",
    "card-headers.tsv": (
        "screen dpi header_h target_w target_h edge_x edge_y arrow_gap close_gap schedule body_h "
        "baseline_delta space_above_edit previous_to_count count_to_next next_to_close menu_to_title"
    ),
    "capture-refresh.tsv": "stage mode x y w h",
}
# The legacy single-card path also prints KINDLE_UI_TEST_OK, but stops early.
REQUIRED_FRAMES = {
    "header-last-of-twelve.png", "header-long-selection.png", "header-long-word-and-definition.png",
    "header-long-word-scrolled.png", "header-mirrored-large-font.png", "highlight-ai.png",
    "highlight-edge-bottom-left.png", "highlight-edge-bottom-right.png", "highlight-edge-left.png",
    "highlight-edge-right.png", "highlight-edge-split.png", "highlight-edge-tall-left.png",
    "highlight-edge-top-left.png", "highlight-edge-top-right.png", "highlight-long-ai.png",
    "highlight-long.png", "highlight-reader-after.png", "highlight-reader-before.png",
    "highlight.png", "march-nested-selection-card.png", "rollback-INSERT.png",
    "rollback-UPDATE.png", "run-compare-one.png", "run-compare-two.png",
    "run-dictionary.png", "run-next-card.png", "run-opened-card.png",
    "run-review-first.png", "run-review-front.png", "run-review-second.png",
    "run-saved-count.png", "run-single-card.png", "run-word-list-card.png",
    "run-words.png", "saved-highlight-ai.png", "saved-highlight.png",
    "went-comparison-paragraph-break.png", "went-dict-ai-card.png", "went-dict-ai-long-card.png",
    "went-dict-ai-to-dictionary-card.png", "went-dict-ai-to-translate.png", "went-dictionary.png",
    "went-go-card.png", "went-go-dictionary.png", "went-long-after-short.png",
    "went-long-card-end.png", "went-long-card-start.png", "went-long-definition-choice.png",
    "went-long-definition-preview.png", "went-long-saved-short-new.png", "went-short-after-long.png",
    "went-two-card-preview.png", "went-two-long-definitions-end.png", "went-two-long-definitions.png",
    "went-word-list-card.png",
}
CARD_SCREENS = [
    "went-go-card", "went-two-card-preview", "went-long-card-start",
    "went-dict-ai-card", "went-dict-ai-long-card", "march-nested-selection-card",
    "run-single-card", "run-compare-one", "run-compare-two",
    "run-opened-card", "run-next-card", "header-long-word-and-definition",
    "header-last-of-twelve", "header-long-selection", "run-word-list-card",
    "went-word-list-card",
]


def table(path):
    with path.open(encoding="utf-8", newline="") as stream:
        reader = csv.reader(stream, delimiter="\t", quoting=csv.QUOTE_NONE)
        fields = TABLES[path.name].split()
        if next(reader, None) != fields:
            raise ValueError(f"{path}: wrong columns")
        rows = list(reader)
    if not rows or any(len(row) != len(fields) or not row[0] for row in rows):
        raise ValueError(f"{path}: empty or malformed measurements")
    return rows


def require_complete(frames, measurements):
    # Both sides run the same probe. A shortened probe must fail even when the sides agree.
    missing = REQUIRED_FRAMES - frames.keys()
    if missing or frames.keys() != REQUIRED_FRAMES:
        raise ValueError(f"Incomplete capture: missing {sorted(missing)}, extra {sorted(frames.keys() - REQUIRED_FRAMES)}")
    for name, count in (("capture-geometry.tsv", 16), ("card-headers.tsv", 16), ("capture-refresh.tsv", 22)):
        if len(measurements[name]) != count:
            raise ValueError(f"{name}: expected {count} observations, got {len(measurements[name])}")


def capture(directory, profile, ref, archive):
    stamp = json.loads((directory / "profile.json").read_text())
    width, height, dpi = ui_test.PROFILES[profile]
    expected = {
        "source": ref, "distribution_sha256": ui_test.checked_distribution(archive),
        "profile": profile, "width": width, "height": height, "dpi": dpi,
        "vocabulary": "capture", "cycles": 1,
    }
    for key, value in expected.items():
        if stamp.get(key) != value:
            raise ValueError(f"{directory}: wrong {key}, expected {value}")
    if not re.fullmatch(r"[a-f0-9]{40}", ref) or not re.fullmatch(r"[a-f0-9]{64}", stamp["appimage_sha256"]):
        raise ValueError(f"{directory}: missing commit or AppImage identity")
    if (directory / "run.log").read_text(errors="replace").splitlines().count("KINDLE_UI_TEST_OK") != 1:
        raise ValueError(f"{directory}: incomplete capture")

    from PIL import Image

    frames = {}
    for path in sorted(directory.rglob("*.png")):
        with Image.open(path, formats=["PNG"]) as image:
            if image.size != (width, height):
                raise ValueError(f"{path}: wrong frame size {image.size}")
            frames[path.relative_to(directory).as_posix()] = hashlib.sha256(image.convert("RGBA").tobytes()).hexdigest()
    measurements = {name: table(directory / name) for name in TABLES}
    require_complete(frames, measurements)
    screens = [row[0] for row in measurements["capture-geometry.tsv"]]
    if screens != CARD_SCREENS or screens != [row[0] for row in measurements["card-headers.tsv"]]:
        raise ValueError(f"{directory}: card and header observations differ")
    return stamp, frames, measurements


def compare(args):
    before, base_frames, base_tables = capture(args.pair / "base", args.profile, args.base, args.base_zip)
    after, frames, tables = capture(args.pair / "candidate", args.profile, args.candidate, args.candidate_zip)
    differences = []
    for field in sorted((before.keys() | after.keys()) - {"source", "distribution_sha256"}):
        if before.get(field) != after.get(field):
            differences.append(f"profile.json: {field}")
    for name in sorted(base_frames.keys() | frames.keys()):
        if base_frames.get(name) != frames.get(name):
            differences.append(name)
    for name, rows in tables.items():
        original = base_tables[name]
        if original != rows:
            index = next((i for i, (a, b) in enumerate(zip(original, rows)) if a != b), min(len(original), len(rows)))
            differences.append(f"{name}:{index + 2} {original[index:index+1]} -> {rows[index:index+1]}")
    report = {
        "base": before, "candidate": after, "base_rgba_sha256": base_frames, "candidate_rgba_sha256": frames,
        "measurements": {name: len(rows) for name, rows in tables.items()}, "differences": differences,
    }
    (args.pair / "comparison.json").write_text(json.dumps(report, indent=2) + "\n")
    if differences:
        raise ValueError("Vocabulary capture differs: " + ", ".join(differences))
    print(f"{args.profile}: {len(frames)} matching frames, geometry, card headers and ordered refreshes")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pair", type=Path)
    parser.add_argument("--profile", required=True, choices=ui_test.PROFILES)
    for side in ("base", "candidate"):
        parser.add_argument(f"--{side}", required=True)
        parser.add_argument(f"--{side}-zip", required=True, type=Path)
    args = parser.parse_args()
    try:
        compare(args)
    except (OSError, ValueError, KeyError, csv.Error) as error:
        parser.exit(1, f"Main parity check failed: {error}\n")


if __name__ == "__main__":
    main()
