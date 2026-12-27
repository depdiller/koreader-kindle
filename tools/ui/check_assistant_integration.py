#!/usr/bin/env python3
"""Replay standalone KOAssistant checks against two exact KindleHF packages."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from delivery.proof.fixtures import fixture_sha256
from ui.check_pencil_repair import describe
from ui_test import checked_distribution, git
from ui.observations.assistant_panels import (
    ACTION_FRAMES, ACTION_INPUT, ACTION_PANELS, EXPORT_NAME, HISTORY_CLIPBOARD, HISTORY_EVENTS,
    HISTORY_EXPORT, HISTORY_FRAMES, HISTORY_NOTEBOOK, REPAIR_ASSERTIONS, RETRY_NAME, ROTATION_CASES,
    inspect_actions, inspect_history, inspect_rotation,
)
from ui.observations.assistant_trace import Input, frame as frame, metadata, tsv as tsv


ACTION_CASE = "standalone-actions"
EXPORT_CASE = "history-export-and-reload"
CASES = (ACTION_CASE, EXPORT_CASE, *ROTATION_CASES)
ORACLE = "standalone-assistant-v1"
CASE_NORMALIZATIONS: dict[str, list[str]] = {case: [] for case in CASES}
CASE_NORMALIZATIONS[EXPORT_CASE] = ["notebook:creation-date-and-time"]
ALLOWED_DELTAS: dict[str, list[str]] = {case: [] for case in CASES}
ALLOWED_DELTAS["keep-reply-draft"] = ["history-reply-and-its-owned-passage-survive-rotation"]
ALLOWED_DELTAS["restore-picker-child"] = ["history-export-folder-confirmation-survives-rotation"]
RUNNER = "tools/ui_test.py"
HISTORY_SCENARIO = "tools/ui/assistant-standalone-history.lua"
FIXTURES = (RUNNER, "tools/ui/assistant-standalone.lua", HISTORY_SCENARIO,
            "tools/ui/koassistant-four-actions.lua", "tools/ui/check_assistant_integration.py")


HARNESS = Path(__file__).resolve().parents[2]
PROFILE_NAMES = ("compact", "paperwhite12", "paperwhite12-landscape")
SIDES = ("base", "candidate")


def measure(directory: Path, case: str, profile: str) -> dict[str, object]:
    if case not in CASES:
        raise ValueError(f"Unknown standalone assistant case {case}")
    if case in ROTATION_CASES:
        runs = {side: inspect_rotation(directory / side, case, profile, side == "base") for side in SIDES}
    else:
        inspect = inspect_actions if case == ACTION_CASE else inspect_history
        runs = {side: inspect(directory / side, profile) for side in SIDES}
    base, candidate = [runs[side] for side in SIDES]
    if any(base.metadata[key] != candidate.metadata[key] for key in ("arch", "core", "appimage_sha256")):
        raise ValueError("The two ZIPs used different KOReader renderers")
    if any(base.metadata[key] == candidate.metadata[key] for key in ("source", "distribution_sha256")):
        raise ValueError("Standalone comparison requires two distinct exact ZIPs and revisions")
    if case not in ROTATION_CASES and base.state != candidate.state:
        raise ValueError(f"{case}: observed outcomes differ across the two ZIPs")
    if case not in ROTATION_CASES and base.frames != candidate.frames:
        raise ValueError(f"{case}: rendered frames differ between exact ZIPs")
    return {"oracle": ORACLE, "case": case, "profile": profile,
            "state": {side: run.state for side, run in runs.items()},
            "frames": {side: run.frames for side, run in runs.items()},
            "revisions": {side: {"source": run.metadata["source"],
                                 "distribution_sha256": run.metadata["distribution_sha256"]}
                          for side, run in runs.items()}}


def evidence_files(directory: Path, case: str, side: str) -> tuple[Path, list[Path]]:
    folder = directory / side
    files = [folder / "profile.json"]
    if case == ACTION_CASE:
        names = (ACTION_INPUT, ACTION_PANELS, *ACTION_FRAMES)
    elif case == EXPORT_CASE:
        names = (HISTORY_EVENTS, HISTORY_CLIPBOARD, HISTORY_NOTEBOOK, *HISTORY_FRAMES,
                 HISTORY_EXPORT / EXPORT_NAME, HISTORY_EXPORT / RETRY_NAME)
    elif case == "keep-reply-draft":
        names = (HISTORY_EVENTS, HISTORY_FRAMES[1], "standalone-history-rotated-draft.png")
    else:
        names = (HISTORY_EVENTS, HISTORY_FRAMES[0], "standalone-history-rotated-picker.png", HISTORY_CLIPBOARD)
        if side == "candidate":
            names += (HISTORY_EXPORT / EXPORT_NAME, HISTORY_EXPORT / RETRY_NAME)
    return folder / "run.log", files + [folder / name for name in names]


def build_row(directory: Path, case: str, profile: str, root: Path) -> dict[str, object]:
    comparison = directory / f"{case}.json"
    comparison.write_text(json.dumps(measure(directory, case, profile), ensure_ascii=False, indent=2) + "\n",
                          encoding="utf-8")
    fixture = fixture_sha256(FIXTURES, HARNESS)

    def run(side: str) -> dict[str, object]:
        log, files = evidence_files(directory, case, side)
        data = metadata(log.parent, profile)
        result: dict[str, object] = {
            "status": "pass", "command_or_steps": f"tools/ui/check_assistant_integration.py --run --case {case}",
            "log": describe(log, root), "observables": [describe(path, root) for path in files],
            "distribution_sha256": data["distribution_sha256"], "appimage_sha256": data["appimage_sha256"],
            "koreader_version": data["core"],
            "environment": f"Linux {data['arch']}, SDL {data['width']}x{data['height']} at {data['dpi']} DPI",
        }

        if case in ROTATION_CASES and side == "base":
            result.update(status="expected-fail", assertion=REPAIR_ASSERTIONS[case])
        return result

    repair = case in ROTATION_CASES
    return {"contract": "assistant.history-rotation" if repair else "assistant.integration-modes",
            "case": case, "profile": profile, "mode": "repair" if repair else "parity",
            "input": {"fixture_sha256": fixture}, "base": run("base"), "candidate": run("candidate"),
            "comparison": describe(comparison, root), "oracle_version": ORACLE,
            "normalization": CASE_NORMALIZATIONS[case], "allowed_deltas": ALLOWED_DELTAS[case]}


def run_exact(directory: Path, case: str, profile: str, appimage: Path, timeout: int,
              inputs: tuple[Input, Input]) -> None:
    env = {key: value for key, value in os.environ.items() if not key.startswith("KINDLE_STANDALONE_HISTORY_")}
    if case != ACTION_CASE:
        env["KINDLE_STANDALONE_HISTORY_SCENARIO"] = str(HARNESS / HISTORY_SCENARIO)
    if case in ROTATION_CASES:
        env["KINDLE_STANDALONE_HISTORY_ROTATION"] = ROTATION_CASES[case]
    for side, supplied in zip(SIDES, inputs):
        archive = supplied.archive.resolve(strict=True)
        digest = checked_distribution(archive)
        commit = git("rev-parse", "--verify", "--end-of-options", supplied.ref + "^{commit}").decode().strip()
        output = directory / side
        expected_exit = 1 if case in ROTATION_CASES and side == "base" else 0
        process = subprocess.run([sys.executable, str(HARNESS / RUNNER), "--ref", commit,
                                  "--distribution-zip", str(archive), "--appimage", str(appimage),
                                  "--assistant-standalone", "--profile", profile,
                                  "--timeout", str(timeout), "--output", str(output)],
                                 env=env, stdout=sys.stderr)
        if process.returncode != expected_exit:
            raise ValueError(f"{output}: expected launcher exit {expected_exit}, got {process.returncode}")
        actual = metadata(output, profile)
        if actual["source"] != commit or actual["distribution_sha256"] != digest:
            raise ValueError(f"{output}: runner used a different revision or ZIP")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--case", choices=CASES, required=True)
    parser.add_argument("--profile", choices=PROFILE_NAMES, required=True)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--run", action="store_true", help="Run both exact ZIPs before measuring")
    parser.add_argument("--base-ref")
    parser.add_argument("--candidate-ref")
    parser.add_argument("--base-zip", type=Path)
    parser.add_argument("--candidate-zip", type=Path)
    parser.add_argument("--appimage", type=Path)
    parser.add_argument("--timeout", type=int, default=90)
    args = parser.parse_args()
    exact_args = (args.base_ref, args.base_zip, args.candidate_ref, args.candidate_zip, args.appimage)
    if args.run and not all(exact_args):
        parser.error("--run requires both ZIPs, both refs and the pinned AppImage")
    if not args.run and any(exact_args):
        parser.error("ZIPs, refs and AppImage apply to --run")
    if args.timeout < 1:
        parser.error("--timeout must be positive")
    try:
        root = args.evidence_root.resolve(strict=True)
        directory = args.directory.resolve()
        directory.relative_to(root)
        if args.run:
            directory.mkdir(parents=True, exist_ok=True)
            run_exact(directory, args.case, args.profile, args.appimage.resolve(strict=True), args.timeout,
                      (Input(args.base_ref, args.base_zip), Input(args.candidate_ref, args.candidate_zip)))
        print(json.dumps(build_row(directory, args.case, args.profile, root), indent=2, ensure_ascii=False))
    except (OSError, KeyError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Standalone KOAssistant failed: {error}\n")


if __name__ == "__main__":
    main()
