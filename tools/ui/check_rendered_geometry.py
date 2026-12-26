#!/usr/bin/env python3
"""Measure controls and backing-frame restoration on checked archives."""

import argparse
import hashlib
import json
import math
from pathlib import Path
import sys

from PIL import Image, ImageChops

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ui_test import APPIMAGE_SHA256, PROFILES
from ui import check_stock_controls
from ui.check_pencil_repair import describe


ORACLE = "rendered-action-geometry-v1"
SCENES = {
    "dictionary-single": ("vocabulary", "koa_dictionary_dictionary"),
    "dictionary-saved": ("vocabulary", "koa_dictionary_dictionary"),
    "review-ratings": ("again", "remembered"),
    "review-ratings-long": ("again", "remembered"),
}
PROBES = {"dictionary-single": "vocabulary", "review-ratings": "remembered"}
VOCABULARY = ("tools/ui_test.py", "tools/ui/vocabulary.lua", "tools/ui/action-geometry.lua")
CONTROLS = ("tools/ui_test.py", "tools/ui/menu-design.lua", "tools/ui/stock-controls.lua")
NORMALIZATION = ["dictionary-single:row-origin"]
DIVIDERS = ("full", "hidden-with-gap", "no-gap")
NATIVE_FILES = (
    "native-controls.png", "native-controls.tsv", "native-controls-input.tsv", "native-dividers.tsv",
    "native-divider-full.png", "native-divider-hidden-with-gap.png", "native-divider-no-gap.png",
    "native-wikipedia-input.tsv", "native-wikipedia-intro.tsv", "native-wikipedia-intro.png",
    "native-wikipedia-full.tsv", "native-wikipedia-full.png", *check_stock_controls.CAPTION_FILES,
)
STOCK_ONLY = ("native-controls-shift.png", "native-controls-shift.tsv", "native-controls-shift-input.tsv")
BACKDROP_STATES = ("before", "overlay", "after")
BACKDROP_FILES = tuple(f"vocabulary-backdrop-{state}.png" for state in BACKDROP_STATES) + (
    "vocabulary-backdrop-refresh.tsv",
)
REVIEW_SHOTS = ("review-long-excerpt", "review-excerpt-end", "review-back", "review-scroll", "no-due")
SEARCH_SHOTS = ("long-search", "search-editor", "no-matches", "book-filter", "filter-empty")
REVIEW_REFRESH = "vocabulary-review-excerpt-refresh.tsv"


def fixture_files(case):
    if case == "stock-control":
        return CONTROLS
    if case == "vocabulary-review-prompt":
        return VOCABULARY + ("tools/ui/quote-scroll.lua",)
    return VOCABULARY + CONTROLS[1:] if case == "divider-and-content" else VOCABULARY


def normalization(case):
    return [] if case == "stock-control" or case in VOCABULARY_CASES else NORMALIZATION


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


def read_backdrop(directory, size):
    region = (0, 0, 8, 8)
    before, overlay, after = (read_pixels(directory / file, size) for file in BACKDROP_FILES[:-1])
    bbox = box_pil(region)
    if ImageChops.difference(before, overlay).getbbox() != bbox:
        raise ValueError(f"{directory}: the overlay did not cover exactly the probe bounds")
    tone = 0 if before.getpixel(bbox[:2]) > 127 else 255
    if overlay.crop(bbox).getextrema() != (tone, tone):
        raise ValueError(f"{directory}: the probe did not paint the expected contrasting tone")
    if ImageChops.difference(before, after).getbbox() is not None:
        raise ValueError(f"{directory}: the frame did not recover after the overlay closed")
    refresh = (directory / BACKDROP_FILES[-1]).read_text(encoding="utf-8").splitlines()
    if refresh != ["mode\tx\ty\tw\th", "ui\t" + "\t".join(map(str, region))]:
        raise ValueError(f"{directory}: closing the overlay did not request exactly one regional UI update")
    return {
        "probe_bounds": list(region),
        "region_pixels_sha256": {state: hashlib.sha256(frame.crop(bbox).tobytes()).hexdigest()
                                 for state, frame in zip(BACKDROP_STATES, (before, overlay, after), strict=True)},
        "closing_refresh": [{"mode": "ui", "bounds": list(region)}],
        "frame_restored": True,
    }


def difference_bounds(frames, first, second):
    bbox = ImageChops.difference(frames[first], frames[second]).getbbox()
    if bbox is None:
        raise ValueError(f"{first} → {second}: no changed pixels")
    x, y, right, bottom = bbox
    return (x, y, right - x, bottom - y)


