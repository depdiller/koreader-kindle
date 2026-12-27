"""Independent checks for windows evidence."""

import json

import dependencies

from .inputs import read_json
from .row import Check


def verify_measurements(check, checker, label):
    key = check.key
    check.fixture(checker.FIXTURES)
    measured = checker.measure(check.comparison.parent, key[2])
    if measured != read_json(check.comparison):
        raise ValueError(f"{label} comparison differs from its measured results for {'/'.join(key)}")
    for side in ("base", "candidate"):
        log, files = checker.evidence_files(check.comparison.parent, side)
        check.verify_files(side, log, files, label)
        check.verify_revision(side, measured, label)


def verify_window(check, checker, label):
    row, key = check.row, check.key
    if (row["oracle_version"] != checker.ORACLE
            or row["normalization"] != checker.NORMALIZATION or row["allowed_deltas"]):
        raise ValueError(f"Unexpected {label} oracle for {'/'.join(key)}")
    if not check.archive_paths:
        raise ValueError(f"{label} verification requires both measured ZIPs")
    check.fixture(checker.FIXTURES)
    expected = read_json(check.comparison)
    for side in ("base", "candidate"):
        run, observed = checker.measure(
            check.comparison.parent / side, check.archive_paths[side],
            check.evidence[side]["commit"], key[2], check.artifacts.root)
        if run != row[side]:
            raise ValueError(f"Wrong measured {label} artifacts or metadata for {side}")
        rebuilt = json.loads(json.dumps({"oracle": checker.ORACLE, **observed}))
        if rebuilt != expected:
            raise ValueError(f"{label} comparison differs from measured results for {side}")


def close_error(check: Check):
    from ui import check_ownership_repair

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    evidence = check.evidence
    spec = check_ownership_repair.CASES[key[1]]
    if (row["oracle_version"] != check_ownership_repair.ORACLE
            or row["normalization"] or row["allowed_deltas"] != spec["delta"]):
        raise ValueError(f"Unexpected window ownership oracle for {'/'.join(key)}")
    check.fixture(spec["fixture"])
    archives = {} if key[2] == "host" else None
    for side in ("base", "candidate"):
        log, files = check_ownership_repair.file_paths(comparison.parent, key[1], side)
        recorded = {artifacts.check(item) for item in row[side]["observables"]}
        if archives is not None:
            if len(recorded) != 1:
                raise ValueError(f"Host ownership evidence requires the {side} archive")
            archives[side] = next(iter(recorded))
        elif recorded != set(files):
            raise ValueError(f"Missing measured window ownership artifacts for {side}")
        if log != artifacts.check(row[side]["log"]):
            raise ValueError(f"Wrong window ownership log for {side}")
    measured = check_ownership_repair.measure(comparison.parent, key[1], key[2], archives, dependencies.ROOT)
    if measured != read_json(comparison):
        raise ValueError(f"Window ownership comparison differs from its measured results for {'/'.join(key)}")
    for side in ("base", "candidate"):
        expected = {"distribution_sha256": row[side]["distribution_sha256"]}
        if archives is None:
            expected["source"] = evidence[side]["commit"]
        if measured["revisions"][side] != expected:
            raise ValueError(f"Wrong {side} revision or ZIP for window ownership")


def resource_budget(check: Check):
    from ui import check_window_budget

    key, row = check.key, check.row
    if (row["oracle_version"] != check_window_budget.ORACLE
            or row["normalization"] or row["allowed_deltas"]):
        raise ValueError(f"Unexpected window budget oracle for {'/'.join(key)}")
    verify_measurements(check, check_window_budget, "window budget")


def page_preview(check: Check):
    from ui import check_page_preview

    key, row = check.key, check.row
    if (row["oracle_version"] != check_page_preview.ORACLE
            or row["normalization"] or row["allowed_deltas"]):
        raise ValueError(f"Unexpected page preview oracle for {'/'.join(key)}")
    verify_measurements(check, check_page_preview, "page preview")


def lookup(check: Check):
    from ui import check_lookup_results

    key, row = check.key, check.row
    if (row["oracle_version"] != check_lookup_results.ORACLE
            or row["normalization"] != check_lookup_results.NORMALIZATION or row["allowed_deltas"]):
        raise ValueError(f"Unexpected stacked lookup oracle for {'/'.join(key)}")
    verify_measurements(check, check_lookup_results, "stacked lookup")


def editor(check: Check):
    from ui import check_note_editor

    verify_window(check, check_note_editor, "note editor")


def stack(check: Check):
    from ui import check_window_stack

    verify_window(check, check_window_stack, "window stack")


def pdf_persistence(check: Check):
    from ui import check_pdf_persistence

    key, row = check.key, check.row
    if (row["oracle_version"] != check_pdf_persistence.ORACLE
            or row["normalization"] or row["allowed_deltas"]):
        raise ValueError(f"Unexpected PDF persistence oracle for {'/'.join(key)}")
    verify_measurements(check, check_pdf_persistence, "PDF persistence")
