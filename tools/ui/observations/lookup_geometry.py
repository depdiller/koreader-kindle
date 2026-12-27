"""Lookup geometry observations for KindleHF regression tests."""

import csv
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
import re
import struct
from typing import TypedDict

from ui_test import APPIMAGE_SHA256, PROFILES


ORACLE = "stacked-lookup-results-v1"
SIDES = ("base", "candidate")
SURFACES = ("dictionary", "translate", "assistant")
EDGES = ("left", "right", "top", "bottom")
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
