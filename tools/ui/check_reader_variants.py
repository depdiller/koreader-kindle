#!/usr/bin/env python3
"""Verify EPUB, PDF and X-Ray interaction parity against exact KindleHF ZIPs."""

import argparse
from collections.abc import Sequence
import hashlib
import json
import math
import os
from pathlib import Path
import re
import struct
import sys
import tempfile
from typing import TypedDict
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test

CONTRACT = "ui.reader-variants"
ORACLE = "reader-variants-v2"
CASES = {"epub-selection": "epub-selection", "pdf-range": "pdf-selection", "xray-details": "xray"}
SHARED_ASSETS = ("bb8-upload.lua", "highlight.lua", "koassistant-four-actions.lua", "quote-scroll.lua")
FRAMES = {
    "epub-selection": ("epub-opening-page", "epub-saved-selection", "epub-linked-selection",
                       "epub-rtl-scroll-selection", "epub-rtl-multiline", "epub-rtl-rotated", "epub-annotation-return"),
    "pdf-range": ("pdf-selection-end", "pdf-saved-selection-end", "pdf-reflow-selection"),
    "xray-details": ("xray-bottom-right", "xray-closed-after-settings", "xray-connections-linked",
                     "xray-rotation-before", "xray-rotation-after"),
}
ROTATED = {"epub-rtl-rotated", "xray-rotation-after"}
PANEL_FRAMES = {"epub-annotation-return", "pdf-saved-selection-end"}
NORMALIZATION = [
    "Collapse whitespace in gesture selection text and compare EPUB logical positions and annotation endpoints",
    "Compare PNG bytes, active viewport, occupied menu geometry and observed refresh mode and region clipped to the viewport",
    "Compare the reopened EPUB Book note and saved PDF menu inside their actual frames and retain the full Reader screenshots",
    "Compare X-Ray layout, actual Dictionary text and Reader position after closed Details are collected",
    "Check the live PDF Dictionary frame is on-screen, and compare the dispatched and painted anchor coordinates independently of header height",
]
Fields = tuple[str, ...]


class Artifact(TypedDict):
    path: str
    sha256: str


class RunEvidence(TypedDict):
    status: str
    command_or_steps: str
    log: Artifact
    observables: list[Artifact]
    distribution_sha256: str
    appimage_sha256: str
    koreader_version: str
    environment: str


class Result(TypedDict):
    contract: str
    case: str
    profile: str
    mode: str
    input: dict[str, str]
    base: RunEvidence
    candidate: RunEvidence
    comparison: Artifact
    oracle_version: str
    normalization: list[str]
    allowed_deltas: list[str]


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def artifact(path: Path, root: Path) -> Artifact:
    return {"path": path.resolve(strict=True).relative_to(root).as_posix(), "sha256": ui_test.dependencies.sha256(path)}


def fixture_digest(case: str) -> str:
    assets = Path(__file__).resolve().parent
    return hashlib.sha256(b"".join(hashlib.sha256(path.read_bytes()).digest() for path in
                                  (Path(__file__), Path(ui_test.__file__), assets / "reader-variants.lua",
                                   assets / f"{CASES[case]}.lua", *(assets / filename for filename in SHARED_ASSETS)))).hexdigest()


def read_trace(path: Path) -> dict[str, list[Fields]]:
    trace: dict[str, list[Fields]] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        event, *fields = line.split("\t")
        require(bool(event and fields), f"Invalid observation: {line!r}")
        trace.setdefault(event, []).append(tuple(fields))
    return trace


def rectangle(text: str, width: int, height: int) -> tuple[float, float, float, float]:
    x, y, w, h = map(float, text.split(","))
    require(min(x, y) >= 0 and min(w, h) > 0 and x + w <= width and y + h <= height,
            f"Offscreen or empty rectangle {text!r} in {width}x{height}")
    return x, y, w, h


def clipped_rectangle(text: str, width: int, height: int) -> tuple[float, float, float, float]:
    x, y, w, h = map(float, text.split(","))
    left, top = max(x, 0), max(y, 0)
    right, bottom = min(x + w, width), min(y + h, height)
    return rectangle(f"{left},{top},{right - left},{bottom - top}", width, height)


