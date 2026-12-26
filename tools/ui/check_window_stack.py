#!/usr/bin/env python3
"""Verify exact KOReader window removal and document teardown in two KindleHF ZIPs."""

import argparse
from collections.abc import Sequence
import hashlib
import json
import os
from pathlib import Path
import sys
import tempfile
from typing import TypedDict
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test

CONTRACT = "windows.stack"
CASE = "close-in-order"
ORACLE = "window-stack-v1"
FIXTURES = ("tools/ui_test.py", "tools/ui/koassistant-four-actions.lua", "tools/ui/highlight.lua", "tools/ui/quote-scroll.lua",
            "tools/ui/window-stack.lua", "tools/ui/check_window_stack.py")
NORMALIZATION = [
    "window-stack.tsv: compare named stack order, positions, profile geometry and teardown state",
    "Exclude transient weak references to closed widgets at an arbitrary GC point if they have no path to the Reader",
]
STACKS = {"translate": ("translation", "original", "menu", "find"),
          "dictionary": ("dictionary", "card", "passage"),
          "assistant": ("assistant", "selection")}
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


class Result(TypedDict):
    contract: str
    case: str
    profile: str
    mode: str
    input: dict[str, str]
    base: RunEvidence
    candidate: RunEvidence
    comparison: Artifact
    oracle_version: str
    normalization: list[str]
    allowed_deltas: list[str]


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def artifact(path: Path, root: Path) -> Artifact:
    return {"path": path.resolve(strict=True).relative_to(root).as_posix(),
            "sha256": ui_test.dependencies.sha256(path)}


def fixture_digest() -> str:
    harness = Path(__file__).resolve().parents[2]
    fixture = hashlib.sha256()
    for path in FIXTURES:
        fixture.update(hashlib.sha256((harness / path).read_bytes()).digest())
    return fixture.hexdigest()


def check_trace(path: Path, width: int, height: int, startup_probe: bool = False) -> dict[str, object]:
    trace: dict[str, list[Record]] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        event, *fields = line.split("\t")
        require(bool(event and fields), f"Invalid stack observation {line!r}")
        trace.setdefault(event, []).append(tuple(fields))

    def single(event: str) -> Record:
        rows = trace.pop(event)
        require(len(rows) == 1, f"Expected one stack observation for {event}, got {len(rows)}")
        return rows[0]

    closes = trace.pop("close")
    require(len(closes) == 9, f"Missing or repeated route: {closes}")
    expected_cases = [(route, str(i), "manager" if i % 2 == 0 else "owner")
                      for route in STACKS for i in range(1, 4)]
    reading_position = None
    for (route, index, mode), observation in zip(expected_cases, closes, strict=True):
        require(observation[:3] == (route, index, mode), f"Unexpected close entry {observation}")
        opened, closed, remaining, reader_on_top, before, after, history, final_history = observation[3:]
        expected = STACKS[route]
        require(tuple(opened.split(",")) == expected and tuple(closed.split(",")) == expected[::-1]
                and remaining == "" and reader_on_top == "true", f"Wrong removal order or detached modal: {observation}")
        require(bool(before) and before == after and int(history) >= 0 and history == final_history,
                f"Window cascade changed reading position or navigation history: {observation}")
        if reading_position is None:
            reading_position = (before, history)
        require((before, history) == reading_position, f"Reading position drifted between routes: {observation}")
    cleanup = trace.pop("cleanup")
    require(cleanup == [("dictionary", str(i), "0", "true", "true", "true", "true") for i in range(1, 4)]
            + [("assistant", str(i), "true", "true") for i in range(1, 4)],
            f"Lookup or Assistant retained window slots, a preview request or a preview image: {cleanup}")
    transient, names = single("retained-results")
    early_windows = names.split(",") if names else []
    expected_early = {f"assistant-{window}-{i}" for window in STACKS["assistant"] for i in range(1, 4)}
    require(len(set(early_windows)) == int(transient) == len(early_windows)
            and set(early_windows) <= expected_early,
            f"Unexpected translation, Dictionary or Assistant windows survived closing: {names}")
    require(single("retained-results-late") == ("0", ""), "Closed result windows remain after deferred callbacks")

    rotation = single("rotation")
    require(rotation == (*map(str, (width, height, height, width, height, width, height, width)), "true", "true"),
            f"Rotation replaced or misplaced X-Ray windows: {rotation}")
    restored = single("restored")
    xray_position = single("xray-position")
    require(restored[:2] == (str(width), str(height)) and restored[2:] == xray_position and xray_position != reading_position,
            f"Expected a different page before rotation and the same page after restoring orientation: {restored}")
    xray = single("xray-close")
    require(xray[:4] == ("reader,xray,detail", "detail,xray,reader", "", "true") and xray[4] in ("true", "false")
            and xray[5:] == ("true", "true"),
            f"Reader close retained X-Ray windows or changed position: {xray}")
    xray_path, other_tasks = single("xray-task-reader-path")
    late = single("xray-after-deadline")
    after_tasks, = single("xray-reader-tasks")
    require(xray_path == "" and late[0] == "false" and late[2] in ("true", "false") and late[3:] == ("false", "true"),
            f"X-Ray still reaches the closed Reader, queued an action, or reopened a window: {xray_path}, {late}")
    startup = {}
    if startup_probe:
        require(other_tasks.startswith("main.lua:310:root.self.") and after_tasks.startswith("main.lua:310:root.self.")
                and late[1] == "true", f"KOAssistant startup callback did not retain the closed Reader: {other_tasks}, {late}")
        callback = single("startup-callback")
        require(callback == ("true", "true", "true"), f"Startup job did not finish on the detached Reader: {callback}")
        require(single("startup-post-deadline") == ("false", ""), "Reader was still held after the startup callback ran")
        startup = {"task_path_after_close": other_tasks, "task_path_after_xray_deadline": after_tasks,
                   "callback": {"closed_reader": True, "already_registered": True, "returned_success": True}}
    else:
        require(other_tasks == after_tasks == "" and late[1] == "false",
                f"{path}: Scheduled work or another owner retained the closed Reader: "
                f"at close {other_tasks!r}, after deadline {after_tasks!r}, state {late}")
    reopened = single("reopened")
    require(reopened == restored[2:], f"Reopening the book lost position or navigation history: {reopened}")
    require(not trace, f"Unexpected stack observations: {sorted(trace)}")
    return {"closed": closes, "cleanup": cleanup, "retained_results": 0, "rotation": rotation, "restored": restored,
            "xray_close": {"opened": xray[0], "closed": xray[1], "action_pending_before_close": True, "reader_detached": True},
            "xray_after_deadline": {"action_pending": False, "reader_retained": startup_probe, "browser_detached": True},
            "reopened": reopened, **startup}


