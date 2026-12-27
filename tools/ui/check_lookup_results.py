#!/usr/bin/env python3
"""Measure stacked lookup results on two exact, checksummed KindleHF ZIPs."""

import argparse
import csv
from dataclasses import dataclass
import hashlib
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
from typing import Literal, TypedDict

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ui.check_pencil_repair import describe
from ui_test import APPIMAGE_SHA256, PROFILES, checked_distribution, git


CASE = "stacked-results"
ORACLE = "stacked-lookup-results-v1"
FIXTURES = ("tools/ui_test.py", "tools/ui/highlight.lua", "tools/ui/selection-results.lua",
            "tools/ui/lookup-results.lua", "tools/ui/check_lookup_results.py")
NORMALIZATION = ["lookup-results.tsv:absolute-coordinates"]
PROFILE_NAMES = ("compact", "paperwhite12", "paperwhite12-landscape")
SIDES = ("base", "candidate")
SURFACES = ("dictionary", "translate", "assistant")
EDGES = ("left", "right", "top", "bottom")
RUNNER = "tools/ui_test.py"
TRACE = "lookup-results.tsv"
FIELDS = ("surface", "phase", "action", "x", "y", "w", "h", "hit_x", "hit_y", "observed")
QUOTE_PNGS = ("lookup-translate-quote.png", "lookup-assistant-quote.png")
PNG_NAMES = (
    "result-before.png", *(f"result-restored-{surface}.png" for surface in SURFACES),
    *(f"lookup-{surface}{suffix}.png" for surface in SURFACES for suffix in ("", "-child")),
    *QUOTE_PNGS,
)


class Revision(TypedDict):
    source: str
    distribution_sha256: str


class Profile(Revision):
    profile: str
    width: int
    height: int
    dpi: int
    core: str
    arch: str
    appimage_sha256: str
    menu: str
    selection_results: bool
    legacy_russian_ui: bool


class Artifact(TypedDict):
    path: str
    sha256: str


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


Point = tuple[int, int]
RecordKey = tuple[str, str, str]


@dataclass(frozen=True)
class Rect:
    x: int
    y: int
    w: int
    h: int

    def inside(self, width: int, height: int) -> bool:
        return min(self.x, self.y) >= 0 and min(self.w, self.h) > 0 and (
            self.x + self.w <= width and self.y + self.h <= height
        )

    def contains(self, point: Point) -> bool:
        x, y = point
        return self.x <= x < self.x + self.w and self.y <= y < self.y + self.h

    def intersects(self, other: "Rect") -> bool:
        return (max(self.x, other.x) < min(self.x + self.w, other.x + other.w)
                and max(self.y, other.y) < min(self.y + self.h, other.y + other.h))

    def edge(self, edge: str) -> Point:
        x, y = self.x + self.w // 2, self.y + self.h // 2
        return {"left": (self.x, y), "right": (self.x + self.w - 1, y),
                "top": (x, self.y), "bottom": (x, self.y + self.h - 1)}[edge]


@dataclass(frozen=True)
class Observation:
    rect: Rect
    hit: Point
    value: str


@dataclass(frozen=True)
class Run:
    metadata: Profile
    frames: dict[str, str]
    results: dict[str, dict[str, str]]
    hitboxes: dict[str, dict[str, dict[str, list[int]]]]


EMPTY_RECT = Rect(-1, -1, -1, -1)
EMPTY_HIT = (-1, -1)


def read_trace(path: Path) -> dict[RecordKey, Observation]:
    rows: dict[RecordKey, Observation] = {}
    with path.open(newline="", encoding="utf-8") as file:
        reader = csv.reader(file, delimiter="\t")
        if tuple(next(reader, ())) != FIELDS:
            raise ValueError(f"{path}: unexpected trace header")
        for surface, phase, action, x, y, w, h, hit_x, hit_y, value in reader:
            key = surface, phase, action
            if key in rows:
                raise ValueError(f"{path}: duplicate observation {key}")
            rows[key] = Observation(Rect(int(x), int(y), int(w), int(h)), (int(hit_x), int(hit_y)), value)
    return rows


def read_profile(directory: Path, profile: str) -> Profile:
    metadata: Profile = json.loads((directory / "profile.json").read_bytes())
    width, height, dpi = PROFILES[profile]
    if (metadata["profile"] != profile or (metadata["width"], metadata["height"], metadata["dpi"])
            != (width, height, dpi) or metadata["selection_results"] is not True
            or metadata["legacy_russian_ui"] is not False or metadata["menu"] != "four-actions"
            or metadata["appimage_sha256"] != APPIMAGE_SHA256[metadata["core"]][metadata["arch"]]
            or not re.fullmatch(r"[a-f0-9]{40}", metadata["source"])
            or not re.fullmatch(r"[a-f0-9]{64}", metadata["distribution_sha256"])):
        raise ValueError(f"{directory}: wrong exact ZIP, profile, AppImage or scenario settings")

    return metadata