def png_digest(path: Path, size: tuple[int, int]) -> str:
    header = path.read_bytes()[:24]
    require(header[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II", header[16:24]) == size,
            f"Wrong PNG dimensions in {path}")
    return ui_test.dependencies.sha256(path)


def check_geometry(path: Path, width: int, height: int, dpi: int) -> list[Fields]:
    header, *lines = path.read_text(encoding="utf-8").splitlines()
    require(header == "position\tregion\tx\ty\tw\th", "Unexpected X-Ray geometry header")
    rows = [tuple(line.split("\t")) for line in lines]
    phases = {"top-left", "top-right-2", "top-right-3", "top-right-4", "bottom-right"}
    for phase in phases:
        regions = [row[1] for row in rows if row[0] == phase]
        require(set(regions) == {"menu", "title", "dock", "close", "settings", "selection"},
                f"Missing X-Ray geometry at {phase}")
    minimum = math.ceil(9.6 * dpi / 25.4)
    for phase, region, *box in rows:
        if phase in phases and region in {"menu", "selection"}:
            rectangle(",".join(box), width, height)
        if phase in {"before-settings", "after-settings"}:
            x, y, w, h = map(int, box)
            require(min(min(x + w, width) - max(x, 0), min(y + h, height) - max(y, 0)) >= minimum,
                    f"X-Ray control below 9.6 mm at {phase}: {region}")
    for phase in ("before-settings", "after-settings"):
        controls = {row[1] for row in rows if row[0] == phase}
        require({"left_button", "right_button"} <= controls and any(b.startswith("dock-") for b in controls),
                f"Missing X-Ray main controls at {phase}")
    return rows


def measure_xray_corners(directory: Path, stages: list[Fields], width: int, height: int, dpi: int):
    from PIL import Image, ImageChops

    require([parts[0] for parts in stages] == ["before", "after"], "Missing X-Ray corner bounds")
    observations, files = {}, []
    for stage, recorded_limit in stages:
        w, h = (width, height) if stage == "before" else (height, width)
        limit = int(recorded_limit)
        require(0 < limit <= math.ceil(10 * max(min(w, h) / 600, dpi / 160)), "Invalid native X-Ray corner radius")
        paths = [directory / f"xray-{kind}-{stage}.png" for kind in ("rotation", "gray", "framebuffer")]
        images = []
        for path in paths:
            png_digest(path, (w, h))
            with Image.open(path) as source:
                images.append(source.convert("L"))
        canonical, gray, actual = images
        background = ImageChops.difference(canonical, gray)
        framebuffer = ImageChops.difference(canonical, actual)
        corners = [(x, y, x + limit, y + limit) for x in (0, w - limit) for y in (0, h - limit)]
        changed = []
        for box in corners:
            changed.append(sum(background.crop(box).histogram()[1:]))
            background.paste(0, box)
        require(background.getbbox() is None, "X-Ray Details exposed the previous background outside its native corners")
        observations[stage] = {"corner_pixels_by_quadrant": changed,
                               "framebuffer_difference": sum(framebuffer.histogram()[1:]), "corner_limit": limit}
        files.extend(paths[1:])
    return observations, files


def check_trace(case: str, directory: Path, width: int, height: int, dpi: int) -> tuple[dict[str, object], list[Path]]:
    path = directory / "reader-variants.tsv"
    trace = read_trace(path)
    files = [path]
    refresh = trace.pop("frame")
    require(tuple(row[0] for row in refresh) == FRAMES[case], f"Wrong frame sequence: {refresh}")
    frames = {}
    refreshes = []
    for name, w, h, mode, region in refresh:
        expected = (height, width) if name in ROTATED else (width, height)
        require((int(w), int(h)) == expected, f"Wrong {name} viewport {w}x{h}")
        require(mode in {"ui", "[ui]", "partial", "[partial]", "fast", "full", "flashui", "flashpartial", "a2"},
                f"Wrong refresh mode {mode}")
        refreshes.append((name, mode, clipped_rectangle(region, *expected)))
        path = directory / (name + ".png")
        digest = png_digest(path, expected)
        files.append(path)
        if name not in PANEL_FRAMES:
            frames[name] = digest

    def single(event: str) -> Fields:
        rows = trace.pop(event)
        require(len(rows) == 1, f"Expected one {event} observation, got {len(rows)}")
        return rows[0]

    def panel_frame(name: str) -> str:
        panel, = single(name)
        _, _, panel_w, panel_h = rectangle(panel, width, height)
        path = directory / (name + ".png")
        frames[name] = png_digest(path, (int(panel_w), int(panel_h)))
        files.append(path)
        return panel

    measured: dict[str, object] = {"frames": frames, "refresh": refreshes}
    if case == "xray-details":
        repaint_log = directory / "xray-repaint.tsv"
        repaint = read_trace(repaint_log)
        require(set(repaint) == {"xray-corner"}, "Unexpected X-Ray repaint observations")
        corners, corner_files = measure_xray_corners(directory, repaint["xray-corner"], width, height, dpi)
        measured["corners"] = corners
        files.extend([repaint_log, *corner_files])
        count, retained, before, after, on_top = single("xray-closed")
        require(int(count) >= 4 and retained == "0" and bool(before) and before == after and on_top == "true",
                f"X-Ray retained closed Details or changed reading position: {(count, retained, before, after, on_top)}")
        words = trace.pop("xray-dictionary")
        require(len(words) == 3 and re.findall(r"[^\W_]+", words[1][0])[:1] == [words[0][0]]
                and len(re.findall(r"[^\W_]+", words[1][0])) == 2 and words[2][0] == "Reader"
                and all(phase == "xray-bottom-right" for _, phase in words),
                f"Incorrect X-Ray Dictionary payloads: {words}")
        geometry = directory / "xray-geometry.tsv"
        files.append(geometry)
        measured.update(xray_closed=(count, retained, before, after), dictionary=words,
                        geometry=check_geometry(geometry, width, height, dpi))
    else:
        selections: dict[str, Fields] = {}
        for name, selected, position, first, last, range_counts, panel, actions in trace.pop("selection"):
            require(name not in selections and bool(selected and position and first and last), f"Incomplete selection {name}")
            rectangle(panel, width, height)
            buttons = {}
            for entry in actions.split("|"):
                name_or_label, state, bounds = entry.split(":")
                require(state in {"true", "false"}, f"Unknown {name_or_label} state in {name}")
                _, _, w, h = rectangle(bounds, width, height)
                require(min(w, h) >= math.floor(9.6 * dpi / 25.4), f"Undersized action in {name}: {name_or_label}")
                buttons[name_or_label] = state
            require(buttons.get("lookup_book_selection") == "true", f"Missing Dictionary action in {name}: {buttons}")
            is_saved = name in {"epub-saved-selection", "pdf-saved-selection-end"}
            require(buttons.get("save_book_highlight") == ("false" if is_saved else "true")
                    and buttons.get("extend_book_selection") == ("true" if is_saved else None)
                    and "Follow Link" not in buttons, f"Wrong selection actions in {name}: {buttons}")
            selections[name] = (selected, position, first, last, range_counts, panel, actions)
        measured["selection"] = selections
        if case == "epub-selection":
            saved = selections["epub-saved-selection"]
            linked = selections["epub-linked-selection"]
            rtl = selections["epub-rtl-scroll-selection"]
            multiline = selections["epub-rtl-multiline"]
            require(saved[0] == "Anchorage" and linked[0] == "Harbour" and rtl[0] == "مرفأ"
                    and "Harbour" in multiline[0] and "مرفأ" in multiline[0] and multiline[2] != multiline[3],
                    f"EPUB actions used the wrong source or range: {selections}")
            boxes, y1, y2 = map(int, single("epub-multiline"))
            require(boxes > 1 and y1 != y2, "EPUB range does not span multiple visible lines")
            rotation = single("epub-rotated")
            require(rotation == (str(height), str(width), "false"),
                    f"EPUB did not rotate: {rotation}")
            position = single("epub-position")
            require(position == (linked[1], linked[1]), f"Rotation moved the linked EPUB position: {position}")
            annotation = single("epub-annotation")
            require(annotation == ("1", "true", "Anchorage", "A note on the opening page.", saved[2], saved[3]),
                    f"EPUB saved annotation changed: {annotation}")
            link = trace.pop("epub-link")
            require(len(link) == 2 and link[0] == link[1] and link[0][1] == saved[1]
                    and link[0][2:] == (linked[1], "true"), f"EPUB lost the original hyperlink: {link}")
            page, count, source_page, active_page, xpointer = single("epub-source")
            require(page == source_page == link[0][0] and active_page != page and int(count) >= int(active_page)
                    and xpointer == linked[1], "EPUB source preview replaced the destination or opened the wrong page")
            measured.update(multiline=(boxes, y1, y2), rotated=rotation, position=position, annotation=annotation,
                            link=link, source=(page, count, source_page, active_page, xpointer),
                            note_panel=panel_frame("epub-note-panel"))
        else:
            fresh, saved, reflow = (selections[name] for name in FRAMES[case])
            require(panel_frame("pdf-saved-panel") == saved[5], "Saved PDF crop missed the selection menu")
            require(fresh[:5] == saved[:5] and fresh[1] == "4"
                    and tuple(value.split(",")[0] for value in fresh[2:4]) == ("1", "4")
                    and all(word in fresh[0] for word in ("Anchorage", "Midway", "Harbour")),
                    "Fresh and reopened PDF selections disagree on text, coordinates, range or viewport")
            counts = list(map(int, fresh[4].split(",")))
            require(len(counts) == 4 and counts[1] == 0 and all(counts[i] > 0 for i in (0, 2, 3)),
                    f"The blank PDF page contributed boxes or nonblank pages lost text: {counts}")
            lookups = trace.pop("pdf-dictionary")
            require(tuple(row[0] for row in lookups) == (*FRAMES[case], "pdf-reflow-selection")
                    and lookups[0][1:] == lookups[1][1:] and lookups[2][1] == lookups[3][1],
                    f"Wrong fresh/saved PDF anchor sequence: {lookups}")
            for phase, text, anchors in lookups:
                require(text == (reflow[0] if phase == "pdf-reflow-selection" else fresh[0]), f"Wrong PDF lookup source in {phase}")
                for anchor in anchors.split("|"):
                    rectangle(anchor, width, height)
            displayed, anchors, panel, before, after, dismissed = single("pdf-dictionary-open")
            require((displayed, anchors) == lookups[0][1:] and before == after == "4" and dismissed == "true",
                    "Live PDF Dictionary lost the selected phrase, anchor or return position")
            rectangle(panel, width, height)
            persisted = directory / "pdf-note-persistence.tsv"
            files.append(persisted)
            stored = persisted.read_text(encoding="utf-8").splitlines()[0].split("\t")
            require(stored == ["saved", "1", "Reviewing the coast", "lighten", "1", "4"],
                    f"PDF reopen did not retain the saved range: {stored}")
            measured["dictionary"] = lookups
            measured["dictionary_opened"] = (displayed, anchors, before, after)
            measured["reopened"] = stored
    require(not trace, f"Unexpected {case} observations: {sorted(trace)}")
    return measured, files


def run(case: str, ref: str, archive: Path, appimage: Path, profile: str, output: Path, timeout: int) -> None:
    digest = fixture_digest(case)
    assets = Path(__file__).resolve().parent
    source = CASES[case]
    argv = ["ui_test.py", "--ref", ref, "--distribution-zip", str(archive), "--appimage", str(appimage),
            "--profile", profile, "--output", str(output), "--timeout", str(timeout), "--cycles", "1", f"--{source}"]
    with tempfile.TemporaryDirectory(prefix="reader-variants-") as directory:
        staged = Path(directory)
        for filename in SHARED_ASSETS:
            (staged / filename).symlink_to(assets / filename)
        (staged / f"{source}.lua").symlink_to(assets / "reader-variants.lua")
        environment = {"KINDLE_VARIANT_CASE": case, "KINDLE_VARIANT_SOURCE": str(assets / f"{source}.lua")}
        original_write = Path.write_text

        def write_fixture(path: Path, data: str, *args, **kwargs) -> int:
            if case == "xray-details" and path.name == "test-book.txt":
                data += "\nThe lighthouse keeper records the weather and checks the lamp.\n" * 100
            return original_write(path, data, *args, **kwargs)

        with (patch.object(ui_test, "ASSETS", staged), patch.object(sys, "argv", argv),
              patch.dict(os.environ, environment), patch.object(Path, "write_text", write_fixture)):
            ui_test.main()
    require(digest == fixture_digest(case), "Reader variant fixtures changed during the run")
    (output / "reader-variants-runner.json").write_text(json.dumps(
        {"case": case, "oracle": ORACLE, "fixture_sha256": digest}) + "\n", encoding="utf-8")


def measure(case: str, directory: Path, profile: str, root: Path, archive: Path, ref: str) -> tuple[RunEvidence, dict[str, object]]:
    provenance = directory / "reader-variants-runner.json"
    profile_path = directory / "profile.json"
    require(json.loads(provenance.read_text(encoding="utf-8")) ==
            {"case": case, "oracle": ORACLE, "fixture_sha256": fixture_digest(case)}, f"{directory}: wrong harness")
    meta = json.loads(profile_path.read_text(encoding="utf-8"))
    digest = ui_test.checked_distribution(archive)
    commit = ui_test.git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").decode().strip()
    width, height, dpi = ui_test.PROFILES[profile]
    require((meta["source"], meta["distribution_sha256"], meta["profile"], meta["cycles"],
             meta["width"], meta["height"], meta["dpi"], meta[CASES[case].replace("-", "_")]) ==
            (commit, digest, profile, 1, width, height, dpi, True), f"{directory}: wrong revision, archive, viewport or route")
    require(meta["appimage_sha256"] == ui_test.APPIMAGE_SHA256[meta["core"]][meta["arch"]], f"{directory}: wrong renderer")
    log = directory / "run.log"
    lines = log.read_text(encoding="utf-8").splitlines()
    require(lines.count("KINDLE_UI_TEST_OK") == 1 and not any("stack traceback:" in line for line in lines),
            f"{directory}: SDL scenario did not finish cleanly")
    observations, files = check_trace(case, directory, width, height, dpi)
    evidence: RunEvidence = {
        "status": "pass", "command_or_steps": f"tools/ui/check_reader_variants.py run --case {case} --ref {commit} --profile {profile}",
        "log": artifact(log, root), "observables": [artifact(filename, root) for filename in (profile_path, provenance, *files)],
        "distribution_sha256": digest, "appimage_sha256": meta["appimage_sha256"], "koreader_version": meta["core"],
        "environment": f"Linux {meta['arch']}, SDL {width}x{height} at {dpi} DPI",
    }
    return evidence, {"engine": (meta["core"], meta["arch"], meta["appimage_sha256"]), **observations}


def normalization(case: str) -> list[str]:
    require(case in CASES, f"Unknown reader variant {case}")
    if case == "pdf-range":
        return NORMALIZATION + ["Require outward rounding of the fractional PDF reflow refresh to whole pixel rows"]
    return NORMALIZATION


def compare_observations(case: str, before: dict, after: dict) -> dict:
    if case == "pdf-range":
        name, mode, (x, y, w, h) = before["refresh"][-1]
        if name == "pdf-reflow-selection" and mode == "[ui]" and y % 1 == 0.5:
            region = (x, math.floor(y), w, math.ceil(y + h) - math.floor(y))
            before = {**before, "refresh": [*before["refresh"][:-1], (name, mode, region)]}
    if case == "xray-details":
        for side, observed in (("base", before), ("candidate", after)):
            require(set(observed["corners"]) == {"before", "after"}, f"{side}: missing X-Ray rotation stage")
            for stage, found in observed["corners"].items():
                require(found["corner_pixels_by_quadrant"] == [0, 0, 0, 0] and found["framebuffer_difference"] == 0,
                        f"{side}: X-Ray did not repaint its full screen {stage} rotation")
    changed = sorted(key for key in before.keys() | after.keys()
                     if key not in before or key not in after or before[key] != after[key])
    require(not changed, f"{case} observations changed in {', '.join(changed)}")
    return {"oracle": ORACLE, **after}


def build_row(case: str, directory: Path, profile: str, root: Path, base_zip: Path, base_ref: str,
              candidate_zip: Path, candidate_ref: str) -> Result:
    base, before = measure(case, directory / "base", profile, root, base_zip, base_ref)
    candidate, after = measure(case, directory / "candidate", profile, root, candidate_zip, candidate_ref)
    require(base["distribution_sha256"] != candidate["distribution_sha256"], "Expected distinct KindleHF archives")
    measured = compare_observations(case, before, after)
    comparison = directory / "reader-variants.json"
    comparison.write_text(json.dumps(measured, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    return {"contract": CONTRACT, "case": case, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": fixture_digest(case)}, "base": base, "candidate": candidate,
            "comparison": artifact(comparison, root), "oracle_version": ORACLE,
            "normalization": normalization(case), "allowed_deltas": []}


def main(argv: Sequence[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    runner = commands.add_parser("run")
    verify = commands.add_parser("compare")
    for command in (runner, verify):
        command.add_argument("--case", required=True, choices=CASES)
        command.add_argument("--profile", required=True, choices=ui_test.PROFILES)
    runner.add_argument("--ref", required=True)
    runner.add_argument("--distribution-zip", required=True, type=Path)
    runner.add_argument("--appimage", required=True, type=Path)
    runner.add_argument("--output", required=True, type=Path)
    runner.add_argument("--timeout", type=int, default=180)
    verify.add_argument("directory", type=Path)
    verify.add_argument("--evidence-root", required=True, type=Path)
    for role in ("base", "candidate"):
        verify.add_argument(f"--{role}-ref", required=True)
        verify.add_argument(f"--{role}-zip", required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        if args.command == "run":
            run(args.case, args.ref, args.distribution_zip, args.appimage, args.profile, args.output, args.timeout)
        else:
            print(json.dumps(build_row(args.case, args.directory, args.profile, args.evidence_root.resolve(strict=True),
                                       args.base_zip, args.base_ref, args.candidate_zip, args.candidate_ref),
                             ensure_ascii=False, indent=2))
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f"Reader variant evidence failed: {error}\n")


if __name__ == "__main__":
    main()
