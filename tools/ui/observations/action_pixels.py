"""Action pixels observations for KindleHF regression tests."""

import hashlib
import math
from PIL import Image, ImageChops

from ui_test import PROFILES


SCENES = {
    "dictionary-single": ("vocabulary", "koa_dictionary_dictionary"),
    "dictionary-saved": ("vocabulary", "koa_dictionary_dictionary"),
    "review-ratings": ("again", "remembered"),
    "review-ratings-long": ("again", "remembered"),
}
PROBES = {"dictionary-single": "vocabulary", "review-ratings": "remembered"}
DIVIDERS = ("full", "hidden-with-gap", "no-gap")


def box_pil(box):
    x, y, width, height = box
    return x, y, x + width, y + height


def contained(inner, outer):
    left, top, right, bottom = box_pil(inner)
    x, y, edge, foot = box_pil(outer)
    return x <= left < right <= edge and y <= top < bottom <= foot


def centered(inner, outer):
    return all(abs(2 * inner[axis] + inner[axis + 2] - 2 * outer[axis] - outer[axis + 2]) <= 1
               for axis in (0, 1))


def read_pixels(path, size):
    with Image.open(path) as image:
        if image.format != "PNG" or image.mode != "L" or image.size != size:
            raise ValueError(f"{path}: expected an 8-bit grayscale PNG of size {size}")
        return image.copy()


