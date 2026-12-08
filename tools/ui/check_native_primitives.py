#!/usr/bin/env python3
"""Compare native KOReader widgets on stock and packaged Linux SDL for both revisions."""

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

CONTRACT = "ui.native-primitives"
CASE = "title-dialog-text"
ORACLE = "native-primitives-sdl-v1"
ROOT = ui_test.build.ROOT
FIXTURES = ("tools/ui_test.py", "tools/ui/koassistant-four-actions.lua", "tools/ui/native-primitives.lua",
            "tools/ui/check_native_primitives.py")
MODES = ("stock", "project")


def cases(profile):
    return (CASE,) if profile in ui_test.PROFILES else ()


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
    for mode in MODES:
        folder = directory / mode
        folder.mkdir()
        args = ui_test.argument_parser().parse_args([
            "--ref", source, "--menu-design", mode, "--appimage", str(appimage),
            "--profile", profile, "--cycles", "1", "--output", str(folder),
            *(["--distribution-zip", str(archive)] if mode == "project" else []),
        ])
        run(args, folder, source, archive if mode == "project" else None)
    require(fixture_digest() == fixture, "Fixtures changed during the run")
    (directory / "runner.json").write_text(json.dumps({"source": source, "profile": profile,
            "distribution_sha256": ui_test.checked_distribution(archive), "fixture_sha256": fixture}) + "\n")


def run(args, directory, source, archive):
    launch = subprocess.run

    def audit(command, *args, **kwargs):
        if not isinstance(command, list) or command[0] != "./reader.lua":
            return launch(command, *args, **kwargs)
        path = Path(kwargs["env"]["KO_HOME"]) / "patches/299-ui-test.lua"
        path.write_bytes((ui_test.ASSETS / "native-primitives.lua").read_bytes())
        return launch(command, *args, **kwargs)

    core = json.loads(ui_test.git("show", f"{source}:{ui_test.dependencies.LOCK.as_posix()}"))["kindlehf"]
    digest = ui_test.APPIMAGE_SHA256[core["version"]][platform.machine()]
    distribution = ui_test.checked_distribution(archive) if archive else None
    with patch.object(subprocess, "run", audit):
        ui_test.exercise(args, directory, core, source, digest, distribution)


FRAMES = {
    "text": ("title", "subtitle", "line", "block", "bar", "icon"),
    "buttons": ("first", "second", "dialog", "one", "two"),
    "input": ("heading", "save-text", "input", "field", "save", "keyboard", "q"),
    "typed": (),
}


