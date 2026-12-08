#!/usr/bin/env python3
"""Replay an interrupted pan on a visible CRE book in both installed distributions."""

import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test
from ui.check_locale_library import require, SIDES
from ui.check_pencil_repair import describe

CONTRACT = "platform.scroll-reset"
CASE = "interrupted-pan"
ORACLE = "scroll-reset-sdl-v1"
SCENARIO = ui_test.ASSETS / "scroll-reset.lua"
FIXTURES = ("tools/ui_test.py", "tools/ui/koassistant-four-actions.lua",
            "tools/ui/scroll-reset.lua", "tools/ui/check_scroll_reset.py")


def fixture_digest():
    return hashlib.sha256(b"".join(hashlib.sha256((ui_test.build.ROOT / name).read_bytes()).digest()
                                   for name in FIXTURES)).hexdigest()


def exercise(directory, profile, source, archive, appimage):
    launch = subprocess.run
    fixture = fixture_digest()

    def audit(command, *args, **kwargs):
        if isinstance(command, list) and command[0] == "./reader.lua":
            home = Path(kwargs["env"]["KO_HOME"])
            (home / "patches/299-ui-test.lua").write_bytes(SCENARIO.read_bytes())
            book = Path(command[1])
            book.write_bytes(book.read_bytes() * 20)
            settings = home / "settings.reader.lua"
            settings.write_text(settings.read_text().replace(
                "return {", 'return { scroll_method = "classic", scroll_activation_delay = 80, inertial_scroll = false, ', 1))
        return launch(command, *args, **kwargs)

    argv = ["ui_test.py", "--ref", source, "--distribution-zip", str(archive), "--appimage", str(appimage),
            "--profile", profile, "--cycles", "1", "--output", str(directory)]
    with patch.object(subprocess, "run", audit), patch.object(sys, "argv", argv):
        ui_test.main()
    require(fixture_digest() == fixture, "Scroll fixture changed during the run")
    (directory / "fixture.sha256").write_text(fixture + "\n")


STEPS = (("highlight", 0, None), ("interrupted", 72, "fast"), ("reset", 0, "partial"),
         ("next", 48, "fast"), ("released", 0, "partial"), ("closing", 96, "fast"))


def observe(folder, width, height):
    from PIL import Image
    rows = (folder / "scroll.tsv").read_text().splitlines()
    require(len(rows) == 2 * len(STEPS), "Incomplete scroll trace")
    events = iter(rows)
    previous = None
    frames = {}
    for stage, delta, mode in STEPS:
        if mode:
            require(next(events) == f"{stage}\trefresh\t{mode}\t0\t0\t{width}\t{height}",
                    f"{stage}: wrong refresh or region")
        name, kind, pos, scrolling, active, pointer = next(events).split("\t")
        require((name, kind) == (stage, "frame") and pointer.startswith("/FictionBook/")
                and scrolling == active == str(bool(delta)).lower(), f"{stage}: wrong pan state")
        with Image.open(folder / (stage + ".png")) as raw:
            require(raw.size == (width, height) and raw.format == "PNG" and raw.mode == "L", "Wrong SDL frame")
            frame = raw.copy()
        frames[stage] = hashlib.sha256(frame.tobytes()).hexdigest()
        if previous is not None:
            require(int(pos) == last_pos + delta, f"{stage}: stale gesture distance")
            if delta:
                # The document moves, but the footer stays fixed. Compare the central half of the page.
                band = (0, height // 4, width, height * 3 // 4)
                shifted = (0, band[1] + delta, width, band[3] + delta)
                require(frame.crop(band) == previous.crop(shifted) and frame.crop(band) != previous.crop(band),
                        f"{stage}: visible text did not move by {delta} pixels")
            else:
                require(frame == previous and pointer == last_pointer, f"{stage}: page jumped at reset or release")
        previous, last_pos, last_pointer = frame, int(pos), pointer
    require(next(events) == "closed\tsaved\t" + last_pointer, "Dropped final reading location on close")
    return {"trace": rows, "pixels_sha256": frames}


def measure(directory, profile, archives, case):
    require(case == CASE, "Unknown scroll case")
    width, height, dpi = ui_test.PROFILES[profile]
    fixture = fixture_digest()
    runs, environment = {}, None
    for side in SIDES:
        folder = directory / side
        metadata = json.loads((folder / "profile.json").read_bytes())
        identity = {field: metadata[field] for field in ("core", "arch", "appimage_sha256")}
        distribution = ui_test.checked_distribution(archives[side])
        expected = {"profile": profile, "width": width, "height": height, "dpi": dpi,
                    "appimage_sha256": ui_test.APPIMAGE_SHA256[identity["core"]][identity["arch"]],
                    "cycles": 1, "menu": "four-actions", "distribution_sha256": distribution,
                    "library": False, "legacy_russian_ui": False, "avoid_flashing_ui": False}
        require(all(metadata[k] == v for k, v in expected.items()) and environment in (None, identity)
                and (folder / "fixture.sha256").read_text().strip() == fixture, "Mixed scroll fixtures or ZIPs")
        environment = identity
        log = (folder / "run.log").read_text(errors="replace")
        require(log.splitlines().count("KINDLE_UI_TEST_OK") == 1 and "Patching failed:" not in log
                and "stack traceback:" not in log and "Inhibiting user input" in log
                and "Restoring user input handling" in log, "Incomplete reset")
        runs[side] = {"source": metadata["source"], "distribution_sha256": distribution,
                      "results": observe(folder, width, height)}
    require(runs["base"]["results"] == runs["candidate"]["results"], "Scroll position, refresh or pixels changed")
    return {"oracle": ORACLE, "case": case, "profile": profile, "fixture_sha256": fixture,
            "environment": environment, "runs": runs}


def evidence_files(folder):
    return [folder / "profile.json", folder / "fixture.sha256", folder / "scroll.tsv",
            *(folder / (name + ".png") for name, _, _ in STEPS)]


def build_row(directory, profile, root, archives, case, write=False):
    data = measure(directory, profile, archives, case)
    comparison = directory / (case + ".json")
    if write:
        comparison.write_text(json.dumps(data, indent=2) + "\n")
    require(json.loads(comparison.read_bytes()) == data, "Stale scroll comparison")
    root = root.resolve(strict=True)
    env = data["environment"]

    def evidence(side):
        folder = directory / side
        run = data["runs"][side]
        info = {"status": "pass", "command_or_steps": f"tools/ui/check_scroll_reset.py {case} {profile}",
                "log": describe(folder / "run.log", root),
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
        case = CASE
        row = build_row(args.directory, args.profile, args.evidence_root, archives, case, write=True)
        data = json.loads((args.directory / (case + ".json")).read_bytes())
        for side in SIDES:
            require(data["runs"][side]["source"] == refs[side], f"Wrong {side} revision")
        (args.directory / ("row-" + case + ".json")).write_text(json.dumps(row, indent=2) + "\n")
    except (OSError, KeyError, ValueError, TypeError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Scroll evidence failed: {error}\n")


if __name__ == "__main__":
    main()
