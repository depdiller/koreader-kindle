#!/usr/bin/env python3
"""Verify persisted local provider authorization and keyless dispatch in the installed KOAssistant."""

import argparse
import hashlib
import json
from pathlib import Path
import platform
import re
import subprocess
import sys
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test
from ui.check_locale_library import require, SIDES
from ui.check_pencil_repair import describe

CONTRACT = "assistant.local-provider"
CASE = "preset-and-manual-auth"
ASSERTION = "LOCAL_PRESET_REQUIRES_API_KEY"
ORACLE = "local-provider-sdl-v1"
ROOT = ui_test.build.ROOT
FIXTURES = ("tools/ui_test.py", "tools/ui/koassistant-four-actions.lua", "tools/ui/local-provider.lua",
            "tools/ui/check_local_provider.py")


def cases(profile):
    return (CASE,) if profile == "compact" else ()


def fixture_digest():
    value = hashlib.sha256()
    for path in FIXTURES:
        value.update(hashlib.sha256((ROOT / path).read_bytes()).digest())
    return value.hexdigest()


def exercise(directory, profile, source, archive, appimage):
    # reader.lua runs from the extracted application, outside the harness cwd.
    directory = directory.absolute()
    directory.mkdir(parents=True)
    fixture = fixture_digest()
    args = ui_test.argument_parser().parse_args([
        "--ref", source, "--menu-design", "project", "--appimage", str(appimage),
        "--profile", profile, "--cycles", "1", "--output", str(directory), "--distribution-zip", str(archive),
    ])
    run(args, directory, source, archive)
    require(fixture_digest() == fixture, "Fixtures changed during the run")
    (directory / "runner.json").write_text(json.dumps({"source": source, "profile": profile,
            "distribution_sha256": ui_test.checked_distribution(archive), "fixture_sha256": fixture}) + "\n")


def run(args, directory, source, archive):
    launch = subprocess.run

    def audit(command, *args, **kwargs):
        if not isinstance(command, list) or command[0] != "./reader.lua":
            return launch(command, *args, **kwargs)
        path = Path(kwargs["env"]["KO_HOME"]) / "patches/299-ui-test.lua"
        path.write_bytes((ui_test.ASSETS / "local-provider.lua").read_bytes())
        return launch(command, *args, **kwargs)

    core = json.loads(ui_test.git("show", f"{source}:{ui_test.dependencies.LOCK.as_posix()}"))["kindlehf"]
    digest = ui_test.APPIMAGE_SHA256[core["version"]][platform.machine()]
    distribution = ui_test.checked_distribution(archive)
    with patch.object(subprocess, "run", audit):
        ui_test.exercise(args, directory, core, source, digest, distribution)


URL = "http://localhost:1234/v1/chat/completions"
FILES = ("runner.json", "profile.json", "auth.tsv", "picker.png", "preset.png", "manual.png",
         "initial.lua", "saved.lua", "both.lua")


def settings(folder, failed):
    initial, saved, both = [(folder / (name + ".lua")).read_text().split("\n", 1)
                            for name in ("initial", "saved", "both")]
    require(initial[0] == saved[0] == both[0]
            and re.fullmatch(r"-- /.*/profile/settings/koassistant_settings\.lua", initial[0]),
            "Unexpected settings filename")
    anchor = '        ["gesture_actions"]'
    require(initial[1].startswith("return {\n") and initial[1].count(anchor) == 1
            and '["custom_providers"]' not in initial[1], "Unexpected initial providers")

    def provider(index, name, key):
        return f'''            [{index}] = {{
                ["api_key_required"] = {str(key).lower()},
                ["base_url"] = "{URL}",
                ["default_model"] = "",
                ["id"] = "custom_{name.lower().replace(" ", "_")}",
                ["name"] = "{name}",
            }},
'''
    expected = '        ["custom_providers"] = {\n' + provider(1, "LM Studio", failed)
    for (_, body), entry in ((saved, ""), (both, provider(2, "Manual", True))):
        require(body == initial[1].replace(anchor, expected + entry + "        },\n" + anchor),
                "Only local presets may opt out of API keys")
    return [hashlib.sha256(snapshot[1].encode()).hexdigest() for snapshot in (initial, saved, both)]


