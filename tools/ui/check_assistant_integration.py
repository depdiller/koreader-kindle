#!/usr/bin/env python3
"""Replay standalone KOAssistant checks against two exact KindleHF packages."""

import argparse
import csv
from dataclasses import dataclass
import hashlib
import json
import math
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
from typing import TypedDict

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ui.check_pencil_repair import describe
from ui_test import APPIMAGE_SHA256, PROFILES, checked_distribution, git


ACTION_CASE = "standalone-actions"
EXPORT_CASE = "history-export-and-reload"
ROTATION_CASES = {"keep-reply-draft": "draft", "restore-picker-child": "picker"}
REPAIR_ASSERTIONS = {
    "keep-reply-draft": "STANDALONE_HISTORY_DRAFT_LOST_ON_ROTATION",
    "restore-picker-child": "STANDALONE_HISTORY_PICKER_CONFIRMATION_LOST_ON_ROTATION",
}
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
ACTION_INPUT = "standalone-input.tsv"
ACTION_PANELS = "standalone-panels.tsv"
ACTION_FRAMES = tuple(f"standalone-{panel}-{position}.png"
                      for panel in ("settings", "actions") for position in ("first", "last"))
HISTORY_EVENTS = "standalone-history.tsv"
HISTORY_CLIPBOARD = "standalone-history-clipboard.md"
HISTORY_NOTEBOOK = "standalone-notebook.md"
HISTORY_EXPORT = Path("standalone-history-export")
HISTORY_FRAMES = ("standalone-history-entry.png", "standalone-history-draft.png")
EXPORT_NAME = "Origin_Harbour_Harbour_history_20240102_030405.md"
RETRY_NAME = EXPORT_NAME.removesuffix(".md") + "_2.md"
DRAFT = "Unsent harbour reply"
SETTINGS = (
    "Provider: Anthropic", "Model: claude-sonnet-4-20250514", "Behavior: Claude Style (Full)",
    "Domain: None", "Temp: 0.7", "Reasoning: OFF", "Web Search: OFF", "Text Extraction: OFF",
    "Skip highlight menu: OFF", "AI word lookup: OFF", "Fallback: English", "Translation: English ↵",
    "AI lookup: Follow Input", "Chat History", "Browse Notebooks", "Browse Artifacts",
    "Multi-Book Actions", "General Chat/Action", "Continue Last Chat", "Book Chat/Action",
    "Manage Actions", "Quick Actions...", "More Settings...",
)


class Metadata(TypedDict):
    source: str
    distribution_sha256: str
    profile: str
    width: int
    height: int
    dpi: int
    core: str
    arch: str
    appimage_sha256: str
    assistant_standalone: bool


class ButtonMeasurement(TypedDict):
    label: str
    width: int
    height: int


@dataclass(frozen=True)
class Input:
    ref: str
    archive: Path


@dataclass(frozen=True)
class Observed:
    metadata: Metadata
    state: dict[str, object]
    frames: dict[str, str]


def tsv(path: Path, fields: tuple[str, ...]) -> list[list[str]]:
    with path.open(newline="", encoding="utf-8") as file:
        reader = csv.reader(file, delimiter="\t")
        if tuple(next(reader, ())) != fields:
            raise ValueError(f"{path}: unexpected trace columns")
        rows = list(reader)
    if any(len(row) != len(fields) for row in rows):
        raise ValueError(f"{path}: incomplete trace row")
    return rows


def events(path: Path) -> dict[str, str]:
    rows = tsv(path, ("event", "value"))
    result = dict(rows)
    if len(result) != len(rows):
        raise ValueError(f"{path}: duplicate action event")
    return result


def metadata(directory: Path, profile: str) -> Metadata:
    data: Metadata = json.loads((directory / "profile.json").read_bytes())
    if ((data["width"], data["height"], data["dpi"]) != PROFILES[profile]
            or data["profile"] != profile or data["assistant_standalone"] is not True
            or data.get("cycles") != 3
            or data["appimage_sha256"] != APPIMAGE_SHA256[data["core"]][data["arch"]]
            or not re.fullmatch(r"[a-f0-9]{40}", data["source"])
            or not re.fullmatch(r"[a-f0-9]{64}", data["distribution_sha256"])):
        raise ValueError(f"{directory}: unexpected exact ZIP, profile, AppImage or scenario")
    return data


def inspect_log(directory: Path, marker: str, expected_failure: bool = False) -> None:
    log = (directory / "run.log").read_text(encoding="utf-8").splitlines()
    patch_names = [Path(line.split("Applying patch: ", 1)[1].strip()).name
                   for line in log if "Applying patch: " in line]
    if patch_names != ["299-ui-test.lua"]:
        raise ValueError(f"{directory}: non-standalone active patches {patch_names}")
    if expected_failure:
        if sum(f"{marker}:" in line for line in log) == 1 and "KINDLE_UI_TEST_OK" not in log:
            return
    elif log.count(marker) == 1 and log.count("KINDLE_UI_TEST_OK") == 1:
        return
    diagnostic = next((line for line in log if "_LOST_ON_ROTATION:" in line), "missing completion marker")
    raise ValueError(f"{directory}: expected {marker}: {diagnostic}")