def check_input(samples, cells, minimum, probe):
    expected = []
    for index, (name, box) in enumerate(cells):
        x, y, w, h = box
        if min(w, h) < minimum:
            raise ValueError(f"Undersized action target: {name}")
        cx, cy = x + w // 2, y + h // 2
        for kind in ("tap", "hold"):
            for sx, sy in ((cx, cy), (x, cy), (x + w - 1, cy), (cx, y), (cx, y + h - 1)):
                expected.append(("input", kind, str(sx), str(sy), name, name))
        if index + 1 < len(cells):
            expected.append(("input", "tap", str(x + w), str(cy), name, name))
            if cells[index + 1][1][0] > x + w + 1:
                expected.append(("input", "tap", str(x + w + 1), str(cy), "", ""))
    if probe:
        (name, (x, y, w, h)), (neighbor, _) = cells[:2]
        boundary, center = str(x + w), str(y + h // 2)
        expected += [
            ("input-shift", "tap", boundary, center, name, neighbor),
            ("input-restored", "tap", boundary, center, name, name),
            ("input-disabled", "tap", str(x + w - 1), center, "", ""),
            ("input-disabled", "hold", str(x + w - 1), center, "", ""),
        ]
    if samples != expected:
        raise ValueError("A gesture was missing or reached a different action")


def read_scene(directory, scene, profile, case):
    stem = f"action-geometry-{scene}"
    lines = (directory / f"{stem}.tsv").read_text().splitlines()
    width, height, dpi = PROFILES[profile]
    if lines.pop(0) != f"ppi\t{dpi}":
        raise ValueError(f"{scene}: wrong test DPI")
    geometries, failures, samples = {}, {}, []
    for line in lines:
        variant, kind, *fields = line.split("\t")
        if variant.startswith("input"):
            samples.append((variant, kind, *fields))
        elif kind == "checks":
            failures[variant] = fields
        else:
            name, *values = fields
            geometries.setdefault(variant, {})[kind, name] = tuple(map(int, values))

    clean = geometries["clean"]
    ids = SCENES[scene]
    cells = [(name, clean["cell", name]) for name in ids]
    probe = PROBES.get(scene)
    left, right = ids
    divider_key = ("divider-painted", f"{left}/{right}")
    x, y, w, h = cells[0][1]
    rx, ry, rw, rh = cells[1][1]
    if (ry, rh) != (y, h) or rx <= x + w:
        raise ValueError(f"{scene}: buttons do not bound a divider")
    if failures.get("clean") != [""] or clean["viewport", "screen"] != (0, 0, width, height):
        raise ValueError(f"{scene}: invalid clean paint")
    for name, cell in cells:
        slot, content, ink = [clean[kind, name] for kind in ("slot", "content", "ink")]
        if (clean["hitbox", name] != cell or not centered(slot, cell) or not centered(content, slot)
                or not contained(cell, (0, 0, width, height)) or not contained(slot, cell)
                or not contained(content, slot) or not contained(ink, slot)):
            raise ValueError(f"{scene}: {name} has a clipped or displaced slot, content or hitbox")

    row_bounds = (x, y, rx + rw, y + h)
    frame = read_pixels(directory / f"{stem}-clean.png", (width, height))
    lx, ly, lw, lh = clean[divider_key]
    if (lx, lw) != (x + w, rx - x - w) or ly - y != y + h - ly - lh or lh <= 0:
        raise ValueError(f"{scene}: invalid divider inset or horizontal extent")
    if (ly == y) != scene.startswith("dictionary"):
        raise ValueError(f"{scene}: divider policy changed")
    band = frame.crop((lx, y, lx + lw, y + h))
    reference = Image.new("L", band.size, 255)
    reference.paste(170, (0, ly - y, lw, ly + lh - y))
    if band.tobytes() != reference.tobytes():
        raise ValueError(f"{scene}: divider pixels differ in tone, height or continuity")
    check_input(samples, cells, math.ceil(9.6 * dpi / 25.4), probe)

    if probe and case == "oracle-sensitivity":
        revisions = {"text-shift": ("content", probe), "line-shorten": divider_key}
        for variant, changed in revisions.items():
            altered = geometries[variant]
            bx, by, bw, bh = clean[changed]
            expected_box = (bx + 2, by, bw, bh) if variant == "text-shift" else (bx, by, bw, bh - 2)
            if altered[changed] != expected_box or not contained(expected_box, (x, y, rx + rw - x, h)):
                raise ValueError(f"{scene}: {variant} did not reach the intended paint geometry")
            allowed = {changed, ("ink", probe)} if variant == "text-shift" else {changed}
            if altered.keys() != clean.keys() or any(altered[key] != clean[key] for key in clean.keys() - allowed):
                raise ValueError(f"{scene}: {variant} changed unrelated geometry")
            changed_frame = read_pixels(directory / f"{stem}-{variant}.png", (width, height))
            diff = ImageChops.difference(frame, changed_frame).getbbox()
            if variant == "text-shift":
                slot = clean["slot", probe]
                trace = f"trace-content:{probe},png-content:{probe}"
                pixel_matches = diff and contained((diff[0], diff[1], diff[2] - diff[0], diff[3] - diff[1]), slot)
            else:
                trace = f"trace-divider:{left}/{right},png-divider:{left}/{right}"
                pixel_matches = diff == (lx, ly + lh - 2, lx + lw, ly + lh)
            if not pixel_matches or failures[variant] != [trace]:
                raise ValueError(f"{scene}: {variant} did not alter only the intended pixels")
        restored = read_pixels(directory / f"{stem}-restored.png", (width, height))
        if geometries["restored"] != clean or restored.tobytes() != frame.tobytes() or failures["restored"] != [""]:
            raise ValueError(f"{scene}: paint did not recover after the mutation")

    ox, oy = (x, y) if scene == "dictionary-single" else (0, 0)
    return {
        "paint": {"/".join(key): [bx - ox, by - oy, bw, bh] for key, (bx, by, bw, bh) in sorted(clean.items())
                  if key[0] != "viewport"},
        "row_pixels_sha256": hashlib.sha256(frame.crop(row_bounds).tobytes()).hexdigest(),
        "input_samples": len(samples),
    }


def native_dividers(directory, size):
    lines = (directory / "native-dividers.tsv").read_text().splitlines()
    measured = {}
    for variant, left, right in zip(DIVIDERS, lines[::2], lines[1::2], strict=True):
        expected = [(variant, "left"), (variant, "right")]
        fields = [line.split("\t") for line in (left, right)]
        if [tuple(row[:2]) for row in fields] != expected:
            raise ValueError(f"{variant}: missing native divider controls")
        lhs, rhs = [tuple(map(int, row[2:])) for row in fields]
        x, y, w, h = lhs
        rx, ry, _, rh = rhs
        gap = rx - x - w
        if ((ry, rh) != (y, h) or (gap == 0) != (variant == "no-gap") or gap < 0
                or not all(contained(box, (0, 0, *size)) for box in (lhs, rhs))):
            raise ValueError(f"{variant}: wrong divider gap")
        frame = read_pixels(directory / f"native-divider-{variant}.png", size)
        if gap:
            band = frame.crop((x + w, y, rx, y + h))
            tone = 170 if variant == "full" else 255
            if band.getextrema() != (tone, tone):
                raise ValueError(f"{variant}: unexpected pixels in the divider gap")
        measured[variant] = [gap, hashlib.sha256(frame.tobytes()).hexdigest()]
    if measured["full"][0] != measured["hidden-with-gap"][0]:
        raise ValueError("Hiding the divider changed column allocation")
    return measured
