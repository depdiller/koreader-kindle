#!/usr/bin/env python3
"""Verify the Dictionary pencil repair against both recorded renderer runs."""

import argparse
import csv
import hashlib
import json
import math
from pathlib import Path
import re
import subprocess
import sys

if __name__ == "__main__":
    sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from delivery.proof.fixtures import fixture_sources

ORACLE = "dictionary-pencil-edges-v2"
BASE_ASSERTION = "PENCIL_HITBOX_BELOW_PROFILE_TARGET"
ALLOWED_DELTAS = ["pencil-hitbox", "dictionary-header-spacing"]
FILES = ["profile.json", "dictionary-pencil.tsv", "dictionary-pencil-glyph.png"]
FIXTURES = ("tools/ui_test.py", "tools/ui/vocabulary.lua", "tools/ui/highlight.lua",
            "tools/ui/action-geometry.lua")


def tsv(path, fields, row_ids):
    with path.open(newline="", encoding="utf-8") as file:
        reader = csv.reader(file, delimiter="\t")
        if next(reader, None) != fields:
            raise ValueError(f"{path}: unexpected columns")
        rows = list(reader)
    if any(len(row) != len(fields) for row in rows) or [row[0] for row in rows] != row_ids:
        raise ValueError(f"{path}: unexpected measurements")
    return {row[0]: row[1:] for row in rows}


def read_run(directory):
    profile = json.loads((directory / "profile.json").read_text(encoding="utf-8"))
    for field, length in (("source", 40), ("distribution_sha256", 64), ("appimage_sha256", 64)):
        if not re.fullmatch(rf"[0-9a-f]{{{length}}}", profile.get(field, "")):
            raise ValueError(f"{directory}: missing {field}")
    if profile["vocabulary"] != "pencil":
        raise ValueError(f"{directory}: expected the dedicated pencil scenario")
    geometry = tsv(directory / FILES[1], ["part", "x", "y", "w", "h"], ["pencil", "glyph", "count"])
    for part, values in geometry.items():
        x, y, w, h = dimensions = tuple(map(int, values))
        if (min(x, y) < 0 or min(w, h) <= 0 or x + w > profile["width"]
                or y + h > profile["height"]):
            raise ValueError(f"{directory}: {part} is outside the viewport")
        geometry[part] = dimensions
    log = (directory / "run.log").read_text(encoding="utf-8", errors="replace")
    glyph = (directory / FILES[2]).read_bytes()
    if not glyph.startswith(b"\x89PNG\r\n\x1a\n"):
        raise ValueError(f"{directory}: missing rendered glyph")
    return profile, geometry, log, glyph


def evidence_files(directory, side):
    files = FILES if side == "base" else [*FILES, "dictionary-pencil-input.tsv"]
    return directory / "run.log", [directory / file for file in files]


