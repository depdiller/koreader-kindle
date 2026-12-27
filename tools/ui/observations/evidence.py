"""Shared typed evidence and assertions for UI scenarios."""

from pathlib import Path
from typing import TypedDict

import dependencies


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
            "sha256": dependencies.sha256(path)}
