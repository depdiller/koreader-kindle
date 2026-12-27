#!/usr/bin/env python3
"""Verify that KOAssistant startup and file actions release an early-closed Reader."""

import argparse
from collections.abc import Sequence
import json
from pathlib import Path
import sys
import shutil
from typing import TypedDict
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from delivery.proof.fixtures import fixture_sha256
import ui_test
from ui.observations.assistant_retention import Observation, RenderEnvironment, check_trace
from ui.observations.evidence import Artifact, RunEvidence, artifact, require


CONTRACT = "assistant.startup-retention"
CASE = "close-before-registration"
ORACLE = "assistant-startup-v1"
FAILURE = "CLOSED_READER_RETAINED_BY_FILE_DIALOG_REGISTRATION"
DELTAS = ["cancel-registration-on-reader-close", "bind-file-actions-to-active-plugin"]
NORMALIZATION = ["flush-luajit-traces-before-weak-reachability"]
ASSETS = Path(__file__).resolve().parent
FILES = (Path(__file__), Path(ui_test.__file__), ASSETS / "assistant-startup.lua", ASSETS / "koassistant-four-actions.lua")


class FailedRun(RunEvidence):
    assertion: str


class Result(TypedDict):
    contract: str
    case: str
    profile: str
    mode: str
    input: dict[str, str]
    base: FailedRun
    candidate: RunEvidence
    comparison: Artifact
    oracle_version: str
    normalization: list[str]
    allowed_deltas: list[str]


def fixture_digest() -> str:
    return fixture_sha256(FILES)


def run(ref: str | None, archive: Path | None, appimage: Path, profile: str, output: Path, timeout: int) -> None:
    digest = fixture_digest()
    source = ["--ref", ref, "--distribution-zip", str(archive)] if archive and ref else ["--worktree"]
    argv = ["ui_test.py", *source, "--appimage", str(appimage), "--profile", profile,
            "--output", str(output), "--timeout", str(timeout), "--cycles", "1"]
    with patch.object(sys, "argv", argv):
        ui_test.main(install_probe=lambda path: shutil.copyfile(ASSETS / "assistant-startup.lua", path))
    require(digest == fixture_digest(), "Assistant startup fixture changed during the run")
    (output / "assistant-startup-runner.json").write_text(json.dumps(
        {"case": CASE, "oracle": ORACLE, "fixture_sha256": digest}) + "\n", encoding="utf-8")


def evidence_files(directory: Path) -> tuple[Path, list[Path]]:
    return directory / "run.log", [directory / name for name in
                                  ("profile.json", "assistant-startup-runner.json", "assistant-startup.tsv")]


def _measure(directory: Path, ref: str, archive: Path, profile: str, failing: bool) -> Observation:
    log, (profile_path, provenance, trace) = evidence_files(directory)
    require(json.loads(provenance.read_text(encoding="utf-8")) ==
            {"case": CASE, "oracle": ORACLE, "fixture_sha256": fixture_digest()}, f"{directory}: wrong harness")
    meta = json.loads(profile_path.read_text(encoding="utf-8"))
    digest = ui_test.checked_distribution(archive)
    commit = ui_test.git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").decode().strip()
    width, height, dpi = ui_test.PROFILES[profile]
    require((meta["source"], meta["distribution_sha256"], meta["profile"], meta["cycles"],
             meta["width"], meta["height"], meta["dpi"], meta["first_book_open"]) ==
            (commit, digest, profile, 1, width, height, dpi, None), f"{directory}: wrong revision, archive, viewport or route")
    require(meta["appimage_sha256"] == ui_test.APPIMAGE_SHA256[meta["core"]][meta["arch"]], f"{directory}: wrong renderer")
    lines = log.read_text(encoding="utf-8").splitlines()
    require(lines.count("KINDLE_UI_TEST_OK") == 1 and not any("stack traceback:" in line for line in lines),
            f"{directory}: startup scenario did not finish cleanly")
    environment: RenderEnvironment = {
        "profile": profile, "width": width, "height": height, "dpi": dpi, "arch": meta["arch"],
        "appimage_sha256": meta["appimage_sha256"], "core": meta["core"],
    }
    return {"revision": commit, "distribution_sha256": digest, "environment": environment,
        "states": check_trace(trace, failing)}


