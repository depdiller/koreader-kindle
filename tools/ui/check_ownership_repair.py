#!/usr/bin/env python3
"""Measure exception and note ownership outcomes on both verified archives."""

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ui_test import APPIMAGE_SHA256, PROFILES
from ui.check_pencil_repair import describe


CONTRACT = "windows.close-error"
ORACLE = "window-ownership-repair-v1"
CASES = {"child-close-throws": {
    "failure": "WINDOW_CLOSE_RETRY_ORPHANS",
    "delta": ["retry-preserves-open-child"],
    "fixture": ("tools/test-dialog-ownership.lua",),
}, "ai-note-owner": {
    "failure": "AI_NOTE_OUTLIVES_RESULT",
    "delta": ["close-discards-owned-ai-draft"],
    "fixture": ("tools/ui_test.py", "tools/ui/lifecycle.lua", "tools/ui/highlight.lua"),
}}
METHOD_FILES = ("frontend/ui/uimanager.lua", "patches/2-dialog-ownership.lua")


def host_run(archive, harness):
    script = harness / "tools/test-dialog-ownership.lua"
    with tempfile.TemporaryDirectory(prefix="window-ownership-") as work, zipfile.ZipFile(archive) as distribution:
        core = Path(work) / "koreader"
        for name in METHOD_FILES:
            path = core / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(distribution.read(f"koreader/{name}"))
        return subprocess.run(["luajit", str(script), "--lifecycle", str(core)], check=False,
                              text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)


def host_states(log, failing):
    rows = [line.split("\t")[1:] for line in log.splitlines() if line.startswith("window_close\t")]
    expected = "false" if failing else "true"
    if rows != [[event, expected, expected, expected, expected] for event in ("onFlushSettings", "onCloseWidget")]:
        raise ValueError("Unexpected ownership after a failed close or retry")
    failure = CASES["child-close-throws"]["failure"]
    if failing != (failure in log) or failing == ("Dialog ownership close and retry passed" in log):
        raise ValueError("Dialog close probe did not fail or finish as expected")
    return rows


def ui_states(directory, profile, failing):
    metadata = json.loads((directory / "profile.json").read_bytes())
    if (metadata["profile"] != profile or
            (metadata["width"], metadata["height"], metadata["dpi"]) != PROFILES[profile] or
            metadata["appimage_sha256"] != APPIMAGE_SHA256[metadata["core"]][metadata["arch"]] or
            metadata["lifecycle_cycles"] != 3 or metadata.get("lifecycle_budget")):
        raise ValueError(f"{directory}: wrong ownership scenario or renderer")
    rows = [line.split("\t") for line in
            (directory / "ai-note-ownership.tsv").read_text(encoding="utf-8").splitlines()]
    log = (directory / "run.log").read_text(encoding="utf-8")
    if failing:
        expected = [["quick-define-open", "false", "false", "1", "true"],
                    ["quick-define-orphan", "false", "true", "1", "true"]]
        marker = CASES["ai-note-owner"]["failure"]
    else:
        expected = []
        for event in ("quick-define", "rotation", "reader-close"):
            expected.extend([[f"{event}-open", "true", "true", "1", "true"],
                             [f"{event}-close", "false", "false", "0", "false"]])
        marker = "AI Book note owner, keyboard, rotation and document close passed"
        if "stack traceback:" in log:
            raise ValueError(f"{directory}: ownership scenario raised an exception")
    if rows != expected or log.count(marker) != 1:
        raise ValueError(f"{directory}: unexpected ownership, visibility or draft state")
    return metadata, rows


def file_paths(directory, case, side):
    if case == "child-close-throws":
        return directory / f"{side}.log", []
    run = directory / side
    return run / "run.log", [run / "profile.json", run / "ai-note-ownership.tsv"]


