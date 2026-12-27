#!/usr/bin/env python3
"""Exercise runtime.data-overrides in the same Linux application as the packaged UI."""

import argparse
import json
from pathlib import Path
import platform
import re
import subprocess
import sys
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from delivery.proof.fixtures import fixture_sha256
import ui_test
from ui.check_locale_library import require, SIDES
from ui.check_pencil_repair import describe
from ui.observations.data_overrides import OPERATIONS, clock, covers, process, sidecars


CONTRACT = "runtime.data-overrides"
PROCESS, SIDECAR, COVER, CLOCK = CASES = (
    "ffi-process-lifetime", "sidecar-copy-move", "cover-after-flush", "clock-local-refresh",
)
REPAIR = "runtime.data-repairs"
CONTRACTS = {PROCESS: CONTRACT, CLOCK: CONTRACT, COVER: REPAIR, SIDECAR: REPAIR}
ASSERTIONS = {SIDECAR: "SIDECAR_COPY_PURGED_SOURCE_AND_DELETE_RAISED", COVER: "COVER_RELOAD_STALE_AFTER_FLUSH"}
DELTAS = {SIDECAR: ["copy-keeps-source-sidecar-and-notebook-index", "delete-without-nil-index-error"],
          COVER: ["reload-new-cover-at-identical-file-mtime"]}


NORMALIZATION = {PROCESS: ["compare descriptor identities and pending callbacks within each process"],
                 SIDECAR: ["replace only the absolute test directory in serialized metadata"],
                 CLOCK: ["compare closed library pixels within each run, excluding file timestamps across runs"]}


ORACLE = "data-overrides-posix-sdl-v1"
ROOT = ui_test.build.ROOT
FIXTURES = ("tools/ui_test.py", "tools/test-ffi-subprocess.lua", "tools/ui/koassistant-four-actions.lua",
            "tools/ui/locked.pdf", "tools/ui/data-overrides.lua", "tools/ui/data-host.lua",
            "tools/ui/data-library.lua", "tools/ui/check_data_overrides.py")


def cases(profile):
    return (PROCESS, SIDECAR) if profile == "host" else (COVER, CLOCK)


def fixture_digest():
    return fixture_sha256(FIXTURES, ROOT)


def exercise(directory, profile, source, archive, appimage, contract):
    # reader.lua runs from the extracted application, outside the harness cwd.
    directory = directory.absolute()
    directory.mkdir(parents=True)
    fixture = fixture_digest()
    viewport = "compact" if profile == "host" else profile
    args = ui_test.argument_parser().parse_args([
        "--ref", source, "--distribution-zip", str(archive), "--appimage", str(appimage),
        "--profile", viewport, "--cycles", "1", "--output", str(directory),
        *([] if profile == "host" else ["--library"]),
    ])
    launch = subprocess.run

    def audit(command, *args, **kwargs):
        if not isinstance(command, list) or command[0] != "./reader.lua":
            return launch(command, *args, **kwargs)
        env = kwargs["env"] = dict(kwargs["env"], KINDLE_DATA_PROFILE=profile, KINDLE_DATA_SCOPE=contract or "all",
                                   KINDLE_DATA_ASSETS=str(ui_test.ASSETS))
        path = Path(env["KO_HOME"]) / "patches/299-ui-test.lua"
        path.write_bytes((ui_test.ASSETS / "data-overrides.lua").read_bytes())
        log = kwargs.pop("stdout")
        result = launch(command, *args, stdout=subprocess.PIPE, **kwargs)
        log.write(result.stdout)
        log.flush()
        return result

    core = json.loads(ui_test.git("show", f"{source}:{ui_test.dependencies.LOCK.as_posix()}"))["kindlehf"]
    digest = ui_test.APPIMAGE_SHA256[core["version"]][platform.machine()]
    distribution = ui_test.checked_distribution(archive)
    with patch.object(subprocess, "run", audit):
        ui_test.exercise(args, directory, core, source, digest, distribution)
    require(fixture_digest() == fixture, "Fixtures changed during the run")
    (directory / "runner.json").write_text(json.dumps({"source": source, "profile": profile,
            "distribution_sha256": distribution, "fixture_sha256": fixture}) + "\n")


