#!/usr/bin/env python3
"""Replay platform.reader with the ZIP's Kindle adapter, and Linux SDL for live screens."""

import argparse
import json
from pathlib import Path
import re
import subprocess
import sys
from unittest.mock import patch
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from delivery.proof.fixtures import fixture_sha256
import ui_test
from ui import check_locale_library as locale
from ui.check_locale_library import require, SIDES
from ui.check_pencil_repair import describe
from ui.observations.kindle_input import (
    CASES as CASES, LOCKED, MTK_PROFILES, ROOT, WAVE, cases, checked_variants, copy_variants, host,
    verify_host,
)
from ui.observations.reader_display import FLASHING_STREAM_BASE, library, stream, verify_swipes


CONTRACT = "platform.reader"
ORACLE = "platform-reader-mtk-sdl-v2"
FIXTURES = (*locale.FIXTURES, "tools/test-scroll-reset.lua", "tools/test-locked-pdf-release.lua",
            "tools/ui/assistant-stream.lua", "tools/ui/platform-reader.lua", "tools/ui/platform-framebuffer.lua",
            "tools/ui/check_platform_reader.py")


def fixture_digest():
    return fixture_sha256(FIXTURES, ROOT)


def exercise(directory, profile, source, archive, appimage, variants=None):
    directory.mkdir(parents=True)
    fixture = fixture_digest()
    for name, result in host(archive, profile != "host").items():
        (directory / name).write_text(result)
    if profile != "host":
        launch = subprocess.run
        script = ui_test.ASSETS / "platform-reader.lua"

        def audit(command, *args, **kwargs):
            if not isinstance(command, list) or command[0] != "./reader.lua":
                return launch(command, *args, **kwargs)
            env = kwargs["env"] = dict(kwargs["env"])
            home = Path(env["KO_HOME"])
            target = Path(env["KINDLE_TEST_OUTPUT"])
            if "KINDLE_ASSISTANT_STREAM_SCENARIO" in env:
                env["KINDLE_ORIGINAL_STREAM"] = env["KINDLE_ASSISTANT_STREAM_SCENARIO"]
                env["KINDLE_ASSISTANT_STREAM_SCENARIO"] = str(script)
            if target.name == "initial":
                env["KINDLE_CHOOSE_LANGUAGE"] = "1"
                env["KINDLE_LOCALE_TEST"] = str(ui_test.ASSETS / "locale-library.lua")
                (home / "patches/299-ui-test.lua").write_bytes(script.read_bytes())
            elif target.name == "ru-array":
                (home / "patches/299-ui-test.lua").write_bytes((ui_test.ASSETS / "locale-library.lua").read_bytes())
            if env.get("KINDLE_LIBRARY_LAYOUT") == "simpleui":
                env["KINDLE_PLATFORM_LIBRARY"] = env["KINDLE_ORIGINAL_LIBRARY"]
                env["KINDLE_ORIGINAL_LIBRARY"] = str(script)
            result = launch(command, *args, **kwargs)
            if "KINDLE_LIBRARY_SCENARIO" not in env:
                (target / "saved.lua").write_bytes((home / "settings.reader.lua").read_bytes())
            return result

        with patch.object(subprocess, "run", audit):
            locale.run(directory / "ru-array", "ru-array", source, archive, appimage, profile)
            locale.run(directory / "library", "library", source, archive, appimage, profile,
                       library_variants=variants is None)
            if variants is None:
                locale.run(directory / "library-legacy", "library-legacy", source, archive, appimage, profile)
            else:
                copy_variants(directory, variants)
            argv = ["ui_test.py", "--ref", source, "--distribution-zip", str(archive), "--appimage",
                    str(appimage), "--profile", profile, "--output", str(directory / "stream"),
                    "--assistant-stream", "--cycles", "1"]
            with patch.object(sys, "argv", argv):
                ui_test.main()
            if profile in MTK_PROFILES:
                trace = directory / "stream/stream-manual-refresh.tsv"
                saved = host(archive, False, trace, profile.endswith("-landscape"))
                (directory / "stream/stream-ioctl.tsv").write_text(saved["stream-ioctl.tsv"])
    require(fixture_digest() == fixture, "Fixtures changed during the platform run")
    (directory / "runner.json").write_text(json.dumps({"source": source, "profile": profile,
            "distribution_sha256": ui_test.checked_distribution(archive), "fixture_sha256": fixture}) + "\n")