def measure(directory, case, profile, archives=None, harness=None):
    if case == "child-close-throws" and (profile != "host" or not archives):
        raise ValueError("The host ownership check requires both archives")
    measured = {"profile": profile, "case": case, "states": {}, "revisions": {}}
    environment = None
    for side in ("base", "candidate"):
        log, _ = file_paths(directory, case, side)
        failing = side == "base"
        if case == "child-close-throws":
            if harness:
                actual = host_run(archives[side], harness)
                if actual.returncode != int(failing):
                    raise ValueError(f"{side}: unexpected host ownership replay status {actual.returncode}")
                replayed = host_states(actual.stdout, failing)
            states = host_states(log.read_text(encoding="utf-8"), failing)
            if harness and replayed != states:
                raise ValueError(f"{side}: ownership replay differs from the recorded result")
            measured["revisions"][side] = {"distribution_sha256": describe(archives[side], archives[side].parent)["sha256"]}
        else:
            metadata, states = ui_states(log.parent, profile, failing)
            measured["revisions"][side] = {key: metadata[key] for key in ("source", "distribution_sha256")}
            renderer = {key: metadata[key] for key in ("width", "height", "dpi", "arch", "appimage_sha256", "core")}
            if environment and renderer != environment:
                raise ValueError("Both ownership runs must share the same renderer")
            environment = renderer
        measured["states"][side] = states
    if environment:
        measured["environment"] = environment
    return measured


def build_row(directory, case, profile, root, harness, archives):
    spec = CASES[case]
    measured = measure(directory, case, profile, archives)
    comparison = directory / f"{case}.json"
    comparison.write_text(json.dumps(measured, indent=2) + "\n", encoding="utf-8")
    fixture = hashlib.sha256()
    for path in spec["fixture"]:
        fixture.update(hashlib.sha256((harness / path).read_bytes()).digest())

    def evidence(side):
        log, files = file_paths(directory, case, side)
        failing = side == "base"
        result = {
            "status": "expected-fail" if failing else "pass",
            "log": describe(log, root), "observables": [describe(file, root) for file in files],
            "distribution_sha256": measured["revisions"][side]["distribution_sha256"],
        }
        if case == "child-close-throws":
            result["command_or_steps"] = "LuaJIT with UIManager.close and the ownership patch extracted from kindle.zip"
            result["environment"] = "LuaJIT"
            with zipfile.ZipFile(archives[side]) as distribution:
                result["koreader_version"] = distribution.read("koreader/git-rev").decode("ascii").strip()
            result["observables"].append(describe(archives[side], root))
        else:
            env = measured["environment"]
            result["command_or_steps"] = "tools/ui_test.py --distribution-zip … --lifecycle 3"
            result["environment"] = f"Linux {env['arch']}, SDL {env['width']}x{env['height']} at {env['dpi']} DPI"
            result["koreader_version"] = env["core"]
            result["appimage_sha256"] = env["appimage_sha256"]
        if failing:
            result["assertion"] = spec["failure"]
        return result

    return {"contract": CONTRACT, "case": case, "profile": profile, "mode": "repair",
            "input": {"fixture_sha256": fixture.hexdigest()}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root),
            "oracle_version": ORACLE, "normalization": [], "allowed_deltas": spec["delta"]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("case", choices=CASES)
    parser.add_argument("--profile", choices=("host", *PROFILES), required=True)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--base-zip", type=Path)
    parser.add_argument("--candidate-zip", type=Path)
    args = parser.parse_args()
    try:
        harness = Path(__file__).resolve().parents[2]
        archives = None
        if args.case == "child-close-throws":
            if not (args.base_zip and args.candidate_zip):
                raise ValueError("Both ZIPs are required for host ownership evidence")
            archives = {"base": args.base_zip.resolve(strict=True), "candidate": args.candidate_zip.resolve(strict=True)}
            args.directory.mkdir(parents=True, exist_ok=True)
            for side, archive in archives.items():
                result = host_run(archive, harness)
                if result.returncode != int(side == "base"):
                    raise ValueError(f"{side}: unexpected host ownership status {result.returncode}")
                (args.directory / f"{side}.log").write_text(result.stdout, encoding="utf-8")
        print(json.dumps(build_row(args.directory, args.case, args.profile,
                                   args.evidence_root.resolve(strict=True), harness, archives), indent=2))
    except (OSError, KeyError, ValueError, zipfile.BadZipFile) as error:
        parser.exit(1, f"Window ownership evidence failed: {error}\n")


if __name__ == "__main__":
    main()
