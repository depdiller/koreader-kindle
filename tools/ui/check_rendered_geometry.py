#!/usr/bin/env python3
"""Measure controls and backing-frame restoration on checked archives."""

import argparse
import hashlib
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from delivery.proof.fixtures import fixture_sha256
from ui_test import APPIMAGE_SHA256, PROFILES
from ui import check_stock_controls
from ui.check_pencil_repair import describe
from ui.observations.action_pixels import (
    PROBES, SCENES, box_pil as box_pil, centered as centered, contained as contained, native_dividers, read_pixels as read_pixels, read_scene,
)
from ui.observations.vocabulary_frames import (
    BACKDROP_FILES, REVIEW_REFRESH, REVIEW_SHOTS, SEARCH_SHOTS, read_backdrop, read_review_prompt,
    read_search_and_filter,
)


ORACLE = "rendered-action-geometry-v1"
VOCABULARY = ("tools/ui_test.py", "tools/ui/vocabulary.lua", "tools/ui/action-geometry.lua")
CONTROLS = ("tools/ui_test.py", "tools/ui/menu-design.lua", "tools/ui/stock-controls.lua")
NORMALIZATION = ["dictionary-single:row-origin"]
NATIVE_FILES = (
    "native-controls.png", "native-controls.tsv", "native-controls-input.tsv", "native-dividers.tsv",
    "native-divider-full.png", "native-divider-hidden-with-gap.png", "native-divider-no-gap.png",
    "native-wikipedia-input.tsv", "native-wikipedia-intro.tsv", "native-wikipedia-intro.png",
    "native-wikipedia-full.tsv", "native-wikipedia-full.png", *check_stock_controls.CAPTION_FILES,
)
STOCK_ONLY = ("native-controls-shift.png", "native-controls-shift.tsv", "native-controls-shift-input.tsv")


def fixture_files(case):
    if case == "stock-control":
        return CONTROLS
    if case == "vocabulary-review-prompt":
        return VOCABULARY + ("tools/ui/quote-scroll.lua",)
    return VOCABULARY + CONTROLS[1:] if case == "divider-and-content" else VOCABULARY


def normalization(case):
    return [] if case == "stock-control" or case in VOCABULARY_CASES else NORMALIZATION


VOCABULARY_CASES = {
    "vocabulary-backdrop": (read_backdrop, BACKDROP_FILES),
    "vocabulary-review-prompt": (read_review_prompt, tuple(f"vocabulary-{name}.png" for name in REVIEW_SHOTS)
                                 + (REVIEW_REFRESH,)),
    "vocabulary-search-and-filter": (read_search_and_filter, tuple(f"vocabulary-{name}.png" for name in SEARCH_SHOTS)),
}
CASES = ("divider-and-content", "input-edges", "stock-control", "oracle-sensitivity", *VOCABULARY_CASES)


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
    fixture = fixture_sha256(fixture_files(case))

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
        "input": {"fixture_sha256": fixture}, "base": run("base"), "candidate": run("candidate"),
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
