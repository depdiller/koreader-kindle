#!/usr/bin/env python3
"""Check page preview parity, including a late callback after opening a different book."""

import argparse
import csv
import hashlib
import json
import math
from pathlib import Path
import sys

from PIL import Image, ImageChops

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ui_test import APPIMAGE_SHA256, PROFILES
from ui.check_pencil_repair import describe
from ui.check_window_budget import read_run as read_lifecycle

CONTRACT = "windows.page-preview"
CASE = "notes-and-card-preview"
ORACLE = "page-preview-v1"
FIXTURES = ("tools/ui_test.py", "tools/ui/highlight.lua", "tools/ui/lifecycle.lua",
            "tools/ui/action-geometry.lua", "tools/ui/notes.lua", "tools/ui/vocabulary.lua")
NOTES_IMAGES = ("note-viewer-page.png", "note-viewer-page-returned.png", "page-preview-switch-pending.png",
                "page-preview-switch-before.png", "page-preview-switch-after.png")
VOCABULARY_IMAGES = ("vocabulary-book-passage.png", "vocabulary-book-passage-next.png",
                     "vocabulary-review-book-passage.png", "vocabulary-review-after-passage.png")
BOOK_SWITCH = "Book note preview released on switching documents, including a late tile"
SOURCE_FIELDS = ("screen_w", "screen_h", "page_w", "page_h", "footer_top", "button_w", "button_h")


def evidence_files(directory, side):
    notes, vocabulary, lifecycle = (directory / side / name for name in ("notes", "vocabulary", "lifecycle"))
    return notes / "run.log", [
        notes / "profile.json", *(notes / name for name in NOTES_IMAGES),
        vocabulary / "run.log", vocabulary / "profile.json", vocabulary / "vocabulary-passage-geometry.tsv",
        *(vocabulary / name for name in VOCABULARY_IMAGES),
        lifecycle / "run.log", lifecycle / "profile.json", lifecycle / "dialog-memory.tsv",
    ]


def source_geometry(file, width, height, dpi):
    with file.open(newline="", encoding="utf-8") as source:
        table = csv.DictReader(source, delimiter="\t")
        rows = list(table)
        if tuple(table.fieldnames or ()) != SOURCE_FIELDS or len(rows) != 1:
            raise ValueError(f"{file}: expected one measured Vocabulary preview")
    geometry = {name: int(rows[0][name]) for name in SOURCE_FIELDS}
    if (geometry["screen_w"], geometry["screen_h"]) != (width, height):
        raise ValueError(f"{file}: the preview did not use the test viewport")
    target = math.ceil(9.6 * dpi / 25.4)
    if not (0 < geometry["page_w"] <= width and 0 < geometry["page_h"] < geometry["footer_top"] < height
            and target <= geometry["button_w"] <= width
            and target <= geometry["button_h"] <= height - geometry["footer_top"]):
        raise ValueError(f"{file}: image or touch targets exceed the preview and footer")
    return geometry


