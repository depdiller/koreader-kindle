#!/usr/bin/env python3
"""Replay KOAssistant's reading-history picker and composer utilities on exact distributions."""

import argparse
from collections.abc import Mapping
import hashlib
import json
from pathlib import Path, PurePosixPath
import platform
import re
import subprocess
import sys
from typing import Any, Literal, TypedDict, cast
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test
from ui.check_assistant_flows import Metadata, metadata
from ui.check_assistant_integration import PROFILE_NAMES, SIDES


CONTRACT = "assistant.book-picker"
CASE = "multi-book-selection-and-filters"
ORACLE = "assistant-book-picker-sdl-v1"
SCENARIO = "assistant-book-picker.lua"
FIXTURES = ("tools/ui_test.py", "tools/ui/highlight.lua", "tools/ui/koassistant-four-actions.lua",
            "tools/ui/" + SCENARIO, "tools/ui/check_assistant_flows.py",
            "tools/ui/check_assistant_integration.py", "tools/ui/check_assistant_book_picker.py")
NORMALIZATION = ["recorded-book-path:relative-to-picker-books"]
MATCHES = ["☐ Harbor Manual · Mira", "☐ Tide Atlas · Harbor Guild", "☐ Harbor Log · James"]
DRAFT = "Compare the maps."
EVENTS = (
    {"event": "history", "title": "History: All (0 selected)", "labels": ["☐ test-book", *MATCHES]},
    {"event": "search", "query": "hArBoR", "keyboard": True},
    {"event": "matches", "title": "History: All (0 selected)", "labels": MATCHES},
    {"event": "filter", "title": "Filter by status", "finished": "Finished (1)"},
    {"event": "finished", "title": "History: Finished (1 selected)", "labels": ["☐ Tide Atlas · Harbor Guild"]},
    {"event": "chosen", "title": "History: Finished (2 selected)", "labels": ["☑ Tide Atlas · Harbor Guild"]},
    {"event": "cancel-search", "title": "History: Finished (2 selected)", "query": "harbor",
     "labels": ["☑ Tide Atlas · Harbor Guild"]},
    {"event": "composer", "title": "Multi-Book: 2 books", "readiness_checks": 1},
    {"event": "composer-options", "option": "Show More Actions…", "draft": DRAFT},
    {"event": "composer-expanded", "title": "Multi-Book: 2 books", "draft": DRAFT},
    {"event": "reader", "return_to_reader": True, "readiness_checks": 1},
)
CONTROLS = {"search": "submit", "filter": "control", "composer-options": "control"}
BOOKS = ("HarborManual.txt", "TideAtlas.txt")
INPUTS = {
    "HarborManual": ("Harbor Manual", "Mira", "reading", 0.3, 1700000004),
    "TideAtlas": ("Tide Atlas", "Harbor Guild", "complete", 1, 1700000003),
    "HarborLog": ("Harbor Log", "James", "abandoned", 0.4, 1700000002),
    "HarborMissing": ("Harbor Missing", "Mira", "complete", 1, 1700000001),
}
INPUT_FOLDER = "picker-books"
INPUT_HISTORY = "picker-history.json"
READER_FIXTURE = "reader-input.txt"


class Artifact(TypedDict):
    path: str
    sha256: str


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


class Observation(TypedDict):
    runtime: Metadata
    selected_books: list[str]
    states: list[dict[str, object]]
    controls: dict[str, list[int]]
    inputs: dict[str, dict[str, object]]
    reader_input_sha256: str
    artifacts: list[Artifact]


def describe(path: Path, root: Path) -> Artifact:
    file = path.resolve(strict=True)
    return {"path": file.relative_to(root).as_posix(), "sha256": ui_test.dependencies.sha256(file)}


def fixture_digest() -> str:
    digest = hashlib.sha256()
    for path in FIXTURES:
        digest.update(hashlib.sha256((ui_test.build.ROOT / path).read_bytes()).digest())
    return digest.hexdigest()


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


def inspect_inputs(
    directory: Path, root: Path,
) -> tuple[dict[str, dict[str, object]], dict[str, PurePosixPath], list[Artifact]]:
    history_path = directory / INPUT_HISTORY
    history = json.loads(history_path.read_bytes())
    fixture_history = [(PurePosixPath(entry["file"]), entry["time"]) for entry in history
                       if PurePosixPath(entry["file"]).parent.name == INPUT_FOLDER]
    expected_history = [(name + ".txt", values[-1]) for name, values in INPUTS.items()]
    if [(file.name, timestamp) for file, timestamp in fixture_history] != expected_history:
        raise ValueError(f"{directory}: wrong book paths, timestamps or order in the persisted reading history")
    if len({file.parent for file, _ in fixture_history}) != 1 or not all(
        file.is_absolute() for file, _ in fixture_history
    ):
        raise ValueError(f"{directory}: reading history did not use a single recorded fixture directory")
    sources = {file.name: file for file, _ in fixture_history}
    inputs: dict[str, dict[str, object]] = {}
    evidence = [describe(history_path, root)]
    for name, (title, author, status, progress, timestamp) in INPUTS.items():
        filename = name + ".txt"
        expected = name != "HarborMissing"
        book = directory / INPUT_FOLDER / filename
        if book.is_file() != expected or (expected and book.read_text(encoding="utf-8")
                                          != f"A local book for the KOAssistant picker: {title}\n"):
            raise ValueError(f"{directory}: wrong presence or contents for {filename}")
        if expected:
            evidence.append(describe(book, root))
        sidecar_relative = Path(name + ".sdr", "metadata.txt.lua")
        sidecar = directory / INPUT_FOLDER / sidecar_relative
        original = sources[filename]
        header, settings = sidecar.read_text(encoding="utf-8").split("\n", 1)
        if header != f"-- {original.parent / sidecar_relative.as_posix()}":
            raise ValueError(f"{sidecar}: sidecar belongs to another fixture directory")
        expected_settings = {"doc_path": str(original), "authors": author, "title": title,
                             "display_title": title, "percent_finished": progress, "status": status}
        for key, value in expected_settings.items():
            literal = json.dumps(value, ensure_ascii=False)
            if re.findall(rf'^\s*\["{key}"\] = (.*),$', settings, flags=re.MULTILINE) != [literal]:
                raise ValueError(f"{sidecar}: wrong recorded {key}")
        evidence.append(describe(sidecar, root))
        inputs[filename] = {"title": title, "author": author, "status": status, "progress": progress,
                            "time": timestamp, "exists": expected}
    return inputs, sources, evidence


