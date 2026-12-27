"""Independent checks for vocabulary evidence."""

import dependencies

from .inputs import read_json
from .row import Check


def queries(check: Check):
    import check_vocab_reads

    row = check.row
    comparison, artifacts = check.comparison, check.artifacts
    archive_paths = check.archive_paths
    if not archive_paths:
        raise ValueError("Vocabulary read verification requires both measured ZIPs")
    check.fixture(check_vocab_reads.FIXTURES)
    rebuilt = check_vocab_reads.build_row(comparison.parent, artifacts.root, archive_paths)
    if row != rebuilt:
        raise ValueError("Vocabulary read evidence differs from independent SQLite replay")


def compatibility(check: Check):
    import check_vocab_compatibility

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    archive_paths = check.archive_paths
    historical = check.historical
    if (row["oracle_version"] != check_vocab_compatibility.ORACLE
            or row["normalization"] or row["allowed_deltas"]):
        raise ValueError(f"Unexpected Vocabulary compatibility oracle for {'/'.join(key)}")
    check.fixture(check_vocab_compatibility.FIXTURES[key[1]])
    archives = {}
    if key[1] == check_vocab_compatibility.MIXED:
        # The seed and consume processes use the historical ZIP on both sides.
        archives["legacy"] = historical[1]["base"].resolve(strict=True)
    for side in ("base", "candidate"):
        log = artifacts.check(row[side]["log"])
        recorded = [artifacts.check(item) for item in row[side]["observables"]]
        expected = [archive_paths[side].resolve(strict=True)]
        if "legacy" in archives:
            expected.append(archives["legacy"])
        if log != comparison.parent / f"{side}.log" or recorded != expected:
            raise ValueError(f"Missing measured Vocabulary compatibility artifacts for {side}")
        archives[side] = recorded[0]
    measured = check_vocab_compatibility.measure(comparison.parent, key[1], archives)
    if measured != read_json(comparison):
        raise ValueError("Vocabulary compatibility comparison differs from independently replayed results")
    for side in ("base", "candidate"):
        for field in ("distribution_sha256", "koreader_version"):
            if measured[side][field] != row[side][field]:
                raise ValueError(f"Wrong {side} {field} for shared Vocabulary compatibility")


def statistics(check: Check):
    import check_vocab_stats_evidence

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    if (row["oracle_version"] != check_vocab_stats_evidence.ORACLE
            or row["normalization"] or row["allowed_deltas"]):
        raise ValueError(f"Unexpected Statistics sync oracle for {'/'.join(key)}")
    check.fixture(check_vocab_stats_evidence.FIXTURES)
    archives = {}
    for side in ("base", "candidate"):
        log = artifacts.check(row[side]["log"])
        recorded = [artifacts.check(item) for item in row[side]["observables"]]
        if log != comparison.parent / f"{side}.log" or len(recorded) != 1:
            raise ValueError(f"Missing measured Statistics sync artifacts for {side}")
        archives[side] = recorded[0]
    measured = check_vocab_stats_evidence.measure(comparison.parent, archives)
    if measured != read_json(comparison):
        raise ValueError("Statistics sync comparison differs from independently replayed results")
    for side in ("base", "candidate"):
        for field in ("distribution_sha256", "koreader_version"):
            if measured[side][field] != row[side][field]:
                raise ValueError(f"Wrong {side} {field} for shared Statistics sync")


def sync_reset(check: Check):
    import check_vocab_reset_evidence

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    if (row["oracle_version"] != check_vocab_reset_evidence.ORACLE
            or row["normalization"] or row["allowed_deltas"] != check_vocab_reset_evidence.ALLOWED_DELTAS):
        raise ValueError(f"Unexpected Vocabulary reset oracle for {'/'.join(key)}")
    check.fixture(check_vocab_reset_evidence.FIXTURES)
    archives = {}
    for side in ("base", "candidate"):
        log = artifacts.check(row[side]["log"])
        recorded = [artifacts.check(item) for item in row[side]["observables"]]
        if log != comparison.parent / f"{side}.log" or len(recorded) != 1:
            raise ValueError(f"Missing measured Vocabulary reset artifacts for {side}")
        archives[side] = recorded[0]
    measured = check_vocab_reset_evidence.measure(comparison.parent, archives, dependencies.ROOT)
    if measured != read_json(comparison):
        raise ValueError("Vocabulary reset comparison differs from independently replayed results")
    for side in ("base", "candidate"):
        for field in ("distribution_sha256", "koreader_version"):
            if measured[side][field] != row[side][field]:
                raise ValueError(f"Wrong {side} {field} for Vocabulary reset")
