"""Row geometry observations for KindleHF regression tests."""

import csv
import hashlib
import math

import ui_test
from ui.observations import action_pixels as geometry


DICTIONARY_SCENES = ("ltr", "direct", "russian", "rtl")
RATINGS = ("review-ratings", "review-ratings-long")


def dictionary_rows(directory, profile):
    width, height, dpi = ui_test.PROFILES[profile]
    path = directory / "dictionary-navigation.tsv"
    scenes = {scene: [] for scene in DICTIONARY_SCENES}
    for line in path.read_text().splitlines():
        scene, *record = line.split("\t")
        scenes[scene].append(tuple(record))
    result, files = {}, [path]
    for scene, records in scenes.items():
        localized = "Добавить это новое слово в Словарь изучения"
        labels = {"russian": localized, "rtl": "\u2066Add to Vocabulary\u2069"}
        if records[:3] != [("advance", "2"), ("return", "1"), ("label", labels.get(scene, "Add to Vocabulary"))]:
            raise ValueError(f"{scene}: wrong article traversal or displayed label")
        kind, count = records[3]
        count = int(count)
        if kind != "rows" or count not in ((1, 2) if scene == "russian" else (1,)):
            raise ValueError(f"{scene}: unexpected number of Dictionary rows")
        prev, nxt = ("prev_dict", "next_dict") if scene != "rtl" else ("next_dict", "prev_dict")
        ai = "koa_dictionary_dictionary" if scene == "direct" else "koa_dictionary_more"
        inner = ["vocabulary", ai] if scene != "rtl" else [ai, "vocabulary"]
        expected = [[prev, *inner, nxt]] if count == 1 else [["vocabulary"], [prev, ai, nxt]]
        declared = [("cell", str(i), name, {prev: "chevron.left", nxt: "chevron.right"}.get(name, "-"))
                    for i, ids in enumerate(expected, 1) for name in ids]
        if records[4:] != declared:
            raise ValueError(f"{scene}: cell order or mirrored arrow glyph changed")
        result[scene] = []
        for i, ids in enumerate(expected, 1):
            stem = directory / f"action-geometry-{scene}-{i}"
            trace = stem.with_suffix(".tsv")
            png = stem.with_name(stem.name + "-clean.png")
            result[scene].append(check_dictionary_row(trace, png, ids, (width, height, dpi)))
            files.extend((trace, png))
        paint = result[scene][-1]["paint"]
        if paint[f"cell/{prev}"][2] != paint[f"cell/{nxt}"][2]:
            raise ValueError(f"{scene}: navigation buttons lost equal widths")
        if count == 2:
            above = result[scene][0]["size"][0]
            below = result[scene][1]["size"][0]
            if above != below or abs(2 * paint[f"cell/{ai}"][0] + paint[f"cell/{ai}"][2] - below) > 1:
                raise ValueError(f"{scene}: long label did not keep the bottom row aligned")
    return result, files


