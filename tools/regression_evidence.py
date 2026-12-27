#!/usr/bin/env python3
"""Check regression evidence against the KindleHF contract catalog."""

import argparse
from functools import lru_cache
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import stat
import subprocess
import zipfile

from compare_install import sha256 as sha256_stream
import dependencies


CATALOG = dependencies.ROOT / "tools/regression/catalog.json"
SCHEMA = CATALOG.with_name("evidence.schema.json")
REGISTRY = CATALOG.with_name("ui-surfaces.json")
INSTALL_DELTA = CATALOG.with_name("install-delta.json")
DISTRIBUTION_CASES = {
    ("ui.surface-inventory", "inventory-and-impact"),
    ("ui.native-primitives", "title-dialog-text"),
    ("assistant.startup-retention", "close-before-registration"),
    ("assistant.action-repair", "custom-action-rename"),
    ("assistant.book-picker", "multi-book-selection-and-filters"),
    ("assistant.local-provider", "preset-and-manual-auth"),
    ("assistant.configuration", "editors-and-dictionary"),
    ("assistant.provider-editor", "provider-form"),
    ("assistant.provider-repair", "provider-form"),
    ("ui.vocab-sync-settings", "choose-and-retry"),
    ("vocab.storage-and-review", "write-and-grade"),
    ("vocab.passage", "source-identity"),
    ("runtime.data-overrides", "ffi-process-lifetime"),
    ("runtime.data-overrides", "clock-local-refresh"),
    ("runtime.data-repairs", "sidecar-copy-move"),
    ("runtime.data-repairs", "cover-after-flush"),
    ("vocab.storage-and-review", "read-query"),
    ("assistant.flows", "chat-and-stream"),
    ("assistant.flows", "document-lifetime"),
    ("assistant.history-rotation", "keep-reply-draft"),
    ("assistant.history-rotation", "restore-picker-child"),
    ("assistant.integration-modes", "standalone-actions"),
    ("assistant.integration-modes", "history-export-and-reload"),
    ("platform.locale-and-library", "legacy-locale-idempotent"),
    ("platform.locale-and-library", "library-recovery"),
    ("platform.reader", "input-and-wake"),
    ("platform.reader", "locked-and-library"),
    ("platform.reader", "waveform-contract"),
    ("platform.scroll-reset", "interrupted-pan"),
    ("ui.reader-variants", "epub-selection"),
    ("ui.reader-variants", "pdf-range"),
    ("ui.reader-variants", "xray-details"),
    ("ui.row-layout", "allocations-and-thresholds"),
    ("ui.row-layout", "dictionary-navigation"),
    ("ui.row-layout", "review-rating-inset"),
    ("ui.row-layout", "assistant-quick-grid"),
    ("windows.stack", "close-in-order"),
    ("release.package", "first-book-open"),
    ("release.package", "distribution"),
    ("release.package", "upgrade-rollback"),
    ("release.package", "manual-overlay"),
    ("runtime.module-install", "failed-bootstrap"),
    ("runtime.patch-hooks", "order-and-repeat"),
    ("runtime.resource-budget", "cycles-after-warmup"),
    ("windows.page-preview", "notes-and-card-preview"),
    ("notes.pdf-annotation", "pdf-save-delete"),
    ("notes.editor", "editor-entry-and-return"),
    ("lookup.results", "stacked-results"),
    ("vocab.sync-reset", "unilateral-reset"),
    ("vocab.sync-shared-service", "statistics-original-call"),
    ("vocab.sync-compatibility", "transport-faults"),
    ("vocab.sync-compatibility", "mixed-versions"),
    ("windows.close-error", "ai-note-owner"),
    ("windows.close-error", "child-close-throws"),
    ("ui.rendered-geometry", "divider-and-content"),
    ("ui.rendered-geometry", "input-edges"),
    ("ui.rendered-geometry", "stock-control"),
    ("ui.rendered-geometry", "oracle-sensitivity"),
    ("ui.rendered-geometry", "vocabulary-backdrop"),
    ("ui.rendered-geometry", "vocabulary-review-prompt"),
    ("ui.rendered-geometry", "vocabulary-search-and-filter"),
    ("assistant.file-manager-actions", "file-browser-action-menus"),
    ("selection.menus", "actions-and-order"),
    ("selection.menus", "refresh-and-clear"),
    ("notes.pdf-partial-write", "fail-then-cancel"),
    ("notes.pdf-partial-write", "fail-then-retry"),
    ("release.input-overrides", "apply-order-and-composition"),
    ("release.input-overrides", "launcher-and-ota"),
    ("vocab.window-recovery", "footer-error-then-retry"),
    ("vocab.words-touch", "first-text-pixel"),
}
INVENTORY_VARIANTS = {"distribution", "addons-only", "full"}


def read_json(path):
    def unique_fields(items):
        result = {}
        for key, value in items:
            if key in result:
                raise ValueError(f"{path}: duplicate JSON field {key!r}")
            result[key] = value
        return result

    return json.loads(path.read_text(encoding="utf-8"), object_pairs_hook=unique_fields)


def git(*args):
    return subprocess.check_output(["git", *args], cwd=dependencies.ROOT)


def commit_id(ref):
    return git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").decode().strip()


def revision(ref):
    commit = commit_id(ref)
    return {
        "commit": commit,
        "tree": git("rev-parse", commit + "^{tree}").decode().strip(),
        "dependency_lock_sha256": hashlib.sha256(
            git("show", f"{commit}:{dependencies.LOCK.as_posix()}")).hexdigest(),
    }


def checked_main(catalog, archive):
    from ui_test import checked_distribution

    if archive is None:
        raise ValueError("Main-reference evidence requires --main-zip")
    ref = revision(catalog["mainBase"])
    if ref["commit"] != catalog["mainBase"] or ref["tree"] != catalog["mainTree"]:
        raise ValueError("Wrong main reference commit or tree")
    if checked_distribution(archive) != catalog["mainZipSha256"]:
        raise ValueError("Wrong main reference ZIP SHA-256")
    return ref


@lru_cache(maxsize=1)
def parity_cases():
    # Keep historical failing controls separate from the released behavior.
    return frozenset(key[:2] for key, (mode, _) in catalog_keys(read_json(CATALOG), []).items()
                     if mode == "parity")


def uses_main(contract, case):
    return (contract, case) in parity_cases()


def distribution_for(contract, side, digests, case):
    return digests["main" if side == "base" and uses_main(contract, case) else side]


def under(path, source):
    return path == source or path.startswith(source + "/")


