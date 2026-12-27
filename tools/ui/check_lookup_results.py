#!/usr/bin/env python3
"""Measure stacked lookup results on two exact, checksummed KindleHF ZIPs."""

import argparse
from dataclasses import dataclass
import json
import os
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
from typing import Literal, TypedDict

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from delivery.proof.fixtures import fixture_sha256
from ui.check_pencil_repair import describe
from ui_test import APPIMAGE_SHA256 as APPIMAGE_SHA256, PROFILES as PROFILES, checked_distribution, git
from ui.observations.evidence import Artifact
from ui.observations.lookup_geometry import (
    EDGES as EDGES, FIELDS as FIELDS, ORACLE, PNG_NAMES, Profile, QUOTE_PNGS as QUOTE_PNGS, Rect as Rect, SIDES, SURFACES as SURFACES, TRACE, compare,
    inspect, measure as measure, read_profile,
)


CASE = "stacked-results"
FIXTURES = ("tools/ui_test.py", "tools/ui/highlight.lua", "tools/ui/selection-results.lua",
            "tools/ui/lookup-results.lua", "tools/ui/check_lookup_results.py")


NORMALIZATION = ["lookup-results.tsv:absolute-coordinates"]
PROFILE_NAMES = ("compact", "paperwhite12", "paperwhite12-landscape")
RUNNER = "tools/ui_test.py"


class EvidenceRun(TypedDict):
    status: Literal["pass"]
    command_or_steps: str
    log: Artifact
    observables: list[Artifact]
    distribution_sha256: str
    appimage_sha256: str
    koreader_version: str
    environment: str


class EvidenceRow(TypedDict):
    contract: Literal["lookup.results"]
    case: str
    profile: str
    mode: Literal["parity"]
    input: dict[str, str]
    base: EvidenceRun
    candidate: EvidenceRun
    comparison: Artifact
    oracle_version: str
    normalization: list[str]
    allowed_deltas: list[str]


def evidence_files(directory: Path, side: str) -> tuple[Path, list[Path]]:
    folder = directory / side
    return folder / "run.log", [folder / name for name in ("profile.json", TRACE, *PNG_NAMES)]


def build_row(directory: Path, profile: str, root: Path, harness: Path,
              expected: dict[str, Profile] | None = None) -> EvidenceRow:
    runs = {side: inspect(directory / side, profile) for side in SIDES}
    if expected is not None and expected != {side: run.metadata for side, run in runs.items()}:
        raise ValueError("Stacked results metadata changed after the runner finished")
    measured = compare(profile, runs)
    comparison = directory / f"{CASE}.json"
    comparison.write_text(json.dumps(measured, indent=2) + "\n", encoding="utf-8")
    fixture = fixture_sha256(FIXTURES, harness)

    def run(side: str) -> EvidenceRun:
        log, files = evidence_files(directory, side)
        metadata = runs[side].metadata
        frames = runs[side].frames

        def observable(path: Path) -> Artifact:
            if path.name not in frames:
                return describe(path, root)
            return {"path": path.resolve(strict=True).relative_to(root).as_posix(), "sha256": frames[path.name]}

        return {
            "status": "pass",
            "command_or_steps": "KINDLE_STACKED_LOOKUPS=1 tools/ui_test.py --distribution-zip … --selection-results",
            "log": describe(log, root), "observables": [observable(file) for file in files],
            "distribution_sha256": metadata["distribution_sha256"], "appimage_sha256": metadata["appimage_sha256"],
            "koreader_version": metadata["core"],
            "environment": f"Linux {metadata['arch']}, SDL {metadata['width']}x{metadata['height']} at {metadata['dpi']} DPI",
        }

    return {
        "contract": "lookup.results", "case": CASE, "profile": profile, "mode": "parity",
        "input": {"fixture_sha256": fixture}, "base": run("base"), "candidate": run("candidate"),
        "comparison": describe(comparison, root), "oracle_version": ORACLE,
        "normalization": NORMALIZATION, "allowed_deltas": [],
    }


def write_dictionary_fixture(directory: Path) -> None:
    primary = "A person who reads." + "\n\nThe navigator records the result and reads the long offline dictionary entry." * 110
    for stem, title, definitions in (
        ("lookup-a", "Lookup A", {"person": "Offline nested definition.", "Reader": primary}),
        ("lookup-b", "Lookup B", {"Reader": "An alternate definition."}),
    ):
        index = bytearray()
        data = bytearray()
        for word in sorted(definitions, key=str.lower):
            article = definitions[word].encode("utf-8")
            index.extend(word.encode("utf-8") + b"\x00" + struct.pack(">II", len(data), len(article)))
            data.extend(article)
        (directory / f"{stem}.dict").write_bytes(data)
        (directory / f"{stem}.idx").write_bytes(index)
        (directory / f"{stem}.ifo").write_text(
            "StarDict's dict ifo file\nversion=2.4.2\n"
            f"bookname={title}\nwordcount={len(definitions)}\nidxfilesize={len(index)}\nsametypesequence=m\n",
            encoding="utf-8",
        )


@dataclass(frozen=True)
class Input:
    ref: str
    archive: Path


def run_exact(directory: Path, profile: str, appimage: Path, timeout: int,
              inputs: tuple[Input, Input]) -> dict[str, Profile]:
    expected = {}
    with tempfile.TemporaryDirectory(prefix="stacked-results-dict-") as temp:
        fixture = Path(temp)
        write_dictionary_fixture(fixture)
        env = {**os.environ, "KINDLE_STACKED_LOOKUPS": "1", "STARDICT_DATA_DIR": str(fixture)}
        for side, supplied in zip(SIDES, inputs):
            archive = supplied.archive.resolve(strict=True)
            digest = checked_distribution(archive)
            commit = git("rev-parse", "--verify", "--end-of-options", supplied.ref + "^{commit}").decode().strip()
            output = directory / side
            subprocess.run(
                [sys.executable, str(Path(__file__).resolve().parents[2] / RUNNER),
                 "--ref", commit, "--distribution-zip", str(archive), "--appimage", str(appimage),
                 "--selection-results", "--profile", profile, "--timeout", str(timeout), "--output", str(output)],
                env=env, check=True, stdout=sys.stderr,
            )
            metadata = read_profile(output, profile)
            if metadata["source"] != commit or metadata["distribution_sha256"] != digest:
                raise ValueError(f"{output}: runner used a different revision or ZIP")
            expected[side] = metadata
    return expected


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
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
    if args.run and not all((args.base_ref, args.candidate_ref, args.base_zip, args.candidate_zip, args.appimage)):
        parser.error("--run requires both ZIPs, both refs and the pinned AppImage")
    if not args.run and any((args.base_ref, args.candidate_ref, args.base_zip, args.candidate_zip, args.appimage)):
        parser.error("ZIPs, refs and AppImage apply to --run")
    if args.timeout < 1:
        parser.error("--timeout must be positive")
    try:
        root = args.evidence_root.resolve(strict=True)
        directory = args.directory.resolve()
        directory.relative_to(root)
        expected = None
        if args.run:
            directory.mkdir(parents=True, exist_ok=True)
            expected = run_exact(directory, args.profile, args.appimage.resolve(strict=True), args.timeout,
                                 (Input(args.base_ref, args.base_zip), Input(args.candidate_ref, args.candidate_zip)))
        row = build_row(directory, args.profile, root, Path(__file__).resolve().parents[2], expected)
        print(json.dumps(row, indent=2, ensure_ascii=False))
    except (OSError, KeyError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Stacked lookup results failed: {error}\n")


if __name__ == "__main__":
    main()