def frame_digests(frames):
    return {name: hashlib.sha256(frame.tobytes()).hexdigest() for name, frame in frames.items()}


def require_faults(directory, expected):
    lines = (directory / "run.log").read_text(encoding="utf-8").splitlines()
    counts = {marker: sum(marker in line for line in lines) for marker in expected}
    if counts != expected:
        raise ValueError(f"{directory}: wrong runtime fault counts: {counts}")
    return counts


def read_review_prompt(directory, size):
    frames = {name: read_pixels(directory / f"vocabulary-{name}.png", size) for name in REVIEW_SHOTS}
    lines = (directory / REVIEW_REFRESH).read_text(encoding="utf-8").splitlines()
    if len(lines) != 2 or lines[0] != "mode\tx\ty\tw\th":
        raise ValueError(f"{directory}: expected one Review excerpt update")
    mode, *values = lines[1].split("\t")
    bounds = tuple(map(int, values))
    if len(bounds) != 4 or mode not in ("ui", "partial") or not contained(bounds, (0, 0, *size)):
        raise ValueError(f"{directory}: invalid Review excerpt refresh")
    excerpt = difference_bounds(frames, "review-long-excerpt", "review-excerpt-end")
    if not contained(excerpt, bounds):
        raise ValueError(f"{directory}: reaching the end of the excerpt changed unrelated pixels")
    return {
        "read_faults": require_faults(directory, {"injected read failure for current Review card": 1}),
        "excerpt_update": {"mode": mode, "bounds": list(bounds)},
        "excerpt_change": list(excerpt),
        "answer_change": list(difference_bounds(frames, "review-long-excerpt", "review-back")),
        "answer_scroll_change": list(difference_bounds(frames, "review-back", "review-scroll")),
        "empty_due_change": list(difference_bounds(frames, "review-back", "no-due")),
        "frames": frame_digests(frames),
    }


def read_search_and_filter(directory, size):
    frames = {name: read_pixels(directory / f"vocabulary-{name}.png", size) for name in SEARCH_SHOTS}
    no_matches = difference_bounds(frames, "long-search", "no-matches")
    x, _, width, height = no_matches
    if x <= 0 or x + width >= size[0] or height * 2 >= size[1]:
        raise ValueError(f"{directory}: no-match feedback exceeds its compact overlay bounds")
    return {
        "faults": require_faults(directory, {
            "Vocab Words: unable to search": 2,
            "test rejection after the first filter write": 1,
            "UNIQUE constraint failed: title.name": 1,
        }),
        "no_matches_overlay": list(no_matches),
        "editor_change": list(difference_bounds(frames, "long-search", "search-editor")),
        "filter_change": list(difference_bounds(frames, "book-filter", "filter-empty")),
        "frames": frame_digests(frames),
    }


VOCABULARY_CASES = {
    "vocabulary-backdrop": (read_backdrop, BACKDROP_FILES),
    "vocabulary-review-prompt": (read_review_prompt, tuple(f"vocabulary-{name}.png" for name in REVIEW_SHOTS)
                                 + (REVIEW_REFRESH,)),
    "vocabulary-search-and-filter": (read_search_and_filter, tuple(f"vocabulary-{name}.png" for name in SEARCH_SHOTS)),
}
CASES = ("divider-and-content", "input-edges", "stock-control", "oracle-sensitivity", *VOCABULARY_CASES)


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


def archive_metadata(directory, profile, mode):
    data = json.loads((directory / "profile.json").read_bytes())
    width, height, dpi = PROFILES[profile]
    if (data["profile"] != profile or (data["width"], data["height"], data["dpi"]) != (width, height, dpi)
            or data["appimage_sha256"] != APPIMAGE_SHA256[data["core"]][data["arch"]]
            or data.get("menu_design") != mode):
        raise ValueError(f"{directory}: wrong renderer or screen profile")
    if not (directory / "run.log").read_bytes().splitlines().count(b"KINDLE_UI_TEST_OK") == 1:
        raise ValueError(f"{directory}: UI replay did not complete")
    return data


def evidence_files(directory, side, case):
    if case == "stock-control":
        primary = directory / f"{side}-controls/menu-design"
    else:
        primary = directory / side
    items = [primary / "profile.json"]
    if case in VOCABULARY_CASES:
        _, files = VOCABULARY_CASES[case]
        items += [primary / file for file in files]
    elif case != "stock-control":
        for scene in SCENES:
            stem = f"action-geometry-{scene}"
            items += [primary / f"{stem}.tsv", primary / f"{stem}-clean.png"]
            if case == "oracle-sensitivity" and scene in PROBES:
                items += [primary / f"{stem}-{variant}.png" for variant in ("text-shift", "line-shorten", "restored")]
    if case in ("stock-control", "divider-and-content"):
        native = directory / f"{side}-controls/menu-design"
        stock = directory / "stock"
        stock_names = ["profile.json", "run.log", *NATIVE_FILES, *STOCK_ONLY]
        items += [stock / name for name in stock_names]
        items += [native / name for name in NATIVE_FILES]
        if native != primary:
            items += [native / "profile.json", native / "run.log"]
    return primary / "run.log", items


