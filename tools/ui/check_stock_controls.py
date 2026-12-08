#!/usr/bin/env python3
"""Compare native KOReader controls with and without the KindleHF overlay."""

import argparse
import csv
import json
from pathlib import Path
import struct

from PIL import Image, ImageOps


SNAPSHOT = {"PNG": ".png", "paint geometry": ".tsv", "input": "-input.tsv"}
CAPTION_DIRECTIONS = ("ltr", "rtl")
CAPTION_FILES = tuple(f"native-captions-{direction}{extension}"
                      for direction in CAPTION_DIRECTIONS for extension in SNAPSHOT.values())
CAPTION_BUTTONS = ("start", "direct-wrap", "disabled", "enabled", "wrap", "neighbor")


def snapshot(directory, prefix="native-controls"):
    return {key: (directory / (prefix + extension)).read_bytes() for key, extension in SNAPSHOT.items()}


def differences(base, candidate):
    return {key for key, content in base.items() if candidate[key] != content}


def check_captions(directory, data, size, direction):
    measurements = {}
    for row in data["paint geometry"].decode().splitlines():
        kind, name, *values = row.split("\t")
        key = (kind, name)
        if key in measurements:
            raise ValueError(f"{direction}: repeated measurement for {name} / {kind}")
        measurements[key] = tuple(map(int, values))
    if measurements.keys() != {(kind, name) for name in CAPTION_BUTTONS for kind in ("cell", "paint", "lines")}:
        raise ValueError(f"{direction}: incomplete caption measurements")

    with Image.open(directory / f"native-captions-{direction}.png") as image:
        if image.format != "PNG" or image.mode != "L" or image.size != size:
            raise ValueError(f"{direction}: invalid caption PNG")
        frame = image.copy()
    expected_input = []
    for name in CAPTION_BUTTONS:
        x, y, w, h = measurements["cell", name]
        px, py, pw, ph = measurements["paint", name]
        if (min(w, h, pw, ph) <= 0 or not (0 <= x <= px < px + pw <= x + w <= size[0])
                or not (0 <= y <= py < py + ph <= y + h <= size[1])
                or abs(2 * (px - x) + pw - w) > 1 or abs(2 * (py - y) + ph - h) > 1):
            raise ValueError(f"{direction}: {name} caption is clipped or off-center")
        total, visible, line_height = measurements["lines", name]
        expected_lines = 2 if name in ("direct-wrap", "wrap") else 1
        if total != expected_lines or visible < total or not 0 < line_height <= ph:
            raise ValueError(f"{direction}: {name} did not paint its full {expected_lines}-line caption")
        ink = ImageOps.invert(frame.crop((px, py, px + pw, py + ph)))
        for line in range(total):
            band = ink.crop((0, line * line_height, pw, min((line + 1) * line_height, ph)))
            bounds = band.getbbox()
            if not bounds or abs(bounds[0] + bounds[2] - pw) > max(4, line_height // 2):
                raise ValueError(f"{direction}: {name} line {line + 1} has missing or displaced ink")

        cx, cy = x + w // 2, y + h // 2
        for kind in ("tap", "hold"):
            target = "" if name == "disabled" else f"{kind}:{name}"
            expected_input += [f"{kind}\t{name}\t{sx}\t{sy}\t{target}" for sx, sy in
                               ((cx, cy), (x, cy), (x + w - 1, cy), (cx, y), (cx, y + h - 1))]
    if data["input"].decode().splitlines() != expected_input:
        raise ValueError(f"{direction}: caption gestures changed target")

    for first, second in (("disabled", "enabled"), ("wrap", "neighbor")):
        logical_first, logical_second = (measurements["cell", name] for name in (first, second))
        left, right = (logical_first, logical_second) if direction == "ltr" else (logical_second, logical_first)
        gap_x = left[0] + left[2]
        _, y, _, h = logical_first
        if right[0] - gap_x != 3 or frame.crop((gap_x, y, right[0], y + h)).getextrema() != (170, 170):
            raise ValueError(f"{direction}: {first}/{second} has wrong order or divider pixels")


def check_wikipedia(stock, project, width, height):
    transitions = ["open-intro", "full-by-tap", "close-to-intro", "close-to-reader"]
    controls = {
        "intro": ("prev_dict", "highlight", "next_dict", "wikipedia", "search", "close"),
        "full": ("save", "close"),
    }
    for directory, vocabulary in ((stock, "true"), (project, "false")):
        trace = (directory / "native-wikipedia-input.tsv").read_text().splitlines()
        if trace != [f"default-vocabulary\t{vocabulary}", *transitions]:
            raise ValueError(f"Wikipedia input or default Vocabulary action changed: {directory}")

    for state, ids in controls.items():
        name = f"native-wikipedia-{state}"
        geometry = (stock / f"{name}.tsv").read_bytes()
        if (project / f"{name}.tsv").read_bytes() != geometry:
            raise ValueError(f"Wikipedia {state} paint geometry changed with the overlay")
        reader = csv.DictReader(geometry.decode().splitlines(), delimiter="\t")
        boxes = {}
        for row in reader:
            if row["part"] != state or row["id"] in boxes:
                raise ValueError(f"Invalid Wikipedia {state} geometry")
            boxes[row["id"]] = tuple(int(row[key]) for key in ("x", "y", "w", "h"))
        if tuple(boxes) != ("frame", "title", "lookup", "body", *ids):
            raise ValueError(f"Wrong Wikipedia {state} control order")
        frame_x, frame_y, frame_w, frame_h = boxes["frame"]
        if frame_x + frame_w > width or frame_y + frame_h > height or min(frame_x, frame_y) < 0:
            raise ValueError(f"Wikipedia {state} frame exceeds the screen")
        for x, y, w, h in boxes.values():
            if (min(w, h) <= 0 or x < frame_x or y < frame_y
                    or x + w > frame_x + frame_w or y + h > frame_y + frame_h):
                raise ValueError(f"Wikipedia {state} contains an out-of-frame element")
        stock_png = (stock / f"{name}.png").read_bytes()
        if (stock_png[:16] != b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR"
                or len(stock_png) < 33 or struct.unpack(">II", stock_png[16:24]) != (frame_w, frame_h)):
            raise ValueError(f"Invalid Wikipedia {state} screenshot")
        if (project / f"{name}.png").read_bytes() != stock_png:
            raise ValueError(f"Wikipedia {state} pixels changed with the overlay")


def check(stock, project, verbose=True):
    native = json.loads((stock / "profile.json").read_text())
    overlay = json.loads((project / "profile.json").read_text())
    if native["menu_design"] != "stock" or overlay["menu_design"] != "project":
        raise ValueError("Expected stock and project snapshots, in that order")
    for key in ("profile", "width", "height", "dpi", "arch", "core", "appimage_sha256", "legacy_russian_ui"):
        if native[key] != overlay[key]:
            raise ValueError(f"Native controls were captured with different {key}")

    clean = snapshot(stock)
    if diffs := differences(clean, snapshot(project)):
        raise ValueError(f"Native controls changed with the overlay: {', '.join(sorted(diffs))}")

    shifted = snapshot(stock, "native-controls-shift")
    if differences(clean, shifted) != {"PNG", "paint geometry"}:
        raise ValueError("The text-shift probe must change the PNG and paint geometry only")
    expected = clean["paint geometry"].decode().splitlines()
    for index, row in enumerate(expected):
        fields = row.split("\t")
        if fields[:2] == ["paint", "start"]:
            fields[2] = str(int(fields[2]) + 2)
            expected[index] = "\t".join(fields)
            break
    else:
        raise ValueError("The text-shift probe has no start-aligned label")
    if shifted["paint geometry"].decode().splitlines() != expected:
        raise ValueError("The text-shift probe changed the wrong geometry")
    size = native["width"], native["height"]
    for direction in CAPTION_DIRECTIONS:
        prefix = f"native-captions-{direction}"
        caption = snapshot(stock, prefix)
        if diffs := differences(caption, snapshot(project, prefix)):
            raise ValueError(f"{direction}: native captions changed with the overlay: {', '.join(sorted(diffs))}")
        check_captions(stock, caption, size, direction)
    check_wikipedia(stock, project, native["width"], native["height"])
    if verbose:
        print(f"Native buttons and Wikipedia match on {native['profile']}; the text-shift probe changed paint and pixels only")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stock", type=Path)
    parser.add_argument("project", type=Path)
    args = parser.parse_args()
    try:
        check(args.stock, args.project)
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
