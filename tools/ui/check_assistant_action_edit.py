#!/usr/bin/env python3
"""Exercise the custom action editor and cold offline request on an exact distribution."""

import argparse
import json
from pathlib import Path
import platform
import subprocess
import sys
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test
from ui.check_pencil_repair import describe
from ui.observations.action_backup import compact_evidence
from ui.observations.action_settings import (
    FILES as FILES, FIXTURE, SNAPSHOTS, fixture_digest, observe, verify_pinned,
)
from ui.observations.evidence import require


CONTRACT = "assistant.action-repair"
CASE = "custom-action-rename"
ORACLE = "assistant-action-edit-v1"
ASSERTION = "ACTION_RENAME_LOSES_NEVER_AND_DICTIONARY_VIEW"
DELTAS = ["preserve-explicit-web-search-opt-out", "preserve-dictionary-view"]
SIDE_NAMES = ("base", "candidate")


def exercise(output, profile, source, archive, appimage, *, pinned=False):
    output = output.absolute()
    output.mkdir(parents=True)
    source_opt = ["--ref", source] if archive else ["--worktree"]
    archive_opt = ["--distribution-zip", str(archive)] if archive else []
    args = ui_test.argument_parser().parse_args([*source_opt, *archive_opt,
        "--menu-design", "project", "--appimage", str(appimage), "--profile", profile,
        "--cycles", "1", "--output", str(output)])
    launch = subprocess.run

    def audit(command, *args, **kwargs):
        if not isinstance(command, list) or command[0] != "./reader.lua":
            return launch(command, *args, **kwargs)
        env = kwargs["env"].copy()
        (Path(env["KO_HOME"]) / "patches/299-ui-test.lua").write_bytes(FIXTURE.read_bytes())
        env["KINDLE_ACTION_EDIT_PHASE"] = "write"
        if pinned:
            env["KINDLE_ACTION_EDIT_SCENARIO"] = "pinned"
        launch(command, *args, **{**kwargs, "env": env}).check_returncode()
        env["KINDLE_ACTION_EDIT_PHASE"] = "read"
        return launch(command, *args, **{**kwargs, "env": env})

    fixture = fixture_digest()
    core = json.loads(ui_test.git("show", f"{source}:{ui_test.dependencies.LOCK.as_posix()}"))["kindlehf"]
    digest = ui_test.APPIMAGE_SHA256[core["version"]][platform.machine()]
    distribution = ui_test.checked_distribution(archive) if archive else None
    with patch.object(subprocess, "run", audit):
        ui_test.exercise(args, output, core, source, digest, distribution)
    if fixture_digest() != fixture:
        raise ValueError("Fixtures changed during the scenario")
    (output / "runner.json").write_text(json.dumps({"source": source, "profile": profile,
            "distribution_sha256": distribution, "fixture_sha256": fixture}) + "\n")


def evidence_files(directory: Path) -> list[Path]:
    names = ("runner.json", "profile.json", "write.tsv", "read.tsv", "request.json", "assistant-settings.png")
    return [directory / name for name in (*names, *(stage + ".lua" for stage in SNAPSHOTS))]


def build_row(directory: Path, profile: str, root: Path, base_zip: Path, base_ref: str,
              candidate_zip: Path, candidate_ref: str, *, write: bool = False) -> dict:
    runs = {"base": observe(directory / "base", profile, base_ref, base_zip, regression=True),
            "candidate": observe(directory / "candidate", profile, candidate_ref, candidate_zip, regression=False)}
    require(runs["base"]["environment"] == runs["candidate"]["environment"], "Different renderers or profiles")
    supplemental = {side: [] for side in SIDE_NAMES}
    if profile == "compact":
        for side, ref, archive in (("base", base_ref, base_zip), ("candidate", candidate_ref, candidate_zip)):
            runs[side]["additional"], supplemental[side] = compact_evidence(
                directory, side, ref, archive, runs[side]["environment"])
    comparison = directory / (CASE + ".json")
    measured = {"oracle": ORACLE, "fixture_sha256": fixture_digest(), "runs": runs}
    if write:
        comparison.write_text(json.dumps(measured, indent=2) + "\n")
    else:
        require(json.loads(comparison.read_bytes()) == measured, "The action comparison is stale")

    def evidence(side: str) -> dict:
        run = runs[side]
        folder = directory / side
        env = run["environment"]
        result = {"status": "pass", "command_or_steps": f"tools/ui/check_assistant_action_edit.py run --profile {profile}",
                  "log": describe(folder / "run.log", root),
                  "observables": [describe(file, root) for file in (*evidence_files(folder), *supplemental[side])],
                  "distribution_sha256": run["distribution_sha256"], "appimage_sha256": env["appimage_sha256"],
                  "environment": f"Linux {env['arch']} SDL {profile}", "koreader_version": env["core"]}
        if side == "base":
            result.update(status="expected-fail", assertion=ASSERTION)
        return result

    return {"contract": CONTRACT, "case": CASE, "profile": profile, "mode": "repair",
            "input": {"fixture_sha256": measured["fixture_sha256"]}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root), "oracle_version": ORACLE,
            "normalization": ["ignore isolated KO_HOME only in the settings header"], "allowed_deltas": DELTAS}


def source_ref(ref: str) -> str:
    return ui_test.git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").decode().strip()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    run = commands.add_parser("run")
    compare = commands.add_parser("compare")
    for command in (run, compare):
        command.add_argument("--profile", choices=ui_test.PROFILES, required=True)
    run.add_argument("--output", type=Path, required=True)
    run.add_argument("--ref", required=True)
    source = run.add_mutually_exclusive_group(required=True)
    source.add_argument("--distribution-zip", type=Path)
    source.add_argument("--worktree", action="store_true", help="development run without release evidence")
    run.add_argument("--appimage", type=Path, required=True)
    run.add_argument("--expect-regression", action="store_true")
    run.add_argument("--pinned", action="store_true", help="delete another action, then invoke a saved pin")
    compare.add_argument("directory", type=Path)
    compare.add_argument("--evidence-root", type=Path, required=True)
    for side in SIDE_NAMES:
        compare.add_argument("--" + side + "-ref", required=True)
        compare.add_argument("--" + side + "-zip", required=True, type=Path)
    args = parser.parse_args()
    try:
        if args.command == "run":
            ref = source_ref(args.ref)
            exercise(args.output, args.profile, ref, args.distribution_zip, args.appimage, pinned=args.pinned)
            if args.pinned:
                verify_pinned(args.output, args.profile, args.expect_regression)
            else:
                observe(args.output, args.profile, ref, args.distribution_zip, args.expect_regression)
        else:
            row = build_row(args.directory, args.profile, args.evidence_root.resolve(strict=True), args.base_zip, source_ref(args.base_ref),
                            args.candidate_zip, source_ref(args.candidate_ref), write=True)
            (args.directory / ("row-" + CASE + ".json")).write_text(json.dumps(row, indent=2) + "\n")
    except (OSError, KeyError, ValueError, TypeError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Custom action editor evidence failed: {error}\n")


if __name__ == "__main__":
    main()
