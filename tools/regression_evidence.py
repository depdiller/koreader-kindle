#!/usr/bin/env python3
"""Check regression evidence against the KindleHF contract catalog."""

import json
import subprocess
import zipfile
import dependencies

from delivery.proof.arguments import arguments
from delivery.proof.contracts import (
    DISTRIBUTION_CASES, INVENTORY_VARIANTS, catalog_keys, impact, key_digest, required_rows, under,
)
from delivery.proof.fixtures import CommittedHarness, fixture_sha256
from delivery.proof.inputs import (
    Artifacts, CATALOG, INSTALL_DELTA, REGISTRY, SCHEMA, changed_paths, checked_main, commit_id,
    distribution_for, file_stamp, git, grouped_rows, parity_cases, read_json, revision, safe_relative, uses_main,
)
from delivery.proof.inventory import (
    compare_package_inventory, file_inventory, read_file_inventory, verify_inventory, verify_inventory_delta,
    write_inventory_evidence,
)
from delivery.proof.oracles import oracle_for
from delivery.proof.repairs import verify_vocabulary_inputs
from delivery.proof.row import Check, verify_receipts


__all__ = [
    "CATALOG", "SCHEMA", "REGISTRY", "INSTALL_DELTA", "DISTRIBUTION_CASES", "INVENTORY_VARIANTS", "read_json",
    "git", "commit_id", "revision", "checked_main", "parity_cases", "uses_main", "distribution_for", "under",
    "impact", "impact_for", "changed_paths", "catalog_keys", "key_digest", "safe_relative", "file_stamp",
    "Artifacts", "file_inventory", "read_file_inventory", "verify_inventory_delta",
    "write_inventory_evidence", "compare_package_inventory", "verify_inventory", "verify_fixture",
    "verify_vocabulary_inputs", "verify_rows", "grouped_rows", "assemble_report", "main",
]


def impact_for(catalog, changed):
    affected = impact(catalog, read_json(REGISTRY), changed)
    return affected["method"], affected["contracts"]


def verify_fixture(row, read_harness, files):
    expected = fixture_sha256(files, read_harness=read_harness)
    if row["input"]["fixture_sha256"] != expected:
        raise ValueError(f"Wrong fixture hash for {row['contract']}/{row['case']}")


def verify_rows(evidence, catalog, artifacts, zip_digests, archive_paths=None, main_zip=None):
    rows, keys = required_rows(evidence, catalog)
    chosen = evidence["impact"]["contracts"]

    # All rows in this report use one verified, immutable harness commit.
    read_harness = CommittedHarness(evidence["harness_commit"], git)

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
        comparison = verify_receipts(key, row, keys[key], artifacts, zip_digests, evidence["phase"])
        check = Check(key, row, comparison, artifacts, evidence, archive_paths, read_harness,
                      historical, main_zip, verify_fixture)
        oracle_for(key)(check)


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


def verify_report(args, catalog):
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


def run(args):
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

    verify_report(args, catalog)


def main():
    parser = arguments(__doc__)
    args = parser.parse_args()
    try:
        run(args)
    except ModuleNotFoundError as error:
        parser.exit(2, f"Evidence verification requires Python jsonschema with Draft 2020-12 support: {error}\n")
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError, zipfile.BadZipFile) as error:
        parser.exit(1, f"Evidence check failed: {error}\n")


if __name__ == "__main__":
    main()