def measure(directory, profile, archives, case):
    require(case in cases(profile), f"Invalid {case}/{profile}")
    fixture = fixture_digest()
    viewport = "compact" if profile == "host" else profile
    width, height, dpi = ui_test.PROFILES[viewport]
    runs, environment = {}, None
    for side in SIDES:
        folder = directory / side
        stamp = json.loads((folder / "runner.json").read_bytes())
        distribution = ui_test.checked_distribution(archives[side])
        require(stamp["fixture_sha256"] == fixture and stamp["distribution_sha256"] == distribution
                and stamp["profile"] == profile and re.fullmatch("[0-9a-f]{40}", stamp["source"]), "Wrong run identity")
        metadata = json.loads((folder / "profile.json").read_bytes())
        identity = {field: metadata[field] for field in ("core", "arch", "appimage_sha256")}
        expected = {"profile": viewport, "width": width, "height": height, "dpi": dpi,
                    "appimage_sha256": ui_test.APPIMAGE_SHA256[identity["core"]][identity["arch"]],
                    "cycles": 1, "menu": "four-actions", "source": stamp["source"], "distribution_sha256": distribution,
                    "library": profile != "host", "library_layout": None if profile == "host" else "simpleui",
                    "legacy_russian_ui": False, "avoid_flashing_ui": False}
        require(all(metadata[k] == v for k, v in expected.items()) and environment in (None, identity),
                f"{folder}: mixed renderers, profiles or sources")
        environment = identity
        log = (folder / "run.log").read_text(errors="replace")
        require(log.splitlines().count("KINDLE_UI_TEST_OK") == 1 and "Patching failed:" not in log
                and "stack traceback:" not in log, f"{folder}: failed patch or incomplete test")
        if case == PROCESS:
            result = process(folder, log)
        elif case == SIDECAR:
            result = sidecars(folder, log, side == "base")
        elif case == COVER:
            result = covers(folder, (width, height), side == "base")
        else:
            result = clock(folder, (width, height))
        runs[side] = {"source": stamp["source"], "distribution_sha256": distribution, "results": result}
    old, new = (runs[s]["results"] for s in SIDES)
    unchanged = {COVER: ("events", "old", "input", "views", "cover_rows"), SIDECAR: ("cover_seeds",)}.get(case, old)
    require(all(old[key] == new[key] for key in unchanged), f"{case}: differing control observations")
    return {"oracle": ORACLE, "case": case, "profile": profile, "fixture_sha256": fixture,
            "environment": environment, "runs": runs}


def evidence_files(folder, case):
    files = [folder / "runner.json", folder / "profile.json", folder / "highlight.png"]
    if case == PROCESS:
        files += [folder / "process.tsv"]
    elif case == SIDECAR:
        files += [folder / "sidecar.tsv", folder / "other.png"]
        files.extend(p for mode in OPERATIONS for p in (folder / mode).rglob("*") if p.is_file())
    elif case == COVER:
        files += [folder / "cover.tsv", folder / "cover-view.tsv", folder / "dialog.png"]
        files.extend(p for name in ("failure", "retry", "same", "resize") for p in folder.glob(name + "-*.png"))
    else:
        files += [folder / "clock.tsv"]
        files.extend(folder / (name + ".png") for name in ("before", "after", "closed", "stale"))
    return sorted(files)


def build_row(directory, profile, root, archives, case, write=False):
    data = measure(directory, profile, archives, case)
    comparison = directory / (case + ".json")
    if write:
        comparison.write_text(json.dumps(data, indent=2) + "\n")
    require(json.loads(comparison.read_bytes()) == data, "Stale data comparison")
    root = root.resolve(strict=True)
    env = data["environment"]

    def evidence(side):
        folder = directory / side
        run = data["runs"][side]
        info = {"status": "pass", "command_or_steps": f"tools/ui/check_data_overrides.py {case} {profile}",
                "log": describe(folder / "run.log", root),
                "observables": [describe(p, root) for p in evidence_files(folder, case)],
                "distribution_sha256": run["distribution_sha256"], "environment": f"Linux {env['arch']} SDL {profile}",
                "appimage_sha256": env["appimage_sha256"], "koreader_version": env["core"]}
        if side == "base" and case in ASSERTIONS:
            info.update(status="expected-fail", assertion=ASSERTIONS[case])
        return info
    return {"contract": CONTRACTS[case], "case": case, "profile": profile,
            "mode": "repair" if case in ASSERTIONS else "parity",
            "input": {"fixture_sha256": data["fixture_sha256"]}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root), "oracle_version": ORACLE,
            "normalization": NORMALIZATION.get(case, []), "allowed_deltas": DELTAS.get(case, [])}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--contract", choices=(CONTRACT, REPAIR),
                        help="compare only the cases that share the requested reference distribution")
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--profile", choices=("host", "compact", "paperwhite12", "paperwhite12-landscape"), required=True)
    parser.add_argument("--appimage", type=Path, help="execute all scenarios before comparing the two distributions")
    for side in SIDES:
        parser.add_argument("--" + side, required=True)
        parser.add_argument("--" + side + "-zip", required=True, type=Path)
    args = parser.parse_args()
    archives = {side: getattr(args, side + "_zip") for side in SIDES}
    try:
        refs = {side: ui_test.git("rev-parse", "--verify", "--end-of-options", getattr(args, side) + "^{commit}").decode().strip()
                for side in SIDES}
        if args.appimage:
            for side in SIDES:
                exercise(args.directory / side, args.profile, refs[side], archives[side], args.appimage, args.contract)
        for case in cases(args.profile):
            if args.contract and CONTRACTS[case] != args.contract:
                continue
            row = build_row(args.directory, args.profile, args.evidence_root, archives, case, write=True)
            data = json.loads((args.directory / (case + ".json")).read_bytes())
            for side in SIDES:
                require(data["runs"][side]["source"] == refs[side], f"Wrong {side} revision")
            (args.directory / ("row-" + case + ".json")).write_text(json.dumps(row, indent=2) + "\n")
    except (OSError, KeyError, ValueError, TypeError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Data override evidence failed: {error}\n")


if __name__ == "__main__":
    main()
