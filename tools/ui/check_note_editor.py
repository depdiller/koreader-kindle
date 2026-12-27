#!/usr/bin/env python3
"""Exercise and compare the note editor on two exact KindleHF distributions."""

import argparse
from collections.abc import Sequence
import json
from pathlib import Path
import shutil
import sys
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from delivery.proof.fixtures import fixture_sha256
import ui_test
from ui.observations.editor import (
    EditorObservation, FRAMES, RESULTS, check_editor, check_visuals, read_ledger, single,
)
from ui.observations.evidence import Result, RunEvidence, artifact, require


CONTRACT = "notes.editor"
CASE = "editor-entry-and-return"
ORACLE = "note-editor-v1"
FIXTURES = ("tools/ui_test.py", "tools/ui/note-editor.lua", "tools/ui/check_note_editor.py")
NORMALIZATION = ["note-editor.tsv:process IDs validated then omitted", "dialog PNGs: compare the editor, keyboard and Book note text rectangles"]


def fixture_digest() -> str:
    return fixture_sha256(FIXTURES)


def measure(directory: Path, archive: Path, ref: str, profile: str, root: Path) -> tuple[RunEvidence, dict[str, object]]:
    log = directory / "run.log"
    profile_path = directory / "profile.json"
    trace = directory / "note-editor.tsv"
    runner = directory / "note-editor-runner.json"
    require(json.loads(runner.read_text(encoding="utf-8")) == {"oracle": ORACLE, "fixture_sha256": fixture_digest()},
            f"{directory}: run did not use this note-editor harness")
    meta = json.loads(profile_path.read_text(encoding="utf-8"))
    width, height, dpi = ui_test.PROFILES[profile]
    sha256 = ui_test.checked_distribution(archive)
    source = ui_test.git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").decode().strip()
    identity = {field: meta[field] for field in ("arch", "core", "appimage_sha256", "width", "height", "dpi", "profile")}
    require((meta["source"], meta["distribution_sha256"], meta["first_book_open"], meta["cycles"]) == (source, sha256, "epub", 1),
            f"{directory}: wrong source commit, distribution or route")
    require((identity["width"], identity["height"], identity["dpi"], identity["profile"]) == (width, height, dpi, profile)
            and identity["appimage_sha256"] == ui_test.APPIMAGE_SHA256[meta["core"]][meta["arch"]],
            f"{directory}: wrong renderer or viewport")
    require(log.read_text(encoding="utf-8").splitlines().count("KINDLE_UI_TEST_OK") == 2,
            f"{directory}: both renderer processes must finish the scenario")

    data = read_ledger(trace)
    start_pid, start_page, start_position = single(data, "open")
    end_pid, end_page, end_position = single(data, "resume")
    require(int(start_pid) > 1 and int(end_pid) > 1 and start_pid != end_pid,
            f"{directory}: app did not restart as a separate process")
    require(int(end_page) > int(start_page) and end_position != start_position
            and (end_page, end_position) == single(data, "position-before-exit"),
            f"{directory}: restart lost reading position")
    created, saved, reopened = (data[key] for key in ("created-note", "saved-note", "reopened-note"))
    require(len(created) == len(saved) == len(reopened) == 2 and reopened == saved,
            f"{directory}: restarted annotations differ from saved annotations")
    first, second = created
    require(first[:4] == ("1", "Anchorage", "first note", "none")
            and second[:4] == ("2", "Anchorage", "second note", "none")
            and len(first) == len(second) == 6 and first[4:] == second[4:] and first[4] != first[5],
            f"{directory}: fixture does not contain two distinct notes on an identical nonempty range")
    require(single(data, "intersection") == (first[2], second[2], second[0], *second[4:]),
            f"{directory}: UI opened the wrong annotation at the intersection")
    updated = (second[0], second[1], "second note updated", *second[3:])
    require(saved == [first, updated], f"{directory}: editing the intersection corrupted another annotation")

    editors: dict[str, EditorObservation] = {}
    routes = (
        ("first", "", "first note", "save", "1"),
        ("second", "", "second note", "save", "2"),
        ("intersection-edit", second[2], " discard", "back", "2"),
        ("intersection-save", second[2], " updated", "save", "2"),
        ("intersection-reedit", updated[2], " discard", "cancel", "2"),
        *((route, "Sample", "!", "cancel", "2") for route in RESULTS),
    )
    for route, before, suffix, action, count in routes:
        editors[route] = check_editor(single(data, route), before, suffix, (width, height))
        require(single(data, f"{route}-close") == (action, "true", "true", "false", "false", start_page, start_position, count),
                f"{directory}: {route} changed the expected stack, book position or annotation count")
    require(single(data, "intersection-edit-back") == ("true", "false", second[2] + " discard"),
            f"{directory}: hiding the keyboard with Back discarded the current draft")
    for route in RESULTS:
        draft = single(data, f"{route}-draft")
        require(len(draft) == 6 and draft[:4] == ("3", "Gateway", "nil", "none") and draft[4] != draft[5]
                and draft[4:] != first[4:], f"{directory}: {route} did not create its own marker-only source range")
    owner_text, rendered_text, saved_text, *bounds = single(data, "intersection-owner-text")
    require(owner_text == rendered_text == saved_text == updated[2],
            f"{directory}: the repainted note diverges from persisted content")
    x, y, w, h = map(int, bounds)
    note_box = (x, y, x + w, y + h)
    require(0 <= x < x + w <= width and 0 <= y < y + h <= height,
            f"{directory}: invalid Book note text geometry: {note_box}")

    environment = f"Linux {meta['arch']}, SDL {width}x{height} at {dpi} DPI"
    evidence: RunEvidence = {
        "status": "pass",
        "command_or_steps": f"tools/ui/check_note_editor.py run --ref {source} --profile {profile} --distribution-zip <checked ZIP>",
        "log": artifact(log, root),
        "observables": [artifact(path, root) for path in (profile_path, runner, trace, *(directory / f"{name}.png" for name in FRAMES))],
        "distribution_sha256": sha256, "appimage_sha256": meta["appimage_sha256"],
        "koreader_version": meta["core"], "environment": environment,
    }
    observation = {"renderer": identity, "reading_position": {"start": (start_page, start_position), "resume": (end_page, end_position)},
                   "editors": editors, "closed": {route: single(data, f"{route}-close") for route, *_ in routes},
                   "created": created, "saved": saved, "reopened": reopened,
                   "result_drafts": {route: single(data, f"{route}-draft") for route in RESULTS},
                   "book_note_viewer_text_after_save": owner_text,
                   **check_visuals(directory, (width, height), single(data, "marker"), editors, note_box)}
    return evidence, observation