def impact(catalog, registry, changed):
    shared = {
        ".github/workflows", "runtime", "addons/modules", "tools/build.py", "tools/check.sh",
        "tools/regression", "tools/regression_evidence.py", "tools/ui", "tools/ui_test.py",
        "tools/validate_ui_registry.py", "tools/ui_stage.py", "tools/join_ui_evidence.py",
    }
    paths = set(changed)
    edges = catalog.get("observedStructure", {}).get("observedCrossPackageEdges", [])
    pending = list(paths)
    while pending:
        path = pending.pop()
        for edge in edges:
            if edge["producer"] == path and edge["consumer"] not in paths:
                paths.add(edge["consumer"])
                pending.append(edge["consumer"])

    surfaced = registry["surfaces"]
    groups = registry["sharedImpact"]
    registered = {path for entry in surfaced + groups for path in entry["sources"]}
    unknown_project = {path for path in paths if under(path, "addons") and path not in registered}
    affected = {entry["id"] for entry in surfaced if paths.intersection(entry["sources"])}
    for group in groups:
        if paths.intersection(group["sources"]):
            affected.update(group["consumers"])

    contracts_by_path = {
        path: {contract["id"] for contract in catalog["contracts"]
               if any(under(path, source) for source in contract["sources"])}
        for path in paths
    }
    unknown = {path for path, names in contracts_by_path.items() if not names and path not in registered}
    full = not paths or unknown or unknown_project or any(
        under(path, source) for path in paths for source in shared
    )
    if full:
        affected = {entry["id"] for entry in surfaced}
        selected = {contract["id"] for contract in catalog["contracts"]}
    else:
        selected = {contract for names in contracts_by_path.values() for contract in names}
        selected.update(contract for entry in surfaced if entry["id"] in affected for contract in entry["contracts"])

    return {"method": "full" if full else "scoped", "surfaces": sorted(affected),
            "contracts": sorted(selected), "unmapped_paths": sorted(unknown | unknown_project)}


def impact_for(catalog, changed):
    affected = impact(catalog, read_json(REGISTRY), changed)
    return affected["method"], affected["contracts"]


def changed_paths(base, candidate):
    return [path.decode("utf-8") for path in
            git("diff", "--name-only", "--no-renames", "-z", base, candidate, "--").split(b"\0") if path]


def catalog_keys(catalog, selected):
    keys = {}
    seen = set()
    for contract in catalog["contracts"]:
        contract_id = contract["id"]
        if contract_id in seen:
            raise ValueError(f"Duplicate contract in catalog: {contract_id}")
        seen.add(contract_id)
        if selected and contract_id not in selected:
            continue
        case_ids = set()
        for case in contract["cases"]:
            if case["id"] in case_ids:
                raise ValueError(f"Duplicate case in catalog: {contract_id}/{case['id']}")
            case_ids.add(case["id"])
            for profile in case["profiles"]:
                key = (contract_id, case["id"], profile)
                if key in keys:
                    raise ValueError(f"Duplicate case/profile in catalog: {'/'.join(key)}")
                keys[key] = (contract["mode"], case.get("expectedBaseFailure"))
    unknown = set(selected) - seen
    if unknown:
        raise ValueError(f"Unknown contracts: {', '.join(sorted(unknown))}")
    return keys


def key_digest(keys):
    data = "".join("/".join(key) + "\n" for key in sorted(keys))
    return hashlib.sha256(data.encode("ascii")).hexdigest()


def safe_relative(name):
    relative = PurePosixPath(name)
    if relative.is_absolute() or ".." in relative.parts or relative.as_posix() != name or name == ".":
        raise ValueError(f"Invalid evidence path: {name!r}")
    return relative


def file_stamp(path):
    info = path.stat()
    if not stat.S_ISREG(info.st_mode):
        raise ValueError(f"Expected a regular file: {path}")
    return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns


class Artifacts:
    def __init__(self, root):
        self.root = root.resolve(strict=True)
        self.digests = {}

    def locate(self, relative):
        path = (self.root / relative).resolve(strict=True)
        if not path.is_relative_to(self.root) or not path.is_file():
            raise ValueError(f"Evidence path is outside the root or is not a file: {relative}")
        return path

    def digest(self, path):
        stamp = file_stamp(path)
        if path not in self.digests:
            digest = dependencies.sha256(path)
            if file_stamp(path) != stamp:
                raise ValueError(f"File changed while hashing: {path}")
            self.digests[path] = stamp, digest
        original, digest = self.digests[path]
        if stamp != original:
            raise ValueError(f"File changed during verification: {path}")
        return digest

    def check(self, artifact):
        relative = safe_relative(artifact["path"])
        path = self.locate(relative)
        if self.digest(path) != artifact["sha256"]:
            raise ValueError(f"Wrong SHA-256 for {relative}")
        return path


def file_inventory(path):
    """Record the exact file names, byte digests and permission bits."""
    inventory = {}
    if path.is_dir():
        for entry in path.rglob("*"):
            if entry.is_symlink():
                raise ValueError(f"Symlink in inventory: {entry}")
            if entry.is_file():
                relative = entry.relative_to(path).as_posix()
                inventory[relative] = [dependencies.sha256(entry), stat.S_IMODE(entry.stat().st_mode)]
    else:
        with zipfile.ZipFile(path) as archive:
            for entry in archive.infolist():
                if entry.is_dir():
                    continue
                name = safe_relative(entry.filename).as_posix()
                mode = entry.external_attr >> 16
                if name in inventory or not stat.S_ISREG(mode):
                    raise ValueError(f"Duplicate or non-regular entry in {path}: {name}")
                with archive.open(entry) as stream:
                    digest = sha256_stream(stream)
                inventory[name] = [digest, stat.S_IMODE(mode)]
    if not inventory:
        raise ValueError(f"Empty file inventory: {path}")
    return inventory


def read_file_inventory(path):
    inventory = read_json(path)
    if not isinstance(inventory, dict) or not inventory:
        raise ValueError(f"Empty or invalid file inventory: {path}")
    for name, metadata in inventory.items():
        safe_relative(name)
        if (not isinstance(metadata, list) or len(metadata) != 2 or not isinstance(metadata[0], str)
                or re.fullmatch(r"[a-f0-9]{64}", metadata[0]) is None
                or type(metadata[1]) is not int or not 0 <= metadata[1] <= 0o7777):
            raise ValueError(f"Invalid digest or mode in {path} for {name}")
    return inventory



def verify_inventory_delta(before, after, allowed, label):
    actual = {name for name in before.keys() | after.keys() if before.get(name) != after.get(name)}
    for name in allowed:
        safe_relative(name)
        if name in before and name not in after:
            raise ValueError(f"Unexpected removal from {label}: {name}")
        if name in before and before[name][1] != after[name][1]:
            raise ValueError(f"Unexpected mode change in {label}: {name}")
        if name not in before and name in after and label == "addons-only" and name == "koreader/libs/libwrap-mupdf.so":
            if after[name][1] not in (0o755, 0o775):
                raise ValueError(f"Unexpected library mode in {label}: {name}")
        elif name not in before and name in after and after[name][1] & 0o7111:
            raise ValueError(f"Unexpected executable or special mode in {label}: {name}")
    if actual != allowed:
        raise ValueError(f"Wrong inventory delta for {label}. "
                         f"Unexpected: {sorted(actual - allowed)}. Absent: {sorted(allowed - actual)}")