def measure(directory, profile, archives, case):
    require(case in cases(profile), f"Invalid {case}/{profile}")
    fixture = fixture_digest()
    runs, environment = {}, None
    for side in SIDES:
        folder = directory / side
        stamp = json.loads((folder / "runner.json").read_bytes())
        digest = ui_test.checked_distribution(archives[side])
        require(stamp["fixture_sha256"] == fixture and stamp["distribution_sha256"] == digest
                and stamp["profile"] == profile and re.fullmatch("[0-9a-f]{40}", stamp["source"]), "Wrong run identity")
        results = {}
        if profile == "host" or case == LOCKED:
            results["host"] = verify_host(folder, archives[side], case)
        if profile != "host":
            width, height, dpi = ui_test.PROFILES[profile]
            modes = ("ru-array", *locale.LIBRARIES) if case == LOCKED else ()
            # Compact has one SDL evidence row. Include its stream here because
            # the separate waveform contract models Kindle hardware.
            if profile == "compact" or case == WAVE:
                modes += ("stream",)
            for mode in modes:
                path = folder / mode
                metadata = json.loads((path / "profile.json").read_bytes())
                identity = {field: metadata[field] for field in ("core", "arch", "appimage_sha256")}
                expected = {"profile": profile, "width": width, "height": height, "dpi": dpi,
                            "appimage_sha256": ui_test.APPIMAGE_SHA256[identity["core"]][identity["arch"]],
                            "cycles": 1, "menu": "four-actions", "source": stamp["source"], "distribution_sha256": digest,
                            "library": mode in locale.LIBRARIES, "assistant_stream": mode == "stream",
                            "legacy_russian_ui": mode == "ru-array", "avoid_flashing_ui": False,
                            "library_layout": locale.LAYOUTS.get(mode)}
                require(all(metadata[k] == v for k, v in expected.items()) and environment in (None, identity),
                        f"{path}: mixed renderers, profiles or sources")
                environment = identity
                if mode == "stream":
                    results[mode] = stream(path, width, height)
                else:
                    results[mode] = library(path, mode, width, height)
                    if mode == "ru-array":
                        results["ru-array/initial"] = library(path / "initial", "ru-array/initial", width, height)
                    if mode == "library/restart":
                        require((path / "run.log").read_text().count("Tearing down UIManager with exit code: 85") == 2,
                                "Wrong number of restarts")
        runs[side] = {"source": stamp["source"], "distribution_sha256": digest, "results": results}
        if "stream" in results:
            # Keep each exact trace alongside the cross-version frame and reader checks.
            legacy = side == "base" and stamp["source"] == FLASHING_STREAM_BASE
            runs[side]["swipes"] = verify_swipes(folder / "stream", profile, archives[side], legacy)
    for mode, old in runs["base"]["results"].items():
        new = runs["candidate"]["results"][mode]
        if mode in locale.LIBRARIES:
            require(old["settings"] == new["settings"] and old["trace"] == new["trace"], "Library behavior changed")
        else:
            require(old == new, f"{mode}: platform behavior or pixels changed")
    if case == LOCKED:
        locale.compare_library_frames(runs)
    return {"oracle": ORACLE, "case": case, "profile": profile, "fixture_sha256": fixture,
            "environment": environment, "runs": runs}