def check_dictionary_row(trace, png, ids, viewport):
    width, height, dpi = viewport
    lines = trace.read_text().splitlines()
    if lines.pop(0) != f"ppi\t{dpi}":
        raise ValueError(f"{trace}: wrong DPI")
    boxes, samples, checks = {}, [], []
    for line in lines:
        variant, kind, *data = line.split("\t")
        if variant == "input":
            samples.append((kind, *data))
        elif variant == "clean" and kind == "checks":
            checks.append(data)
        elif variant == "clean":
            name, *values = data
            if (kind, name) in boxes:
                raise ValueError(f"{trace}: duplicate rectangle")
            boxes[kind, name] = tuple(map(int, values))
        else:
            raise ValueError(f"{trace}: unexpected recording kind")
    screen = (0, 0, width, height)
    if boxes.pop(("viewport", "screen")) != screen or checks != [[""]]:
        raise ValueError(f"{trace}: invalid viewport or paint")
    cells = [boxes["cell", name] for name in ids]
    x, y, _, h = cells[0]
    rx = cells[-1][0] + cells[-1][2]
    frame = geometry.read_pixels(png, (width, height))
    expected = []
    minimum = math.ceil(9.6 * dpi / 25.4)
    for i, (name, cell) in enumerate(zip(ids, cells, strict=True)):
        cx, cy, cw, ch = cell
        chain = [cell, *(boxes[kind, name] for kind in ("slot", "content", "ink"))]
        if (min(cw, ch) < minimum or cy != y or ch != h or not geometry.contained(cell, screen)
                or boxes["hitbox", name] != cell
                or not geometry.contained(chain[1], chain[0]) or not geometry.contained(chain[2], chain[1])
                or not geometry.contained(chain[3], chain[1])
                or not all(geometry.centered(inner, outer) for outer, inner in zip(chain[:2], chain[1:3]))):
            raise ValueError(f"{trace}: clipped or displaced {name}")
        expected_name = "" if name == "prev_dict" else name
        mx, my = cx + cw // 2, cy + ch // 2
        for kind in ("tap", "hold"):
            for sx, sy in ((mx, my), (cx, my), (cx + cw - 1, my), (mx, cy), (mx, cy + ch - 1)):
                expected.append((kind, str(sx), str(sy), expected_name, expected_name))
        if i + 1 == len(ids):
            continue
        divider = cx + cw
        span = cells[i + 1][0] - divider
        key = name + "/" + ids[i + 1]
        if (span < 1 or boxes["divider-painted", key] != (divider, y, span, h)
                or boxes["divider-expected", key] != (divider, y, span, h)
                or frame.crop((divider, y, divider + span, y + h)).getextrema() != (170, 170)):
            raise ValueError(f"{trace}: divider pixels or extents differ for {key}")
        expected.append(("tap", str(divider), str(my), expected_name, expected_name))
        if span > 1:
            expected.append(("tap", str(divider + 1), str(my), "", ""))
    if samples != expected:
        raise ValueError(f"{trace}: wrong event at an action edge")
    return {
        "size": [rx - x, h],
        "paint": {"/".join(key): [bx - x, by - y, bw, bh] for key, (bx, by, bw, bh) in sorted(boxes.items())},
        "pixels": hashlib.sha256(frame.crop((x, y, rx, y + h)).tobytes()).hexdigest(),
        "events": len(samples),
    }


def review_rows(directory, profile):
    files, result = [], {}
    for scene in RATINGS:
        result[scene] = geometry.read_scene(directory, scene, profile, "divider-and-content")
        stem = f"action-geometry-{scene}"
        files.extend((directory / (stem + ".tsv"), directory / (stem + "-clean.png")))
    return result, files


def quick_rows(directory, profile):
    width, height, dpi = ui_test.PROFILES[profile]
    trace = directory / "chat-geometry.tsv"
    files = [trace]
    state = {}
    with trace.open(newline="") as stream:
        metrics = list(csv.DictReader(stream, delimiter="\t"))
    for name in ("quick-settings", "quick-actions"):
        rows = [item for item in metrics if item["id"].startswith(name + "-")
                and item["id"] not in (name + "-gear", name + "-provider")]
        buttons = [(item["id"], tuple(int(item[key]) for key in ("x", "y", "w", "h"))) for item in rows]
        if len(buttons) < 4 or any(box[3] < math.ceil(8.5 * dpi / 25.4)
                                  or not geometry.contained(box, (0, 0, width, height)) for _, box in buttons):
            raise ValueError(f"{name}: fewer than four valid on-screen actions")
        by_y = {}
        for label, box in buttons:
            by_y.setdefault(box[1], []).append((label, box))
        if not any(len(pair) == 2 for pair in by_y.values()):
            raise ValueError(f"{name}: no paired visible row")
        path = directory / (name + ".png")
        frame = geometry.read_pixels(path, (width, height))
        hashes = []
        for pair in by_y.values():
            if len(pair) > 2:
                raise ValueError(f"{name}: more than two commands in a row")
            for label, box in pair:
                hashes.append([label, *box, hashlib.sha256(frame.crop(geometry.box_pil(box)).tobytes()).hexdigest()])
            if len(pair) == 2:
                _, (x, y, w, h) = pair[0]
                _, (rx, ry, _, rh) = pair[1]
                band = frame.crop((x + w, y, rx, y + h))
                if rx <= x + w or (y, h) != (ry, rh) or band.getextrema() != (170, 170):
                    raise ValueError(f"{name}: invalid paired row geometry")
                hashes.append(["divider", rx - x - w, h, hashlib.sha256(band.tobytes()).hexdigest()])
        state[name] = hashes
        files.append(path)
    return state, files