def write_inventory_evidence(base, candidate, before, after, variant, entries, destination, root):
    def describe(path):
        return {"path": path.resolve(strict=True).relative_to(root).as_posix(),
                "sha256": dependencies.sha256(path)}

    def write_json(path, value):
        path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        return path

    root = root.resolve(strict=True)
    destination = destination.resolve()
    destination.relative_to(root)
    destination.mkdir(parents=True, exist_ok=True)
    if variant != "distribution":
        base = write_json(destination / f"{variant}-base.json", before)
        candidate = write_json(destination / f"{variant}-candidate.json", after)
    inputs = {"base": describe(base), "candidate": describe(candidate)}
    comparison = write_json(destination / f"{variant}-comparison.json", inputs)
    write_json(destination / f"{variant}-item.json",
               {"variant": variant, "allowed_paths": sorted(entries), "comparison": describe(comparison)})
    return {side: descriptor["sha256"] for side, descriptor in inputs.items()}


def compare_package_inventory(base, candidate, rules, variant, destination=None, evidence_root=None):
    if set(rules) != INVENTORY_VARIANTS:
        raise ValueError("Inventory rules must list all three packaging variants")
    entries = rules[variant]
    if not isinstance(entries, list) or not all(isinstance(name, str) for name in entries):
        raise ValueError(f"Invalid inventory rules for {variant}")
    if len(set(entries)) != len(entries):
        raise ValueError(f"Duplicate paths in {variant} inventory rules")
    if any(path.is_file() != (variant == "distribution") for path in (base, candidate)):
        raise ValueError("Compare ZIPs for distribution or staged directories for full/addons-only")
    archives = {"base": base, "candidate": candidate} if variant == "distribution" else {}
    stamps = {path: file_stamp(path) for path in archives.values()}
    before, after = file_inventory(base), file_inventory(candidate)
    verify_inventory_delta(before, after, set(entries), variant)
    if destination:
        digests = write_inventory_evidence(base, candidate, before, after, variant, entries, destination, evidence_root)
    else:
        digests = {side: dependencies.sha256(path) for side, path in archives.items()}
    report = {"variant": variant, "files_before": len(before), "files_after": len(after),
              "changes": {name: {"base": before.get(name), "candidate": after.get(name)}
                          for name in sorted(entries)}}
    if archives:
        if any(file_stamp(path) != stamp for path, stamp in stamps.items()):
            raise ValueError("Distribution changed during inventory")
        report["distribution_sha256"] = digests
    return report


def verify_inventory(evidence, artifacts, zip_digests, rules=None):
    if rules is None:
        rules = read_json(INSTALL_DELTA)
    seen = set()
    for item in evidence.get("inventory_delta", []):
        variant = item["variant"]
        if variant in seen:
            raise ValueError(f"Duplicate inventory variant: {variant}")
        seen.add(variant)
        report = read_json(artifacts.check(item["comparison"]))
        if set(report) != {"base", "candidate"}:
            raise ValueError(f"Invalid inventory comparison for {variant}")
        for side in report:
            descriptor = report[side]
            if set(descriptor) != {"path", "sha256"}:
                raise ValueError(f"Invalid {side} inventory descriptor for {variant}")
            if variant == "distribution" and zip_digests and descriptor["sha256"] != zip_digests[side]:
                raise ValueError(f"Inventory references a different {side} distribution")
        before, after = (read_file_inventory(artifacts.check(report[side])) if variant != "distribution"
                         else file_inventory(artifacts.check(report[side])) for side in ("base", "candidate"))
        allowed = set(rules[variant])
        if allowed != set(item["allowed_paths"]):
            raise ValueError(f"Inventory allowed paths differ from the checked-in rules for {variant}")
        verify_inventory_delta(before, after, allowed, variant)
    if evidence["phase"] == "release" and seen != INVENTORY_VARIANTS:
        raise ValueError(f"Release requires inventory for all variants: {', '.join(sorted(INVENTORY_VARIANTS - seen))}")


def verify_fixture(row, read_harness, files):
    expected = hashlib.sha256()
    for path in files:
        expected.update(hashlib.sha256(read_harness(path)).digest())
    if row["input"]["fixture_sha256"] != expected.hexdigest():
        raise ValueError(f"Wrong fixture hash for {row['contract']}/{row['case']}")


def verify_vocabulary_inputs(row, read_harness, measured, scenario):
    from ui.check_pencil_repair import vocabulary_command, vocabulary_fixtures

    expected = vocabulary_fixtures(measured, scenario, read_harness)
    if row["input"]["fixture_sha256"] != expected:
        raise ValueError(f"Wrong fixture hash for {row['contract']}/{row['case']}")
    for side in ("base", "candidate"):
        if row[side]["command_or_steps"] != vocabulary_command(scenario, side):
            raise ValueError(f"Wrong {side} command for Vocabulary {scenario}")


