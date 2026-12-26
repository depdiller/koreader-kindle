#!/usr/bin/env python3
"""Measure row allocation, navigation, rating dividers and quick panels from exact ZIPs."""

import argparse
from contextlib import redirect_stdout
import csv
import hashlib
import json
import math
from pathlib import Path
import subprocess
import sys
import tempfile
from zipfile import ZipFile


sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test
from ui import check_assistant_integration as assistant
from ui import check_rendered_geometry as geometry
from ui.check_pencil_repair import describe


CONTRACT = "ui.row-layout"
ORACLE = "action-row-layout-v1"
HOST, DICTIONARY, REVIEW, QUICK = CASES = (
    "allocations-and-thresholds", "dictionary-navigation", "review-rating-inset", "assistant-quick-grid",
)
FIXTURES = {
    HOST: ("tools/test-action-layout-compat.lua",),
    DICTIONARY: ("tools/ui_test.py", "tools/ui/dictionary-navigation.lua", "tools/ui/action-geometry.lua"),
    REVIEW: geometry.VOCABULARY,
    QUICK: (*assistant.FIXTURES, "tools/ui/assistant-chat.lua", "tools/ui/menu-design.lua"),
}
NORMALIZATIONS = {case: [] for case in CASES}
NORMALIZATIONS[DICTIONARY] = ["dictionary:row-origin"]
SIDES = ("base", "candidate")
ROOT = ui_test.ASSETS.parents[1]
DICTIONARY_SCENES = ("ltr", "direct", "russian", "rtl")
RATINGS = ("review-ratings", "review-ratings-long")
OVERLAY = (
    "patches/2-action-layout.lua", "patches/kindlehf/ui/action-rows.lua",
    "patches/kindlehf/ui/action-anchors.lua", "patches/kindlehf/ui/action-placement.lua",
    "plugins/koassistant.koplugin/koassistant_ui/action_grid.lua",
)


def replay_allocations(archive):
    with tempfile.TemporaryDirectory(prefix="kindlehf-allocations-") as work, ZipFile(archive) as zip_file:
        destination = Path(work)
        for relative in OVERLAY:
            name = "koreader/" + relative
            if name in zip_file.namelist():
                path = destination / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(zip_file.read(name))
        raw = subprocess.check_output(["luajit", str(ROOT / FIXTURES[HOST][0]), work], cwd=ROOT)
    rows = raw.decode().splitlines()
    if rows[-1] != "PASSED\t7\t120\t6\t6" or len(rows) != 140:
        raise ValueError("The allocation thresholds, packing and fallback cases did not all execute")
    return raw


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


def fixture_digest(case):
    return hashlib.sha256(b"".join(hashlib.sha256((ROOT / path).read_bytes()).digest()
                                   for path in FIXTURES[case])).hexdigest()


def measure(directory, case, profile, archives, refs, root, write=False):
    runs, outcomes = {}, {}
    for side in SIDES:
        folder = directory / side
        archive = archives[side]
        digest = ui_test.checked_distribution(archive)
        if case == HOST:
            log = directory / f"{side}.tsv"
            raw = replay_allocations(archive)
            if write:
                log.write_bytes(raw)
            if log.read_bytes() != raw:
                raise ValueError(f"{side}: threshold results differ from exact replay")
            files, state = [archive], {"trace": hashlib.sha256(raw).hexdigest(), "checks": 139}
            metadata = {"core": "v2025.10", "arch": "LuaJIT", "distribution_sha256": digest}
        else:
            log = folder / "run.log"
            metadata = geometry.archive_metadata(folder, profile, None)
            if (metadata["source"], metadata["distribution_sha256"]) != (refs[side], digest):
                raise ValueError(f"{side}: wrong exact renderer installation")
            inspector = {DICTIONARY: dictionary_rows, REVIEW: review_rows, QUICK: quick_rows}[case]
            state, files = inspector(folder, profile)
            files.append(folder / "profile.json")
            if case == QUICK:
                fallback = folder / "fallback"
                observed = assistant.inspect_actions(fallback, profile)
                if (observed.metadata["source"], observed.metadata["distribution_sha256"]) != (refs[side], digest):
                    raise ValueError(f"{side}: wrong standalone fallback installation")
                state["standalone"] = {"state": observed.state, "frames": observed.frames}
                fallback_log, fallback_files = assistant.evidence_files(folder, assistant.ACTION_CASE, "fallback")
                files.extend((fallback_log, *fallback_files))
        runs[side] = {
            "status": "pass", "command_or_steps": f"tools/ui/check_row_layout.py {case} {profile}",
            "log": describe(log, root), "observables": [describe(path, root) for path in files],
            "distribution_sha256": digest, "koreader_version": metadata["core"],
            "environment": "Host LuaJIT" if case == HOST else f"Linux {metadata['arch']} SDL {profile}",
        }
        if case != HOST:
            runs[side]["appimage_sha256"] = metadata["appimage_sha256"]
        outcomes[side] = state
    if outcomes["base"] != outcomes["candidate"]:
        raise ValueError(f"{case}: measured layout differs across ZIPs")
    return runs, {"oracle": ORACLE, "case": case, "profile": profile, "observed": outcomes["candidate"]}


