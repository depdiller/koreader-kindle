#!/usr/bin/env python3
"""Replay KOAssistant's reading-history picker and composer utilities on exact distributions."""

import argparse
from collections.abc import Mapping
import json
from pathlib import Path
import platform
import subprocess
import sys
from typing import Any, Literal, TypedDict
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test
from ui.check_assistant_integration import PROFILE_NAMES, SIDES
from ui.observations.book_picker import (
    FIXTURES as FIXTURES, READER_FIXTURE, SCENARIO, describe, fixture_digest, observe,
)
from ui.observations.evidence import Artifact


CONTRACT = "assistant.book-picker"
CASE = "multi-book-selection-and-filters"
ORACLE = "assistant-book-picker-sdl-v1"
NORMALIZATION = ["recorded-book-path:relative-to-picker-books"]


class Fixture(TypedDict):
    fixture_sha256: str


class RunEvidence(TypedDict):
    status: Literal["pass"]
    command_or_steps: str
    log: Artifact
    observables: list[Artifact]
    distribution_sha256: str
    appimage_sha256: str
    koreader_version: str
    environment: str


class Row(TypedDict):
    contract: str
    case: str
    profile: str
    mode: Literal["parity"]
    input: Fixture
    base: RunEvidence
    candidate: RunEvidence
    comparison: Artifact
    oracle_version: str
    normalization: list[str]
    allowed_deltas: list[str]


def exercise(directory: Path, profile: str, source: str, archive: Path, appimage: Path) -> None:
    directory = directory.resolve()
    directory.mkdir(parents=True)
    args = ui_test.argument_parser().parse_args([
        "--ref", source, "--distribution-zip", str(archive), "--appimage", str(appimage),
        "--profile", profile, "--cycles", "1", "--output", str(directory), "--assistant-chat", "en",
    ])
    launch = subprocess.run
    before = fixture_digest()

    def audit(command: list[str], *args: Any, **kwargs: Any) -> subprocess.CompletedProcess:
        if isinstance(command, list) and command[0] == "./reader.lua":
            kwargs["env"] = dict(kwargs["env"], KINDLE_ASSISTANT_CHAT_SCENARIO=str(ui_test.ASSETS / SCENARIO))
            (directory / READER_FIXTURE).write_bytes(Path(command[1]).read_bytes())
        return launch(command, *args, **kwargs)

    core = json.loads(ui_test.git("show", f"{source}:{ui_test.dependencies.LOCK.as_posix()}"))["kindlehf"]
    appimage_digest = ui_test.APPIMAGE_SHA256[core["version"]][platform.machine()]
    distribution = ui_test.checked_distribution(archive)
    with patch.object(subprocess, "run", audit):
        ui_test.exercise(args, directory, core, source, appimage_digest, distribution)
    if fixture_digest() != before:
        raise ValueError("Book picker fixtures changed during the run")
    (directory / "fixture.sha256").write_text(before + "\n", encoding="ascii")


def build_row(
    directory: Path, profile: str, root: Path, archives: Mapping[str, Path], refs: Mapping[str, str],
    *, write: bool = False,
) -> Row:
    root = root.resolve(strict=True)
    directory = directory.resolve(strict=True)
    prefix = directory.relative_to(root)
    observations = {side: observe(directory / side, profile, refs[side], archives[side], directory) for side in SIDES}
    base, candidate = observations["base"], observations["candidate"]
    render_keys = ("profile", "width", "height", "dpi", "core", "arch", "appimage_sha256")
    if (any(base["runtime"][key] != candidate["runtime"][key] for key in render_keys)
            or base["controls"] != candidate["controls"]
            or base["reader_input_sha256"] != candidate["reader_input_sha256"]):
        raise ValueError("Book picker input, renderer or measured control geometry changed between distributions")
    fixture = fixture_digest()
    report = {"oracle": ORACLE, "fixture_sha256": fixture, "case": CASE, "profile": profile, "runs": observations}
    comparison = directory / "comparison.json"
    if write:
        comparison.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    elif json.loads(comparison.read_bytes()) != report:
        raise ValueError("Stale Book Picker comparison")

    def evidence(side: str) -> RunEvidence:
        result = observations[side]
        environment = result["runtime"]
        observables: list[Artifact] = [
            {"path": (prefix / artifact["path"]).as_posix(), "sha256": artifact["sha256"]}
            for artifact in result["artifacts"]
        ]
        return {"status": "pass", "command_or_steps": "tools/ui/check_assistant_book_picker.py with --appimage",
                "log": describe(directory / side / "run.log", root), "observables": observables,
                "distribution_sha256": environment["distribution_sha256"],
                "appimage_sha256": environment["appimage_sha256"], "koreader_version": environment["core"],
                "environment": f"Linux {environment['arch']} SDL {profile}"}

    return {"contract": CONTRACT, "case": CASE, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": fixture}, "base": evidence("base"), "candidate": evidence("candidate"),
            "comparison": describe(comparison, root), "oracle_version": ORACLE,
            "normalization": NORMALIZATION, "allowed_deltas": []}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--profile", choices=PROFILE_NAMES, required=True)
    parser.add_argument("--evidence-root", type=Path, required=True)
    for side in SIDES:
        parser.add_argument("--" + side, required=True)
        parser.add_argument("--" + side + "-zip", required=True, type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--appimage", type=Path, help="execute both exact distributions")
    mode.add_argument("--record", action="store_true", help="write the comparison and row from previous runs")
    args = parser.parse_args()
    try:
        refs = {side: ui_test.git("rev-parse", "--verify", "--end-of-options",
                                 getattr(args, side) + "^{commit}").decode().strip() for side in SIDES}
        archives = {side: getattr(args, side + "_zip").resolve(strict=True) for side in SIDES}
        if args.appimage:
            for side in SIDES:
                exercise(args.directory / side, args.profile, refs[side], archives[side], args.appimage)
            return
        row = build_row(args.directory, args.profile, args.evidence_root, archives, refs, write=args.record)
        output = args.directory / "row.json"
        if args.record:
            output.write_text(json.dumps(row, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        elif json.loads(output.read_bytes()) != row:
            raise ValueError("Stale Book Picker evidence row")
    except (OSError, KeyError, TypeError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Book Picker evidence failed: {error}\n")


if __name__ == "__main__":
    main()
