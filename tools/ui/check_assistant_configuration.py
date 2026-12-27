#!/usr/bin/env python3
"""Recheck KOAssistant form input and the actual persisted KOReader settings on both ZIPs."""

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
from ui.observations.assistant_settings import (
    ASSERTION, CASE, EDITOR_SCENES, LANDSCAPE, PORTRAIT, PROVIDER, PROVIDER_SCENES, REPAIR,
    SNAPSHOTS, observe,
)


CONTRACT = "assistant.configuration"
ORACLE = "assistant-configuration-sdl-v1"
ROOT = ui_test.build.ROOT
FIXTURES = ("tools/ui_test.py", "tools/ui/koassistant-four-actions.lua", "tools/ui/assistant-configuration.lua",
            "tools/ui/check_assistant_configuration.py")


def cases(profile):
    return (CASE, PROVIDER) if profile in ui_test.PROFILES else ()


def fixture_digest():
    return fixture_sha256(FIXTURES, ROOT)


def exercise(directory, profile, source, archive, appimage, case):
    # reader.lua runs from the extracted application, outside the harness cwd.
    directory = directory.absolute()
    directory.mkdir(parents=True)
    fixture = fixture_digest()
    args = ui_test.argument_parser().parse_args([
        "--ref", source, "--menu-design", "project", "--appimage", str(appimage),
        "--profile", profile, "--cycles", "1", "--output", str(directory), "--distribution-zip", str(archive),
    ])
    run(args, directory, source, archive, case)
    require(fixture_digest() == fixture, "Fixtures changed during the run")
    (directory / "runner.json").write_text(json.dumps({"source": source, "profile": profile,
            "distribution_sha256": ui_test.checked_distribution(archive), "fixture_sha256": fixture}) + "\n")


def run(args, directory, source, archive, case):
    launch = subprocess.run

    def audit(command, *args, **kwargs):
        if not isinstance(command, list) or command[0] != "./reader.lua":
            return launch(command, *args, **kwargs)
        kwargs["env"]["KINDLE_CONFIGURATION_CASE"] = case or "all"
        path = Path(kwargs["env"]["KO_HOME"]) / "patches/299-ui-test.lua"
        path.write_bytes((ui_test.ASSETS / "assistant-configuration.lua").read_bytes())
        return launch(command, *args, **kwargs)

    core = json.loads(ui_test.git("show", f"{source}:{ui_test.dependencies.LOCK.as_posix()}"))["kindlehf"]
    digest = ui_test.APPIMAGE_SHA256[core["version"]][platform.machine()]
    distribution = ui_test.checked_distribution(archive)
    with patch.object(subprocess, "run", audit):
        ui_test.exercise(args, directory, core, source, digest, distribution)


def measure(directory, profile, archives, case):
    require(case in cases(profile), f"Invalid {case}/{profile}")
    fixture = fixture_digest()
    repair = case == PROVIDER and profile == LANDSCAPE
    width, height, dpi = ui_test.PROFILES[profile]
    runs, environment = {}, None
    for side in SIDES:
        folder = directory / side
        stamp = json.loads((folder / "runner.json").read_bytes())
        distribution = ui_test.checked_distribution(archives[side])
        require(stamp["fixture_sha256"] == fixture and stamp["distribution_sha256"] == distribution
                and stamp["profile"] == profile and re.fullmatch("[0-9a-f]{40}", stamp["source"]), "Wrong run identity")
        metadata = json.loads((folder / "profile.json").read_bytes())
        identity = {field: metadata[field] for field in ("core", "arch", "appimage_sha256")}
        expected = {"profile": profile, "width": width, "height": height, "dpi": dpi,
                    "appimage_sha256": ui_test.APPIMAGE_SHA256[identity["core"]][identity["arch"]],
                    "cycles": 1, "menu": "four-actions", "source": stamp["source"], "distribution_sha256": distribution,
                    "library": False, "library_layout": None, "menu_design": "project",
                    "legacy_russian_ui": False, "avoid_flashing_ui": False}
        require(all(metadata[k] == v for k, v in expected.items()) and environment in (None, identity),
                f"{folder}: mixed renderers, profiles or sources")
        environment = identity
        log = (folder / "run.log").read_text(errors="replace")
        require(log.splitlines().count("KINDLE_UI_TEST_OK") == 1 and "Patching failed:" not in log
                and "stack traceback:" not in log, f"{folder}: failed patch or incomplete test")
        result = observe(folder, case, (width, height), archives[side], repair and side == "base")
        runs[side] = {"source": stamp["source"], "distribution_sha256": distribution, "results": result}
    old, new = (runs[s]["results"] for s in SIDES)
    if repair:
        require(old["settings"] == new["settings"], "Changing form layout altered saved settings")
        for name in PROVIDER_SCENES:
            before, after = old["scenes"][name], new["scenes"][name]
            a, b = before["boxes"], after["boxes"]
            require(a["keyboard"] == b["keyboard"] and before["keyboard_pixels"] == after["keyboard_pixels"]
                    and b["frame"][0] < a["frame"][0] and b["frame"][2] > a["frame"][2]
                    and before["pixels"] != after["pixels"], f"{name}: unexpected repair region")
            target = "save" if name == "provider-edit" else "add"
            require(b[target][3] - b[target][1] == a[target][3] - a[target][1], "Action height changed")
    else:
        require(old == new, f"{case}: geometry, inputs, settings or pixels changed")
    return {"oracle": ORACLE, "case": case, "profile": profile, "fixture_sha256": fixture,
            "environment": environment, "runs": runs}


