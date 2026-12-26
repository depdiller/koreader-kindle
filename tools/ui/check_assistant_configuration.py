#!/usr/bin/env python3
"""Recheck KOAssistant form input and the actual persisted KOReader settings on both ZIPs."""

import argparse
import hashlib
import json
from pathlib import Path
import platform
import re
import subprocess
import sys
import zipfile
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test
from ui.check_locale_library import require, SIDES
from ui.check_pencil_repair import describe

CONTRACT = "assistant.configuration"
CASE = "editors-and-dictionary"
PROVIDER = "provider-form"
PORTRAIT = "assistant.provider-editor"
REPAIR = "assistant.provider-repair"
ASSERTION = "PROVIDER_BUTTON_OCCLUDED_BY_KEYBOARD"
LANDSCAPE = "paperwhite12-landscape"
ORACLE = "assistant-configuration-sdl-v1"
ROOT = ui_test.build.ROOT
FIXTURES = ("tools/ui_test.py", "tools/ui/koassistant-four-actions.lua", "tools/ui/assistant-configuration.lua",
            "tools/ui/check_assistant_configuration.py")


def cases(profile):
    return (CASE, PROVIDER) if profile in ui_test.PROFILES else ()


def fixture_digest():
    value = hashlib.sha256()
    for path in FIXTURES:
        value.update(hashlib.sha256((ROOT / path).read_bytes()).digest())
    return value.hexdigest()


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


PROVIDER_SCENES = {
    "provider-empty": ("Add Custom Provider", "keyboard add", "add", ["notice\tProvider name is required"]),
    "provider-filled": ("Add Custom Provider", "keyboard field1 field2 field3 add", "add",
                        ["notice\tAdded provider: Offline Provider"]),
    "provider-edit": ("Edit: Offline Provider", "keyboard field1 field2 field3 save", "save",
                      ["notice\tUpdated: Offline Provider"]),
}
EDITOR_SCENES = {
    "dictionary-before": ("Dictionary Popup (1 enabled)", "toggle", "toggle", ["action\tdictionary\ttrue"]),
    "dictionary-after": ("Dictionary Popup (0 enabled)", "updated", None, ["toggled\tdictionary\t1"]),
    "behavior-list": ("Manage Behaviors", "create", "create", []),
    "behavior-name": ("New Behavior - Name", "field next", "next", []),
    "behavior-blank": ("New Behavior - Content", "load", "load", []),
    "templates": ("Load Built-in Behavior", "choose", "choose", ["template\tClaude Style (Full) (~1098 tokens)"]),
    "behavior-body": ("New Behavior - Content", "field save", "save",
                      ["notice\tCreated: Brief notes", "listed\tBrief notes\t1"]),
    "domain-list": ("Manage Domains", "create", "create", []),
    "domain-name": ("New Domain - Name", "field next", "next", []),
    "domain-body": ("New Domain - Context", "field save", "save",
                    ["notice\tCreated: Harbour", "listed\tHarbour\t1"]),
}
SNAPSHOTS = ("initial", "invalid", "provider", "edited", "dictionary", "behavior", "domain")


def settings(folder, case):
    # Check every byte after the temporary filename, including unrelated settings.
    snapshots = {}
    header = None
    for name in SNAPSHOTS[:4] if case == PROVIDER else SNAPSHOTS[3:]:
        first, body = (folder / (name + ".lua")).read_text().split("\n", 1)
        require(re.fullmatch(r"-- /.*/profile/settings/koassistant_settings\.lua", first)
                and header in (None, first) and body.startswith("return {\n"), f"{name}: wrong settings snapshot")
        header, snapshots[name] = first, body

    def insert(before, after, anchor, extra):
        require(snapshots[before].count(anchor) == 1
                and snapshots[after] == snapshots[before].replace(anchor, extra + anchor),
                f"{before} → {after}: incorrect settings delta")

    if case == PROVIDER:
        first = snapshots["initial"]
        require(first == snapshots["invalid"] and '["custom_providers"]' not in first, "Invalid form changed settings")
        insert("initial", "provider", '        ["gesture_actions"]', '''        ["custom_providers"] = {
            [1] = {
                ["api_key_required"] = true,
                ["base_url"] = "http://127.0.0.1:1234/v1/chat/completions",
                ["default_model"] = "fixture-model",
                ["id"] = "custom_offline_provider",
                ["name"] = "Offline Provider",
            },
        },
''')
        require(snapshots["provider"].replace('"fixture-model"', '"edited-model"') == snapshots["edited"],
                "Editing the provider changed more than its model")
    else:
        edited = snapshots["edited"]
        require('["dictionary_popup_actions"]' not in edited and '["custom_behaviors"]' not in edited
                and '["custom_domains"]' not in edited and '["default_model"] = "edited-model"' in edited,
                "Unexpected initial editor state")
        dismissed = '    ["_dismissed_dictionary_popup_actions"] = {\n        [1] = "dictionary",\n    },\n'
        actions = '    ["dictionary_popup_actions"] = {},\n'
        require(snapshots["dictionary"] == edited.replace("return {\n", "return {\n" + dismissed, 1)
                .replace('    ["features"]', actions + '    ["features"]'), "Wrong dismissed dictionary action")
        content = "Answer briefly. Сохрани заголовок. " + "One short example. " * 12 + "End."
        insert("dictionary", "behavior", '        ["custom_providers"]', '''        ["custom_behaviors"] = {
            [1] = {
                ["id"] = "custom_1",
                ["name"] = "Brief notes",
                ["text"] = "%s",
            },
        },
''' % content)
        insert("behavior", "domain", '        ["custom_providers"]', '''        ["custom_domains"] = {
            [1] = {
                ["context"] = "Use nautical terms. Порт и навигация.",
                ["id"] = "custom_1",
                ["name"] = "Harbour",
            },
        },
''')
    return {name: hashlib.sha256(body.encode()).hexdigest() for name, body in snapshots.items()}