def frame(path: Path, width: int, height: int) -> str:
    png = path.read_bytes()
    if (len(png) < 45 or png[:16] != b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR"
            or struct.unpack(">II", png[16:24]) != (width, height)
            or not png.endswith(b"\x00\x00\x00\x00IEND\xaeB\x60\x82")):
        raise ValueError(f"{path}: malformed or incorrectly sized PNG")
    return hashlib.sha256(png).hexdigest()


def inspect_actions(directory: Path, profile: str) -> Observed:
    data = metadata(directory, profile)
    inspect_log(directory, "STANDALONE_ACTIONS_OK")
    input_events = events(directory / ACTION_INPUT)
    scrolled = {panel: int(input_events.pop(f"{panel}-scroll")) for panel in ("settings", "actions")}
    threshold = [int(value) for value in input_events.pop("threshold").split(",")]
    width, left, right, frame_width = threshold
    if not (0 < left < right and frame_width > 0 and width == left + right + frame_width):
        raise ValueError(f"{directory}: incorrect asymmetric widths at the fallback threshold")
    expected = {"threshold-rows": "short,long", "below-threshold-rows": "short|long",
                "provider-anchor": SETTINGS[0], "last-setting": SETTINGS[-1],
                "first-action": "ui_1", "last-action": "ui_24"}
    if input_events != expected:
        raise ValueError(f"{directory}: incorrect fallback wrapping, anchor or dispatch events: {input_events}")

    panels: dict[str, list[list[ButtonMeasurement]]] = {"Quick Settings": [], "Quick Actions": []}
    target = math.ceil(8.5 * data["dpi"] / 25.4)
    for panel, row_text, label, button_width_text, button_height_text in tsv(
            directory / ACTION_PANELS, ("panel", "row", "label", "width", "height")):
        rows = panels[panel]
        row, button_width, button_height = map(int, (row_text, button_width_text, button_height_text))
        if row == len(rows) + 1:
            rows.append([])
        if (row != len(rows) or not rows or len(rows[-1]) >= 2 or min(button_width, button_height) < target
                or button_width > data["width"] or button_height > data["height"]):
            raise ValueError(f"{directory}: malformed row or undersized action {label}")
        rows[-1].append({"label": label, "width": button_width, "height": button_height})
    for panel, labels in (("Quick Settings", SETTINGS), ("Quick Actions", tuple(f"Local action {i}" for i in range(1, 25)))):
        if tuple(button["label"] for row in panels[panel] for button in row) != labels:
            raise ValueError(f"{directory}: unexpected labels or order in {panel}")
        if any(sum(button["width"] for button in row) >= data["width"] for row in panels[panel]):
            raise ValueError(f"{directory}: {panel} row exceeds the viewport")
    frames = {name: frame(directory / name, data["width"], data["height"]) for name in ACTION_FRAMES}
    if frames["standalone-settings-first.png"] == frames["standalone-actions-first.png"]:
        raise ValueError(f"{directory}: settings and actions display the same pixels")
    for panel, delta in scrolled.items():
        changed = frames[f"standalone-{panel}-first.png"] != frames[f"standalone-{panel}-last.png"]
        if delta < 0 or (delta > 0 and not changed):
            raise ValueError(f"{directory}: {panel} displayed pixels disagree with its scroll offset")
    return Observed(data, {"threshold": threshold, "calls": input_events, "panels": panels, "scroll": scrolled}, frames)