def observe(directory: Path, profile: str, source: str, archive: Path, root: Path) -> Observation:
    from PIL import Image, ImageChops

    run = metadata(directory, profile, "en", cycles=1)
    if (run["source"], run["distribution_sha256"]) != (source, ui_test.checked_distribution(archive)):
        raise ValueError(f"{directory}: wrong source revision or distribution")
    if (directory / "fixture.sha256").read_text(encoding="ascii").strip() != fixture_digest():
        raise ValueError(f"{directory}: wrong fixture revision")
    size = run["width"], run["height"]
    log = (directory / "run.log").read_text(encoding="utf-8")
    inputs, sources, input_evidence = inspect_inputs(directory, root)
    dispatched = re.findall(r"KOAssistant: Selected file \d+: ([^\r\n]+)", log)
    if (sorted(file.rstrip() for file in dispatched) != sorted(str(sources[book]) for book in BOOKS)
            or log.count("Got 6 prompts from input context: multi_book") != 2):
        raise ValueError(f"{directory}: composer received the wrong selected books or context")

    observations = directory / "book-picker.json"
    records: list[dict[str, Any]] = json.loads(observations.read_bytes())
    if len(records) != len(EVENTS):
        raise ValueError(f"{directory}: incomplete picker and composer route")
    frames: dict[str, Image.Image] = {}
    evidence = [describe(directory / name, root) for name in ("profile.json", "fixture.sha256", "book-picker.json")]
    reader_fixture = directory / READER_FIXTURE
    reader_text = reader_fixture.read_text(encoding="utf-8")
    if not reader_text.startswith("A Reader opens a book") or not reader_text.endswith("Harbour marks the end of the passage.\n"):
        raise ValueError(f"{directory}: wrong initial Reader document")
    reader_input = describe(reader_fixture, root)
    geometry: dict[str, list[int]] = {}
    for expected, observed in zip(EVENTS, records):
        event = expected["event"]
        bounds = observed.pop(CONTROLS[event]) if event in CONTROLS else None
        keyboard = observed.pop("keyboard_top") if event == "search" else size[1]
        if observed != expected:
            raise ValueError(f"{directory}/{event}: wrong UI state {observed}")
        path = directory / f"book-picker-{event}.png"
        with Image.open(path) as opened:
            if opened.format != "PNG" or opened.size != size:
                raise ValueError(f"{path}: wrong screenshot format or dimensions")
            picture = opened.convert("L")
        frames[event] = picture
        evidence.append(describe(path, root))
        if event in CONTROLS:
            if not isinstance(bounds, list) or len(bounds) != 4 or any(type(n) is not int for n in bounds):
                raise ValueError(f"{directory}/{event}: invalid control coordinates {bounds}")
            x, y, width, height = bounds
            if (not 0 <= x < x + width <= size[0]
                    or not 0 <= y < y + height <= keyboard <= size[1]):
                raise ValueError(f"{directory}/{event}: clipped control {bounds} adjacent to {keyboard}")
            extrema = picture.crop((x, y, x + width, y + height)).getextrema()
            dark, light = cast(tuple[int, int], extrema)
            if dark >= 128 or light <= 200:
                raise ValueError(f"{directory}/{event}: screenshot did not draw the visible control")
            geometry[event] = bounds
    for first, second in (("history", "matches"), ("matches", "finished"), ("finished", "chosen"),
                          ("composer", "composer-options"), ("composer-expanded", "reader")):
        if ImageChops.difference(frames[first], frames[second]).getbbox() is None:
            raise ValueError(f"{directory}: {first} and {second} render as the same state")
    if ImageChops.difference(frames["chosen"], frames["cancel-search"]).getbbox() is not None:
        raise ValueError(f"{directory}: cancelling the search changed the selected view")
    return {"runtime": run, "selected_books": sorted(BOOKS), "states": records, "controls": geometry,
            "inputs": inputs, "reader_input_sha256": reader_input["sha256"],
            "artifacts": [*evidence, reader_input, *input_evidence]}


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