def verify_rows(evidence, catalog, artifacts, zip_digests, archive_paths=None, main_zip=None):
    impact = evidence["impact"]
    full = impact["method"] == "full"
    if evidence["phase"] == "release" and not full:
        recorded = {(row["contract"], row["case"], row["profile"]) for row in evidence["rows"]}
        missing = catalog_keys(catalog, []).keys() - recorded
        raise ValueError(f"Release requires the full regression catalog. Missing {len(missing)} cases: "
                         + ", ".join("/".join(key) for key in sorted(missing)))
    chosen = impact["contracts"]
    keys = catalog_keys(catalog, [] if full else chosen)
    if full and set(chosen) != {key[0] for key in keys}:
        raise ValueError("Full evidence must list all contracts")
    if impact["expected_keys_sha256"] != key_digest(keys):
        raise ValueError("Expected keys digest differs from the catalog")

    rows = {}
    for row in evidence["rows"]:
        key = (row["contract"], row["case"], row["profile"])
        if key in rows:
            raise ValueError(f"Duplicate evidence row: {'/'.join(key)}")
        rows[key] = row
    if rows.keys() != keys.keys():
        raise ValueError(f"Wrong evidence keys. Missing: {sorted(keys.keys() - rows.keys())}. "
                         f"Unexpected: {sorted(rows.keys() - keys.keys())}")

    # All rows in this report use one verified, immutable harness commit.
    harness = evidence["harness_commit"]

    @lru_cache(maxsize=256)
    def read_harness(path):
        return git("show", f"{harness}:{path}")

    historical = evidence, archive_paths
    use_main = any(uses_main(*key[:2]) for key in keys) or "ui.surface-coverage" in chosen
    if use_main or main_zip is not None:
        if not archive_paths or not zip_digests:
            raise ValueError("Main-reference verification requires both original distribution ZIPs")
        main_ref = checked_main(catalog, main_zip)
        zip_digests = {**zip_digests, "main": catalog["mainZipSha256"]}
        main_inputs = ({**evidence, "base": main_ref}, {**archive_paths, "base": main_zip})

    for key, row in rows.items():
        # Scope the inputs to this oracle. Never mutate the report or the inventory pair.
        evidence, archive_paths = main_inputs if uses_main(*key[:2]) else historical
        mode, assertion = keys[key]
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
            if (zip_digests and (evidence["phase"] == "release" or uses_main(*key[:2])
                                 or key[:2] in DISTRIBUTION_CASES or distribution)
                    and distribution != distribution_for(key[0], side, zip_digests, key[1])):
                raise ValueError(f"Wrong {side} distribution SHA-256 for {'/'.join(key)}")
        if key[:2] == ("lookup.pencil-target", "usable-edges"):
            from ui import check_pencil_repair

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
                recorded = {artifacts.check(item) for item in row[side]["observables"]}
                if log != artifacts.check(row[side]["log"]) or recorded != set(files):
                    raise ValueError(f"Missing measured Dictionary pencil artifacts for {side}")
        elif key[0] == "notes.pdf-partial-write":
            from ui import check_pdf_repair

            if (row["oracle_version"] != check_pdf_repair.ORACLE or row["normalization"]
                    or row["allowed_deltas"] != check_pdf_repair.ALLOWED_DELTAS):
                raise ValueError("PDF note repair uses an unexpected oracle or allowed delta")
            verify_fixture(row, read_harness, check_pdf_repair.FIXTURES)
            action = key[1].removeprefix("fail-then-")
            measured = check_pdf_repair.compare(comparison.parent, action)
            if measured != read_json(comparison) or measured["profile"] != key[2]:
                raise ValueError("PDF note comparison differs from its measured results")
            for side in ("base", "candidate"):
                if (measured[side]["source"] != evidence[side]["commit"] or
                        measured[side]["distribution_sha256"] != row[side]["distribution_sha256"]):
                    raise ValueError(f"Wrong {side} revision or ZIP for PDF note")
                log, files = check_pdf_repair.evidence_files(comparison.parent, side, action)
                recorded = {artifacts.check(item) for item in row[side]["observables"]}
                if log != artifacts.check(row[side]["log"]) or recorded != set(files):
                    raise ValueError(f"Missing measured PDF note artifacts for {side}")
        elif key[0] in {"vocab.window-recovery", "vocab.words-touch"}:
            from ui import check_vocabulary_repairs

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
            for side in ("base", "candidate"):
                if (measured[side]["source"] != evidence[side]["commit"] or
                        measured[side]["distribution_sha256"] != row[side]["distribution_sha256"]):
                    raise ValueError(f"Wrong {side} revision or ZIP for {'/'.join(key)}")
        elif key[:2] == ("release.package", "first-book-open"):
            from ui import check_first_book

            if (row["oracle_version"] != check_first_book.ORACLE
                    or row["normalization"] or row["allowed_deltas"]):
                raise ValueError("Unexpected first-book playback oracle or allowed delta")
            verify_fixture(row, read_harness, check_first_book.FIXTURES)
            revisions = {}
            for side in ("base", "candidate"):
                log, files = check_first_book.evidence_files(comparison.parent, side)
                recorded = {artifacts.check(item) for item in row[side]["observables"]}
                if log != artifacts.check(row[side]["log"]) or recorded != set(files):
                    raise ValueError(f"Missing measured reading artifacts for {side}")
                revisions[side] = {"source": evidence[side]["commit"],
                                   "distribution_sha256": row[side]["distribution_sha256"]}
            measured = check_first_book.measure(comparison.parent, key[2], revisions["base"], revisions["candidate"])
            if measured != read_json(comparison):
                raise ValueError("First-book comparison differs from its measured results")
        elif key[0] == "release.package":
            import check_package_evidence

            if (row["oracle_version"] != check_package_evidence.ORACLE
                    or row["normalization"] or row["allowed_deltas"]):
                raise ValueError("Unexpected packaging oracle or allowed delta")
            verify_fixture(row, read_harness, check_package_evidence.CASES[key[1]])
            package_root = check_package_evidence.proof_root(comparison, key[1])
            for side in ("base", "candidate"):
                log, files = check_package_evidence.files(package_root, key[1], side)
                recorded = {artifacts.check(item) for item in row[side]["observables"]}
                if log != artifacts.check(row[side]["log"]) or recorded != set(files):
                    raise ValueError(f"Missing measured packaging artifacts for {side}")
            measured = check_package_evidence.measure(package_root, key[1], replay=True)
            if measured != read_json(comparison) or any(
                    measured["distribution_sha256"][side] != row[side]["distribution_sha256"]
                    for side in ("base", "candidate")):
                raise ValueError("Packaging comparison differs from its measured results")
        elif key[:2] == ("runtime.module-install", "failed-bootstrap"):
            import check_package_evidence

            if (row["oracle_version"] != check_package_evidence.ORACLE
                    or row["normalization"] or row["allowed_deltas"]):
                raise ValueError("Unexpected Vocabulary module oracle or allowed delta")
            verify_fixture(row, read_harness, check_package_evidence.BOOTSTRAP_FIXTURE)
            package_root = check_package_evidence.proof_root(comparison, key[1])
            log, archive = check_package_evidence.bootstrap_files(package_root)
            recorded = {artifacts.check(item) for item in row["candidate"]["observables"]}
            if log != artifacts.check(row["candidate"]["log"]) or recorded != {archive}:
                raise ValueError("Missing packaged Vocabulary module artifacts")
            measured = check_package_evidence.measure_bootstrap(package_root, replay=True)
            if measured != read_json(comparison) or measured["distribution_sha256"] != row["candidate"]["distribution_sha256"]:
                raise ValueError("Module comparison differs from independently replayed results")
        elif key[0] == "ui.rendered-geometry":
            from ui import check_rendered_geometry

            normalization = check_rendered_geometry.normalization(key[1])
            if (row["oracle_version"] != check_rendered_geometry.ORACLE
                    or row["normalization"] != normalization or row["allowed_deltas"]):
                raise ValueError(f"Unexpected rendered geometry oracle for {'/'.join(key)}")
            verify_fixture(row, read_harness, check_rendered_geometry.fixture_files(key[1]))
            for side in ("base", "candidate"):
                log, files = check_rendered_geometry.evidence_files(comparison.parent, side, key[1])
                recorded = {artifacts.check(item) for item in row[side]["observables"]}
                if log != artifacts.check(row[side]["log"]) or recorded != set(files):
                    raise ValueError(f"Missing measured geometry artifacts for {side}")
            measured = check_rendered_geometry.measure(comparison.parent, key[2], key[1])
            if measured != read_json(comparison):
                raise ValueError(f"Geometry comparison differs from its measured results for {'/'.join(key)}")
            for side in ("base", "candidate"):
                if measured["revisions"][side] != {"source": evidence[side]["commit"],
                                                   "distribution_sha256": row[side]["distribution_sha256"]}:
                    raise ValueError(f"Wrong {side} revision or ZIP for rendered geometry")
        elif key[0] == "windows.close-error":
            from ui import check_ownership_repair

            spec = check_ownership_repair.CASES[key[1]]
            if (row["oracle_version"] != check_ownership_repair.ORACLE
                    or row["normalization"] or row["allowed_deltas"] != spec["delta"]):
                raise ValueError(f"Unexpected window ownership oracle for {'/'.join(key)}")
            verify_fixture(row, read_harness, spec["fixture"])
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
        elif key[0] == "release.input-overrides":
            import check_release_inputs

            case = key[1]
            normalization = [check_release_inputs.PID_NORMALIZATION] if case == check_release_inputs.LAUNCHER else []
            if (row["oracle_version"] != check_release_inputs.ORACLE
                    or row["normalization"] != normalization or row["allowed_deltas"]):
                raise ValueError(f"Unexpected release input oracle for {'/'.join(key)}")
            verify_fixture(row, read_harness, check_release_inputs.CASES[case])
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
        elif key[:2] == ("runtime.resource-budget", "cycles-after-warmup"):
            from ui import check_window_budget

            if (row["oracle_version"] != check_window_budget.ORACLE
                    or row["normalization"] or row["allowed_deltas"]):
                raise ValueError(f"Unexpected window budget oracle for {'/'.join(key)}")
            verify_fixture(row, read_harness, check_window_budget.FIXTURES)
            measured = check_window_budget.measure(comparison.parent, key[2])
            if measured != read_json(comparison):
                raise ValueError(f"Window budget comparison differs from its measured results for {'/'.join(key)}")
            for side in ("base", "candidate"):
                log, files = check_window_budget.evidence_files(comparison.parent, side)
                recorded = {artifacts.check(item) for item in row[side]["observables"]}
                if log != artifacts.check(row[side]["log"]) or recorded != set(files):
                    raise ValueError(f"Missing measured window budget artifacts for {side}")
                if measured["revisions"][side] != {"source": evidence[side]["commit"],
                                                   "distribution_sha256": row[side]["distribution_sha256"]}:
                    raise ValueError(f"Wrong {side} revision or ZIP for window budget")
        elif key[:2] == ("runtime.patch-hooks", "order-and-repeat"):
            from ui import check_patch_hooks

            if (row["oracle_version"] != check_patch_hooks.ORACLE
                    or row["normalization"] or row["allowed_deltas"]):
                raise ValueError(f"Unexpected patch hook oracle for {'/'.join(key)}")
            verify_fixture(row, read_harness, check_patch_hooks.FIXTURES)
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
        elif key[:2] == ("windows.page-preview", "notes-and-card-preview"):
            from ui import check_page_preview

            if (row["oracle_version"] != check_page_preview.ORACLE
                    or row["normalization"] or row["allowed_deltas"]):
                raise ValueError(f"Unexpected page preview oracle for {'/'.join(key)}")
            verify_fixture(row, read_harness, check_page_preview.FIXTURES)
            measured = check_page_preview.measure(comparison.parent, key[2])
            if measured != read_json(comparison):
                raise ValueError(f"Page preview evidence differs from its measured results for {'/'.join(key)}")
            for side in ("base", "candidate"):
                log, files = check_page_preview.evidence_files(comparison.parent, side)
                recorded = {artifacts.check(item) for item in row[side]["observables"]}
                if log != artifacts.check(row[side]["log"]) or recorded != set(files):
                    raise ValueError(f"Missing measured page preview artifacts for {side}")
                if measured["revisions"][side] != {"source": evidence[side]["commit"],
                                                   "distribution_sha256": row[side]["distribution_sha256"]}:
                    raise ValueError(f"Wrong {side} revision or ZIP for page preview")
        elif key[:2] == ("lookup.results", "stacked-results"):
            from ui import check_lookup_results

            if (row["oracle_version"] != check_lookup_results.ORACLE
                    or row["normalization"] != check_lookup_results.NORMALIZATION or row["allowed_deltas"]):
                raise ValueError(f"Unexpected stacked lookup oracle for {'/'.join(key)}")
            verify_fixture(row, read_harness, check_lookup_results.FIXTURES)
            measured = check_lookup_results.measure(comparison.parent, key[2])
            if measured != read_json(comparison):
                raise ValueError("Stacked lookup comparison differs from its measured results")
            for side in ("base", "candidate"):
                log, files = check_lookup_results.evidence_files(comparison.parent, side)
                recorded = {artifacts.check(item) for item in row[side]["observables"]}
                if log != artifacts.check(row[side]["log"]) or recorded != set(files):
                    raise ValueError(f"Missing measured stacked lookup artifacts for {side}")
                if measured["revisions"][side] != {"source": evidence[side]["commit"],
                                                   "distribution_sha256": row[side]["distribution_sha256"]}:
                    raise ValueError(f"Wrong {side} revision or ZIP for stacked lookup")
        elif key[:2] == ("notes.editor", "editor-entry-and-return"):
            from ui import check_note_editor

            if (row["oracle_version"] != check_note_editor.ORACLE
                    or row["normalization"] != check_note_editor.NORMALIZATION or row["allowed_deltas"]):
                raise ValueError(f"Unexpected note editor oracle for {'/'.join(key)}")
            if not archive_paths:
                raise ValueError("Note editor verification requires both measured ZIPs")
            verify_fixture(row, read_harness, check_note_editor.FIXTURES)
            expected = read_json(comparison)
            for side in ("base", "candidate"):
                run, observed = check_note_editor.measure(
                    comparison.parent / side, archive_paths[side], evidence[side]["commit"], key[2], artifacts.root)
                if run != row[side]:
                    raise ValueError(f"Wrong measured note editor artifacts or metadata for {side}")
                rebuilt = json.loads(json.dumps({"oracle": check_note_editor.ORACLE, **observed}))
                if rebuilt != expected:
                    raise ValueError(f"Note editor comparison differs from measured results for {side}")
        elif key[:2] == ("windows.stack", "close-in-order"):
            from ui import check_window_stack

            if (row["oracle_version"] != check_window_stack.ORACLE
                    or row["normalization"] != check_window_stack.NORMALIZATION or row["allowed_deltas"]):
                raise ValueError(f"Unexpected window stack oracle for {'/'.join(key)}")
            if not archive_paths:
                raise ValueError("Window stack verification requires both measured ZIPs")
            verify_fixture(row, read_harness, check_window_stack.FIXTURES)
            expected = read_json(comparison)
            for side in ("base", "candidate"):
                run, observed = check_window_stack.measure(
                    comparison.parent / side, archive_paths[side], evidence[side]["commit"], key[2], artifacts.root)
                if run != row[side]:
                    raise ValueError(f"Wrong measured window stack artifacts or metadata for {side}")
                rebuilt = json.loads(json.dumps({"oracle": check_window_stack.ORACLE, **observed}))
                if rebuilt != expected:
                    raise ValueError(f"Window stack comparison differs from measured results for {side}")
        elif key[0] in ("assistant.integration-modes", "assistant.history-rotation"):
            from ui import check_assistant_integration

            case = key[1]
            if (row["oracle_version"] != check_assistant_integration.ORACLE
                    or row["normalization"] != check_assistant_integration.CASE_NORMALIZATIONS[case]
                    or row["allowed_deltas"] != check_assistant_integration.ALLOWED_DELTAS[case]):
                raise ValueError(f"Unexpected standalone assistant oracle for {'/'.join(key)}")
            verify_fixture(row, read_harness, check_assistant_integration.FIXTURES)
            measured = check_assistant_integration.measure(comparison.parent, case, key[2])
            if measured != read_json(comparison):
                raise ValueError("Standalone assistant comparison differs from independently measured results")
            for side in ("base", "candidate"):
                log, files = check_assistant_integration.evidence_files(comparison.parent, case, side)
                recorded = {artifacts.check(item) for item in row[side]["observables"]}
                if log != artifacts.check(row[side]["log"]) or recorded != set(files):
                    raise ValueError(f"Missing measured standalone assistant artifacts for {side}")
                if measured["revisions"][side] != {"source": evidence[side]["commit"],
                                                   "distribution_sha256": row[side]["distribution_sha256"]}:
                    raise ValueError(f"Wrong {side} revision or ZIP for standalone assistant")
        elif key[0] == "ui.row-layout":
            from ui import check_row_layout

            if not archive_paths:
                raise ValueError("Row layout verification requires both measured ZIPs")
            case = key[1]
            verify_fixture(row, read_harness, check_row_layout.FIXTURES[case])
            refs = {side: evidence[side]["commit"] for side in ("base", "candidate")}
            rebuilt = check_row_layout.build_row(comparison.parent, case, key[2], archive_paths, refs, artifacts.root)
            if row != rebuilt:
                raise ValueError("Row layout evidence differs from independently measured results")
        elif key[0] == "assistant.flows":
            from ui import check_assistant_flows

            case = key[1]
            verify_fixture(row, read_harness, check_assistant_flows.FIXTURES)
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
                if measured["revisions"][side] != {"source": evidence[side]["commit"],
                                                   "distribution_sha256": row[side]["distribution_sha256"]}:
                    raise ValueError(f"Wrong {side} revision or ZIP for assistant flow")
        elif key[0] == "ui.reader-variants":
            from ui import check_reader_variants

            if not archive_paths:
                raise ValueError("Reader variant verification requires both measured ZIPs")
            case = key[1]
            fixture = ("tools/ui/check_reader_variants.py", "tools/ui_test.py", "tools/ui/reader-variants.lua",
                       f"tools/ui/{check_reader_variants.CASES[case]}.lua",
                       *(f"tools/ui/{asset}" for asset in check_reader_variants.SHARED_ASSETS))
            verify_fixture(row, read_harness, fixture)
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
        elif key[0] == "platform.reader":
            from ui import check_platform_reader

            if not archive_paths:
                raise ValueError("Platform reader verification requires both measured ZIPs")
            verify_fixture(row, read_harness, check_platform_reader.FIXTURES)
            rebuilt = check_platform_reader.build_row(comparison.parent, key[2], artifacts.root, archive_paths, key[1])
            measured = read_json(comparison)
            if row != rebuilt or any(measured["runs"][side]["source"] != evidence[side]["commit"]
                                     for side in ("base", "candidate")):
                raise ValueError("Platform reader comparison differs from independently measured results")
        elif key[0] in ("runtime.data-overrides", "runtime.data-repairs"):
            from ui import check_data_overrides

            if not archive_paths:
                raise ValueError("Data override verification requires both measured ZIPs")
            verify_fixture(row, read_harness, check_data_overrides.FIXTURES)
            rebuilt = check_data_overrides.build_row(comparison.parent, key[2], artifacts.root, archive_paths, key[1])
            measured = read_json(comparison)
            if row != rebuilt or any(measured["runs"][side]["source"] != evidence[side]["commit"]
                                     for side in ("base", "candidate")):
                raise ValueError("Data override evidence differs from independently measured results")
        elif key[:2] == ("vocab.storage-and-review", "read-query"):
            import check_vocab_reads

            if not archive_paths:
                raise ValueError("Vocabulary read verification requires both measured ZIPs")
            verify_fixture(row, read_harness, check_vocab_reads.FIXTURES)
            rebuilt = check_vocab_reads.build_row(comparison.parent, artifacts.root, archive_paths)
            if row != rebuilt:
                raise ValueError("Vocabulary read evidence differs from independent SQLite replay")
        elif key[0] == "assistant.book-picker":
            from ui import check_assistant_book_picker

            if not archive_paths:
                raise ValueError("Book picker verification requires both measured ZIPs")
            verify_fixture(row, read_harness, check_assistant_book_picker.FIXTURES)
            refs = {side: evidence[side]["commit"] for side in ("base", "candidate")}
            rebuilt = check_assistant_book_picker.build_row(comparison.parent, key[2], artifacts.root, archive_paths, refs)
            if row != rebuilt:
                raise ValueError("Book picker evidence differs from independently measured results")
        elif key[0] == "assistant.file-manager-actions":
            from ui import check_file_manager_actions

            if not archive_paths:
                raise ValueError("FileManager comparison requires both measured ZIPs")
            verify_fixture(row, read_harness, check_file_manager_actions.FIXTURES)
            rebuilt = check_file_manager_actions.build_row(
                comparison.parent, key[2], artifacts.root, archive_paths["base"], evidence["base"]["commit"],
                archive_paths["candidate"], evidence["candidate"]["commit"])
            if row != rebuilt:
                raise ValueError("FileManager evidence differs from independently measured results")
        elif key[0] in ("ui.native-primitives", "vocab.passage", "assistant.configuration",
                        "assistant.provider-editor", "assistant.provider-repair", "assistant.local-provider",
                        "ui.vocab-sync-settings", "platform.scroll-reset") or key[:2] == (
                "vocab.storage-and-review", "write-and-grade"):
            if key[0] == "ui.native-primitives":
                from ui import check_native_primitives as checker
            elif key[0] in ("assistant.configuration", "assistant.provider-editor", "assistant.provider-repair"):
                from ui import check_assistant_configuration as checker
            elif key[0] == "assistant.local-provider":
                from ui import check_local_provider as checker
            elif key[0] == "ui.vocab-sync-settings":
                from ui import check_vocab_sync_settings as checker
            elif key[0] == "platform.scroll-reset":
                from ui import check_scroll_reset as checker
            else:
                from ui import check_vocab_review_passage as checker
            if not archive_paths:
                raise ValueError(f"{key[0]} requires both measured ZIPs")
            verify_fixture(row, read_harness, checker.FIXTURES)
            rebuilt = checker.build_row(comparison.parent, key[2], artifacts.root, archive_paths, key[1])
            measured = read_json(comparison)
            if row != rebuilt or any(measured["runs"][side]["source"] != evidence[side]["commit"]
                                     for side in ("base", "candidate")):
                raise ValueError(f"{key[0]} evidence differs from independently measured results")
        elif key[0] == "ui.surface-coverage":
            import check_ui_surface_scope

            if not archive_paths:
                raise ValueError("UI state coverage requires both measured ZIPs")
            evidence, archive_paths = historical
            verify_fixture(row, read_harness, check_ui_surface_scope.FIXTURES)
            refs = {side: evidence[side]["commit"] for side in ("base", "candidate")}
            rebuilt = check_ui_surface_scope.build_row(
                comparison.parent, artifacts.root, archive_paths, refs, evidence["rows"], key[2], main_zip=main_zip)
            if row != rebuilt:
                raise ValueError("UI state coverage differs from archived scenario receipts")
        elif key[0] == "assistant.action-repair":
            from ui import check_assistant_action_edit as checker

            if not archive_paths:
                raise ValueError("Assistant action verification requires both measured ZIPs")
            verify_fixture(row, read_harness, tuple(path.relative_to(dependencies.ROOT).as_posix()
                                               for path in checker.FILES))
            rebuilt = checker.build_row(
                comparison.parent, key[2], artifacts.root, archive_paths["base"], evidence["base"]["commit"],
                archive_paths["candidate"], evidence["candidate"]["commit"])
            if row != rebuilt:
                raise ValueError("Assistant action evidence differs from replayed settings and request")
        elif key[0] == "assistant.startup-retention":
            from ui import check_assistant_startup

            if not archive_paths:
                raise ValueError("Assistant startup verification requires both measured ZIPs")
            verify_fixture(row, read_harness, tuple(path.relative_to(dependencies.ROOT).as_posix()
                                               for path in check_assistant_startup.FILES))
            rebuilt = check_assistant_startup.build_row(
                comparison.parent, key[2], artifacts.root, archive_paths["base"], evidence["base"]["commit"],
                archive_paths["candidate"], evidence["candidate"]["commit"])
            if row != rebuilt:
                raise ValueError("Assistant startup evidence differs from independently measured results")
        elif key[0] == "ui.surface-inventory":
            import check_ui_inventory

            if not archive_paths:
                raise ValueError("UI inventory verification requires both measured ZIPs")
            verify_fixture(row, read_harness, check_ui_inventory.FIXTURES)
            refs = {side: evidence[side]["commit"] for side in ("base", "candidate")}
            if row != check_ui_inventory.build_row(comparison.parent, artifacts.root, archive_paths, refs):
                raise ValueError("UI inventory evidence differs from the installed project owners")
        elif key[0] == "platform.locale-and-library":
            from ui import check_locale_library

            if not archive_paths:
                raise ValueError("Library and locale verification requires both measured ZIPs")
            verify_fixture(row, read_harness, check_locale_library.FIXTURES)
            rebuilt = check_locale_library.build_row(comparison.parent, key[2], artifacts.root, archive_paths, key[1])
            measured = read_json(comparison)
            if row != rebuilt or any(measured["runs"][side]["source"] != evidence[side]["commit"]
                                     for side in ("base", "candidate")):
                raise ValueError("Library or locale comparison differs from independently measured results")
            if key[1] == check_locale_library.LIBRARY:
                from ui import check_locked_pdf_pixels

                check_locked_pdf_pixels.compare(comparison.parent)
        elif key[0] == "vocab.sync-compatibility":
            import check_vocab_compatibility

            if (row["oracle_version"] != check_vocab_compatibility.ORACLE
                    or row["normalization"] or row["allowed_deltas"]):
                raise ValueError(f"Unexpected Vocabulary compatibility oracle for {'/'.join(key)}")
            verify_fixture(row, read_harness, check_vocab_compatibility.FIXTURES[key[1]])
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
        elif key[:2] == ("vocab.sync-shared-service", "statistics-original-call"):
            import check_vocab_stats_evidence

            if (row["oracle_version"] != check_vocab_stats_evidence.ORACLE
                    or row["normalization"] or row["allowed_deltas"]):
                raise ValueError(f"Unexpected Statistics sync oracle for {'/'.join(key)}")
            verify_fixture(row, read_harness, check_vocab_stats_evidence.FIXTURES)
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
        elif key[:2] == ("vocab.sync-reset", "unilateral-reset"):
            import check_vocab_reset_evidence

            if (row["oracle_version"] != check_vocab_reset_evidence.ORACLE
                    or row["normalization"] or row["allowed_deltas"] != check_vocab_reset_evidence.ALLOWED_DELTAS):
                raise ValueError(f"Unexpected Vocabulary reset oracle for {'/'.join(key)}")
            verify_fixture(row, read_harness, check_vocab_reset_evidence.FIXTURES)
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
        elif key[:2] == ("notes.pdf-annotation", "pdf-save-delete"):
            from ui import check_pdf_persistence

            if (row["oracle_version"] != check_pdf_persistence.ORACLE
                    or row["normalization"] or row["allowed_deltas"]):
                raise ValueError(f"Unexpected PDF persistence oracle for {'/'.join(key)}")
            verify_fixture(row, read_harness, check_pdf_persistence.FIXTURES)
            measured = check_pdf_persistence.measure(comparison.parent, key[2])
            if measured != read_json(comparison):
                raise ValueError(f"PDF persistence comparison differs from its measured results for {'/'.join(key)}")
            for side in ("base", "candidate"):
                log, files = check_pdf_persistence.evidence_files(comparison.parent, side)
                recorded = {artifacts.check(item) for item in row[side]["observables"]}
                if log != artifacts.check(row[side]["log"]) or recorded != set(files):
                    raise ValueError(f"Missing measured PDF persistence artifacts for {side}")
                if measured["revisions"][side] != {"source": evidence[side]["commit"],
                                                   "distribution_sha256": row[side]["distribution_sha256"]}:
                    raise ValueError(f"Wrong {side} revision or ZIP for PDF persistence")
        elif key[0] == "selection.menus":
            from ui import check_selection_parity

            if (row["oracle_version"] != check_selection_parity.ORACLE
                    or row["normalization"] != ["refresh.tsv:elapsed_ms"] or row["allowed_deltas"]):
                raise ValueError(f"Unexpected selection oracle for {'/'.join(key)}")
            verify_fixture(row, read_harness, check_selection_parity.FIXTURES)
            for side in ("base", "candidate"):
                log, files = check_selection_parity.evidence_files(comparison.parent, key[1], side)
                recorded = {artifacts.check(item) for item in row[side]["observables"]}
                if log != artifacts.check(row[side]["log"]) or recorded != set(files):
                    raise ValueError(f"Missing measured selection artifacts for {side}")
            measured = check_selection_parity.measure(comparison.parent, key[1])
            if measured != read_json(comparison) or measured["profile"] != key[2]:
                raise ValueError(f"Selection comparison differs from its measured results for {'/'.join(key)}")
            for side in ("base", "candidate"):
                if measured["revisions"][side] != {"source": evidence[side]["commit"],
                                                   "distribution_sha256": row[side]["distribution_sha256"]}:
                    raise ValueError(f"Wrong {side} revision or ZIP for selection")
        else:
            raise ValueError(f"No verified oracle for {'/'.join(key)}")