def build_row(directory: Path, profile: str, root: Path, base_zip: Path, base_ref: str,
              candidate_zip: Path, candidate_ref: str) -> Result:
    base, before = measure(directory / "base", base_zip, base_ref, profile, root)
    candidate, after = measure(directory / "candidate", candidate_zip, candidate_ref, profile, root)
    require(base["distribution_sha256"] != candidate["distribution_sha256"], "Expected two distinct KindleHF archives")
    changed = [key for key, value in before.items() if after[key] != value]
    require(not changed, f"{directory}: note editor changed across archives in {', '.join(changed)}")
    comparison = directory / "note-editor.json"
    comparison.write_text(json.dumps({"oracle": ORACLE, **after}, indent=2) + "\n", encoding="utf-8")
    return {"contract": CONTRACT, "case": CASE, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": fixture_digest()}, "base": base, "candidate": candidate,
            "comparison": artifact(comparison, root), "oracle_version": ORACLE,
            "normalization": NORMALIZATION, "allowed_deltas": []}


def run(ref: str, archive: Path, appimage: Path, profile: str, output: Path, timeout: int) -> None:
    copy = shutil.copyfile
    fixture = fixture_digest()

    def install_fixture(source: Path, destination: Path, *, follow_symlinks: bool = True) -> str:
        if source == ui_test.ASSETS / "first-book.lua" and Path(destination).name == "299-ui-test.lua":
            source = ui_test.ASSETS / "note-editor.lua"
        return copy(source, destination, follow_symlinks=follow_symlinks)

    argv = ["ui_test.py", "--ref", ref, "--distribution-zip", str(archive), "--appimage", str(appimage),
            "--profile", profile, "--output", str(output), "--timeout", str(timeout), "--cycles", "1",
            "--first-book-open", "epub"]
    with patch.object(shutil, "copyfile", install_fixture), patch.object(sys, "argv", argv):
        ui_test.main()
    require(fixture_digest() == fixture, "Note editor fixture changed during the run")
    (output / "note-editor-runner.json").write_text(json.dumps({"oracle": ORACLE, "fixture_sha256": fixture}) + "\n", encoding="utf-8")


def main(argv: Sequence[str] | None = None) -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    runner = commands.add_parser("run", help="run the editor and restart using the exact project overlay")
    runner.add_argument("--ref", required=True)
    runner.add_argument("--distribution-zip", required=True, type=Path)
    runner.add_argument("--appimage", required=True, type=Path)
    runner.add_argument("--profile", required=True, choices=ui_test.PROFILES)
    runner.add_argument("--output", required=True, type=Path)
    runner.add_argument("--timeout", type=int, default=120)
    verify = commands.add_parser("compare", help="independently check both rendered runs and emit an evidence row")
    verify.add_argument("directory", type=Path)
    verify.add_argument("--evidence-root", required=True, type=Path)
    verify.add_argument("--profile", required=True, choices=ui_test.PROFILES)
    for role in ("base", "candidate"):
        verify.add_argument(f"--{role}-ref", required=True)
        verify.add_argument(f"--{role}-zip", required=True, type=Path)
    args = parser.parse_args(argv)
    try:
        if args.command == "run":
            run(args.ref, args.distribution_zip, args.appimage, args.profile, args.output, args.timeout)
        else:
            print(json.dumps(build_row(args.directory, args.profile, args.evidence_root.resolve(strict=True),
                                       args.base_zip, args.base_ref, args.candidate_zip, args.candidate_ref), indent=2))
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f"Note editor evidence failed: {error}\n")


if __name__ == "__main__":
    main()
