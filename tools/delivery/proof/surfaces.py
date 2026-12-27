"""Independent checks for surfaces evidence."""

import json

from .inputs import read_json
from .row import Check


def geometry(check: Check):
    from ui import check_rendered_geometry

    key, row = check.key, check.row
    comparison = check.comparison
    normalization = check_rendered_geometry.normalization(key[1])
    if (row["oracle_version"] != check_rendered_geometry.ORACLE
            or row["normalization"] != normalization or row["allowed_deltas"]):
        raise ValueError(f"Unexpected rendered geometry oracle for {'/'.join(key)}")
    check.fixture(check_rendered_geometry.fixture_files(key[1]))
    for side in ("base", "candidate"):
        log, files = check_rendered_geometry.evidence_files(comparison.parent, side, key[1])
        check.verify_files(side, log, files, "geometry")
    measured = check_rendered_geometry.measure(comparison.parent, key[2], key[1])
    if measured != read_json(comparison):
        raise ValueError(f"Geometry comparison differs from its measured results for {'/'.join(key)}")
    for side in ("base", "candidate"):
        check.verify_revision(side, measured, "rendered geometry")


def rows(check: Check):
    from ui import check_row_layout

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    evidence, archive_paths = check.evidence, check.archive_paths
    if not archive_paths:
        raise ValueError("Row layout verification requires both measured ZIPs")
    case = key[1]
    check.fixture(check_row_layout.FIXTURES[case])
    refs = {side: evidence[side]["commit"] for side in ("base", "candidate")}
    rebuilt = check_row_layout.build_row(comparison.parent, case, key[2], archive_paths, refs, artifacts.root)
    if row != rebuilt:
        raise ValueError("Row layout evidence differs from independently measured results")


def reader_variants(check: Check):
    from ui import check_reader_variants

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    evidence, archive_paths = check.evidence, check.archive_paths
    if not archive_paths:
        raise ValueError("Reader variant verification requires both measured ZIPs")
    case = key[1]
    fixture = ("tools/ui/check_reader_variants.py", "tools/ui_test.py", "tools/ui/reader-variants.lua",
               f"tools/ui/{check_reader_variants.CASES[case]}.lua",
               *(f"tools/ui/{asset}" for asset in check_reader_variants.SHARED_ASSETS))
    check.fixture(fixture)
    if (row["oracle_version"] != check_reader_variants.ORACLE
            or row["normalization"] != check_reader_variants.normalization(case) or row["allowed_deltas"]):
        raise ValueError(f"Unexpected reader variants oracle for {'/'.join(key)}")
    observed = {}
    for side in ("base", "candidate"):
        run, observed[side] = check_reader_variants.measure(
            case, comparison.parent / side, key[2], artifacts.root, archive_paths[side], evidence[side]["commit"])
        if run != row[side]:
            raise ValueError(f"Reader variant artifacts differ from independently measured {side} results")
    measured = check_reader_variants.compare_observations(case, observed["base"], observed["candidate"])
    if json.loads(json.dumps(measured)) != read_json(comparison):
        raise ValueError("Reader variant comparison differs from independently measured results")


def coverage(check: Check):
    import check_ui_surface_scope

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    historical, main_zip = check.historical, check.main_zip
    if not check.archive_paths:
        raise ValueError("UI state coverage requires both measured ZIPs")
    evidence, archive_paths = historical
    check.fixture(check_ui_surface_scope.FIXTURES)
    refs = {side: evidence[side]["commit"] for side in ("base", "candidate")}
    rebuilt = check_ui_surface_scope.build_row(
        comparison.parent, artifacts.root, archive_paths, refs, evidence["rows"], key[2], main_zip=main_zip)
    if row != rebuilt:
        raise ValueError("UI state coverage differs from archived scenario receipts")


def surface_inventory(check: Check):
    import check_ui_inventory

    row = check.row
    comparison, artifacts = check.comparison, check.artifacts
    evidence, archive_paths = check.evidence, check.archive_paths
    if not archive_paths:
        raise ValueError("UI inventory verification requires both measured ZIPs")
    check.fixture(check_ui_inventory.FIXTURES)
    refs = {side: evidence[side]["commit"] for side in ("base", "candidate")}
    if row != check_ui_inventory.build_row(comparison.parent, artifacts.root, archive_paths, refs):
        raise ValueError("UI inventory evidence differs from the installed project owners")


def selection(check: Check):
    from ui import check_selection_parity

    key, row = check.key, check.row
    comparison = check.comparison
    if (row["oracle_version"] != check_selection_parity.ORACLE
            or row["normalization"] != ["refresh.tsv:elapsed_ms"] or row["allowed_deltas"]):
        raise ValueError(f"Unexpected selection oracle for {'/'.join(key)}")
    check.fixture(check_selection_parity.FIXTURES)
    for side in ("base", "candidate"):
        log, files = check_selection_parity.evidence_files(comparison.parent, key[1], side)
        check.verify_files(side, log, files, "selection")
    measured = check_selection_parity.measure(comparison.parent, key[1])
    if measured != read_json(comparison) or measured["profile"] != key[2]:
        raise ValueError(f"Selection comparison differs from its measured results for {'/'.join(key)}")
    for side in ("base", "candidate"):
        check.verify_revision(side, measured, "selection")
