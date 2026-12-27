#!/usr/bin/env python3
"""Check UI surface registration and determine the scope of a UI change."""

import argparse
import json
from pathlib import Path
import re

import dependencies
from delivery.proof.contracts import PACKAGES
from delivery.proof.fixtures import CommittedHarness
from regression_evidence import CATALOG, REGISTRY, changed_paths, commit_id, git, impact, read_json, safe_relative
from ui_test import argument_parser


CHECKS = {"semantic", "input", "png", "geometry", "refresh", "lifecycle"}
IDS = re.compile(r"[a-z0-9]+(?:[.-][a-z0-9]+)*")


def fields(item, names, context):
    if not isinstance(item, dict) or set(item) != set(names.split()):
        raise ValueError(f"{context}: expected fields {names}")


def words(values, context, empty=False):
    if (not isinstance(values, list) or not all(isinstance(value, str) and value.strip() for value in values)
            or len(values) != len(set(values)) or (not values and not empty)):
        raise ValueError(f"{context}: expected distinct nonempty strings")


def ids(values, context):
    words(values, context)
    if any(IDS.fullmatch(value) is None for value in values):
        raise ValueError(f"{context}: malformed ID")


def paths(values, context, *, packages=False):
    words(values, context)
    for value in values:
        path = dependencies.ROOT / safe_relative(value)
        if packages and value.startswith(PACKAGES) and "/" not in value[len(PACKAGES):] and path.is_dir():
            if not any(path.rglob("*.lua")):
                raise ValueError(f"{context}: empty assistant package {value}")
            continue
        if not path.is_file():
            raise ValueError(f"{context}: unknown source {value}")


def validate(data, catalog):
    fields(data, "schemaVersion catalogVersion routes surfaces sharedImpact notes", "Registry")
    if data["schemaVersion"] != 1 or data["catalogVersion"] != catalog["version"]:
        raise ValueError("UI registry version differs from the checkout's catalog")
    words(data["notes"], "Registry notes")
    routes = data["routes"]
    parser = argument_parser()
    reserved = {"--appimage", "--output", "--profile", "--help", "--worktree", "--ref",
                "--distribution-zip", "--upgrade-from", "--upgrade-zip"}
    ids(list(routes), "Routes")
    for route_id, route in routes.items():
        fields(route, "args source entry" if "entry" in route else "args source", route_id)
        paths([route["source"]] + ([route["entry"]] if "entry" in route else []), route_id)
        words(route["args"], route_id, empty=True)
        if any(value.split("=")[0] in reserved or value == "-h" for value in route["args"]):
            raise ValueError(f"{route_id}: route args must only select the UI scenario")
        if route_id.startswith("acceptance-"):
            from run_acceptance import GROUPS
            group = route_id.removeprefix("acceptance-")
            if group == "kual":
                if route["args"] or route["source"] != "tools/check_kual_commands.py":
                    raise ValueError(f"{route_id}: wrong KUAL dispatch")
            elif (group not in GROUPS or route["args"] != ["--group", group]
                  or route["source"] != f"tools/ui/acceptance/{group}.lua"
                  or route.get("entry") != "tools/run_acceptance.py"):
                raise ValueError(f"{route_id}: invalid acceptance group or runner")
            continue
        try:
            parser.parse_args(["--appimage", "appimage", "--output", "results", "--profile", "compact",
                               *route["args"]])
        except SystemExit as error:
            raise ValueError(f"{route_id}: invalid UI command") from error

    contracts = {contract["id"]: contract for contract in catalog["contracts"]}
    surfaces = data["surfaces"]
    surface_ids = [surface["id"] for surface in surfaces]
    ids(surface_ids, "Surfaces")
    used_routes = set()
    for surface in surfaces:
        label = surface["id"]
        fields(surface, "id owner sources contracts states", label)
        paths(surface["sources"], label)
        ids(surface["contracts"], label)
        if unknown := set(surface["contracts"]) - contracts.keys():
            raise ValueError(f"{label}: unknown contracts {sorted(unknown)}")
        if surface["owner"] not in {contract["owner"] for contract in contracts.values()}:
            raise ValueError(f"{label}: unknown owner {surface['owner']}")
        ids([state["id"] for state in surface["states"]], label)
        for state in surface["states"]:
            key = f"{label}/{state['id']}"
            fields(state, "id evidence gaps", key)
            words(state["gaps"], key, empty=True)
            if not isinstance(state["evidence"], list) or not (state["evidence"] or state["gaps"]):
                raise ValueError(f"{key}: a state needs an explicit check or coverage gap")
            for proof in state["evidence"]:
                fields(proof, "route checks assertion artifacts", key)
                route = proof["route"]
                if route not in routes:
                    raise ValueError(f"{key}: unknown route {route}")
                used_routes.add(route)
                words(proof["checks"], key)
                if unknown := set(proof["checks"]) - CHECKS:
                    raise ValueError(f"{key}: unknown check types {sorted(unknown)}")
                words([proof["assertion"]], key)
                words(proof["artifacts"], key, empty=True)
                for artifact in proof["artifacts"]:
                    safe_relative(artifact)

    if unused := routes.keys() - used_routes:
        raise ValueError(f"Unused routes: {sorted(unused)}")
    groups = data["sharedImpact"]
    ids([group["id"] for group in groups], "Shared impact")
    for group in groups:
        label = group["id"]
        fields(group, "id sources consumers", label)
        paths(group["sources"], label, packages=True)
        ids(group["consumers"], label)
        if unknown := set(group["consumers"]) - set(surface_ids):
            raise ValueError(f"{label}: unknown UI consumers {sorted(unknown)}")


