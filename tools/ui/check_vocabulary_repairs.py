#!/usr/bin/env python3
"""Check measured Vocabulary window recovery and touch dispatch on both ZIPs."""

import argparse
import csv
import hashlib
import json
from pathlib import Path
from io import BytesIO
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ui_test import APPIMAGE_SHA256, PROFILES
from ui.check_pencil_repair import describe, vocabulary_command, vocabulary_fixtures


CASES = {
    "bootstrap": {
        "contract": "vocab.window-recovery",
        "case": "footer-error-then-retry",
        "oracle": "vocabulary-window-recovery-v1",
        "assertion": "WORD_WINDOW_LEFT_PARTIALLY_PATCHED",
        "delta": ["vocabulary-window-state-after-failure"],
        "metrics": "vocabulary-bootstrap.tsv",
        "images": ["vocabulary-bootstrap-native.png", "vocabulary-bootstrap-retry.png"],
    },
    "words-boundary": {
        "contract": "vocab.words-touch",
        "case": "first-text-pixel",
        "oracle": "vocabulary-row-touch-v1",
        "assertion": "WORDS_BOUNDARY_TAP_SELECTED_CHECKBOX",
        "delta": ["words-row-touch-ownership"],
        "metrics": "vocabulary-list-input.tsv",
        "images": ["vocabulary-list-first.png", "vocabulary-list-last.png", "vocabulary-list-selected.png"],
    },
}


def evidence_files(directory, case, failing):
    names = ["profile.json", case["metrics"]]
    if not failing:
        names.extend(case["images"])
    return directory / "run.log", [directory / name for name in names]


def frame_digest(png, size, path):
    from PIL import Image

    try:
        with Image.open(BytesIO(png), formats=["PNG"]) as image:
            if image.size != size or getattr(image, "is_animated", False):
                raise ValueError("unexpected frame geometry or animation")
            image.verify()
        with Image.open(BytesIO(png), formats=["PNG"]) as image:
            return hashlib.sha256(image.convert("RGBA").tobytes()).digest()
    except (OSError, SyntaxError, ValueError) as error:
        raise ValueError(f"{path.parent}: invalid screenshot {path.name}") from error


def read_run(directory, scenario, case, failing):
    profile = json.loads((directory / "profile.json").read_bytes())
    screen = [profile[name] for name in ("width", "height", "dpi")]
    if (tuple(screen) != PROFILES[profile["profile"]] or profile["vocabulary"] != scenario
            or APPIMAGE_SHA256[profile["core"]][profile["arch"]] != profile["appimage_sha256"]):
        raise ValueError(f"{directory}: wrong renderer, profile or scenario")
    log = (directory / "run.log").read_text(encoding="utf-8", errors="replace")
    checked = "KINDLE_UI_TEST_OK" in log.splitlines()
    if checked == failing or (case["assertion"] in log) != failing:
        raise ValueError(f"{directory}: unexpected success or failure")
    if scenario == "bootstrap" and "WORD_FOOTER_INJECTED_FAILURE" not in log:
        raise ValueError(f"{directory}: missing footer probe")
    with (directory / case["metrics"]).open(newline="", encoding="utf-8") as file:
        rows = list(csv.reader(file, delimiter="\t"))
    images = {}
    if not failing:
        frames = set()
        for name in case["images"]:
            png = (directory / name).read_bytes()
            frames.add(frame_digest(png, tuple(screen[:2]), directory / name))
            images[name] = hashlib.sha256(png).hexdigest()
        if len(frames) != len(images):
            raise ValueError(f"{directory}: distinct UI states produced the same screenshot")
    return profile, rows, images


def check_recovery(before, after):
    header = ["stage", "footer_calls", "restored", "visible"]
    if before != [header, ["failure", "1", "false", "true"]]:
        raise ValueError("The baseline did not show a partially initialized Vocabulary window")
    if after != [header, ["failure", "1", "true", "true"], ["retry", "2", "true", "true"]]:
        raise ValueError("Vocabulary did not restore and retry the same window exactly once")


