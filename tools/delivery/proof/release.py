"""Independent checks for release evidence."""

from .inputs import read_json
from .row import Check


def first_book(check: Check):
    from ui import check_first_book

    key, row = check.key, check.row
    comparison = check.comparison
    evidence = check.evidence
    if (row["oracle_version"] != check_first_book.ORACLE
            or row["normalization"] or row["allowed_deltas"]):
        raise ValueError("Unexpected first-book playback oracle or allowed delta")
    check.fixture(check_first_book.FIXTURES)
    revisions = {}
    for side in ("base", "candidate"):
        log, files = check_first_book.evidence_files(comparison.parent, side)
        check.verify_files(side, log, files, "reading")
        revisions[side] = {"source": evidence[side]["commit"],
                           "distribution_sha256": row[side]["distribution_sha256"]}
    measured = check_first_book.measure(comparison.parent, key[2], revisions["base"], revisions["candidate"])
    if measured != read_json(comparison):
        raise ValueError("First-book comparison differs from its measured results")


def package(check: Check):
    import check_package_evidence

    key, row = check.key, check.row
    comparison = check.comparison
    if (row["oracle_version"] != check_package_evidence.ORACLE
            or row["normalization"] or row["allowed_deltas"]):
        raise ValueError("Unexpected packaging oracle or allowed delta")
    check.fixture(check_package_evidence.CASES[key[1]])
    package_root = check_package_evidence.proof_root(comparison, key[1])
    for side in ("base", "candidate"):
        log, files = check_package_evidence.files(package_root, key[1], side)
        check.verify_files(side, log, files, "packaging")
    measured = check_package_evidence.measure(package_root, key[1], replay=True)
    if measured != read_json(comparison) or any(
            measured["distribution_sha256"][side] != row[side]["distribution_sha256"]
            for side in ("base", "candidate")):
        raise ValueError("Packaging comparison differs from its measured results")


def module_install(check: Check):
    import check_package_evidence

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    if (row["oracle_version"] != check_package_evidence.ORACLE
            or row["normalization"] or row["allowed_deltas"]):
        raise ValueError("Unexpected Vocabulary module oracle or allowed delta")
    check.fixture(check_package_evidence.BOOTSTRAP_FIXTURE)
    package_root = check_package_evidence.proof_root(comparison, key[1])
    log, archive = check_package_evidence.bootstrap_files(package_root)
    recorded = {artifacts.check(item) for item in row["candidate"]["observables"]}
    if log != artifacts.check(row["candidate"]["log"]) or recorded != {archive}:
        raise ValueError("Missing packaged Vocabulary module artifacts")
    measured = check_package_evidence.measure_bootstrap(package_root, replay=True)
    if measured != read_json(comparison) or measured["distribution_sha256"] != row["candidate"]["distribution_sha256"]:
        raise ValueError("Module comparison differs from independently replayed results")


def release_inputs(check: Check):
    import check_release_inputs

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    evidence = check.evidence
    case = key[1]
    normalization = [check_release_inputs.PID_NORMALIZATION] if case == check_release_inputs.LAUNCHER else []
    if (row["oracle_version"] != check_release_inputs.ORACLE
            or row["normalization"] != normalization or row["allowed_deltas"]):
        raise ValueError(f"Unexpected release input oracle for {'/'.join(key)}")
    check.fixture(check_release_inputs.CASES[case])
    archives, revisions = {}, {}
    for side in ("base", "candidate"):
        log, files = check_release_inputs.evidence_paths(comparison.parent, case, side)
        recorded = {artifacts.check(item) for item in row[side]["observables"]}
        archive, = recorded - set(files)
        if log != artifacts.check(row[side]["log"]) or recorded != set(files) | {archive}:
            raise ValueError(f"Missing measured release input artifacts for {side}")
        archives[side], revisions[side] = archive, evidence[side]["commit"]
    measured = check_release_inputs.measure(comparison.parent, case, archives, revisions, replay=True)
    if measured != read_json(comparison):
        raise ValueError(f"Release input result differs from the measured data for {'/'.join(key)}")
    for side in ("base", "candidate"):
        for field in ("distribution_sha256", "koreader_version"):
            if measured["archives"][side][field] != row[side][field]:
                raise ValueError(f"Wrong {field} for {side} release inputs")


def patch_hooks(check: Check):
    from ui import check_patch_hooks

    key, row = check.key, check.row
    comparison, artifacts = check.comparison, check.artifacts
    evidence = check.evidence
    if (row["oracle_version"] != check_patch_hooks.ORACLE
            or row["normalization"] or row["allowed_deltas"]):
        raise ValueError(f"Unexpected patch hook oracle for {'/'.join(key)}")
    check.fixture(check_patch_hooks.FIXTURES)
    archives = {}
    for side in ("base", "candidate"):
        recorded = {artifacts.check(item) for item in row[side]["observables"]}
        archive, = (file for file in recorded if file.name == "kindle.zip")
        log, files = check_patch_hooks.evidence_files(comparison.parent, side, archive)
        if log != artifacts.check(row[side]["log"]) or recorded != set(files):
            raise ValueError(f"Missing measured patch hook artifacts for {side}")
        archives[side] = archive
    measured = check_patch_hooks.measure(comparison.parent, key[2], archives)
    if measured != read_json(comparison):
        raise ValueError(f"Patch hook evidence differs from its measured results for {'/'.join(key)}")
    for side in ("base", "candidate"):
        for run in measured["runs"][side].values():
            if run["source"] != evidence[side]["commit"] or run["distribution_sha256"] != row[side]["distribution_sha256"]:
                raise ValueError(f"Wrong {side} revision or ZIP for patch hooks")