def validate_coverage(data, catalog, assurance, manifest, *, released=None):
    from check_acceptance import routes
    from check_ui_surface_scope import ASSURANCE, states_of, validate_assurance

    validate(data, catalog)
    registered, _ = validate_assurance(catalog, data, assurance)
    routes(registered, manifest)
    if released is not None:
        # Older releases predate the registry. Never treat a Git error as an empty baseline.
        registry_path = REGISTRY.relative_to(dependencies.ROOT).as_posix()
        assurance_path = ASSURANCE.relative_to(dependencies.ROOT).as_posix()
        if registry_path in released.inventory:
            missing = states_of(json.loads(released(registry_path))).keys() - registered.keys()
            if missing:
                raise ValueError(f"Removed released UI states: {sorted(missing)}")
        if assurance_path in released.inventory:
            for state, checks in json.loads(released(assurance_path))["requiredStates"].items():
                missing = set(checks) - set(assurance["requiredStates"].get(state, []))
                if missing:
                    raise ValueError(f"Removed released UI checks for {state}: {sorted(missing)}")
    return registered


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base")
    parser.add_argument("--candidate", default="HEAD")
    args = parser.parse_args()
    try:
        data = read_json(REGISTRY)
        catalog = read_json(CATALOG)
        from check_ui_surface_scope import ASSURANCE
        from check_acceptance import MANIFEST
        released = CommittedHarness(catalog["mainBase"], git) if args.base else None
        registered = validate_coverage(data, catalog, read_json(ASSURANCE), read_json(MANIFEST), released=released)
        output = {"surfaces": len(data["surfaces"]), "states": len(registered), "routes": len(data["routes"]),
                  "states_with_gaps": sum(bool(state["gaps"]) for state in registered.values())}
        if args.base:
            output["impact"] = impact(catalog, data, changed_paths(commit_id(args.base), commit_id(args.candidate)))
        print(json.dumps(output, indent=2))
    except (OSError, ValueError, KeyError, TypeError) as error:
        parser.exit(1, f"UI registry failed: {error}\n")


if __name__ == "__main__":
    main()