def measure(directory, profile, case):
    result = {"oracle": ORACLE, "profile": profile, "case": case, "revisions": {}, "observations": {}}
    environments = set()
    for side in ("base", "candidate"):
        log, _ = evidence_files(directory, side, case)
        data = archive_metadata(log.parent, profile, "project" if case == "stock-control" else None)
        revision = {key: data[key] for key in ("source", "distribution_sha256")}
        environments.add(tuple(data[key] for key in ("core", "arch", "appimage_sha256")))
        observed = {}
        if case in VOCABULARY_CASES:
            if data.get("vocabulary") != "definition":
                raise ValueError(f"{log.parent}: wrong Vocabulary entry point")
            read_case, _ = VOCABULARY_CASES[case]
            observed[case.removeprefix("vocabulary-")] = read_case(log.parent, PROFILES[profile][:2])
        elif case != "stock-control":
            observed["rows"] = {scene: read_scene(log.parent, scene, profile, case) for scene in SCENES}
        if case in ("stock-control", "divider-and-content"):
            stock = directory / "stock"
            native = directory / f"{side}-controls/menu-design"
            controls = archive_metadata(native, profile, "project")
            if revision != {key: controls[key] for key in revision}:
                raise ValueError("Rows and native controls used different revisions or ZIPs")
            archive_metadata(stock, profile, "stock")
            check_stock_controls.check(stock, native, verbose=False)
            size = PROFILES[profile][:2]
            expected = native_dividers(stock, size)
            if native_dividers(native, size) != expected:
                raise ValueError("Native divider behavior changed with the overlay")
            if case == "stock-control":
                observed["stock_artifacts"] = {name: hashlib.sha256((stock / name).read_bytes()).hexdigest()
                                               for name in (*NATIVE_FILES, *STOCK_ONLY)}
            observed["native_dividers"] = expected
        result["revisions"][side] = revision
        result["observations"][side] = observed
    if len(environments) != 1 or result["observations"]["base"] != result["observations"]["candidate"]:
        raise ValueError(f"{case}: observations differ between the reviewed and candidate archives")
    return result


def build_row(directory, profile, case, root):
    measured = measure(directory, profile, case)
    comparison = directory / f"{case}.json"
    comparison.write_text(json.dumps(measured, indent=2) + "\n", encoding="utf-8")
    sha = hashlib.sha256()
    harness = Path(__file__).resolve().parents[2]
    for path in fixture_files(case):
        sha.update(hashlib.sha256((harness / path).read_bytes()).digest())

    def run(side):
        log, observed = evidence_files(directory, side, case)
        metadata = json.loads((log.parent / "profile.json").read_bytes())
        return {
            "status": "pass",
            "command_or_steps": ("tools/ui_test.py --vocabulary definition" if case in VOCABULARY_CASES
                                 else "tools/ui_test.py vocabulary, menu-design and native control fixtures"),
            "log": describe(log, root), "observables": [describe(path, root) for path in observed],
            "distribution_sha256": metadata["distribution_sha256"], "appimage_sha256": metadata["appimage_sha256"],
            "koreader_version": metadata["core"],
            "environment": f"Linux {metadata['arch']}, SDL {metadata['width']}x{metadata['height']} at {metadata['dpi']} DPI",
        }

    return {
        "contract": "ui.rendered-geometry", "case": case, "profile": profile, "mode": "parity",
        "input": {"fixture_sha256": sha.hexdigest()}, "base": run("base"), "candidate": run("candidate"),
        "comparison": describe(comparison, root), "oracle_version": ORACLE,
        "normalization": normalization(case), "allowed_deltas": [],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("case", choices=CASES)
    parser.add_argument("--profile", required=True, choices=PROFILES)
    parser.add_argument("--evidence-root", type=Path, required=True)
    args = parser.parse_args()
    try:
        row = build_row(args.directory, args.profile, args.case, args.evidence_root.resolve(strict=True))
        print(json.dumps(row, indent=2))
    except (OSError, KeyError, ValueError) as error:
        parser.exit(1, f"Rendered geometry check failed: {error}\n")


if __name__ == "__main__":
    main()
