"""Independent checks for repairs evidence."""

from .inputs import read_json
from .row import Check


def verify_vocabulary_inputs(row, read_harness, measured, scenario):
    from ui.check_pencil_repair import vocabulary_command, vocabulary_fixtures

    expected = vocabulary_fixtures(measured, read_harness)
    if row["input"]["fixture_sha256"] != expected:
        raise ValueError(f"Wrong fixture hash for {row['contract']}/{row['case']}")
    for side in ("base", "candidate"):
        if row[side]["command_or_steps"] != vocabulary_command(scenario, side):
            raise ValueError(f"Wrong {side} command for Vocabulary {scenario}")


def pencil(check: Check):
    from ui import check_pencil_repair

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    evidence = check.evidence
    read_harness = check.read_harness
    if (row["oracle_version"] != check_pencil_repair.ORACLE or row["normalization"]
            or row["allowed_deltas"] != check_pencil_repair.ALLOWED_DELTAS):
        raise ValueError("Dictionary pencil repair uses an unexpected oracle or allowed delta")
    directories = [artifacts.check(row[side]["log"]).parent for side in ("base", "candidate")]
    measured = check_pencil_repair.compare(*directories)
    verify_vocabulary_inputs(row, read_harness, measured, "pencil")
    if measured != read_json(comparison) or measured["profile"] != key[2]:
        raise ValueError("Dictionary pencil comparison differs from its measured results")
    for side, directory in zip(("base", "candidate"), directories, strict=True):
        if (measured[side]["source"] != evidence[side]["commit"] or
                measured[side]["distribution_sha256"] != row[side]["distribution_sha256"]):
            raise ValueError(f"Wrong {side} revision or ZIP for Dictionary pencil")
        log, files = check_pencil_repair.evidence_files(directory, side)
        check.verify_files(side, log, files, "Dictionary pencil")


def partial_pdf(check: Check):
    from ui import check_pdf_repair

    key, row = check.key, check.row
    comparison = check.comparison
    evidence = check.evidence
    if (row["oracle_version"] != check_pdf_repair.ORACLE or row["normalization"]
            or row["allowed_deltas"] != check_pdf_repair.ALLOWED_DELTAS):
        raise ValueError("PDF note repair uses an unexpected oracle or allowed delta")
    check.fixture(check_pdf_repair.FIXTURES)
    action = key[1].removeprefix("fail-then-")
    measured = check_pdf_repair.compare(comparison.parent, action)
    if measured != read_json(comparison) or measured["profile"] != key[2]:
        raise ValueError("PDF note comparison differs from its measured results")
    for side in ("base", "candidate"):
        if (measured[side]["source"] != evidence[side]["commit"] or
                measured[side]["distribution_sha256"] != row[side]["distribution_sha256"]):
            raise ValueError(f"Wrong {side} revision or ZIP for PDF note")
        log, files = check_pdf_repair.evidence_files(comparison.parent, side, action)
        check.verify_files(side, log, files, "PDF note")


def vocabulary(check: Check):
    from ui import check_vocabulary_repairs

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    evidence = check.evidence
    read_harness = check.read_harness
    scenario = "bootstrap" if key[0] == "vocab.window-recovery" else "words-boundary"
    case = check_vocabulary_repairs.CASES[scenario]
    if ((row["contract"], row["case"]) != (case["contract"], case["case"])
            or row["oracle_version"] != case["oracle"] or row["allowed_deltas"] != case["delta"]
            or row["normalization"]):
        raise ValueError(f"Unexpected Vocabulary repair oracle for {'/'.join(key)}")
    directories = [artifacts.check(row[side]["log"]).parent for side in ("base", "candidate")]
    measured = check_vocabulary_repairs.compare(*directories, scenario)
    verify_vocabulary_inputs(row, read_harness, measured, scenario)
    if measured != read_json(comparison) or measured["profile"] != key[2]:
        raise ValueError(f"Wrong measured Vocabulary result for {'/'.join(key)}")
    for side, directory in zip(("base", "candidate"), directories, strict=True):
        if (measured[side]["source"] != evidence[side]["commit"] or
                measured[side]["distribution_sha256"] != row[side]["distribution_sha256"]):
            raise ValueError(f"Wrong {side} revision or ZIP for {'/'.join(key)}")
        log, files = check_vocabulary_repairs.evidence_files(directory, case, side == "base")
        check.verify_files(side, log, files, "Vocabulary")