def build_row(directory, case, profile, archives, refs, root, write=False):
    runs, measured = measure(directory, case, profile, archives, refs, root, write)
    comparison = directory / (case + ".json")
    if write:
        comparison.write_text(json.dumps(measured, ensure_ascii=False, indent=2) + "\n")
    if json.loads(comparison.read_bytes()) != json.loads(json.dumps(measured)):
        raise ValueError(f"{case}: stale comparison")
    return {
        "contract": CONTRACT, "case": case, "profile": profile, "mode": "parity",
        "input": {"fixture_sha256": fixture_digest(case)}, "base": runs["base"], "candidate": runs["candidate"],
        "comparison": describe(comparison, root), "oracle_version": ORACLE,
        "normalization": NORMALIZATIONS[case], "allowed_deltas": [],
    }


def run_dictionary(archive, ref, profile, appimage, output):
    with tempfile.TemporaryDirectory(prefix="kindlehf-dictionary-assets-") as work:
        assets = Path(work)
        original = ui_test.ASSETS
        for path in original.iterdir():
            source = original / "dictionary-navigation.lua" if path.name == "vocabulary.lua" else path
            (assets / path.name).symlink_to(source)
        ui_test.ASSETS = assets
        try:
            original_argv = sys.argv
            try:
                sys.argv = ["ui_test.py", "--appimage", str(appimage), "--ref", ref, "--distribution-zip", str(archive),
                            "--profile", profile, "--vocabulary", "manual", "--output", str(output)]
                with redirect_stdout(sys.stderr):
                    ui_test.main()
            finally:
                sys.argv = original_argv
        finally:
            ui_test.ASSETS = original


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--case", choices=CASES, required=True)
    parser.add_argument("--profile", choices=("host", *ui_test.PROFILES), required=True)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--appimage", type=Path, help="execute Dictionary before comparing")
    for side in SIDES:
        parser.add_argument("--" + side, required=True)
        parser.add_argument("--" + side + "-zip", required=True, type=Path)
    args = parser.parse_args()
    archives = {side: getattr(args, side + "_zip").resolve(strict=True) for side in SIDES}
    refs = {side: ui_test.git("rev-parse", "--verify", getattr(args, side) + "^{commit}").decode().strip()
            for side in SIDES}
    try:
        if (args.profile == "host") != (args.case == HOST):
            raise ValueError("Only the threshold allocations case uses a host profile")
        if args.appimage:
            if args.case != DICTIONARY:
                raise ValueError("--appimage executes the Dictionary route only")
            for side in SIDES:
                run_dictionary(archives[side], refs[side], args.profile, args.appimage, args.directory / side)
        print(json.dumps(build_row(args.directory, args.case, args.profile, archives, refs,
                                   args.evidence_root.resolve(strict=True), write=True), ensure_ascii=False, indent=2))
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Row layout evidence failed: {error}\n")


if __name__ == "__main__":
    main()