def measure(directory, profile):
    width, height, dpi = PROFILES[profile]
    environment, visuals, revisions = None, {}, {}
    for side in ("base", "candidate"):
        notes, vocabulary, lifecycle = (directory / side / name for name in ("notes", "vocabulary", "lifecycle"))
        life_data, resources = read_lifecycle(lifecycle, profile)
        notes_data, vocab_data = (json.loads((folder / "profile.json").read_bytes()) for folder in (notes, vocabulary))
        fields = ("profile", "width", "height", "dpi", "arch", "core", "appimage_sha256")
        identity = {field: life_data[field] for field in fields}
        if (identity["profile"] != profile or (identity["width"], identity["height"], identity["dpi"]) != (width, height, dpi)
                or identity["appimage_sha256"] != APPIMAGE_SHA256[identity["core"]][identity["arch"]]
                or environment is not None and environment != identity):
            raise ValueError(f"{lifecycle}: profile or renderer differs across archives")
        environment = identity
        revisions[side] = {field: life_data[field] for field in ("source", "distribution_sha256")}
        for data in (notes_data, vocab_data):
            if any(data[field] != expected for field, expected in (identity | revisions[side]).items()):
                raise ValueError(f"{directory / side}: runs do not share the same archive and renderer")
        if notes_data.get("notes") is not True or vocab_data.get("vocabulary") != "definition":
            raise ValueError(f"{directory / side}: wrong preview entry points")
        for folder in (notes, vocabulary):
            log = (folder / "run.log").read_text(encoding="utf-8")
            if log.count("KINDLE_UI_TEST_OK") != 1 or folder == notes and log.count(BOOK_SWITCH) != 1:
                raise ValueError(f"{folder}: preview scenario did not finish")
        shots = {}
        for folder, names in ((notes, NOTES_IMAGES), (vocabulary, VOCABULARY_IMAGES)):
            for name in names:
                with Image.open(folder / name) as frame:
                    if frame.size != (width, height):
                        raise ValueError(f"{name}: wrong preview frame size")
                    shots[name] = frame.convert("L")
        for first, second in (
            ("note-viewer-page.png", "note-viewer-page-returned.png"),
            ("page-preview-switch-pending.png", "page-preview-switch-before.png"),
            ("vocabulary-book-passage.png", "vocabulary-book-passage-next.png"),
            ("vocabulary-review-book-passage.png", "vocabulary-review-after-passage.png"),
        ):
            if not ImageChops.difference(shots[first], shots[second]).getbbox():
                raise ValueError(f"{directory / side}: {first} and {second} did not show a real transition")
        if ImageChops.difference(shots["page-preview-switch-before.png"], shots["page-preview-switch-after.png"]).getbbox():
            raise ValueError(f"{notes}: an old tile changed the new book")
        visuals[side] = {
            "frames": {name: hashlib.sha256(frame.tobytes()).hexdigest() for name, frame in shots.items()},
            "geometry": source_geometry(vocabulary / "vocabulary-passage-geometry.tsv", width, height, dpi),
            "open_fds": resources["open_fds"],
        }
    if visuals["base"] != visuals["candidate"]:
        raise ValueError(f"{directory}: page preview frames, geometry or descriptor count changed")
    return {"oracle": ORACLE, "environment": environment, "revisions": revisions, **visuals["candidate"]}


def build_row(directory, profile, root, harness):
    measured = measure(directory, profile)
    comparison = directory / "page-preview.json"
    comparison.write_text(json.dumps(measured, indent=2) + "\n", encoding="utf-8")
    fixture = hashlib.sha256()
    for path in FIXTURES:
        fixture.update(hashlib.sha256((harness / path).read_bytes()).digest())

    def evidence(side):
        log, files = evidence_files(directory, side)
        environment = measured["environment"]
        return {
            "status": "pass",
            "command_or_steps": "tools/ui_test.py --distribution-zip … --notes / --vocabulary definition / --lifecycle 110 --lifecycle-budget",
            "log": describe(log, root), "observables": [describe(file, root) for file in files],
            "distribution_sha256": measured["revisions"][side]["distribution_sha256"],
            "appimage_sha256": environment["appimage_sha256"], "koreader_version": environment["core"],
            "environment": f"Linux {environment['arch']}, SDL {environment['width']}x{environment['height']} at {environment['dpi']} DPI",
        }

    return {"contract": CONTRACT, "case": CASE, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": fixture.hexdigest()}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root),
            "oracle_version": ORACLE, "normalization": [], "allowed_deltas": []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--evidence-root", type=Path, required=True)
    args = parser.parse_args()
    try:
        print(json.dumps(build_row(args.directory, args.profile, args.evidence_root.resolve(strict=True),
                                   Path(__file__).resolve().parents[2]), indent=2))
    except (OSError, KeyError, ValueError, TypeError) as error:
        parser.exit(1, f"Page preview evidence failed: {error}\n")


if __name__ == "__main__":
    main()