def observe(folder, size, failed):
    from PIL import Image

    lines = (folder / "auth.tsv").read_text().splitlines()
    cursor = iter(lines)

    def read(kind, name, count):
        parts = next(cursor, "").split("\t")
        require(parts[:2] == [kind, name] and len(parts) == count + 2, f"Expected {kind} {name}")
        return parts[2:]

    def box(name):
        x, y, w, h = map(int, read("box", name, 4))
        require(min(x, y) >= 0 and min(w, h) > 0 and x + w <= size[0] and y + h <= size[1],
                f"Invalid {name} geometry")
        return [x, y, x + w, y + h]

    scenes = {}
    for name, title, button, provider in (("picker", "Select local provider", "lm-studio", None),
                                         ("preset", "Add: LM Studio", "add", "LM Studio"),
                                         ("manual", "Add Custom Provider", "add", "Manual")):
        require(read("scene", name, 1) == [title], f"Wrong {name} screen")
        frame = box("frame")
        keyboard = box("keyboard") if provider else None
        if keyboard:
            require(keyboard[0] == 0 and tuple(keyboard[2:]) == size and frame[3] <= keyboard[1],
                    "Keyboard overlaps form")
        x, y, r, b = target = box(button)
        require(frame[0] <= x < r <= frame[2] and frame[1] <= y < b <= frame[3]
                and read("tap", button, 2) == [str((x+r)//2), str((y+b)//2)], "Incorrect tap target")
        if provider:
            read("notice", "Added provider: " + provider, 0)
        with Image.open(folder / (name + ".png")) as image:
            require(image.format == "PNG" and image.size == size, "Invalid screenshot")
            rgb = image.convert("RGB")
            dark, light = rgb.crop(target).convert("L").getextrema()
            require(dark < 195 and light > 220, "Invisible button")
            scenes[name] = [frame, keyboard, target, hashlib.sha256(rgb.tobytes()).hexdigest()]
    require(len({v[-1] for v in scenes.values()}) == 3, "Duplicate screenshot")

    def blocked(provider, count):
        return (f"response\tcustom_{provider}\ttrue\t{count}\tError: No API key found for provider "
                f"custom_{provider}. Set it in Settings → API Keys or apikeys.lua")

    actual = list(cursor)
    expected = (["keys\t★ LM Studio\t★ Manual", blocked("lm_studio", 0), blocked("manual", 0)] if failed else
                ["keys\t★ LM Studio (not required)\t★ Manual", "request\tcustom_lm_studio\t" + URL,
                 "response\tcustom_lm_studio\tfalse\t1\toffline-response", blocked("manual", 1)])
    require(actual == expected, f"{folder}: unexpected authentication or request routing {actual}")
    return {"scenes": scenes, "settings": settings(folder, failed), "dispatch": actual}


def measure(directory, profile, archives, case):
    require(case in cases(profile), f"Invalid {case}/{profile}")
    fixture = fixture_digest()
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
        result = observe(folder, (width, height), side == "base")
        runs[side] = {"source": stamp["source"], "distribution_sha256": distribution, "results": result}
    old, new = (runs[s]["results"] for s in SIDES)
    require(old["scenes"] == new["scenes"] and old["settings"][0] == new["settings"][0],
            "Unexpected change to the forms, taps, or original settings")
    return {"oracle": ORACLE, "case": case, "profile": profile, "fixture_sha256": fixture,
            "environment": environment, "runs": runs}


def build_row(directory, profile, root, archives, case, write=False):
    data = measure(directory, profile, archives, case)
    comparison = directory / (case + ".json")
    if write:
        comparison.write_text(json.dumps(data, indent=2) + "\n")
    require(json.loads(comparison.read_bytes()) == data, "Stale local provider comparison")
    root = root.resolve(strict=True)
    env = data["environment"]

    def evidence(side):
        folder = directory / side
        run = data["runs"][side]
        info = {"status": "pass", "command_or_steps": f"tools/ui/check_local_provider.py {case} {profile}",
                "log": describe(folder / "run.log", root),
                "observables": [describe(p, root) for p in (folder / f for f in FILES)],
                "distribution_sha256": run["distribution_sha256"], "environment": f"Linux {env['arch']} SDL {profile}",
                "appimage_sha256": env["appimage_sha256"], "koreader_version": env["core"]}
        if side == "base":
            info.update(status="expected-fail", assertion=ASSERTION)
        return info
    return {"contract": CONTRACT, "case": case, "profile": profile,
            "mode": "repair",
            "input": {"fixture_sha256": data["fixture_sha256"]}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root), "oracle_version": ORACLE,
            "normalization": ["remove only the isolated KO_HOME path in the settings header"],
            "allowed_deltas": ["preserve-optional-local-key", "dispatch-keyless-local-query"]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--profile", choices=("compact",), required=True)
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
                exercise(args.directory / side, args.profile, refs[side], archives[side], args.appimage)
        for case in cases(args.profile):
            row = build_row(args.directory, args.profile, args.evidence_root, archives, case, write=True)
            data = json.loads((args.directory / (case + ".json")).read_bytes())
            for side in SIDES:
                require(data["runs"][side]["source"] == refs[side], f"Wrong {side} revision")
            (args.directory / ("row-" + case + ".json")).write_text(json.dumps(row, indent=2) + "\n")
    except (OSError, KeyError, ValueError, TypeError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Local provider evidence failed: {error}\n")


if __name__ == "__main__":
    main()