def observe(folder, case, size, archive, failed):
    from PIL import Image, ImageChops

    groups = {}
    for line in (folder / "configuration.tsv").read_text().splitlines():
        row = line.split("\t")
        if row[0] == "scene":
            require(len(row) == 3 and row[1] not in groups, "Invalid or duplicate scene")
            scene = groups[row[1]] = {"title": row[2], "boxes": {}, "taps": [], "events": []}
        elif row[0] == "box":
            require(groups and len(row) == 6 and row[1] not in scene["boxes"], "Invalid or duplicate box")
            x, y, w, h = map(int, row[2:])
            require(min(x, y) >= 0 and min(w, h) > 0 and x + w <= size[0] and y + h <= size[1],
                    f"{folder}: out-of-bounds {line}")
            scene["boxes"][row[1]] = [x, y, x + w, y + h]
        elif row[0] == "tap":
            require(groups and len(row) == 4, "Invalid gesture")
            scene["taps"].append(row[1:])
        else:
            require(groups, "Missing initial scene")
            scene["events"].append(line)
    # The editors start with the actual saved provider settings.
    complete = (*PROVIDER_SCENES, *EDITOR_SCENES)
    require(tuple(groups) == complete or (case == PROVIDER and tuple(groups) == tuple(PROVIDER_SCENES)),
            "Incomplete or reordered scenes")
    specs = PROVIDER_SCENES if case == PROVIDER else EDITOR_SCENES
    results = {}
    for name, (title, names, target, events) in specs.items():
        scene = groups[name]
        boxes = scene["boxes"]
        miss = failed and name == "provider-filled"
        if miss:
            events = ["miss\tadd\t7Offline Provider", *events]
            names += " retry"
        require(scene["title"] == title and scene["events"] == events and tuple(boxes) == ("frame", *names.split()),
                f"{folder}/{name}: control, title, routing or state changed")
        left, top, right, bottom = boxes["frame"]
        edge = top
        taps = []
        for control in names.split():
            x, y, r, b = boxes[control]
            if control == "keyboard":
                require((x, r, b) == (0, size[0], size[1]), "Keyboard not docked")
                continue
            if control == "retry":
                require(boxes[control] == boxes["add"], "Retry did not target Add")
            else:
                require(left <= x < r <= right and edge <= y < b <= bottom, f"{name}: overlap or clipping")
                edge = b
            if control == target or control == "retry":
                low = name in ("provider-filled", "provider-edit") and control != "retry"
                taps.append([control, str((x + r) // 2), str(b - 1 if low else (y + b) // 2)])
        require(scene["taps"] == taps, f"{name}: wrong hit coordinates")
        with Image.open(folder / (name + ".png")) as image:
            require(image.format == "PNG" and image.size == size, f"{name}: invalid screenshot")
            frame = image.convert("RGB")
        scene["pixels"] = hashlib.sha256(frame.tobytes()).hexdigest()
        for control, box in boxes.items():
            dark, light = frame.crop(box).convert("L").getextrema()
            require(dark < 195 and light > 220, f"{name}/{control}: empty control")
        if case == PROVIDER:
            keyboard = boxes["keyboard"]
            scene["keyboard_pixels"] = hashlib.sha256(frame.crop(keyboard).tobytes()).hexdigest()
            x, y, r, b = boxes[target]
            clearance = keyboard[1] - b
            scene["clearance"] = clearance
            if failed and name != "provider-edit":
                require(clearance == -31 and bottom - keyboard[1] == 40, "Unexpected baseline keyboard overlap")
            else:
                require(clearance >= 0 and bottom <= keyboard[1], f"{name}: action under keyboard")
                ink = ImageChops.invert(frame.crop((x, y, r, b)).convert("L")).point(lambda p: 255 if p > 120 else 0)
                bounds = ink.getbbox()
                require(bounds and min(bounds[0], bounds[1], ink.width-bounds[2], ink.height-bounds[3]) > 0,
                        f"{name}: clipped action label")
                scene["ink"] = list(bounds)
        results[name] = scene
    require(len({s["pixels"] for s in results.values()}) == len(specs), f"{case}: repeated screenshot")
    if case == CASE:
        with zipfile.ZipFile(archive) as package:
            template = package.read("koreader/plugins/koassistant.koplugin/prompts/behaviors/full.md")
        require((folder / "loaded-template.txt").read_bytes() == template.split(b"-->", 1)[-1].strip(),
                "The editor did not load the packaged template")
    return {"scenes": results, "settings": settings(folder, case)}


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