def grouped_rows(reports, root):
    root = root.resolve(strict=True)
    for report in reports:
        directory = report.resolve(strict=True).parent.relative_to(root)
        for row in read_json(report)["rows"]:
            descriptors = [row["comparison"]]
            for side in ("base", "candidate"):
                if row[side]:
                    descriptors.append(row[side]["log"])
                    descriptors.extend(row[side]["observables"])
            for descriptor in descriptors:
                descriptor["path"] = (directory / safe_relative(descriptor["path"])).as_posix()
            yield row


def assemble_report(rows, catalog, base, candidate, harness, phase, inventories=None):
    chosen = sorted({row["contract"] for row in rows})
    if not chosen:
        raise ValueError("No regression evidence rows")
    full = set(chosen) == {contract["id"] for contract in catalog["contracts"]}
    report = {
        "version": 3,
        "phase": phase,
        "base": revision(base),
        "candidate": revision(candidate),
        "harness_commit": commit_id(harness),
        "catalog_sha256": dependencies.sha256(CATALOG),
        "impact": {"method": "full" if full else "scoped", "contracts": chosen,
                   "reason": "Executed evidence rows",
                   "expected_keys_sha256": key_digest(catalog_keys(catalog, chosen))},
        "rows": sorted(rows, key=lambda row: (row["contract"], row["case"], row["profile"])),
    }
    if inventories:
        report["inventory_delta"] = inventories
    return report


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    keys = commands.add_parser("keys", help="list scoped or full case/profile keys")
    keys.add_argument("contracts", nargs="*")
    scope = commands.add_parser("scope", help="derive required contracts from two committed source trees")
    scope.add_argument("base")
    scope.add_argument("candidate")
    inventory = commands.add_parser("inventory", help="print file contents and permissions for a directory or ZIP")
    inventory.add_argument("path", type=Path)
    delta = commands.add_parser("compare-inventory", help="compare two builds with a reviewed list of changed paths")
    delta.add_argument("base", type=Path)
    delta.add_argument("candidate", type=Path)
    delta.add_argument("--rules", type=Path, required=True)
    delta.add_argument("--variant", choices=sorted(INVENTORY_VARIANTS), required=True)
    delta.add_argument("--evidence-dir", type=Path, help="write the inventories and the assemble item here")
    delta.add_argument("--evidence-root", type=Path, help="root for relative evidence paths")
    assemble = commands.add_parser("assemble", help="join executed evidence rows into a report")
    assemble.add_argument("rows", type=Path, nargs="*")
    assemble.add_argument("--group", type=Path, action="append", default=[],
                          help="include rows from a report with paths relative to its directory")
    assemble.add_argument("--root", type=Path, help="common containing directory for grouped reports")
    assemble.add_argument("--inventory", type=Path, action="append", default=[])
    verify = commands.add_parser("verify", help="validate evidence and check referenced artifacts")
    verify.add_argument("evidence", type=Path)
    verify.add_argument("--root", type=Path, required=True, help="directory containing the evidence artifacts")
    for operation in (verify, assemble):
        operation.add_argument("--phase", choices=("local", "pr", "release"), required=True)
        operation.add_argument("--base", required=True, help="expected baseline ref")
        operation.add_argument("--candidate", default="HEAD", help="expected candidate ref")
        operation.add_argument("--harness", default="HEAD", help="expected test harness ref")
    verify.add_argument("--main-zip", type=Path, help="pinned main reference for current UI parity")
    verify.add_argument("--base-zip", type=Path)
    verify.add_argument("--candidate-zip", type=Path)
    args = parser.parse_args()
    try:
        if args.command == "inventory":
            print(json.dumps(file_inventory(args.path), indent=2, sort_keys=True))
            return
        if args.command == "compare-inventory":
            if bool(args.evidence_dir) != bool(args.evidence_root):
                raise ValueError("--evidence-dir and --evidence-root are required together")
            report = compare_package_inventory(args.base, args.candidate, read_json(args.rules), args.variant,
                                               args.evidence_dir, args.evidence_root)
            print(json.dumps(report, indent=2, sort_keys=True))
            return
        catalog = read_json(CATALOG)
        if args.command == "keys":
            expected = catalog_keys(catalog, args.contracts)
            print(json.dumps({"keys": sorted(expected), "sha256": key_digest(expected)}, indent=2))
            return

        if args.command == "scope":
            method, selected = impact_for(catalog, changed_paths(commit_id(args.base), commit_id(args.candidate)))
            expected = catalog_keys(catalog, selected)
            print(json.dumps({"method": method, "contracts": selected,
                              "expected_keys_sha256": key_digest(expected)}, indent=2))
            return

        if args.command == "assemble":
            if args.group and not args.root:
                raise ValueError("--group requires --root")
            rows = [read_json(path) for path in args.rows]
            rows.extend(grouped_rows(args.group, args.root) if args.group else ())
            report = assemble_report(rows, catalog,
                                     args.base, args.candidate, args.harness, args.phase,
                                     [read_json(path) for path in args.inventory])
            print(json.dumps(report, indent=2))
            return

        from jsonschema import Draft202012Validator

        evidence = read_json(args.evidence)
        validator = Draft202012Validator(read_json(SCHEMA))
        error = next(validator.iter_errors(evidence), None)
        if error:
            raise ValueError(f"{error.json_path}: {error.message}")
        if evidence["phase"] != args.phase:
            raise ValueError("Evidence phase differs from the requested phase")
        for side in ("base", "candidate"):
            expected = revision(getattr(args, side))
            if evidence[side] != expected:
                raise ValueError(f"Wrong {side} commit, tree or dependency lock SHA-256")
        if (evidence["base"]["commit"], evidence["base"]["tree"]) != (catalog["reviewedBase"], catalog["reviewedTree"]):
            raise ValueError("Report baseline differs from the reviewed historical revision")
        if evidence["harness_commit"] != commit_id(args.harness):
            raise ValueError("Wrong harness commit")
        if evidence["catalog_sha256"] != dependencies.sha256(CATALOG):
            raise ValueError("Wrong catalog SHA-256")

        if args.phase == "pr" and evidence["impact"]["method"] == "scoped":
            paths = changed_paths(evidence["base"]["commit"], evidence["candidate"]["commit"])
            method, selected = impact_for(catalog, paths)
            if method == "full":
                raise ValueError("Shared or unmapped changes require full PR evidence")
            missing = set(selected) - set(evidence["impact"]["contracts"])
            if missing:
                raise ValueError(f"PR evidence omits affected contracts: {', '.join(sorted(missing))}")

        artifacts = Artifacts(args.root)
        zip_digests = {}
        if args.base_zip or args.candidate_zip or args.phase == "release":
            if not (args.base_zip and args.candidate_zip):
                raise ValueError("Exact base and candidate distribution ZIPs are both required")
            zip_digests = {side: artifacts.digest(getattr(args, f"{side}_zip").resolve(strict=True))
                           for side in ("base", "candidate")}
        archive_paths = {side: getattr(args, f"{side}_zip") for side in zip_digests}
        verify_rows(evidence, catalog, artifacts, zip_digests, archive_paths, args.main_zip)
        verify_inventory(evidence, artifacts, zip_digests)
        print(f"Verified {len(evidence['rows'])} regression evidence rows")
    except ModuleNotFoundError as error:
        parser.exit(2, f"Evidence verification requires Python jsonschema with Draft 2020-12 support: {error}\n")
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError, zipfile.BadZipFile) as error:
        parser.exit(1, f"Evidence check failed: {error}\n")


if __name__ == "__main__":
    main()
