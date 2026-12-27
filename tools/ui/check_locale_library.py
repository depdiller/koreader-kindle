#!/usr/bin/env python3
"""Replay locale migration and library recovery on two exact KOReader distributions."""

import argparse
import json
from pathlib import Path
import subprocess
import sys
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from delivery.proof.fixtures import fixture_sha256
import ui_test
from ui.check_pencil_repair import describe
from ui.observations.evidence import require
from ui.observations.library import (
    CASES, CUSTOM, HISTORICAL, LAYOUTS, LIBRARIES, LIBRARY, LOCALES, SIDES, SWITCH_STAGES, VARIANTS,
    compare_library_frames, expected_library as expected_library, expected_locale as expected_locale, inspect, modes,
)


CONTRACT = "platform.locale-and-library"
ORACLE = "locale-library-restart-v1"
FIXTURES = ("tools/ui_test.py", "tools/ui/koassistant-four-actions.lua", "tools/ui/highlight.lua",
            "tools/ui/quote-scroll.lua", "tools/ui/library.lua", "tools/ui/locked.pdf",
            "tools/ui/check_locale_library.py", "tools/ui/locale-library.lua")


def fixture_digest():
    return fixture_sha256(FIXTURES, ui_test.build.ROOT)


def run(output, mode, source, archive, appimage, profile, *, library_variants=True):
    """Use ui_test's real extraction and launch. Restart only inside its temporary KO_HOME."""
    fixture = fixture_digest()
    argv = ["ui_test.py", "--ref", source, "--distribution-zip", str(archive),
            "--appimage", str(appimage), "--profile", profile, "--output", str(output), "--cycles", "1"]
    if mode.startswith("ru-"):
        argv.append("--legacy-russian-ui")
    if mode.startswith("library"):
        argv.append("--library")
        if mode == "library-legacy":
            argv += ["--library-layout", "legacy-manual"]
    script = ui_test.ASSETS / "locale-library.lua"
    launch = subprocess.run

    def audit(command, *args, **kwargs):
        if not isinstance(command, list) or command[0] != "./reader.lua":
            return launch(command, *args, **kwargs)
        env = kwargs["env"] = dict(kwargs["env"])
        home = Path(env["KO_HOME"])
        target = Path(env["KINDLE_TEST_OUTPUT"])
        plugin = home / "plugins/projecttitle.koplugin/main.lua"
        if mode.startswith("library"):
            env["KINDLE_ORIGINAL_LIBRARY"] = env["KINDLE_LIBRARY_SCENARIO"]
            env["KINDLE_LIBRARY_SCENARIO"] = str(script)
            if mode == "library-legacy":
                require(ui_test.dependencies.sha256(plugin) == HISTORICAL, "Wrong retired Project: Title")
            # CoverBrowser children can inherit stdout and still read the temporary profile.
            log = kwargs.pop("stdout")
            result = launch(command, *args, stdout=subprocess.PIPE, **kwargs)
            log.write(result.stdout)
            log.flush()
            stage = env.get("KINDLE_LIBRARY_SWITCH_STAGE", "saved")
            (target / (stage + ".lua")).write_bytes((home / "settings.reader.lua").read_bytes())
            if mode == "library-legacy":
                require(ui_test.dependencies.sha256(plugin) == HISTORICAL, "Retired Project: Title was changed")
            return result

        settings = home / "settings.reader.lua"
        text = settings.read_text()
        if mode == "ru-map":
            require("last_migration_date = 20210831, " in text, "Missing keyboard migration fixture")
            text = text.replace("last_migration_date = 20210831, ", "")
        elif mode == "en":
            text = text.replace("return {", 'return { last_migration_date = 20210831, keyboard_layout = "de", keyboard_layouts = {"en","de"},', 1)
        elif mode == "custom":
            env["KINDLE_CUSTOM_PROJECTTITLE"] = "1"
            plugin.parent.mkdir()
            plugin.write_text(CUSTOM)
            (plugin.parent / "_meta.lua").write_text('return {name="projecttitle",fullname="Local Project: Title"}\n')
            text = text.replace("qrclipboard = true", "qrclipboard = true, coverbrowser = true")
            text = text.replace("return {", 'return { projecttitle_local_setting = "local-value",', 1)
        settings.write_text(text)
        patches = home / "patches"
        (patches / "299-ui-test.lua").write_bytes(script.read_bytes())
        if mode != "custom":
            for name, stage in (("1--locale.lua", "before"), ("1-zz-locale.lua", "after")):
                with (patches / name).open("x") as file:
                    file.write(f'assert(loadfile({json.dumps(str(script))}))("{stage}")\n')
        initial = target / "initial"
        initial.mkdir()
        with (initial / "run.log").open("wb") as log:
            first = dict(kwargs, env=dict(env, KINDLE_TEST_OUTPUT=str(initial)), stdout=log, stderr=subprocess.STDOUT)
            launch(command, *args, **first).check_returncode()
        result = launch(command, *args, **kwargs)
        if mode == "custom":
            require(plugin.read_text() == CUSTOM, "User Project: Title changed")
        return result

    with patch.object(subprocess, "run", audit), patch.object(sys, "argv", argv):
        ui_test.main(library_variants=library_variants)
    require(fixture_digest() == fixture, "Fixtures changed during the UI run")
    (output / "runner.json").write_text(json.dumps({"mode": mode, "fixture_sha256": fixture}) + "\n")


