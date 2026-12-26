#!/usr/bin/env python3
"""Check installed UI state coverage against independently replayable scenarios."""

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
from zipfile import BadZipFile, ZipFile

from dependencies import ROOT
from regression_evidence import (
    CATALOG, REGISTRY, catalog_keys, changed_paths, checked_main, distribution_for, impact, read_json,
)
from ui.check_pencil_repair import describe
from ui_test import checked_distribution
from validate_ui_registry import CHECKS


ASSURANCE = REGISTRY.with_name("ui-assurance.json")
CONTRACT = "ui.surface-coverage"
CASE = "all-surfaces"
ORACLE = "ui-surface-scope-v3"
SIDES = ("base", "candidate")
PROFILES = ("compact", "paperwhite12", "paperwhite12-landscape")
FIXTURES = ("tools/regression/ui-surfaces.json", "tools/regression/ui-assurance.json",
            "tools/check_ui_surface_scope.py")


def states_of(registry):
    return {f"{surface['id']}/{state['id']}": state for surface in registry["surfaces"] for state in surface["states"]}


def validate_assurance(catalog, registry, assurance):
    if set(assurance) != {"version", "requiredStates", "bindings"} or assurance["version"] != 1:
        raise ValueError("Unsupported UI assurance registry")
    registered = states_of(registry)
    protected = assurance["requiredStates"]
    if not isinstance(protected, dict):
        raise ValueError("UI state assurance needs an independent required-check inventory")
    missing = protected.keys() - registered.keys()
    unexpected = registered.keys() - protected.keys()
    if missing or unexpected:
        raise ValueError(f"UI state inventory changed. Missing {sorted(missing)}. Unreviewed {sorted(unexpected)}.")
    for key, checks in protected.items():
        required = {"semantic"}.union(*(proof["checks"] for proof in registered[key]["evidence"]))
        if set(checks) != required or len(checks) != len(required) or required - CHECKS:
            raise ValueError(f"UI state required checks changed for {key}")
    profiles = {}
    for contract, case, profile in catalog_keys(catalog, []):
        profiles.setdefault(f"{contract}/{case}", set()).add(profile)
    for state, bindings in assurance["bindings"].items():
        if state not in registered or not bindings:
            raise ValueError(f"Unknown or empty UI evidence bindings for {state}")
        cases = set()
        for binding in bindings:
            case, checks = binding["case"], binding["checks"]
            if (set(binding) != {"case", "checks"} or case not in profiles or case in cases
                    or case.startswith(CONTRACT + "/") or not checks or set(checks) - CHECKS
                    or len(checks) != len(set(checks))):
                raise ValueError(f"Invalid UI evidence binding {state}: {binding}")
            cases.add(case)
    return registered, profiles


def measure(catalog, registry, assurance, refs, zip_digests, rows, profiles=PROFILES, *, full=False):
    registered, case_profiles = validate_assurance(catalog, registry, assurance)
    paths = [] if full else changed_paths(refs["base"], refs["candidate"])
    affected = impact(catalog, registry, paths)
    states = sorted(state for state in registered if state.split("/")[0] in affected["surfaces"])
    recorded = {(row["contract"] + "/" + row["case"], row["profile"]): row for row in rows
                if row["contract"] != CONTRACT and all(
                    (row[side] or {}).get("distribution_sha256") == distribution_for(row["contract"], side, zip_digests, row["case"]) for side in SIDES)}
    findings = {profile: {} for profile in profiles}
    for profile in profiles:
        for state in states:
            own = registered[state]
            required = set(assurance["requiredStates"][state])
            observed = set()
            receipts = {}
            for binding in assurance["bindings"].get(state, []):
                case = binding["case"]
                eligible = profile if profile in case_profiles[case] else "host"
                row = recorded.get((case, eligible))
                # Host-only control-flow observations cannot establish rendered geometry or pixels.
                checks = set(binding["checks"])
                if eligible == "host":
                    checks.difference_update(("png", "geometry"))
                if row and checks:
                    observed.update(checks)
                    receipts[f"{case}/{eligible}"] = row["comparison"]["sha256"]
            findings[profile][state] = {
                "receipts": receipts, "missing_checks": sorted(required - observed), "gaps": own["gaps"],
            }
    return {"oracle": ORACLE, "revisions": {**refs, "main": catalog["mainBase"]}, "zip_sha256": zip_digests,
            "method": affected["method"], "surfaces": affected["surfaces"], "profiles": findings}