def evidence_files(folder, case):
    files = [folder / p for p in ("runner.json", "profile.json", "configuration.tsv")]
    scenes = PROVIDER_SCENES if case == PROVIDER else EDITOR_SCENES
    files.extend(folder / (name + ".png") for name in scenes)
    names = SNAPSHOTS[:4] if case == PROVIDER else SNAPSHOTS[3:]
    files.extend(folder / (name + ".lua") for name in names)
    if case == CASE:
        files.append(folder / "loaded-template.txt")
    return files


def build_row(directory, profile, root, archives, case, write=False):
    data = measure(directory, profile, archives, case)
    comparison = directory / (case + ".json")
    if write:
        comparison.write_text(json.dumps(data, indent=2) + "\n")
    require(json.loads(comparison.read_bytes()) == data, "Stale assistant configuration comparison")
    root = root.resolve(strict=True)
    env = data["environment"]
    repair = case == PROVIDER and profile == LANDSCAPE
    contract = CONTRACT if case == CASE else REPAIR if repair else PORTRAIT

    def evidence(side):
        folder = directory / side
        run = data["runs"][side]
        info = {"status": "pass", "command_or_steps": f"tools/ui/check_assistant_configuration.py {case} {profile}",
                "log": describe(folder / "run.log", root),
                "observables": [describe(p, root) for p in evidence_files(folder, case)],
                "distribution_sha256": run["distribution_sha256"], "environment": f"Linux {env['arch']} SDL {profile}",
                "appimage_sha256": env["appimage_sha256"], "koreader_version": env["core"]}
        if repair and side == "base":
            info.update(status="expected-fail", assertion=ASSERTION)
        return info
    return {"contract": contract, "case": case, "profile": profile,
            "mode": "repair" if repair else "parity",
            "input": {"fixture_sha256": data["fixture_sha256"]}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root), "oracle_version": ORACLE,
            "normalization": ["remove only the isolated KO_HOME path in the settings header"],
            "allowed_deltas": ["widen-landscape-provider-forms", "route-lower-edge-to-add"] if repair else []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--profile", choices=("compact", "paperwhite12", "paperwhite12-landscape"), required=True)
    parser.add_argument("--case", choices=(CASE, PROVIDER), help="compare one case when the baselines differ")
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
                exercise(args.directory / side, args.profile, refs[side], archives[side], args.appimage, args.case)
        for case in ((args.case,) if args.case else cases(args.profile)):
            row = build_row(args.directory, args.profile, args.evidence_root, archives, case, write=True)
            data = json.loads((args.directory / (case + ".json")).read_bytes())
            for side in SIDES:
                require(data["runs"][side]["source"] == refs[side], f"Wrong {side} revision")
            (args.directory / ("row-" + case + ".json")).write_text(json.dumps(row, indent=2) + "\n")
    except (OSError, KeyError, ValueError, TypeError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Assistant configuration evidence failed: {error}\n")


if __name__ == "__main__":
    main()