def inspect(directory: Path, profile: str) -> Run:
    metadata = read_profile(directory, profile)
    width, height, _ = PROFILES[profile]
    log = (directory / "run.log").read_text(encoding="utf-8").splitlines()
    if any(log.count(marker) != 1 for marker in ("LOOKUP_RESULTS_STACKED_OK", "KINDLE_UI_TEST_OK")):
        raise ValueError(f"{directory}: stacked results scenario did not finish")
    rows = read_trace(directory / TRACE)

    def state(surface: str, phase: str, action: str, expected: str) -> str:
        key = surface, phase, action
        sample = rows.pop(key, None)
        if sample != Observation(EMPTY_RECT, EMPTY_HIT, expected):
            raise ValueError(f"{directory}: {key} expected {expected!r}, observed {sample}")
        return sample.value

    results: dict[str, dict[str, str]] = {}
    hitboxes: dict[str, dict[str, dict[str, list[int]]]] = {}
    for surface in SURFACES:
        results[surface] = {
            "source": state(surface, "state", "source", "Reader"),
            "scroll": state(surface, "state", "scroll", "0,1,0"),
            "swipe": state(surface, "state", "swipe", "advances,returns"),
            "clear": state(surface, "state", "clear", "true"),
        }
        hitboxes[surface] = {}
        if surface == "dictionary":
            results[surface]["articles"] = state(surface, "state", "articles", "2")
        for edge in EDGES:
            lookup_key = surface, edge, "lookup"
            lookup = rows.pop(lookup_key, None)
            if lookup is None or lookup.value != "person" or lookup.hit != lookup.rect.edge(edge):
                raise ValueError(f"{directory}: {surface}/{edge} did not look up the selected word at the target edge")
            results[surface][f"lookup-{edge}"] = lookup.value
            results[surface][f"focus-{edge}"] = state(surface, edge, "focus", "owner")
            cells: dict[str, Rect] = {}
            for key in sorted(rows):
                owner, phase, action = key
                if owner != surface or phase != edge or not action.startswith("rect-"):
                    continue
                sample = rows.pop(key)
                if (sample.value != "enabled" or sample.hit != EMPTY_HIT
                        or not sample.rect.inside(width, height)
                        or any(sample.rect.intersects(other) for other in cells.values())):
                    raise ValueError(f"{directory}: {surface}/{edge} has invalid or overlapping hitboxes")
                cells[action.removeprefix("rect-")] = sample.rect
            if cells.get("lookup_selection") != lookup.rect or len(cells) < 2:
                raise ValueError(f"{directory}: {surface}/{edge} is missing the lookup hitbox or its peers")
            if [action for action, rect in cells.items() if rect.contains(lookup.hit)] != ["lookup_selection"]:
                raise ValueError(f"{directory}: {surface}/{edge} tap belongs to another action")
            results[surface][f"enabled-actions-{edge}"] = ",".join(cells)
            hitboxes[surface][edge] = {
                action: [rect.x, rect.y, rect.w, rect.h] for action, rect in cells.items()
            }
            hitboxes[surface][edge]["tap"] = list(lookup.hit)
    if rows:
        raise ValueError(f"{directory}: unexpected observations {sorted(rows)}")

    frames: dict[str, str] = {}
    for name in PNG_NAMES:
        png = (directory / name).read_bytes()
        if (len(png) < 45 or png[:16] != b"\x89PNG\r\n\x1a\n\x00\x00\x00\x0dIHDR"
                or struct.unpack(">II", png[16:24]) != (width, height)
                or not png.endswith(b"\x00\x00\x00\x00IEND\xaeB\x60\x82")):
            raise ValueError(f"{directory}: malformed frame {name}")
        frames[name] = hashlib.sha256(png).hexdigest()
    reader = frames["result-before.png"]
    for surface in SURFACES:
        if reader != frames[f"result-restored-{surface}.png"]:
            raise ValueError(f"{directory}: the reader pixels changed after closing {surface}")
        scene, child = frames[f"lookup-{surface}.png"], frames[f"lookup-{surface}-child.png"]
        if len({reader, scene, child}) != 3:
            raise ValueError(f"{directory}: no separately rendered {surface} result and nested popup")
        quote = frames.get(f"lookup-{surface}-quote.png")
        if quote is not None and quote in (reader, scene, child):
            raise ValueError(f"{directory}: no separately rendered {surface} source quote")
    return Run(metadata, frames, results, hitboxes)


def measure(directory: Path, profile: str) -> dict[str, object]:
    return compare(profile, {side: inspect(directory / side, profile) for side in SIDES})


def compare(profile: str, runs: dict[str, Run]) -> dict[str, object]:
    base, candidate = runs["base"], runs["candidate"]
    if any(base.metadata[key] != candidate.metadata[key] for key in ("core", "arch", "appimage_sha256")):
        raise ValueError("The two ZIPs used different KOReader renderers")
    if base.results != candidate.results:
        raise ValueError("The lookup results expose different actions or state transitions")
    if base.frames["result-before.png"] != candidate.frames["result-before.png"]:
        raise ValueError("Closing the stacked results restores different reader pixels")
    for quote in QUOTE_PNGS:
        if base.frames[quote] != candidate.frames[quote]:
            raise ValueError(f"The two ZIPs display different source quote pixels in {quote}")
    revisions: dict[str, Revision] = {
        side: {"source": run.metadata["source"], "distribution_sha256": run.metadata["distribution_sha256"]}
        for side, run in runs.items()
    }
    if (revisions["base"]["source"] == revisions["candidate"]["source"]
            or revisions["base"]["distribution_sha256"] == revisions["candidate"]["distribution_sha256"]):
        raise ValueError("Stacked results parity requires two distinct revisions and ZIPs")
    return {
        "oracle": ORACLE, "profile": profile, "revisions": revisions, "results": base.results,
        "hitboxes": {side: run.hitboxes for side, run in runs.items()},
        "frames": {side: run.frames for side, run in runs.items()},
    }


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
    sha = hashlib.sha256()
    for path in FIXTURES:
        sha.update(hashlib.sha256((harness / path).read_bytes()).digest())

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
        "input": {"fixture_sha256": sha.hexdigest()}, "base": run("base"), "candidate": run("candidate"),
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