def build_row(directory, profile, root, archives, case, write=False):
    data = measure(directory, profile, archives, case)
    comparison = directory / (case + ".json")
    if write:
        comparison.write_text(json.dumps(data, indent=2) + "\n")
    require(json.loads(comparison.read_bytes()) == data, "Stale platform comparison")
    root = root.resolve(strict=True)

    def evidence(side):
        folder = directory / side
        run = data["runs"][side]
        log = folder / ("input.log" if profile == "host" else "library/run.log" if case == LOCKED else "stream/run.log")
        paths = {folder / "runner.json"}
        if profile == "host" and case == WAVE:
            paths.add(folder / "ioctl.tsv")
        if case == LOCKED:
            paths.update((folder / "failed-open.log", folder / "library/library-reselect-grid.txt"))
        for mode, result in run["results"].items():
            if mode == "host":
                continue
            path = folder / mode
            paths.add(path / "run.log")
            if not mode.endswith("/initial"):
                paths.add(path / "profile.json")
            if mode == "stream":
                paths.update(path / file for file in ("reader.tsv", "stream-manual-refresh.tsv", "stream-manual-cycle.tsv"))
                if profile in MTK_PROFILES:
                    paths.add(path / "stream-ioctl.tsv")
            else:
                paths.add(path / "state.tsv")
            paths.update(path / (frame + ".png") for frame in result["frames"])
            paths.update(path / (name + ".lua") for name in result["settings"])
        info = {"status": "pass", "command_or_steps": f"tools/ui/check_platform_reader.py {case} {profile}",
                "log": describe(log, root), "observables": [describe(p, root) for p in sorted(paths - {log})],
                "distribution_sha256": run["distribution_sha256"], "environment": "Linux LuaJIT, simulated KindlePaperWhite6"}
        if profile == "host":
            with ZipFile(archives[side]) as distribution:
                info["koreader_version"] = distribution.read("koreader/git-rev").decode("ascii").strip()
        else:
            env = data["environment"]
            info.update(environment=f"Linux {env['arch']} SDL {profile}", appimage_sha256=env["appimage_sha256"],
                        koreader_version=env["core"])
        return info
    normalization = []
    if case == LOCKED:
        normalization.append("clock, paths and file times in browser backgrounds: compare state at each frame")
    if "swipes" in data["runs"]["base"]:
        normalization.append("stream:revision-specific-refresh-cycle-and-mode")
    return {"contract": CONTRACT, "case": case, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": data["fixture_sha256"]}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root), "oracle_version": ORACLE,
            "normalization": normalization, "allowed_deltas": []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--profile", choices=("host", "compact", "paperwhite12", "paperwhite12-landscape"), required=True)
    parser.add_argument("--appimage", type=Path, help="execute all scenarios before comparing the two distributions")
    parser.add_argument("--locale-root", type=Path, help="reuse verified locale library variants for this SDL profile")
    for side in SIDES:
        parser.add_argument("--" + side, required=True)
        parser.add_argument("--" + side + "-zip", required=True, type=Path)
    args = parser.parse_args()
    if args.locale_root and (not args.appimage or args.profile == "host"):
        parser.error("--locale-root requires --appimage and an SDL profile")
    archives = {side: getattr(args, side + "_zip") for side in SIDES}
    try:
        refs = {side: ui_test.git("rev-parse", "--verify", "--end-of-options", getattr(args, side) + "^{commit}").decode().strip()
                for side in SIDES}
        if args.appimage:
            variants = (checked_variants(args.locale_root, args.profile, args.evidence_root, archives)
                        if args.locale_root else {})
            for side in SIDES:
                exercise(args.directory / side, args.profile, refs[side], archives[side], args.appimage, variants.get(side))
        for case in cases(args.profile):
            row = build_row(args.directory, args.profile, args.evidence_root, archives, case, write=True)
            data = json.loads((args.directory / (case + ".json")).read_bytes())
            for side in SIDES:
                require(data["runs"][side]["source"] == refs[side], f"Wrong {side} revision")
            (args.directory / ("row-" + case + ".json")).write_text(json.dumps(row, indent=2) + "\n")
    except (OSError, KeyError, ValueError, TypeError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Platform reader evidence failed: {error}\n")


if __name__ == "__main__":
    main()
