#!/usr/bin/env python3
"""Compare deterministic artifacts from two equivalent renderer runs."""

import argparse
import csv
import hashlib
import json
from pathlib import Path
import re


REVISION_FIELDS = {"source", "distribution_sha256", "pdf_note_wrapper_sha256"}
SCREEN_ARTIFACTS = {"highlight.png", "geometry.tsv", "highlight-buttons.tsv",
                    "saved-highlight.png", "saved-highlight-buttons.tsv", "refresh.tsv"}
REVIEW_ARTIFACTS = {
    "action-geometry-review-ratings-clean.png",
    "action-geometry-review-ratings-long-clean.png",
    "action-geometry-review-ratings-long.tsv",
    "action-geometry-review-ratings.tsv",
    "vocabulary-review-after-passage.png",
    "vocabulary-review-back.png",
    "vocabulary-review-book-passage.png",
    "vocabulary-review-controls.tsv",
    "vocabulary-review-excerpt-end.png",
    "vocabulary-review-excerpt-refresh.tsv",
    "vocabulary-review-long-excerpt.png",
    "vocabulary-review-long-word.png",
    "vocabulary-review-scroll.png",
}
ORACLES = {"selection": "rendered-selection-v1", "review": "rendered-vocabulary-review-v1"}
REFRESH_FIELDS = ["cycle", "elapsed_ms", "phase", "mode", "x", "y", "w", "h", "dither"]


def read_run(directory, scene):
    profile = json.loads((directory / "profile.json").read_text(encoding="utf-8"))
    log = (directory / "run.log").read_text(encoding="utf-8", errors="replace")
    if "KINDLE_UI_TEST_OK" not in log.splitlines():
        raise ValueError(f"{directory}: missing successful UI completion")
    for field, length in (("source", 40), ("distribution_sha256", 64)):
        if not re.fullmatch(rf"[0-9a-f]{{{length}}}", profile.get(field, "")):
            raise ValueError(f"{directory}: missing or invalid {field}")
    expected = REVIEW_ARTIFACTS if scene == "review" else SCREEN_ARTIFACTS
    if scene == "review" and profile.get("vocabulary") != "definition":
        raise ValueError(f"{directory}: expected the Vocabulary definition scenario")
    paths = {path.name: path for path in directory.iterdir()
             if path.is_file() and path.suffix in (".png", ".tsv") and path.name != "memory.tsv"
             and (scene == "selection" or path.name in expected)}
    if missing := expected - paths.keys():
        raise ValueError(f"{directory}: missing results {', '.join(sorted(missing))}")
    return profile, paths


def content(path):
    if path.name != "refresh.tsv":
        return path.read_bytes()
    with path.open(newline="", encoding="utf-8") as file:
        reader = csv.reader(file, delimiter="\t")
        if next(reader, None) != REFRESH_FIELDS:
            raise ValueError(f"{path}: unexpected refresh columns")
        rows = list(reader)
    if not rows or any(len(row) != len(REFRESH_FIELDS) for row in rows):
        raise ValueError(f"{path}: missing or malformed refresh requests")
    return "".join("\t".join(row[:1] + row[2:]) + "\n" for row in rows).encode("utf-8")


def compare(before, after, scene="selection"):
    base, base_paths = read_run(before, scene)
    candidate, candidate_paths = read_run(after, scene)
    if mismatched := {key for key in (base.keys() | candidate.keys()) - REVISION_FIELDS
                      if key not in base or key not in candidate or base[key] != candidate[key]}:
        raise ValueError(f"Different run settings: {', '.join(sorted(mismatched))}")
    if base_paths.keys() != candidate_paths.keys():
        delta = base_paths.keys() ^ candidate_paths.keys()
        raise ValueError(f"Different rendered artifact sets: {', '.join(sorted(delta))}")
    hashes = {}
    differences = []
    for name in sorted(base_paths):
        previous = content(base_paths[name])
        current = content(candidate_paths[name])
        if not previous or previous != current:
            differences.append(name)
        hashes[name] = hashlib.sha256(current).hexdigest()
    if differences:
        raise ValueError(f"Different rendered results: {', '.join(differences)}")
    return {
        "comparison": ORACLES[scene],
        "profile": candidate["profile"],
        "appimage_sha256": candidate["appimage_sha256"],
        "base": {key: base.get(key) for key in sorted(REVISION_FIELDS)},
        "candidate": {key: candidate.get(key) for key in sorted(REVISION_FIELDS)},
        "sha256": hashes,
        "normalization": ["refresh.tsv:elapsed_ms"] if "refresh.tsv" in hashes else [],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("base", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--scene", choices=ORACLES, default="selection")
    args = parser.parse_args()
    try:
        print(json.dumps(compare(args.base, args.candidate, args.scene), indent=2))
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"Rendered comparison failed: {error}\n")


if __name__ == "__main__":
    main()
