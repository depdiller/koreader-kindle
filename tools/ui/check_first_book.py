#!/usr/bin/env python3
"""Verify reading state and rendered pages across clean starts, updates and rollbacks."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ui_test import APPIMAGE_SHA256, PROFILES, checked_distribution
from ui.check_pencil_repair import describe


ORACLE = "first-book-update-rollback-v2"
FIXTURES = ("tools/ui_test.py", "tools/ui/first-book.lua")
FORMATS = ("epub", "pdf")


def inspect(directory, profile, format_name, candidate, baseline=None):
    metadata = json.loads((directory / "profile.json").read_bytes())
    width, height, dpi = PROFILES[profile]
    renderer = APPIMAGE_SHA256[metadata["core"]][metadata["arch"]]
    expected_metadata = {
        "profile": profile, "width": width, "height": height, "dpi": dpi,
        "appimage_sha256": renderer, "first_book_open": format_name, **candidate,
    }
    settings = ("upgrade_from", "upgrade_from_distribution_sha256")
    if baseline:
        expected_metadata.update(zip(settings, (baseline["source"], baseline["distribution_sha256"])))
    if any(metadata.get(key) != value for key, value in expected_metadata.items()):
        raise ValueError(f"{directory}: run does not match the requested ZIP, renderer or profile")
    if not baseline and any(key in metadata for key in settings):
        raise ValueError(f"{directory}: clean run unexpectedly used a previous install")

    log = (directory / "run.log").read_bytes()
    if log.splitlines().count(b"KINDLE_UI_TEST_OK") != (3 if baseline else 2):
        raise ValueError(f"{directory}: missing successful process completions")
    if re.search(rb"^.*(?: ERROR | CRITICAL |stack traceback:)", log, re.MULTILINE):
        raise ValueError(f"{directory}: unexpected error during first-book replay")
    first = 2 if format_name == "epub" else 3
    if (directory / "first-book-position.tsv").read_text().split() != ["1", str(first)]:
        raise ValueError(f"{directory}: initial page turn was not saved")
    expected = [
        ["open", str(first), "Anchorage", "false"],
        ["resume", str(first), "Anchorage", "false"],
    ]
    if baseline:
        expected += [
            ["update", str(first + 1), "Anchorage", "true"],
            ["rollback", str(first + 1), "Anchorage", "true"],
        ]
    rows = [line.split("\t") for line in (directory / "first-book-state.tsv").read_text().splitlines()]
    if rows != expected:
        raise ValueError(f"{directory}: reading position, annotation or option did not survive")

    names = ["first-book", "first-book-turn", "first-book-resume"]
    pairs = [["first-book-turn", "first-book-resume"]]
    if baseline:
        names += ["first-book-update-turn", "first-book-rollback"]
        pairs.append(["first-book-update-turn", "first-book-rollback"])
    hashes = {}
    for name in names:
        png = (directory / (name + ".png")).read_bytes()
        if (len(png) < 33 or png[:16] != b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR"
                or struct.unpack(">II", png[16:24]) != (width, height)):
            raise ValueError(f"{directory}: invalid screenshot for {name}")
        hashes[name] = hashlib.sha256(png).hexdigest()
    turned_frames = ["first-book", "first-book-turn"]
    if baseline:
        turned_frames.append("first-book-update-turn")
    if len({hashes[name] for name in turned_frames}) != len(turned_frames):
        raise ValueError(f"{directory}: page turns did not change the rendered page")
    for before, after in pairs:
        if hashes[before] != hashes[after]:
            raise ValueError(f"{directory}: screenshots differ for {before} and {after}")
    return {"core": metadata["core"], "arch": metadata["arch"], "appimage_sha256": renderer,
            "state": rows, "equal_frames": pairs, "png_sha256": hashes,
            "log_sha256": hashlib.sha256(log).hexdigest()}


def measure(directory, profile, baseline, candidate):
    result = {"oracle": ORACLE, "profile": profile, "base": baseline, "candidate": candidate, "runs": {}}
    environments = set()
    for format_name in FORMATS:
        for prefix, revision, previous in (("base-first-book", baseline, None),
                                           ("first-book", candidate, None),
                                           ("upgrade", candidate, baseline)):
            name = f"{prefix}-{format_name}"
            run = inspect(directory / name, profile, format_name, revision, previous)
            result["runs"][name] = run
            environments.add((run["core"], run["arch"], run["appimage_sha256"]))
        before = result["runs"][f"base-first-book-{format_name}"]
        after = result["runs"][f"first-book-{format_name}"]
        if before["png_sha256"] != after["png_sha256"] or before["state"] != after["state"]:
            raise ValueError(f"Clean reading state or pixels changed for {format_name}")
    if len(environments) != 1:
        raise ValueError("Runs used different rendering environments")
    return result


def evidence_files(directory, side):
    prefixes = ("base-first-book",) if side == "base" else ("first-book", "upgrade")
    log = directory / f"{prefixes[0]}-epub/run.log"
    additional = []
    for prefix in prefixes:
        for format_name in FORMATS:
            run = directory / f"{prefix}-{format_name}"
            files = ["profile.json", "run.log", "first-book-position.tsv", "first-book-state.tsv",
                     "first-book.png", "first-book-turn.png", "first-book-resume.png"]
            if prefix == "upgrade":
                files.extend(("first-book-update-turn.png", "first-book-rollback.png"))
            additional.extend(run / name for name in files if run / name != log)
    return log, additional


def build_row(directory, profile, baseline, candidate, root):
    measured = measure(directory, profile, baseline, candidate)
    comparison = directory / "first-book-evidence.json"
    comparison.write_text(json.dumps(measured, indent=2) + "\n", encoding="utf-8")
    sha = hashlib.sha256()
    harness = Path(__file__).resolve().parents[2]
    for path in FIXTURES:
        sha.update(hashlib.sha256((harness / path).read_bytes()).digest())

    def run(side, revision):
        log, files = evidence_files(directory, side)
        metadata = json.loads((log.parent / "profile.json").read_bytes())
        return {
            "status": "pass", "command_or_steps": "tools/ui_test.py --first-book-open epub|pdf and upgrade replay",
            "log": describe(log, root), "observables": [describe(path, root) for path in files],
            "distribution_sha256": revision["distribution_sha256"], "appimage_sha256": metadata["appimage_sha256"],
            "koreader_version": metadata["core"],
            "environment": f"Linux {metadata['arch']}, SDL {metadata['width']}x{metadata['height']} at {metadata['dpi']} DPI",
        }

    return {
        "contract": "release.package", "case": "first-book-open", "profile": profile, "mode": "parity",
        "input": {"fixture_sha256": sha.hexdigest()}, "base": run("base", baseline),
        "candidate": run("candidate", candidate), "comparison": describe(comparison, root),
        "oracle_version": ORACLE, "normalization": [], "allowed_deltas": [],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--profile", required=True, choices=PROFILES)
    parser.add_argument("--evidence-root", type=Path, help="emit a catalog row relative to this directory")
    for name in ("base", "candidate"):
        parser.add_argument(f"--{name}", required=True, help="full commit ID")
        parser.add_argument(f"--{name}-zip", required=True, type=Path)
    args = parser.parse_args()
    try:
        baseline = {"source": args.base, "distribution_sha256": checked_distribution(args.base_zip)}
        candidate = {"source": args.candidate, "distribution_sha256": checked_distribution(args.candidate_zip)}
        if args.evidence_root:
            result = build_row(args.directory, args.profile, baseline, candidate, args.evidence_root.resolve(strict=True))
        else:
            result = measure(args.directory, args.profile, baseline, candidate)
        print(json.dumps(result, indent=2))
    except (OSError, KeyError, ValueError) as error:
        parser.exit(1, f"First-book evidence failed: {error}\n")


if __name__ == "__main__":
    main()
