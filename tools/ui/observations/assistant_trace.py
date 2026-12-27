"""Assistant trace observations for KindleHF regression tests."""

import csv
from dataclasses import dataclass
import hashlib
import json
from pathlib import Path
import re
import struct
from typing import TypedDict

from ui_test import APPIMAGE_SHA256, PROFILES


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
