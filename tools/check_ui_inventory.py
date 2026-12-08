#!/usr/bin/env python3
"""Measure the exact installed UI owners and verify UI impact selection."""

import argparse
import hashlib
import json
import subprocess
from pathlib import Path
from zipfile import ZipFile

from dependencies import ROOT
from regression_evidence import CATALOG, REGISTRY, changed_paths, commit_id, git, impact, read_json
from ui.check_pencil_repair import describe
from ui_test import checked_distribution
from validate_ui_registry import validate


CONTRACT = "ui.surface-inventory"
CASE = "inventory-and-impact"
ORACLE = "installed-ui-owner-inventory-v1"
SIDES = ("base", "candidate")
FIXTURES = ("tools/regression/ui-surfaces.json", "tools/validate_ui_registry.py",
            "tools/regression_evidence.py", "tools/check_ui_inventory.py")


def installed_project_sources(archive):
    patches = "koreader/patches/"
    with ZipFile(archive) as distribution:
        inventory = {name.removeprefix(patches) for name in distribution.namelist()
                     if name.startswith(patches) and name.endswith(".lua")}
        core = distribution.read("koreader/git-rev").decode("ascii").strip()
    return core, {("addons/modules/" if name.startswith("kindlehf/") else "addons/patches/") + name: patches + name
                  for name in inventory}


def observe(archive, ref, owners):
    commit = commit_id(ref)
    core, sources = installed_project_sources(archive)
    tracked = {name.decode("utf-8") for name in
               git("ls-tree", "-r", "--name-only", "-z", commit, "--", "addons/patches", "addons/modules").split(b"\0")
               if name.endswith(b".lua")}
    if not tracked or tracked != sources.keys():
        raise ValueError(f"{archive}: installed project Lua differs from committed paths")
    if unmapped := tracked - owners.keys():
        raise ValueError(f"{archive}: missing registered owners for {sorted(unmapped)}")
    with ZipFile(archive) as distribution:
        for path, entry in sources.items():
            if distribution.read(entry) != git("show", f"{commit}:{path}"):
                raise ValueError(f"{archive}: shipped content differs from {path}")
    return {"source": commit, "distribution_sha256": checked_distribution(archive), "core": core,
            "owners": {path: sorted(owners[path]) for path in sorted(tracked)}}


def exercise_controls(catalog, registry):
    paths = {
        "isolated": "addons/patches/291-locked-pdf-lifecycle.lua",
        "shared": "addons/patches/2-action-layout.lua",
        "unmapped": "addons/patches/299-unregistered-layout.lua",
    }
    results = {case: impact(catalog, registry, [path]) for case, path in paths.items()}
    isolated = results["isolated"]
    if isolated["method"] != "scoped" or "reader.locked-pdf" not in isolated["surfaces"]:
        raise ValueError("Isolated PDF lifecycle change lost its UI owner")
    shared = results["shared"]
    group = next(group for group in registry["sharedImpact"] if group["id"] == "action-layout-and-rows")
    if shared["method"] != "scoped" or set(group["consumers"]) - set(shared["surfaces"]):
        raise ValueError("Shared layout change omitted a registered consumer")
    if (results["unmapped"]["method"] != "full"
            or results["unmapped"]["unmapped_paths"] != [paths["unmapped"]]):
        raise ValueError("Unregistered patch failed to select full evidence")

    surface = next(item for item in registry["surfaces"] if item["id"] == "reader.selection")
    state = next(item for item in surface["states"] if item["id"] == "book-action-row")
    replacement = {**state, "evidence": [], "gaps": []}
    modified = {**surface, "states": [replacement if entry == state else entry for entry in surface["states"]]}
    mutant = {**registry, "surfaces": [modified if entry == surface else entry for entry in registry["surfaces"]]}
    try:
        validate(mutant, catalog)
    except ValueError as error:
        if not str(error).startswith("reader.selection/book-action-row:"):
            raise
        results["removed_state_evidence"] = str(error)
    else:
        raise ValueError("A state with missing evidence and missing gap was accepted")
    return results


def build_row(directory, root, archives, refs, write=False):
    catalog, registry = read_json(CATALOG), read_json(REGISTRY)
    validate(registry, catalog)
    owners = {}
    for surface in registry["surfaces"]:
        for source in surface["sources"]:
            owners.setdefault(source, set()).add(surface["id"])
    for group in registry["sharedImpact"]:
        for source in group["sources"]:
            owners.setdefault(source, set()).update(group["consumers"])
    controls = exercise_controls(catalog, registry)
    observed = {}
    runs = {}
    for side in SIDES:
        observation = observe(archives[side], refs[side], owners)
        log = directory / f"{side}.json"
        data = {"archive": observation, "controls": controls}
        if write:
            log.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
        if read_json(log) != data:
            raise ValueError(f"{side}: installed project inventory differs from the measured ZIP")
        observed[side] = observation
        runs[side] = {
            "status": "pass", "command_or_steps": "tools/check_ui_inventory.py",
            "log": describe(log, root), "observables": [describe(archives[side], root)],
            "environment": "Python ZIP inventory and committed project source", "koreader_version": observation["core"],
            "distribution_sha256": observation["distribution_sha256"],
        }
    comparison = directory / f"{CASE}.json"
    covered = {side: sorted(owners.keys() & set(observed[side]["owners"])) for side in SIDES}
    if set(covered["base"]) - set(covered["candidate"]):
        raise ValueError("The candidate dropped a reviewed UI owner from the ZIP")
    changed = changed_paths(observed["base"]["source"], observed["candidate"]["source"])
    data = {"oracle": ORACLE, "changed": changed, "impact": impact(catalog, registry, changed), "covered": covered,
            "controls": controls}
    if write:
        comparison.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
    if data != read_json(comparison):
        raise ValueError("Stale UI inventory comparison")
    fixture = hashlib.sha256(b"".join(hashlib.sha256((ROOT / path).read_bytes()).digest()
                                      for path in FIXTURES))
    return {"contract": CONTRACT, "case": CASE, "profile": "host", "mode": "parity",
            "input": {"fixture_sha256": fixture.hexdigest()}, "base": runs["base"], "candidate": runs["candidate"],
            "comparison": describe(comparison, root), "oracle_version": ORACLE, "normalization": [], "allowed_deltas": []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--evidence-root", type=Path, required=True)
    for side in SIDES:
        parser.add_argument(f"--{side}", required=True)
        parser.add_argument(f"--{side}-zip", type=Path, required=True)
    args = parser.parse_args()
    archives = {side: getattr(args, side + "_zip") for side in SIDES}
    refs = {side: getattr(args, side) for side in SIDES}
    try:
        args.directory.mkdir(parents=True, exist_ok=True)
        row = build_row(args.directory, args.evidence_root.resolve(strict=True), archives, refs, write=True)
        print(json.dumps(row, ensure_ascii=False, indent=2))
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        parser.exit(1, f"UI inventory evidence failed: {error}\n")


if __name__ == "__main__":
    main()
