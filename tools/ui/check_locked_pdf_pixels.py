#!/usr/bin/env python3
"""Compare locked PDF controls independently of the changing FileManager background."""

import argparse
from collections import Counter
from itertools import groupby
import json
from pathlib import Path
import re

from PIL import Image, ImageChops


def require(condition, message):
    if not condition:
        raise ValueError(message)


def bands(indices):
    for _, group in groupby(enumerate(indices), lambda item: item[1] - item[0]):
        positions = [position for _, position in group]
        yield positions[0], positions[-1] + 1


def divider_bands(image):
    # Button and keyboard separators are continuous gray strokes. Allow for the
    # border and padding at their ends, and exclude black text and white fill.
    width, height = image.size
    pixels = image.tobytes()
    indices = []
    for y in range(height):
        shade, count = Counter(pixels[y * width:(y + 1) * width]).most_common(1)[0]
        if 16 <= shade <= 240 and count >= width * 0.9:
            indices.append(y)
    return list(bands(indices))


def password_geometry(image):
    image = image.convert("L")
    width, height = image.size
    pixels = image.tobytes()
    rows = [pixels[offset:offset + width] for offset in range(0, len(pixels), width)]
    # The stock software keyboard has a black frame spanning the screen width.
    keyboard_frame = [y for y, row in enumerate(rows) if row.count(0) >= width * 0.98]
    require(len(keyboard_frame) >= 2 and keyboard_frame[-1] == height - 1, "Keyboard frame is clipped or absent")
    keyboard_top = keyboard_frame[0]
    keyboard = image.crop((0, keyboard_top, width, height))
    require(len(divider_bands(keyboard)) == 6, "The five keyboard rows do not fit")

    strokes = []
    for y, row in enumerate(rows[:keyboard_top]):
        # The dialog, title rule and password field span most of the centered
        # dialog. The black stroke is distinct from the gray FileManager rows.
        line = max(re.finditer(rb"\x00+", row), key=lambda match: len(match[0]), default=None)
        if line and len(line[0]) > width / 2:
            strokes.append((y, line.start(), line.end()))
    require(bool(strokes), "Password dialog outline is absent")
    outline = list(bands([y for y, _, _ in strokes]))
    require(len(outline) == 5, "Dialog, title or password field border is incomplete")
    top, stroke_end = outline[0]
    bottom = outline[-1][1]
    _, left, right = max(strokes, key=lambda item: item[2] - item[1])
    # 291-locked-pdf-lifecycle.lua sets the dialog width to 80 percent of the
    # short edge. The native frame adds the stroke on both sides.
    stroke = stroke_end - top
    require(0 < left < right < width and abs(left + right - width) <= 1
            and right - left == int(min(width, height) * 0.8) + 2 * stroke
            and 0 < top < bottom < keyboard_top, "Password dialog does not fit above the keyboard")
    buttons_top = outline[-2][1]
    button_area = image.crop((left, buttons_top, right, bottom - stroke))
    button_rows = divider_bands(button_area)
    expected = [2] if width > height else [1, 0]
    require(len(button_rows) == len(expected), "Incorrect number of PDF button rows")
    bottom_edge = button_area.height
    edges = [start for start, _ in button_rows[1:]] + [bottom_edge]
    for (_, start), end, dividers in zip(button_rows, edges, expected, strict=True):
        row = button_area.crop((0, start, button_area.width, end)).transpose(Image.Transpose.TRANSPOSE)
        require(len(divider_bands(row)) == dividers, "Incorrect number of PDF button boundaries")

    return (left, top, right, bottom), keyboard_top


def compare(directory):
    folders = [directory / side / "library" for side in ("base", "candidate")]
    results = {}
    for name in ("pdf-password", "pdf-error", "pdf-full-name"):
        before, after = [Image.open(folder / (name + ".png")).convert("L") for folder in folders]
        require(before.size == after.size, f"{name}: screen dimensions changed")
        if name == "pdf-full-name":
            require(ImageChops.difference(before, after).getbbox() is None, "Full-name screen changed")
            continue
        frame, keyboard_top = password_geometry(before)
        require(password_geometry(after) == (frame, keyboard_top), f"{name}: control geometry changed")
        for box in (frame, (0, keyboard_top, before.width, before.height)):
            require(ImageChops.difference(before.crop(box), after.crop(box)).getbbox() is None,
                    f"{name}: pixels changed in the dialog or keyboard")
        results[name] = {"dialog": frame, "keyboard_top": keyboard_top}
    return results


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path, help="Paired run directory with base/candidate library frames")
    args = parser.parse_args()
    print(json.dumps(compare(args.directory), sort_keys=True))
