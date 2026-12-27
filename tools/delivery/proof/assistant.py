"""Independent checks for assistant evidence."""

import dependencies

from .inputs import read_json
from .row import Check


def integration(check: Check):
    from ui import check_assistant_integration

    key, row = check.key, check.row
    comparison = check.comparison
    case = key[1]
    if (row["oracle_version"] != check_assistant_integration.ORACLE
            or row["normalization"] != check_assistant_integration.CASE_NORMALIZATIONS[case]
            or row["allowed_deltas"] != check_assistant_integration.ALLOWED_DELTAS[case]):
        raise ValueError(f"Unexpected standalone assistant oracle for {'/'.join(key)}")
    check.fixture(check_assistant_integration.FIXTURES)
    measured = check_assistant_integration.measure(comparison.parent, case, key[2])
    if measured != read_json(comparison):
        raise ValueError("Standalone assistant comparison differs from independently measured results")
    for side in ("base", "candidate"):
        log, files = check_assistant_integration.evidence_files(comparison.parent, case, side)
        check.verify_files(side, log, files, "standalone assistant")
        check.verify_revision(side, measured, "standalone assistant")


def flows(check: Check):
    from ui import check_assistant_flows

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    case = key[1]
    check.fixture(check_assistant_flows.FIXTURES)
    if (row["oracle_version"] != check_assistant_flows.ORACLE
            or row["normalization"] != check_assistant_flows.CASE_NORMALIZATIONS[case]
            or row["allowed_deltas"] != check_assistant_flows.ALLOWED_DELTAS[case]):
        raise ValueError(f"Unexpected assistant flow oracle for {'/'.join(key)}")
    measured = check_assistant_flows.measure(comparison.parent, case, key[2])
    if measured != read_json(comparison):
        raise ValueError("Assistant flow comparison differs from independently measured results")
    for side in ("base", "candidate"):
        log, files = check_assistant_flows.evidence_files(comparison.parent, case, side)
        recorded = [artifacts.check(item) for item in row[side]["observables"]]
        if log != artifacts.check(row[side]["log"]) or recorded != files:
            raise ValueError(f"Wrong measured assistant flow artifacts for {side}")
        check.verify_revision(side, measured, "assistant flow")


def book_picker(check: Check):
    from ui import check_assistant_book_picker

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    evidence, archive_paths = check.evidence, check.archive_paths
    if not archive_paths:
        raise ValueError("Book picker verification requires both measured ZIPs")
    check.fixture(check_assistant_book_picker.FIXTURES)
    refs = {side: evidence[side]["commit"] for side in ("base", "candidate")}
    rebuilt = check_assistant_book_picker.build_row(comparison.parent, key[2], artifacts.root, archive_paths, refs)
    if row != rebuilt:
        raise ValueError("Book picker evidence differs from independently measured results")


def file_manager(check: Check):
    from ui import check_file_manager_actions

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    evidence, archive_paths = check.evidence, check.archive_paths
    if not archive_paths:
        raise ValueError("FileManager comparison requires both measured ZIPs")
    check.fixture(check_file_manager_actions.FIXTURES)
    rebuilt = check_file_manager_actions.build_row(
        comparison.parent, key[2], artifacts.root, archive_paths["base"], evidence["base"]["commit"],
        archive_paths["candidate"], evidence["candidate"]["commit"])
    if row != rebuilt:
        raise ValueError("FileManager evidence differs from independently measured results")


def actions(check: Check):
    from ui import check_assistant_action_edit as checker

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    evidence, archive_paths = check.evidence, check.archive_paths
    if not archive_paths:
        raise ValueError("Assistant action verification requires both measured ZIPs")
    check.fixture(tuple(path.relative_to(dependencies.ROOT).as_posix()
                        for path in checker.FILES))
    rebuilt = checker.build_row(
        comparison.parent, key[2], artifacts.root, archive_paths["base"], evidence["base"]["commit"],
        archive_paths["candidate"], evidence["candidate"]["commit"])
    if row != rebuilt:
        raise ValueError("Assistant action evidence differs from replayed settings and request")


def startup(check: Check):
    from ui import check_assistant_startup

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    evidence, archive_paths = check.evidence, check.archive_paths
    if not archive_paths:
        raise ValueError("Assistant startup verification requires both measured ZIPs")
    check.fixture(tuple(path.relative_to(dependencies.ROOT).as_posix()
                        for path in check_assistant_startup.FILES))
    rebuilt = check_assistant_startup.build_row(
        comparison.parent, key[2], artifacts.root, archive_paths["base"], evidence["base"]["commit"],
        archive_paths["candidate"], evidence["candidate"]["commit"])
    if row != rebuilt:
        raise ValueError("Assistant startup evidence differs from independently measured results")