def observe(folder, mode, size):
    from PIL import Image, ImageChops

    rows = [line.split("\t") for line in (folder / "native.tsv").read_text().splitlines()]
    require(rows and rows[0] == ["environment", mode, str(mode == "project").lower()], "Wrong installed hooks")
    boxes, events = {}, []
    for row in rows[1:]:
        if row[0] != "box":
            events.append(row)
            continue
        require(len(row) == 6 and row[1] not in boxes, "Invalid or duplicate rectangle")
        x, y, w, h = map(int, row[2:])
        require(min(x, y) >= 0 and min(w, h) > 0 and x + w <= size[0] and y + h <= size[1],
                f"{folder}: out-of-bounds {row}")
        boxes[row[1]] = [x, y, x + w, y + h]
    require(tuple(boxes) == sum(FRAMES.values(), ()), "Missing or unexpected native controls")

    def gesture(kind, name):
        x, y, right, bottom = boxes[name]
        action = [[kind, name, str((x + right) // 2), str((y + bottom) // 2)]]
        return action if name == "q" else action + [["seen", kind, name]]

    expected = [["lines", "2"], *gesture("tap", "icon"), *gesture("hold", "icon"),
                *gesture("tap", "one"), *gesture("hold", "two"), ["keyboard", "en", "Draft"],
                *gesture("tap", "q"), ["typed", "Draftq"], *gesture("tap", "save"), *gesture("hold", "save")]
    require(events == expected, f"{folder}: line count, keyboard or input callbacks changed")
    margins = {}
    for parent, children in (("bar", ("title", "subtitle", "icon")), ("dialog", ("one", "two")),
                             ("one", ("first",)), ("two", ("second",)), ("input", ("heading", "field", "save")),
                             ("save", ("save-text",)), ("keyboard", ("q",))):
        x, y, right, bottom = boxes[parent]
        for name in children:
            a, b, c, d = boxes[name]
            margins[name] = [a - x, b - y, right - c, bottom - d]
            require(min(margins[name]) >= 0, f"{folder}: {name} extends beyond {parent}")
    for above, below in (("title", "subtitle"), ("bar", "line"), ("line", "block"), ("heading", "field"),
                         ("field", "save"), ("input", "keyboard")):
        require(boxes[above][3] <= boxes[below][1], f"{folder}: {above} overlaps {below}")
    require(boxes["one"][2] <= boxes["two"][0], "Overlapping dialog actions")

    ink, frames, pixels = {}, {}, {}
    for frame, names in FRAMES.items():
        with Image.open(folder / (frame + ".png")) as image:
            require(image.format == "PNG" and image.size == size, f"Wrong screenshot size for {frame}")
            frames[frame] = image.convert("RGB")
        pixels[frame] = hashlib.sha256(frames[frame].tobytes()).hexdigest()
        for name in names:
            crop = frames[frame].crop(boxes[name]).convert("L")
            bounds = crop.point(lambda p: 255 if p < 195 else 0).getbbox()
            require(bounds and crop.getextrema()[1] > 220, f"{folder}: blank or solid control {name}")
            x, y, right, bottom = bounds
            ink[name] = [x, y, crop.width - right, crop.height - bottom]
    diff = ImageChops.difference(frames["input"], frames["typed"])
    changed = diff.crop(boxes["field"]).getbbox()
    require(changed and not diff.crop(boxes["keyboard"]).getbbox(), "Keyboard tap did not update the field cleanly")
    return {"boxes": boxes, "margins": margins, "ink_margins": ink, "events": events,
            "pixels_sha256": pixels, "field_change": list(changed)}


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
        observations = {}
        for mode in MODES:
            path = folder / mode
            metadata = json.loads((path / "profile.json").read_bytes())
            identity = {field: metadata[field] for field in ("core", "arch", "appimage_sha256")}
            expected = {"profile": profile, "width": width, "height": height, "dpi": dpi,
                        "appimage_sha256": ui_test.APPIMAGE_SHA256[identity["core"]][identity["arch"]],
                        "cycles": 1, "menu": "four-actions", "source": stamp["source"], "menu_design": mode,
                        "library": False, "legacy_russian_ui": False, "avoid_flashing_ui": False}
            require(all(metadata[k] == v for k, v in expected.items()) and environment in (None, identity)
                    and metadata.get("distribution_sha256") == (distribution if mode == "project" else None),
                    f"{path}: mixed renderers, profiles or sources")
            environment = identity
            log = (path / "run.log").read_text(errors="replace")
            require(log.splitlines().count("KINDLE_UI_TEST_OK") == 1 and "Patching failed:" not in log
                    and "stack traceback:" not in log, f"{path}: failed patch or incomplete test")
            observations[mode] = observe(path, mode, (width, height))
        require(observations["stock"] == observations["project"], f"{folder}: native widgets changed with overlay")
        runs[side] = {"source": stamp["source"], "distribution_sha256": distribution, "results": observations["stock"]}
    require(runs["base"]["results"] == runs["candidate"]["results"], "Native widgets changed across revisions")
    return {"oracle": ORACLE, "case": case, "profile": profile, "fixture_sha256": fixture,
            "environment": environment, "runs": runs}


def evidence_files(folder):
    files = [folder / "runner.json", folder / "stock/run.log"]
    for mode in MODES:
        files += [folder / mode / name for name in ("profile.json", "native.tsv", *(f + ".png" for f in FRAMES))]
    return files


def build_row(directory, profile, root, archives, case, write=False):
    data = measure(directory, profile, archives, case)
    comparison = directory / (case + ".json")
    if write:
        comparison.write_text(json.dumps(data, indent=2) + "\n")
    require(json.loads(comparison.read_bytes()) == data, "Stale native widget comparison")
    root = root.resolve(strict=True)
    env = data["environment"]

    def evidence(side):
        folder = directory / side
        run = data["runs"][side]
        info = {"status": "pass", "command_or_steps": f"tools/ui/check_native_primitives.py {case} {profile}",
                "log": describe(folder / "project/run.log", root),
                "observables": [describe(p, root) for p in evidence_files(folder)],
                "distribution_sha256": run["distribution_sha256"], "environment": f"Linux {env['arch']} SDL {profile}",
                "appimage_sha256": env["appimage_sha256"], "koreader_version": env["core"]}
        return info
    return {"contract": CONTRACT, "case": case, "profile": profile,
            "mode": "parity",
            "input": {"fixture_sha256": data["fixture_sha256"]}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root), "oracle_version": ORACLE,
            "normalization": [], "allowed_deltas": []}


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
                exercise(args.directory / side, args.profile, refs[side], archives[side], args.appimage)
        for case in cases(args.profile):
            row = build_row(args.directory, args.profile, args.evidence_root, archives, case, write=True)
            data = json.loads((args.directory / (case + ".json")).read_bytes())
            for side in SIDES:
                require(data["runs"][side]["source"] == refs[side], f"Wrong {side} revision")
            (args.directory / ("row-" + case + ".json")).write_text(json.dumps(row, indent=2) + "\n")
    except (OSError, KeyError, ValueError, TypeError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Native control evidence failed: {error}\n")


if __name__ == "__main__":
    main()