def measure(directory: Path, archive: Path, ref: str, profile: str, root: Path,
            startup_probe: bool = False) -> tuple[RunEvidence, dict[str, object]]:
    log = directory / "run.log"
    profile_path = directory / "profile.json"
    trace = directory / "window-stack.tsv"
    runner = directory / "window-stack-runner.json"
    require(json.loads(runner.read_text(encoding="utf-8")) ==
            {"oracle": ORACLE, "fixture_sha256": fixture_digest(), "startup_retention_probe": startup_probe},
            f"{directory}: run did not use this window stack harness")
    meta = json.loads(profile_path.read_text(encoding="utf-8"))
    width, height, dpi = ui_test.PROFILES[profile]
    sha256 = ui_test.checked_distribution(archive)
    source = ui_test.git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").decode().strip()
    identity = {field: meta[field] for field in ("arch", "core", "appimage_sha256", "width", "height", "dpi", "profile")}
    require((meta["source"], meta["distribution_sha256"], meta["first_book_open"], meta["cycles"], meta["notes"]) ==
            (source, sha256, None, 1, True),
            f"{directory}: wrong source commit, ZIP or route")
    require((identity["width"], identity["height"], identity["dpi"], identity["profile"]) == (width, height, dpi, profile)
            and identity["appimage_sha256"] == ui_test.APPIMAGE_SHA256[meta["core"]][meta["arch"]],
            f"{directory}: wrong renderer or viewport")
    lines = log.read_text(encoding="utf-8").splitlines()
    require(lines.count("KINDLE_UI_TEST_OK") == 1 and not any("stack traceback:" in line for line in lines),
            f"{directory}: KOReader did not complete the stack run cleanly")
    evidence: RunEvidence = {
        "status": "pass",
        "command_or_steps": f"tools/ui/check_window_stack.py run --ref {source} --profile {profile} --distribution-zip <checked ZIP>",
        "log": artifact(log, root), "observables": [artifact(path, root) for path in (profile_path, runner, trace)],
        "distribution_sha256": sha256, "appimage_sha256": meta["appimage_sha256"], "koreader_version": meta["core"],
        "environment": f"Linux {meta['arch']}, SDL {width}x{height} at {dpi} DPI",
    }
    return evidence, {"renderer": identity, **check_trace(trace, width, height, startup_probe)}