def measure(directory, profile, archives, case):
    width, height, dpi = ui_test.PROFILES[profile]
    fixture = fixture_digest()
    runs, environment = {}, None
    for side in SIDES:
        digest = ui_test.checked_distribution(archives[side])
        source, results = None, {}
        for mode in modes(case):
            folder = directory / side / mode
            metadata = json.loads((folder / "profile.json").read_bytes())
            identity = {field: metadata[field] for field in ("core", "arch", "appimage_sha256")}
            expected = {"profile": profile, "width": width, "height": height, "dpi": dpi,
                        "appimage_sha256": ui_test.APPIMAGE_SHA256[identity["core"]][identity["arch"]],
                        "distribution_sha256": digest, "cycles": 1, "menu": "four-actions",
                        "legacy_russian_ui": mode.startswith("ru-"), "library": mode in LIBRARIES,
                        "library_layout": LAYOUTS.get(mode)}
            require(all(metadata[key] == value for key, value in expected.items()), f"{folder}: unexpected profile or ZIP")
            require(environment is None or environment == identity, "Mixed rendering environments")
            environment = identity
            require(source is None or source == metadata["source"], f"{folder}: mixed source checkouts")
            source = metadata["source"]
            runner = folder.parent if "/" in mode else folder
            stamp = json.loads((runner / "runner.json").read_bytes())
            require(stamp == {"mode": mode.split("/")[0], "fixture_sha256": fixture}, f"{folder}: stale fixture")
            results[mode] = inspect(folder, mode, False, width, height)
            if mode not in LIBRARIES:
                first = inspect(folder / "initial", mode, True, width, height)
                require(first["frames"] == results[mode]["frames"], f"{folder}: first screen changed on restart")
                results[mode + "/initial"] = first
        runs[side] = {"source": source, "distribution_sha256": digest, "results": results}
    for mode, old in runs["base"]["results"].items():
        new = runs["candidate"]["results"][mode]
        require(old["trace"] == new["trace"], f"{mode}: different settings or library lifecycle")
        if mode not in LIBRARIES:
            require(old["frames"] == new["frames"], f"{mode}: changed Reader screen")
    if case == LIBRARY:
        compare_library_frames(runs)
    return {"oracle": ORACLE, "case": case, "profile": profile, "fixture_sha256": fixture,
            "environment": environment, "runs": runs}


def build_row(directory, profile, root, archives, case, write=False):
    measured = measure(directory, profile, archives, case)
    comparison = directory / (case + ".json")
    if write:
        comparison.write_text(json.dumps(measured, indent=2) + "\n")
    require(json.loads(comparison.read_bytes()) == measured, f"{comparison}: stale comparison")
    root = root.resolve(strict=True)
    env = measured["environment"]

    def evidence(side):
        data = measured["runs"][side]
        log = directory / side / modes(case)[0] / "run.log"
        paths = {directory / side / mode.split("/")[0] / "runner.json" for mode in modes(case)}
        for mode, result in data["results"].items():
            folder = directory / side / mode
            paths.update((folder / "run.log", folder / "state.tsv"))
            if not mode.endswith("/initial"):
                paths.add(folder / "profile.json")
            paths.update(folder / (frame + ".png") for frame in result["frames"])
            if mode in VARIANTS:
                stages = SWITCH_STAGES if mode == "library/restart" else ("saved",)
                paths.update(folder / (stage + ".lua") for stage in stages)
        if case == LIBRARY:
            paths.add(directory / side / "library/library-reselect-grid.txt")
        return {"status": "pass", "command_or_steps": f"tools/ui/check_locale_library.py {case} {profile}",
                "log": describe(log, root), "observables": [describe(path, root) for path in sorted(paths - {log})],
                "distribution_sha256": data["distribution_sha256"], "appimage_sha256": env["appimage_sha256"],
                "koreader_version": env["core"], "environment": f"Linux {env['arch']} SDL {profile}"}

    return {"contract": CONTRACT, "case": case, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": measured["fixture_sha256"]}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root), "oracle_version": ORACLE,
            "normalization": ["library backgrounds with clock and file metadata: compare lifecycle at each frame"]
            if case == LIBRARY else [], "allowed_deltas": []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--profile", choices=("compact", "paperwhite12", "paperwhite12-landscape"), required=True)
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
                for mode in (*LOCALES, "custom", "library", "library-legacy"):
                    run(args.directory / side / mode, mode, refs[side], archives[side], args.appimage, args.profile)
        for case in CASES:
            row = build_row(args.directory, args.profile, args.evidence_root, archives, case, write=True)
            data = json.loads((args.directory / (case + ".json")).read_bytes())
            for side in SIDES:
                require(data["runs"][side]["source"] == refs[side], f"Wrong {side} revision")
            (args.directory / ("row-" + case + ".json")).write_text(json.dumps(row, indent=2) + "\n")
    except (OSError, KeyError, ValueError, TypeError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Locale/library evidence failed: {error}\n")


if __name__ == "__main__":
    main()
