"""Inputs scoped to one oracle and checks shared by all evidence rows."""

from dataclasses import dataclass
from pathlib import Path
from typing import Callable

from .contracts import DISTRIBUTION_CASES
from .inputs import Artifacts, distribution_for, uses_main


@dataclass(frozen=True)
class Check:
    key: tuple
    row: dict
    comparison: Path
    artifacts: Artifacts
    evidence: dict
    archive_paths: dict | None
    read_harness: Callable
    historical: tuple
    main_zip: Path | None
    verify_fixture: Callable

    def fixture(self, files):
        self.verify_fixture(self.row, self.read_harness, files)

    def verify_files(self, side, log, files, label):
        recorded = {self.artifacts.check(item) for item in self.row[side]["observables"]}
        if log != self.artifacts.check(self.row[side]["log"]) or recorded != set(files):
            raise ValueError(f"Missing measured {label} artifacts for {side}")

    def verify_revision(self, side, measured, label):
        expected = {"source": self.evidence[side]["commit"],
                    "distribution_sha256": self.row[side]["distribution_sha256"]}
        if measured["revisions"][side] != expected:
            raise ValueError(f"Wrong {side} revision or ZIP for {label}")


def verify_receipts(key, row, expected, artifacts, zip_digests, phase):
    mode, assertion = expected
    if row["mode"] != mode:
        raise ValueError(f"Evidence mode differs from the catalog for {'/'.join(key)}")
    if assertion and (row["base"] or {}).get("assertion") != assertion:
        raise ValueError(f"Wrong baseline failure for {'/'.join(key)}")
    comparison = artifacts.check(row["comparison"])
    for side in ("base", "candidate"):
        run = row[side]
        if run is None:
            continue
        artifacts.check(run["log"])
        for observable in run["observables"]:
            artifacts.check(observable)
        distribution = run.get("distribution_sha256")
        if (zip_digests and (phase == "release" or uses_main(*key[:2])
                             or key[:2] in DISTRIBUTION_CASES or distribution)
                and distribution != distribution_for(key[0], side, zip_digests, key[1])):
            raise ValueError(f"Wrong {side} distribution SHA-256 for {'/'.join(key)}")
    return comparison
