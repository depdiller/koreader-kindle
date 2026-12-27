#!/usr/bin/env python3
"""Verify EPUB, PDF and X-Ray interaction parity against exact KindleHF ZIPs."""

import argparse
from collections.abc import Sequence
import json
import math
import os
from pathlib import Path
import sys
import tempfile
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from delivery.proof.fixtures import fixture_sha256
import ui_test
from ui.observations.evidence import Result, RunEvidence, artifact, require
from ui.observations.reader_trace import CASES, ROTATED as ROTATED, check_trace


CONTRACT = "ui.reader-variants"
ORACLE = "reader-variants-v2"
SHARED_ASSETS = ("bb8-upload.lua", "highlight.lua", "koassistant-four-actions.lua", "quote-scroll.lua")
NORMALIZATION = [
    "Collapse whitespace in gesture selection text and compare EPUB logical positions and annotation endpoints",
    "Compare PNG bytes, active viewport, occupied menu geometry and observed refresh mode and region clipped to the viewport",
    "Compare the reopened EPUB Book note and saved PDF menu inside their actual frames and retain the full Reader screenshots",
    "Compare X-Ray layout, actual Dictionary text and Reader position after closed Details are collected",
    "Check the live PDF Dictionary frame is on-screen, and compare the dispatched and painted anchor coordinates independently of header height",
]


def fixture_digest(case: str) -> str:
    return fixture_sha256(("tools/ui/check_reader_variants.py", "tools/ui_test.py", "tools/ui/reader-variants.lua",
                           f"tools/ui/{CASES[case]}.lua", *(f"tools/ui/{asset}" for asset in SHARED_ASSETS)))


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
