#!/usr/bin/env python3
"""Compare Vocabulary Review persistence and passage identity on exact KindleHF ZIPs."""

import argparse
import io
import json
from pathlib import Path
import platform
import re
import sqlite3
import subprocess
import sys
from typing import Any
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from delivery.proof.fixtures import fixture_sha256
import ui_test
from ui.check_pencil_repair import describe
from ui.observations.evidence import require
from ui.observations.passage import PNG_SUFFIXES, passages
from ui.observations.review_session import (
    SCENARIO, SELECTIONS, WRITES, grading, load_json, source_inputs,
)


CONTRACTS = {"write-and-grade": "vocab.storage-and-review", "source-identity": "vocab.passage"}
SIDES = ("base", "candidate")
PROFILES = ("compact", "paperwhite12", "paperwhite12-landscape")
FIXTURES = ("tools/ui_test.py", "tools/ui/highlight.lua", "tools/ui/vocab-review-passage.lua",
            "tools/ui/check_vocab_review_passage.py")


ORACLE = "vocabulary-sqlite-review-passage-v2"


def fixture_digest() -> str:
    return fixture_sha256(FIXTURES, ui_test.build.ROOT)


def record_input(path: Path) -> dict[str, str]:
    return {"path": path.as_posix(), "sha256": ui_test.dependencies.sha256(path)}


def exercise(directory: Path, case: str, profile: str, source: str, archive: Path, appimage: Path) -> None:
    directory = directory.resolve()
    directory.mkdir(parents=True)
    inputs = directory / "books"
    recorded: dict[str, dict[str, str]] = {}
    if case == "source-identity":
        inputs.mkdir()
        epub = inputs / "selection.epub"
        ui_test.write_selection_epub(epub)
        original = io.BytesIO(epub.read_bytes())
        with zipfile.ZipFile(original) as before, zipfile.ZipFile(epub, "w") as stable:
            for name in before.namelist():
                stable.writestr(zipfile.ZipInfo(name, (2025, 1, 1, 0, 0, 0)), before.read(name))
        ui_test.write_selection_pdf(inputs / "selection.pdf")
        for format in SELECTIONS:
            relative = f"books/selection.{format}"
            recorded[relative] = record_input(directory / relative)
    args = ui_test.argument_parser().parse_args([
        "--ref", source, "--distribution-zip", str(archive), "--appimage", str(appimage),
        "--profile", profile, "--cycles", "1", "--output", str(directory), "--vocabulary", "manual-legacy",
    ])
    launch = subprocess.run
    fixture = fixture_digest()

    def audit(command: list[str], *args: Any, **kwargs: Any) -> subprocess.CompletedProcess:
        if not isinstance(command, list) or command[0] != "./reader.lua":
            return launch(command, *args, **kwargs)
        if case == "write-and-grade":
            book = Path(command[1])
            recorded["test-book.txt"] = record_input(book)
        kwargs["env"] = dict(
            kwargs["env"], KINDLE_VOCABULARY_SCENARIO=str(ui_test.ASSETS / "vocab-review-passage.lua"),
            KINDLE_VOCAB_FORMAL_CASE=case, KINDLE_VOCAB_EPUB=str(inputs / "selection.epub"),
            KINDLE_VOCAB_PDF=str(inputs / "selection.pdf"),
        )
        return launch(command, *args, **kwargs)

    core = json.loads(ui_test.git("show", f"{source}:{ui_test.dependencies.LOCK.as_posix()}"))["kindlehf"]
    digest = ui_test.APPIMAGE_SHA256[core["version"]][platform.machine()]
    distribution = ui_test.checked_distribution(archive)
    with patch.object(subprocess, "run", audit):
        ui_test.exercise(args, directory, core, source, digest, distribution)
    require(fixture_digest() == fixture, "Vocabulary fixtures changed during the run")
    (directory / "runner.json").write_text(json.dumps({
        "source": source, "profile": profile, "case": case,
        "distribution_sha256": distribution, "fixture_sha256": fixture,
        "recorded_directory": directory.as_posix(), "recorded_inputs": recorded,
    }) + "\n")


NORMALIZATION = ["replace absolute path in serialized SQLite source after verifying the file fingerprint",
                 "map unique random card IDs consistently across SQLite snapshots and Review by fixture role"]