def blockers(report):
    return {
        profile: [state for state, finding in states.items() if finding["missing_checks"] or finding["gaps"]]
        for profile, states in report["profiles"].items()
    }


def reference_digests(catalog, archives, refs, main_zip):
    if refs["base"] != catalog["reviewedBase"]:
        raise ValueError("Wrong historical baseline for UI coverage")
    checked_main(catalog, main_zip)
    return {**{side: checked_distribution(archives[side]) for side in SIDES}, "main": catalog["mainZipSha256"]}


def build_row(directory, root, archives, refs, rows, profile, *, main_zip, write=False):
    catalog, registry, assurance = (read_json(file) for file in (CATALOG, REGISTRY, ASSURANCE))
    digests = reference_digests(catalog, archives, refs, main_zip)
    data = measure(catalog, registry, assurance, refs, digests, rows, (profile,), full=True)
    missing = blockers(data)[profile]
    if missing:
        raise ValueError(f"{profile}: incomplete UI state evidence for " + ", ".join(missing))
    comparison = directory / f"{profile}.json"
    if write:
        comparison.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
    if data != read_json(comparison):
        raise ValueError(f"{profile}: stale UI state coverage report")
    fixture = hashlib.sha256(b"".join(hashlib.sha256((ROOT / path).read_bytes()).digest() for path in FIXTURES))
    runs = {}
    for side in SIDES:
        renderers = {row[side]["appimage_sha256"] for row in rows
                     if row["contract"] != CONTRACT and row["profile"] == profile and row[side]
                     and row[side].get("appimage_sha256") and row[side].get("distribution_sha256") == distribution_for(row["contract"], side, digests, row["case"])}
        if len(renderers) != 1:
            raise ValueError(f"{profile}: ambiguous {side} renderer in archive evidence")
        with ZipFile(archives[side]) as package:
            core = package.read("koreader/git-rev").decode("ascii").strip()
        runs[side] = {
            "status": "pass", "command_or_steps": "tools/check_ui_surface_scope.py",
            "log": describe(comparison, root), "observables": [describe(archives[side], root)],
            "environment": "Python UI inventory with archived scenario receipts", "koreader_version": core,
            "appimage_sha256": renderers.pop(), "distribution_sha256": digests[side],
        }
    return {"contract": CONTRACT, "case": CASE, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": fixture.hexdigest()}, **runs, "comparison": describe(comparison, root),
            "oracle_version": ORACLE, "normalization": [], "allowed_deltas": []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("evidence", type=Path)
    parser.add_argument("--rows-out", type=Path)
    parser.add_argument("--main-zip", type=Path, required=True)
    parser.add_argument("--root", type=Path, required=True)
    for side in SIDES:
        parser.add_argument(f"--{side}-zip", type=Path, required=True)
    args = parser.parse_args()
    try:
        evidence = read_json(args.evidence)
        refs = {side: evidence[side]["commit"] for side in SIDES}
        archives = {side: getattr(args, side + "_zip") for side in SIDES}
        catalog = read_json(CATALOG)
        digests = reference_digests(catalog, archives, refs, args.main_zip)
        report = measure(catalog, read_json(REGISTRY), read_json(ASSURANCE), refs, digests,
                         evidence["rows"], full=bool(args.rows_out) or evidence["phase"] == "release")
        print(json.dumps(report, ensure_ascii=False, indent=2))
        if args.rows_out:
            if any(blockers(report).values()):
                raise ValueError("The archived UI state evidence has gaps")
            args.rows_out.mkdir(parents=True, exist_ok=True)
            for profile in PROFILES:
                row = build_row(args.rows_out, args.root.resolve(strict=True), archives, refs, evidence["rows"], profile,
                                main_zip=args.main_zip, write=True)
                (args.rows_out / f"{profile}-row.json").write_text(json.dumps(row, ensure_ascii=False, indent=2) + "\n")
    except (OSError, ValueError, KeyError, TypeError, subprocess.SubprocessError, BadZipFile) as error:
        parser.exit(1, f"UI state evidence failed: {error}\n")


if __name__ == "__main__":
    main()