def inspect_history(directory: Path, profile: str) -> Observed:
    data = metadata(directory, profile)
    inspect_log(directory, "STANDALONE_HISTORY_EXPORT_OK")
    result = events(directory / HISTORY_EVENTS)
    expected = {
        "entry-title": "Harbour history", "loaded-book": "Origin Harbour", "draft-reopened": DRAFT,
        "notebook-status": "Saved to notebook", "clipboard-status": "Chat copied to clipboard",
        "failed-write-attempts": "1", "failed-write-staged-content": "true",
        "failed-write-status": "Failed to save", "failed-write-files": EXPORT_NAME,
        "switched-book": "Other Book", "retry-status": "Saved to:", "retry-files": f"{EXPORT_NAME},{RETRY_NAME}",
        "delete-status": "Chat deleted", "deleted-session-reload": "missing", "other-session-reload": "Other history",
    }
    if result != expected:
        raise ValueError(f"{directory}: incorrect History action outcome {result}")
    prefix = ('# Harbour history\n**Date:** 2024-01-02 03:04\n**Book:** "Origin Harbour" by Archive Author\n'
              '**Tags:** harbour, local\n**Model:** fixture-model\n\n### Highlighted\n'
              'Chart from the original book.\n\n### User\nWhich record documents the entrance to the harbour?\n\n'
              '### KOAssistant\n')
    answer = "\n\n".join(["The outer harbour uses a chart kept beside the north entrance."] * 30
                         + ["End of the local answer."])
    clipboard = (directory / HISTORY_CLIPBOARD).read_bytes()
    export_dir = directory / HISTORY_EXPORT
    if (clipboard != (prefix + answer + "\n").encode()
            or sorted(path.name for path in export_dir.iterdir()) != [EXPORT_NAME, RETRY_NAME]
            or (export_dir / RETRY_NAME).read_bytes() != clipboard
            or (export_dir / EXPORT_NAME).read_bytes() != b"Existing standalone export\n"):
        raise ValueError(f"{directory}: incorrect exported content or overwrote the earlier file")
    notebook = (directory / HISTORY_NOTEBOOK).read_text(encoding="utf-8")
    normalized, dates = re.subn(r"(?m)^\*\*\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\]\*\*$", "**[date]**", notebook)
    page_progress = 50 if data["width"] > data["height"] else 100
    expected_note = ("# Notebook: test-book\n\n---\n\n**[date]**\n\n"
                     f"Page 1 ({page_progress}%) • \n\n**KOAssistant Chat**\n\n**KOAssistant:**\n")
    if dates != 1 or normalized != expected_note + answer + "\n\n---\n":
        raise ValueError(f"{directory}: note does not retain exactly the saved response")
    frames = {name: frame(directory / name, data["width"], data["height"]) for name in HISTORY_FRAMES}
    if len(set(frames.values())) != len(HISTORY_FRAMES):
        raise ValueError(f"{directory}: history entry and typed reply must be distinct frames")
    return Observed(data, {"history": result, "export_sha256": hashlib.sha256(clipboard).hexdigest(),
                           "notebook_sha256": hashlib.sha256(normalized.encode()).hexdigest()}, frames)


def inspect_rotation(directory: Path, case: str, profile: str, is_base: bool) -> Observed:
    data = metadata(directory, profile)
    kind = ROTATION_CASES[case]
    if is_base:
        inspect_log(directory, REPAIR_ASSERTIONS[case], expected_failure=True)
    else:
        inspect_log(directory, f"STANDALONE_HISTORY_{kind.upper()}_ROTATION_OK")
    observed = events(directory / HISTORY_EVENTS)
    expected = {"entry-title": "Harbour history", "loaded-book": "Origin Harbour"}
    if kind == "draft":
        expected.update({"draft-rotation-reopened": "false" if is_base else "true",
                         "draft-rotation-text": "<missing>" if is_base else DRAFT,
                         "draft-rotation-cursor": "<missing>" if is_base else "8",
                         "draft-rotation-keyboard": "false" if is_base else "true"})
        if not is_base:
            expected["draft-rotation-overlay"] = "restored"
    else:
        expected.update({"draft-reopened": DRAFT, "notebook-status": "Saved to notebook",
                         "clipboard-status": "Chat copied to clipboard",
                         "picker-rotation-size": f"{data['height']}x{data['width']}",
                         "picker-rotation-same-path": "true", "picker-rotation-reopened-confirmation": "false" if is_base else "true",
                         "picker-rotation-old-confirmation-visible": "true" if is_base else "false"})
        if not is_base:
            expected.update({"picker-rotation-direct-close": "cleared", "picker-rotation-save-status": "Saved to:",
                             "picker-rotation-files": f"{EXPORT_NAME},{RETRY_NAME}"})
            saved = (directory / HISTORY_EXPORT / RETRY_NAME).read_bytes()
            if ((directory / HISTORY_EXPORT / EXPORT_NAME).read_bytes() != b"Existing standalone export\n"
                    or saved != (directory / HISTORY_CLIPBOARD).read_bytes()
                    or not saved.endswith(b"End of the local answer.\n")
                    or sorted(path.name for path in (directory / HISTORY_EXPORT).iterdir()) != [EXPORT_NAME, RETRY_NAME]):
                raise ValueError(f"{directory}: rotated export did not save a new copy of the complete conversation")
    if observed != expected:
        raise ValueError(f"{directory}: rotation state differs from the expected repair outcome: {observed}")
    before_name = HISTORY_FRAMES[1] if kind == "draft" else HISTORY_FRAMES[0]
    after_name = f"standalone-history-rotated-{kind}.png"
    frames = {before_name: frame(directory / before_name, data["width"], data["height"]),
              after_name: frame(directory / after_name, data["height"], data["width"])}
    return Observed(data, observed, frames)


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
    fixture_hash = hashlib.sha256(b"".join(hashlib.sha256((HARNESS / p).read_bytes()).digest() for p in FIXTURES))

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
            "input": {"fixture_sha256": fixture_hash.hexdigest()}, "base": run("base"), "candidate": run("candidate"),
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