def measure(directory: Path, profile: str, archives: dict[str, Path], case: str) -> dict[str, Any]:
    fixture = fixture_digest()
    width, height, dpi = ui_test.PROFILES[profile]
    runs = {}
    environment = None
    for side in SIDES:
        folder = directory / side
        stamp = load_json(folder / "runner.json")
        recorded_directory = stamp.pop("recorded_directory")
        recorded_inputs = stamp.pop("recorded_inputs")
        metadata = load_json(folder / "profile.json")
        distribution = ui_test.checked_distribution(archives[side])
        identity = {key: metadata[key] for key in ("core", "arch", "appimage_sha256")}
        require(stamp == {"source": metadata["source"], "profile": profile, "case": case,
                           "distribution_sha256": distribution, "fixture_sha256": fixture}
                and re.fullmatch(r"[a-f0-9]{40}", metadata["source"]) is not None
                and (metadata["width"], metadata["height"], metadata["dpi"]) == (width, height, dpi)
                and metadata["profile"] == profile and metadata["distribution_sha256"] == distribution
                and metadata["menu"] == "four-actions" and metadata["cycles"] == 1
                and metadata["vocabulary"] == "manual-legacy" and metadata["legacy_russian_ui"] is False
                and identity["appimage_sha256"] == ui_test.APPIMAGE_SHA256[identity["core"]][identity["arch"]]
                and environment in (None, identity), f"{folder}: wrong fixture, ZIP, profile or AppImage")
        environment = identity
        log = (folder / "run.log").read_text(errors="replace")
        require(all(log.splitlines().count(marker) == 1 for marker in ("VOCAB_REVIEW_PASSAGE_OK", "KINDLE_UI_TEST_OK"))
                and "Patching failed:" not in log, f"{folder}: incomplete Vocabulary scenario")
        sources = source_inputs(folder, case, recorded_directory, recorded_inputs)
        results = grading(folder, log, sources) if case == "write-and-grade" else passages(folder, sources)
        runs[side] = {"source": metadata["source"], "distribution_sha256": distribution, "results": results}
    require(runs["base"]["results"] == runs["candidate"]["results"],
            f"{case}/{profile}: underlying Vocabulary observations differ between the ZIPs")
    return {"oracle": ORACLE, "case": case, "profile": profile, "fixture_sha256": fixture,
            "environment": environment, "runs": runs}


def evidence_files(folder: Path, case: str) -> list[Path]:
    files = [folder / "runner.json", folder / "profile.json", folder / SCENARIO]
    if case == "write-and-grade":
        files += [folder / "test-book.txt", *(folder / (label + ".sqlite3") for label in WRITES)]
    else:
        for format in SELECTIONS:
            files += [folder / "books" / f"selection.{format}", folder / f"{format}-saved.sqlite3"]
            files += [folder / f"{format}-{suffix}.png" for suffix in PNG_SUFFIXES]
    return files


def build_row(
    directory: Path, profile: str, root: Path, archives: dict[str, Path], case: str, *, write: bool = False,
) -> dict[str, Any]:
    data = measure(directory, profile, archives, case)
    comparison = directory / (case + ".json")
    if write:
        comparison.write_text(json.dumps(data, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
    require(load_json(comparison) == data, "Stale Vocabulary comparison")
    root = root.resolve(strict=True)
    env = data["environment"]

    def evidence(side: str) -> dict[str, Any]:
        folder = directory / side
        return {"status": "pass", "command_or_steps": f"tools/ui/check_vocab_review_passage.py {case} {profile}",
                "log": describe(folder / "run.log", root),
                "observables": [describe(p, root) for p in evidence_files(folder, case)],
                "distribution_sha256": data["runs"][side]["distribution_sha256"],
                "environment": f"Linux {env['arch']} SDL {profile}",
                "appimage_sha256": env["appimage_sha256"], "koreader_version": env["core"]}

    return {"contract": CONTRACTS[case], "case": case, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": data["fixture_sha256"]}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root),
            "oracle_version": ORACLE, "normalization": NORMALIZATION, "allowed_deltas": []}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--case", choices=CONTRACTS, required=True)
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--appimage", type=Path)
    output_mode = parser.add_mutually_exclusive_group()
    output_mode.add_argument("--run-only", action="store_true", help="run SDL and retain raw observations")
    output_mode.add_argument("--record", action="store_true", help="record comparison from existing observations")
    for side in SIDES:
        parser.add_argument("--" + side, required=True)
        parser.add_argument("--" + side + "-zip", required=True, type=Path)
    args = parser.parse_args()
    if args.run_only and not args.appimage:
        parser.error("--run-only requires --appimage")
    if args.record and args.appimage:
        parser.error("--record compares existing observations")
    archives = {side: getattr(args, side + "_zip") for side in SIDES}
    try:
        refs = {side: ui_test.git("rev-parse", "--verify", "--end-of-options",
                                getattr(args, side) + "^{commit}").decode().strip() for side in SIDES}
        if args.appimage:
            for side in SIDES:
                exercise(args.directory / side, args.case, args.profile, refs[side], archives[side], args.appimage)
        if args.run_only:
            return
        write = args.appimage is not None or args.record
        row = build_row(args.directory, args.profile, args.evidence_root, archives, args.case, write=write)
        measured = load_json(args.directory / (args.case + ".json"))
        require(all(measured["runs"][side]["source"] == refs[side] for side in SIDES), "Wrong source revision")
        row_path = args.directory / "row.json"
        if write:
            row_path.write_text(json.dumps(row, ensure_ascii=False, indent=2) + "\n")
        else:
            require(load_json(row_path) == row, "Stale Vocabulary evidence row")
    except (OSError, KeyError, ValueError, TypeError, sqlite3.Error, subprocess.SubprocessError) as error:
        parser.exit(1, f"Vocabulary evidence failed: {error}\n")


if __name__ == "__main__":
    main()