def measure(directory: Path, profile: str, base_zip: Path, base_ref: str,
            candidate_zip: Path, candidate_ref: str) -> dict[str, Observation]:
    base = _measure(directory / "base", base_ref, base_zip, profile, True)
    candidate = _measure(directory / "candidate", candidate_ref, candidate_zip, profile, False)
    require(base["distribution_sha256"] != candidate["distribution_sha256"], "Expected distinct KindleHF archives")
    require(base["environment"] == candidate["environment"], "Both startup runs must share the renderer")
    return {"base": base, "candidate": candidate}


def build_row(directory: Path, profile: str, root: Path, base_zip: Path, base_ref: str,
              candidate_zip: Path, candidate_ref: str, *, write: bool = False) -> Result:
    measured = measure(directory, profile, base_zip, base_ref, candidate_zip, candidate_ref)
    comparison = directory / "assistant-startup.json"
    report = json.dumps({"oracle": ORACLE, **measured}, indent=2) + "\n"
    if write:
        comparison.write_text(report, encoding="utf-8")
    else:
        require(json.loads(comparison.read_text(encoding="utf-8")) == json.loads(report),
                f"{comparison}: stored comparison differs from remeasured startup evidence")

    def evidence(side: str) -> RunEvidence:
        result = measured[side]
        log, files = evidence_files(directory / side)
        env = result["environment"]
        return {
            "status": "expected-fail" if side == "base" else "pass",
            "command_or_steps": f"tools/ui/check_assistant_startup.py run --ref {result['revision']} --profile {profile}",
            "log": artifact(log, root), "observables": [artifact(filename, root) for filename in files],
            "distribution_sha256": result["distribution_sha256"], "appimage_sha256": env["appimage_sha256"],
            "koreader_version": env["core"], "environment": f"Linux {env['arch']}, SDL {env['width']}x{env['height']} at {env['dpi']} DPI",
        }

    baseline: FailedRun = {**evidence("base"), "assertion": FAILURE}
    return {"contract": CONTRACT, "case": CASE, "profile": profile, "mode": "repair",
            "input": {"fixture_sha256": fixture_digest()}, "base": baseline, "candidate": evidence("candidate"),
            "comparison": artifact(comparison, root), "oracle_version": ORACLE,
            "normalization": NORMALIZATION, "allowed_deltas": DELTAS}


def main(argv: Sequence[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    runner = commands.add_parser("run")
    verify = commands.add_parser("compare")
    for command in (runner, verify):
        command.add_argument("--profile", required=True, choices=ui_test.PROFILES)
    source = runner.add_mutually_exclusive_group(required=True)
    source.add_argument("--distribution-zip", type=Path)
    source.add_argument("--worktree", action="store_true", help="development run without release evidence")
    runner.add_argument("--ref")
    runner.add_argument("--appimage", required=True, type=Path)
    runner.add_argument("--output", required=True, type=Path)
    runner.add_argument("--timeout", type=int, default=120)
    verify.add_argument("directory", type=Path)
    verify.add_argument("--evidence-root", required=True, type=Path)
    for side in ("base", "candidate"):
        verify.add_argument(f"--{side}-ref", required=True)
        verify.add_argument(f"--{side}-zip", required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        if args.command == "run":
            require(bool(args.ref) != args.worktree, "An exact archive run requires --ref")
            run(args.ref, args.distribution_zip, args.appimage, args.profile, args.output, args.timeout)
        else:
            print(json.dumps(build_row(args.directory, args.profile, args.evidence_root.resolve(strict=True),
                                       args.base_zip, args.base_ref, args.candidate_zip, args.candidate_ref,
                                       write=True), indent=2))
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f"Assistant startup evidence failed: {error}\n")


if __name__ == "__main__":
    main()