def build_row(directory: Path, profile: str, root: Path, base_zip: Path, base_ref: str,
              candidate_zip: Path, candidate_ref: str) -> Result:
    base, before = measure(directory / "base", base_zip, base_ref, profile, root)
    candidate, after = measure(directory / "candidate", candidate_zip, candidate_ref, profile, root)
    require(base["distribution_sha256"] != candidate["distribution_sha256"], "Expected distinct KindleHF archives")
    changed = [key for key, value in before.items() if after[key] != value]
    require(not changed, f"{directory}: window stack changed across ZIPs in {', '.join(changed)}")
    comparison = directory / "window-stack.json"
    comparison.write_text(json.dumps({"oracle": ORACLE, **after}, indent=2) + "\n", encoding="utf-8")
    return {"contract": CONTRACT, "case": CASE, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": fixture_digest()}, "base": base, "candidate": candidate,
            "comparison": artifact(comparison, root), "oracle_version": ORACLE,
            "normalization": NORMALIZATION, "allowed_deltas": []}


def run(ref: str, archive: Path, appimage: Path, profile: str, output: Path, timeout: int,
        startup_probe: bool = False) -> None:
    fixture = fixture_digest()
    write_text = Path.write_text

    def write_fixture(path: Path, data: str, *args, **kwargs) -> int:
        if path.name == "test-book.txt":
            data += "\nThe lighthouse keeper records the weather and checks the lamp.\n" * 100
        return write_text(path, data, *args, **kwargs)

    argv = ["ui_test.py", "--ref", ref, "--distribution-zip", str(archive), "--appimage", str(appimage),
            "--profile", profile, "--output", str(output), "--timeout", str(timeout), "--cycles", "1", "--notes"]
    with tempfile.TemporaryDirectory(prefix="window-stack-") as directory:
        assets = Path(directory)
        for name in ("koassistant-four-actions.lua", "highlight.lua", "quote-scroll.lua"):
            (assets / name).symlink_to(ui_test.ASSETS / name)
        (assets / "notes.lua").symlink_to(ui_test.ASSETS / "window-stack.lua")
        environment = {"KINDLE_WINDOW_STACK_STARTUP_PROBE": "1" if startup_probe else "0"}
        with (patch.object(ui_test, "ASSETS", assets), patch.object(sys, "argv", argv),
              patch.object(Path, "write_text", write_fixture), patch.dict(os.environ, environment)):
            ui_test.main()
    require(fixture_digest() == fixture, "Window stack fixtures changed during the run")
    provenance = {"oracle": ORACLE, "fixture_sha256": fixture, "startup_retention_probe": startup_probe}
    (output / "window-stack-runner.json").write_text(json.dumps(provenance) + "\n", encoding="utf-8")


def main(argv: Sequence[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    runner = commands.add_parser("run", help="run the window stack against the exact project overlay")
    runner.add_argument("--ref", required=True)
    runner.add_argument("--distribution-zip", required=True, type=Path)
    runner.add_argument("--appimage", required=True, type=Path)
    runner.add_argument("--profile", required=True, choices=ui_test.PROFILES)
    runner.add_argument("--output", required=True, type=Path)
    runner.add_argument("--timeout", type=int, default=120)
    runner.add_argument("--startup-retention-probe", action="store_true", help="reproduce the detached Reader during KOAssistant startup")
    verify = commands.add_parser("compare", help="independently check both rendered runs and emit an evidence row")
    verify.add_argument("directory", type=Path)
    verify.add_argument("--evidence-root", required=True, type=Path)
    verify.add_argument("--profile", required=True, choices=ui_test.PROFILES)
    for role in ("base", "candidate"):
        verify.add_argument(f"--{role}-ref", required=True)
        verify.add_argument(f"--{role}-zip", required=True, type=Path)
    verify.add_argument("--startup-retention-probe", action="store_true", help="verify the shared startup defect without a parity row")
    args = parser.parse_args(argv)
    try:
        if args.command == "run":
            run(args.ref, args.distribution_zip, args.appimage, args.profile, args.output, args.timeout, args.startup_retention_probe)
        elif args.startup_retention_probe:
            root = args.evidence_root.resolve(strict=True)
            result = {}
            for role in ("base", "candidate"):
                evidence, observation = measure(args.directory / role, getattr(args, f"{role}_zip"),
                                                getattr(args, f"{role}_ref"), args.profile, root, True)
                result[role] = {"zip_sha256": evidence["distribution_sha256"], "observables": evidence["observables"],
                                "result": "STARTUP_CALLBACK_RETAINS_CLOSED_READER", "observation": observation}
            print(json.dumps(result, indent=2))
        else:
            print(json.dumps(build_row(args.directory, args.profile, args.evidence_root.resolve(strict=True),
                                       args.base_zip, args.base_ref, args.candidate_zip, args.candidate_ref), indent=2))
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f"Window stack evidence failed: {error}\n")


if __name__ == "__main__":
    main()
