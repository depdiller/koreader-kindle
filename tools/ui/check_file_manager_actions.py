#!/usr/bin/env python3
"""Replay KOAssistant's two-EPUB comparison from a clean FileManager on exact ZIPs."""

import argparse
import json
from pathlib import Path
import platform
import shutil
import subprocess
import sys
from typing import Any
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test
from ui.check_assistant_book_picker import Row, RunEvidence
from ui.check_pencil_repair import describe
from ui.observations.book_actions import (
    BOOKS, FIXTURES as FIXTURES, FOLDER, evidence_files, fixture_digest, observe,
)
from ui.observations.evidence import require


CONTRACT = "assistant.file-manager-actions"
CASE = "file-browser-action-menus"
ORACLE = "file-manager-actions-sdl-v1"
SCENARIO = ui_test.ASSETS / "file-manager-actions.lua"
SIDES = ("base", "candidate")
NORMALIZATION = ["isolated runtime book directory to fixture-relative paths",
                 "multi-book comparison order follows unordered FileManager selection"]


def source_ref(ref: str) -> str:
    return ui_test.git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").decode().strip()


def write_books(directory: Path) -> None:
    directory.mkdir()
    (directory / FOLDER).mkdir()
    source = directory.parent / "epub-template.zip"
    ui_test.write_selection_epub(source)
    with zipfile.ZipFile(source) as template:
        for index, (filename, (title, author)) in enumerate(BOOKS.items(), 1):
            with zipfile.ZipFile(directory / filename, "w") as archive:
                for name in template.namelist():
                    content = template.read(name)
                    if name == "package.opf":
                        content = content.replace(b"Selection journeys", title.encode())
                        content = content.replace(b"<dc:language>", f"<dc:creator>{author}</dc:creator>"
                                                                      "<dc:language>".encode())
                        content = content.replace(b"kindlehf-selection-fixture", f"comparison-book-{index}".encode())
                    archive.writestr(zipfile.ZipInfo(name), content)
    source.unlink()


def exercise(output: Path, profile: str, source: str, archive: Path, appimage: Path) -> None:
    output = output.absolute()
    output.mkdir(parents=True)
    inputs = output / "books"
    write_books(inputs)
    args = ui_test.argument_parser().parse_args([
        "--ref", source, "--distribution-zip", str(archive), "--appimage", str(appimage),
        "--menu-design", "project",
        "--profile", profile, "--cycles", "1", "--output", str(output),
    ])
    launch = subprocess.run

    def audit(command: list[str], *args: Any, **kwargs: Any) -> subprocess.CompletedProcess:
        if not isinstance(command, list) or not command or command[0] != "./reader.lua":
            return launch(command, *args, **kwargs)
        env = kwargs["env"].copy()
        home = Path(env["KO_HOME"])
        books = home.parent / "comparison-books"
        shutil.copytree(inputs, books)
        settings = home / "settings.reader.lua"
        # Use the same native browser on both releases and shorten the displayed root to Home.
        config = settings.read_text().replace("return {", f"return {{ home_dir = {json.dumps(str(books))},", 1)
        config = config.replace("qrclipboard = true", "qrclipboard = true, coverbrowser = true, simpleui = true")
        settings.write_text(config)
        (home / "patches/299-ui-test.lua").write_bytes(SCENARIO.read_bytes())
        env["KINDLE_FILE_ACTION_BOOKS"] = str(books)
        return launch(["./reader.lua", str(books)], *args, **{**kwargs, "env": env})

    fixture = fixture_digest()
    core = json.loads(ui_test.git("show", f"{source}:{ui_test.dependencies.LOCK.as_posix()}"))["kindlehf"]
    appimage_digest = ui_test.APPIMAGE_SHA256[core["version"]][platform.machine()]
    distribution = ui_test.checked_distribution(archive)
    with patch.object(subprocess, "run", audit):
        ui_test.exercise(args, output, core, source, appimage_digest, distribution)
    require(fixture_digest() == fixture, "Fixture changed during KOReader run")
    (output / "fixture.sha256").write_text(fixture + "\n", encoding="ascii")


def build_row(directory: Path, profile: str, root: Path, base_zip: Path, base_ref: str,
              candidate_zip: Path, candidate_ref: str, *, write: bool = False) -> Row:
    runs = {"base": observe(directory / "base", profile, base_ref, base_zip),
            "candidate": observe(directory / "candidate", profile, candidate_ref, candidate_zip)}
    base, candidate = runs["base"], runs["candidate"]
    for field in ("book_sha256", "states", "gestures", "comparison_books"):
        require(base[field] == candidate[field], f"FileManager {field} changed between distributions")
    for field in ("profile", "width", "height", "dpi", "core", "arch", "appimage_sha256"):
        require(base["runtime"][field] == candidate["runtime"][field], f"Different {field} between distributions")
    fixture = fixture_digest()
    report = directory / (CASE + ".json")
    measured = {"oracle": ORACLE, "fixture_sha256": fixture, "runs": runs}
    if write:
        report.write_text(json.dumps(measured, ensure_ascii=False, indent=2) + "\n")
    else:
        require(json.loads(report.read_bytes()) == measured, "Stale FileManager comparison")

    def evidence(side: str) -> RunEvidence:
        folder = directory / side
        env = runs[side]["runtime"]
        return {"status": "pass", "command_or_steps": f"tools/ui/check_file_manager_actions.py run --profile {profile}",
                "log": describe(folder / "run.log", root),
                "observables": [describe(file, root) for file in evidence_files(folder)],
                "distribution_sha256": env["distribution_sha256"], "appimage_sha256": env["appimage_sha256"],
                "environment": f"Linux {env['arch']} SDL {profile}", "koreader_version": env["core"]}

    return {"contract": CONTRACT, "case": CASE, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": fixture}, "base": evidence("base"), "candidate": evidence("candidate"),
            "comparison": describe(report, root), "oracle_version": ORACLE, "normalization": NORMALIZATION,
            "allowed_deltas": []}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    run = commands.add_parser("run")
    compare = commands.add_parser("compare")
    for command in (run, compare):
        command.add_argument("--profile", choices=ui_test.PROFILES, required=True)
    run.add_argument("--output", type=Path, required=True)
    run.add_argument("--ref", required=True)
    run.add_argument("--distribution-zip", type=Path, required=True)
    run.add_argument("--appimage", type=Path, required=True)
    compare.add_argument("directory", type=Path)
    compare.add_argument("--evidence-root", type=Path, required=True)
    for side in SIDES:
        compare.add_argument("--" + side + "-ref", required=True)
        compare.add_argument("--" + side + "-zip", required=True, type=Path)
    args = parser.parse_args()
    try:
        if args.command == "run":
            ref = source_ref(args.ref)
            exercise(args.output, args.profile, ref, args.distribution_zip, args.appimage)
        else:
            row = build_row(args.directory, args.profile, args.evidence_root.resolve(strict=True), args.base_zip, source_ref(args.base_ref),
                            args.candidate_zip, source_ref(args.candidate_ref), write=True)
            (args.directory / ("row-" + CASE + ".json")).write_text(json.dumps(row, indent=2) + "\n")
    except (OSError, KeyError, ValueError, TypeError, subprocess.SubprocessError) as error:
        parser.exit(1, f"FileManager action evidence failed: {error}\n")


if __name__ == "__main__":
    main()