def compare(before, after):
    base_profile, base, base_log, base_glyph = read_run(before)
    profile, candidate, candidate_log, candidate_glyph = read_run(after)
    ignore = {"source", "distribution_sha256", "pdf_note_wrapper_sha256"}
    if ({key: value for key, value in base_profile.items() if key not in ignore}
            != {key: value for key, value in profile.items() if key not in ignore}):
        raise ValueError("Both runs must use the same renderer, profile and scenario")

    target = math.ceil(9.6 * profile["dpi"] / 25.4)
    if BASE_ASSERTION not in base_log or "KINDLE_UI_TEST_OK" in base_log.splitlines():
        raise ValueError("Baseline did not fail at the measured pencil target")
    if min(base["pencil"][2:]) >= target:
        raise ValueError("Baseline coordinates do not explain its failure")
    if "KINDLE_UI_TEST_OK" not in candidate_log.splitlines() or BASE_ASSERTION in candidate_log:
        raise ValueError("Candidate did not finish the Vocabulary scenario")
    if min(candidate["pencil"][2:]) < target:
        raise ValueError("Candidate pencil is smaller than the profile target")

    if base_glyph != candidate_glyph or base["glyph"][2:] != candidate["glyph"][2:]:
        raise ValueError("Painted glyph changed")
    x, y, w, h = candidate["pencil"]
    edges = {"left": (x, y + h // 2), "right": (x + w - 1, y + h // 2),
             "top": (x + w // 2, y), "bottom": (x + w // 2, y + h - 1)}
    samples = tsv(after / "dictionary-pencil-input.tsv", ["sample", "x", "y", "result"], [*edges, "count", "count-near-pencil"])
    for name, (sx, sy) in edges.items():
        if samples[name] != [str(sx), str(sy), "edit"]:
            raise ValueError(f"Pencil {name} edge did not open the editor")
    x, y, w, h = candidate["count"]
    if samples["count-near-pencil"] != [str(x + w - 1), str(y + h // 2), "unchanged"]:
        raise ValueError("Pencil stole a tap on the last pixel of the counter")
    if samples["count"] != [str(x + w // 2), str(y + h // 2), "unchanged"]:
        raise ValueError("Dictionary counter did not preserve the current article")
    return {
        "oracle": ORACLE, "profile": profile["profile"], "target_px": target,
        "base": {"source": base_profile["source"], "distribution_sha256": base_profile["distribution_sha256"],
                 "pencil": list(base["pencil"])},
        "candidate": {"source": profile["source"], "distribution_sha256": profile["distribution_sha256"],
                      "pencil": list(candidate["pencil"])},
        "glyph_sha256": hashlib.sha256(candidate_glyph).hexdigest(),
        "candidate_input": samples,
    }


def describe(path, root):
    return {"path": path.resolve(strict=True).relative_to(root).as_posix(),
            "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}


def vocabulary_command(scenario, side):
    env = "KINDLE_DESIGN_BASELINE=1 " if side == "base" and scenario != "pencil" else ""
    return f"{env}tools/ui_test.py --distribution-zip … --vocabulary {scenario}"


def vocabulary_fixtures(measured, scenario, read_harness, root=Path(__file__).resolve().parents[2]):
    """Bind the two staged probe sets to their actual revisions, including the legacy Lua files."""
    from ui_test import HISTORICAL, VOCABULARY_PROBES, git, historical_vocabulary_probe

    fixtures = {}
    for side in ("base", "candidate"):
        pinned = {}
        if measured[side]["source"] == HISTORICAL:
            pinned["tools/ui/highlight.lua"] = HISTORICAL
            if scenario in ("bootstrap", "words-boundary"):
                pinned["tools/ui/vocabulary.lua"] = VOCABULARY_PROBES
                pinned["tools/ui/action-geometry.lua"] = VOCABULARY_PROBES
        # The pinned probes are monolithic. Their current sibling directories
        # are not staged in the historical workspace.
        live = [path for path in FIXTURES if path not in pinned]
        files = {path: {"revision": "harness_commit", "sha256": hashlib.sha256(read_harness(path)).hexdigest()}
                 for path in fixture_sources(live, root, read_harness)}
        for path, ref in pinned.items():
            content = (historical_vocabulary_probe(scenario) if path == "tools/ui/vocabulary.lua"
                       else git("show", f"{ref}:{path}"))
            files[path] = {"revision": ref, "sha256": hashlib.sha256(content).hexdigest()}
        fixtures[side] = files
    measured["fixtures"] = fixtures
    return hashlib.sha256(json.dumps(fixtures, sort_keys=True).encode()).hexdigest()


def build_row(before, after, comparison, root, harness):
    def run(directory, failing):
        profile = json.loads((directory / "profile.json").read_bytes())
        log, files = evidence_files(directory, "base" if failing else "candidate")
        result = {
            "status": "expected-fail" if failing else "pass",
            "command_or_steps": vocabulary_command("pencil", "base" if failing else "candidate"),
            "log": describe(log, root),
            "observables": [describe(file, root) for file in files],
            "distribution_sha256": profile["distribution_sha256"],
            "appimage_sha256": profile["appimage_sha256"],
            "koreader_version": profile["core"],
            "environment": f"Linux {profile['arch']}, SDL {profile['width']}x{profile['height']} at {profile['dpi']} DPI",
        }
        if failing:
            result["assertion"] = BASE_ASSERTION
        return result

    data = compare(before, after)
    fixture = vocabulary_fixtures(data, "pencil", lambda path: (harness / path).read_bytes(), harness)
    comparison.write_text(json.dumps(data, indent=2) + "\n", encoding="utf-8")
    return {
        "contract": "lookup.pencil-target", "case": "usable-edges", "profile": data["profile"], "mode": "repair",
        "input": {"fixture_sha256": fixture},
        "base": run(before, True), "candidate": run(after, False), "comparison": describe(comparison, root),
        "oracle_version": ORACLE, "normalization": [], "allowed_deltas": ALLOWED_DELTAS,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--evidence-root", type=Path)
    parser.add_argument("--comparison", type=Path)
    args = parser.parse_args()
    try:
        if bool(args.evidence_root) != bool(args.comparison):
            raise ValueError("Use both --evidence-root and --comparison to emit an evidence row")
        result = (build_row(args.base, args.candidate, args.comparison, args.evidence_root.resolve(strict=True),
                            Path(__file__).resolve().parents[2])
                  if args.evidence_root else compare(args.base, args.candidate))
        print(json.dumps(result, indent=2))
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Dictionary repair evidence failed: {error}\n")


if __name__ == "__main__":
    main()
