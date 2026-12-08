#!/usr/bin/env python3
"""Verify that KOAssistant startup and file actions release an early-closed Reader."""

import argparse
from collections.abc import Sequence
import hashlib
import json
from pathlib import Path
import sys
import tempfile
from typing import TypedDict
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test

CONTRACT = "assistant.startup-retention"
CASE = "close-before-registration"
ORACLE = "assistant-startup-v1"
FAILURE = "CLOSED_READER_RETAINED_BY_FILE_DIALOG_REGISTRATION"
DELTAS = ["cancel-registration-on-reader-close", "bind-file-actions-to-active-plugin"]
NORMALIZATION = ["flush-luajit-traces-before-weak-reachability"]
ASSETS = Path(__file__).resolve().parent
FILES = (Path(__file__), Path(ui_test.__file__), ASSETS / "assistant-startup.lua", ASSETS / "koassistant-four-actions.lua")
Record = tuple[str, ...]


class Artifact(TypedDict):
    path: str
    sha256: str


class RunEvidence(TypedDict):
    status: str
    command_or_steps: str
    log: Artifact
    observables: list[Artifact]
    distribution_sha256: str
    appimage_sha256: str
    koreader_version: str
    environment: str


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


class RenderEnvironment(TypedDict):
    profile: str
    width: int
    height: int
    dpi: int
    arch: str
    appimage_sha256: str
    core: str


class Observation(TypedDict):
    revision: str
    distribution_sha256: str
    environment: RenderEnvironment
    states: dict[str, list[Record]]


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def artifact(path: Path, root: Path) -> Artifact:
    return {"path": path.resolve(strict=True).relative_to(root).as_posix(), "sha256": ui_test.dependencies.sha256(path)}


def fixture_digest() -> str:
    return hashlib.sha256(b"".join(hashlib.sha256(path.read_bytes()).digest() for path in FILES)).hexdigest()


def read_trace(path: Path) -> dict[str, list[Record]]:
    trace: dict[str, list[Record]] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        event, *fields = line.split("\t")
        require(bool(event and fields), f"Invalid startup observation: {line!r}")
        trace.setdefault(event, []).append(tuple(fields))
    return trace


def check_trace(path: Path, failing: bool) -> dict[str, list[Record]]:
    trace = read_trace(path)
    schedules = trace.pop("schedule")
    require(schedules == [(owner, delay) for owner in ("direct", "manager", "ordinary", "manager-after-ordinary")
                          for delay in ("0.5", "2", "5")],
            f"Missing or reordered file registration deadlines: {schedules}")
    routes = trace.pop("reader")
    require(routes == [("direct", "true"), ("ordinary", "true")], f"Both open routes must reach a real Reader: {routes}")
    before = trace.pop("before-close")
    require(before == [("direct", "5"), ("ordinary", "0.5,2,5")],
            f"Close must exercise queued work after a retry and before the first attempt: {before}")
    after = trace.pop("after-close")
    pending = dict(before)
    require(after == [(route, pending[route] if failing else "", "true", "true")
                      for route in ("direct", "ordinary")],
            f"Reader close did not detach the UI and {'reproduce' if failing else 'cancel'} its queued work: {after}")
    attempts = trace.pop("attempt")
    expected_attempts = {
        "direct": [("1", "true", "false", "true"), ("2", "true", "true", "true")],
        "ordinary": [],
    }
    if failing:
        expected_attempts["direct"].append(("3", "false", "true", "true"))
        expected_attempts["ordinary"] = [("1", "false", "false", "true"),
                                        ("2", "false", "true", "true"), ("3", "false", "true", "true")]
    for manager in ("manager", "manager-after-ordinary"):
        expected_attempts[manager] = [("1", "true", "false", "true"),
                                      ("2", "true", "true", "true"), ("3", "true", "true", "true")]
    for owner, expected in expected_attempts.items():
        require([entry[1:] for entry in attempts if entry[0] == owner] == expected,
                f"Unexpected registration attempts for {owner}: {attempts}")
    require(len(attempts) == sum(map(len, expected_attempts.values())), f"Unexpected registration owner: {attempts}")
    collections = trace.pop("collect")
    expected_gc = [(route, checkpoint, retained, retained, pending[route] if failing and checkpoint == "early" else "")
                   for route in ("direct", "ordinary") for checkpoint in ("early", "late")
                   for retained in (str(failing and (checkpoint == "early" or route == "direct")).lower(),)]
    require(collections == expected_gc, f"Closed Reader or plugin has unexpected retained state: {collections}")
    history = trace.pop("history")
    require(history == [("direct", "true", "true")], f"The active Reader lost its History action or file: {history}")
    file_dialog = trace.pop("file-dialog")
    owner = "closed-direct-reader" if failing else "active-manager"
    require(file_dialog == [(owner, "true")], f"Unexpected owner or file for the FileManager action: {file_dialog}")
    multi_select = trace.pop("multi-select")
    require(multi_select == [(owner, "2", "true")],
            f"The multi-select callback lost its active FileManager or selected files: {multi_select}")
    require(not trace, f"Unexpected startup observations: {sorted(trace)}")
    return {"schedules": schedules, "reader_routes": routes, "before_close": before, "after_close": after,
            "attempts": attempts, "collected_state": collections, "reader_history": history,
            "file_dialog": file_dialog, "multi_select": multi_select}


def run(ref: str | None, archive: Path | None, appimage: Path, profile: str, output: Path, timeout: int) -> None:
    digest = fixture_digest()
    source = ["--ref", ref, "--distribution-zip", str(archive)] if archive and ref else ["--worktree"]
    argv = ["ui_test.py", *source, "--appimage", str(appimage), "--profile", profile,
            "--output", str(output), "--timeout", str(timeout), "--cycles", "1"]
    with tempfile.TemporaryDirectory(prefix="assistant-startup-") as directory:
        assets = Path(directory)
        for name in ("koassistant-four-actions.lua", "quote-scroll.lua"):
            (assets / name).symlink_to(ASSETS / name)
        (assets / "highlight.lua").symlink_to(ASSETS / "assistant-startup.lua")
        with patch.object(ui_test, "ASSETS", assets), patch.object(sys, "argv", argv):
            ui_test.main()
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