def check_boundary(before, after, width, height):
    header = ["gesture", "zone", "x", "y", "result"]
    observed = [("tap", "text", "card"), ("hold", "checkbox", "selected"),
                ("hold", "text", "unselected"), ("tap", "checkbox", "selected"),
                ("tap", "checkbox", "selected")]
    if not after or after[0] != header or any(len(row) != 5 for row in after[1:]):
        raise ValueError("Malformed Words touch measurements")
    if [(kind, zone, result) for kind, zone, _, _, result in after[1:]] != observed:
        raise ValueError("Wrong touch actions at the Words row boundary")
    _, _, seam, height_at_row, _ = after[1]
    if before != [header, ["tap", "text", seam, height_at_row, "selected"]]:
        raise ValueError("Baseline failed to reproduce the checkbox action at the same text pixel")
    if not 0 < int(seam) < width or not 0 <= int(height_at_row) < height:
        raise ValueError("Words seam was measured outside of the viewport")
    for _, zone, x, y, _ in after[1:]:
        if int(x) != int(seam) - (zone == "checkbox") or y != height_at_row:
            raise ValueError("Words touch probes did not sample both sides of the same seam")


def compare(before, after, scenario):
    case = CASES[scenario]
    base, base_rows, _ = read_run(before, scenario, case, True)
    candidate, rows, images = read_run(after, scenario, case, False)
    revision = {"source", "distribution_sha256", "pdf_note_wrapper_sha256"}
    if ({key: value for key, value in base.items() if key not in revision}
            != {key: value for key, value in candidate.items() if key not in revision}):
        raise ValueError("Vocabulary results use different environments")
    if scenario == "bootstrap":
        check_recovery(base_rows, rows)
    else:
        check_boundary(base_rows, rows, candidate["width"], candidate["height"])
    return {
        "oracle": case["oracle"], "profile": candidate["profile"],
        "base": {**{key: base[key] for key in ("source", "distribution_sha256")}, "measurements": base_rows},
        "candidate": {**{key: candidate[key] for key in ("source", "distribution_sha256")}, "measurements": rows},
        "png_sha256": images,
    }


def build_row(before, after, scenario, comparison, root, harness):
    case = CASES[scenario]
    measured = compare(before, after, scenario)
    fixture = vocabulary_fixtures(measured, lambda path: (harness / path).read_bytes(), harness)
    comparison.write_text(json.dumps(measured, indent=2) + "\n", encoding="utf-8")

    def run(directory, failing):
        profile = json.loads((directory / "profile.json").read_bytes())
        log, files = evidence_files(directory, case, failing)
        result = {
            "status": "expected-fail" if failing else "pass",
            "command_or_steps": vocabulary_command(scenario, "base" if failing else "candidate"),
            "log": describe(log, root),
            "observables": [describe(file, root) for file in files],
            "distribution_sha256": profile["distribution_sha256"], "appimage_sha256": profile["appimage_sha256"],
            "koreader_version": profile["core"],
            "environment": f"Linux {profile['arch']}, SDL {profile['width']}x{profile['height']} at {profile['dpi']} DPI",
        }
        if failing:
            result["assertion"] = case["assertion"]
        return result

    return {
        "contract": case["contract"], "case": case["case"], "profile": measured["profile"], "mode": "repair",
        "input": {"fixture_sha256": fixture}, "base": run(before, True), "candidate": run(after, False),
        "comparison": describe(comparison, root), "oracle_version": case["oracle"], "normalization": [],
        "allowed_deltas": case["delta"],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("scenario", choices=CASES)
    parser.add_argument("base", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--comparison", type=Path, required=True)
    args = parser.parse_args()
    try:
        row = build_row(args.base, args.candidate, args.scenario, args.comparison,
                        args.evidence_root.resolve(strict=True), Path(__file__).resolve().parents[2])
        print(json.dumps(row, indent=2, ensure_ascii=False))
    except (OSError, KeyError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Vocabulary repair evidence failed: {error}\n")


if __name__ == "__main__":
    main()
