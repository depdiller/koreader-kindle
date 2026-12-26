#!/usr/bin/env python3
"""Exercise runtime.data-overrides in the same Linux application as the packaged UI."""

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
OPERATIONS = ("copy", "move", "write", "rename", "stock", "delete")
ORACLE = "data-overrides-posix-sdl-v1"
ROOT = ui_test.build.ROOT
FIXTURES = ("tools/ui_test.py", "tools/test-ffi-subprocess.lua", "tools/ui/koassistant-four-actions.lua",
            "tools/ui/locked.pdf", "tools/ui/data-overrides.lua", "tools/ui/data-host.lua",
            "tools/ui/data-library.lua", "tools/ui/check_data_overrides.py")


def cases(profile):
    return (PROCESS, SIDECAR) if profile == "host" else (COVER, CLOCK)


def fixture_digest():
    value = hashlib.sha256()
    for path in FIXTURES:
        value.update(hashlib.sha256((ROOT / path).read_bytes()).digest())
    return value.hexdigest()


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


def trace(folder, name):
    return [line.split("\t") for line in (folder / (name + ".tsv")).read_text().splitlines()]


def process(folder, log):
    rows = trace(folder, "process")
    expected = [("success", 0, "success-reply"), ("failure", 37 << 8, ""),
                ("cancel", 9, ""), ("repeat", 0, "repeat-reply")]
    require(len(rows) == len(expected) and log.count("Subprocess, file-copy descriptor and metadata write checks passed") == 1,
            "Incomplete process checks")
    for row, (mode, status, body) in zip(rows, expected):
        require(len(row) == 11 and row[:6] == [mode, str(status), str(mode == "cancel").lower(), body, "true", "true"],
                f"{mode}: wrong waitpid result, payload or reap")
        before, after, children, pending, final = row[6:]
        require(before == after and re.fullmatch(r"0,1,2(?:,\d+)+", before) and not children
                and pending.isdigit() and pending == final, f"{mode}: leaked descriptors, children or callbacks")
    return {"runs": [row[:6] for row in rows]}


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def sidecars(folder, log, baseline):
    require(log.count("DocSettings: Could not copy custom sidecar") == 2 and log.count("injected short write") == 1
            and log.count("injected rename") == 1, "Missing or unexpected sidecar error")
    require(log.count("DELETE_FAILURE") == int(baseline) and log.count("table index is nil") == int(baseline),
            "Wrong deletion outcome")
    book = (folder / "copy/before-from/book.txt").read_bytes()
    require(digest(book) == "1123e0038e503780792beaaf40ac6105c76ae88e9e456a5da19e93c5cfd3e9fb", "Unexpected book")
    covers = {key: (folder / name).read_bytes() for key, name in (("first", "highlight.png"), ("second", "other.png"))}
    require(covers["first"] != covers["second"], "Identical cover seeds")
    expected, states = [], {}
    for mode in OPERATIONS:
        work = folder / mode
        failed = mode in ("write", "rename")
        copy = mode in ("stock", "copy")
        purged = mode in ("move", "delete") or (baseline and mode == "copy")
        for stage in ("before", "after"):
            if stage == "after":
                expected.append([mode, "faults", str(int(failed)), str(not (baseline and mode == "delete")).lower()])
            for label in ("from", "to"):
                path = work / (stage + "-" + label)
                source = label == "from"
                original = stage == "before" or mode == "delete"
                has_book = not source or stage == "before" or copy
                has_settings = not (stage == "after" and source and purged)
                has_index = source if original or copy and not purged else not source
                has_notebook = has_index and mode != "delete"
                files = {"local.user": label.encode()}
                value = "second" if original and not source else "first"
                if has_book:
                    files["book.txt"] = book if value == "first" else b"previous"
                if has_notebook:
                    files["koassistant_notebook.md"] = b"# First notebook\n"
                fields = ["false"] * 4
                if has_settings:
                    size = "30" if value == "first" else "20"
                    annotation = value + "-annotation"
                    fields = ["true", size, annotation, "true"]
                    files["custom_metadata.lua"] = ('return {title="' + value + '"}\n').encode()
                    cover = "second" if failed and not source else value
                    files["cover.png"] = covers[cover]
                    metadata = (path / "metadata.txt.lua").read_text()
                    header = metadata.splitlines()[0]
                    suffix = f"/{mode}/{label}.sdr/metadata.txt.lua"
                    require(header.startswith("-- /") and header.endswith(suffix), f"{path}: wrong sidecar header")
                    prefix = header[3:-len(suffix)]
                    files["metadata.txt.lua"] = (
                        header + '\nreturn {\n    ["annotations"] = {\n        [1] = {\n'
                        + '            ["text"] = "' + annotation + '",\n        },\n    },\n'
                        + '    ["doc_path"] = "' + prefix + f'/{mode}/{label}.txt",\n'
                        + '    ["font_size"] = ' + size + ',\n}\n').encode()
                expected.append([mode, stage, label, *fields, str(has_index).lower()])
                require({p.name: p.read_bytes() for p in path.iterdir()} == files, f"{path}: wrong disk snapshot")
                if stage == "after":
                    actual = {p.name: p.read_bytes() for p in (work / (label + ".sdr")).iterdir()}
                    if (work / (label + ".txt")).exists():
                        actual["book.txt"] = (work / (label + ".txt")).read_bytes()
                    require(actual == files, f"{path}: staged file, missing data or snapshot mismatch")
                states[f"{mode}/{stage}/{label}"] = sorted(files)
    require(expected == trace(folder, "sidecar"), "Unexpected settings, annotations or index ownership")
    return {"files": states, "settings": expected, "cover_seeds": {key: digest(data) for key, data in covers.items()}}


def pixels(folder, name, size):
    from PIL import Image
    with Image.open(folder / (name + ".png")) as image:
        require(image.size == size and image.mode == "L" and image.format == "PNG",
                f"{folder}/{name}: wrong viewport or bitmap format")
        return image.copy()


def box(fields, size):
    x, y, w, h = map(int, fields)
    require(min(x, y) >= 0 and min(w, h) > 0 and x + w <= size[0] and y + h <= size[1],
            f"Out-of-bounds rectangle {fields}")
    return x, y, x + w, y + h


def covers(folder, size, baseline):
    rows = trace(folder, "cover")
    original, old = (pixels(folder, name, size).tobytes() for name in ("highlight", "dialog"))
    require(len(rows) == 3 and original != old, "Insufficient cover observations")
    expected = (["failure", "false", "true", "true", "flush"],
                ["retry", "false", "false", "false", "flush,invalidate,changed"],
                ["same", "true", "true", "false", "flush,invalidate,changed"])
    loaded = {}
    for row, prefix in zip(rows, expected):
        stage = prefix[0]
        require(len(row) == 10 and row[:5] == prefix and row[-1] == "1759844279", f"{stage}: wrong flush or notifications")
        box(row[5:9], size)

        def frame(name):
            return pixels(folder, stage + "-" + name, size).tobytes()

        require(frame("input") == original and frame("disk") == (old if stage == "failure" else original),
                f"{stage}: saved image corrupted")
        if stage != "retry":
            require(frame("retained") == original, f"{stage}: source not retained")
        else:
            require(not (folder / "retry-retained.png").exists(), "Successful screenshot was not consumed")
        loaded[stage] = digest(frame("loaded"))
        require(loaded[stage] == digest(old if baseline or stage == "failure" else original),
                f"{stage}: wrong custom cover returned by BookInfo")
    require(rows[0][5:] == rows[1][5:], "Retry moved the chooser")
    cropped = (size[0], size[1] // 2)
    replacement = pixels(folder, "resize-input", cropped).tobytes()
    require(replacement == original[:len(replacement)] and pixels(folder, "resize-disk", cropped).tobytes() == replacement,
            "Wrong resized file installed")
    resized = pixels(folder, "resize-loaded", size if baseline else cropped)
    require(resized.tobytes() == (old if baseline else replacement), "Stale dimensions or tile after resizing")
    loaded["resize"] = digest(resized.tobytes())
    views = trace(folder, "cover-view")
    require(len(views) == 2, "Missing BookInfo reopen")
    visible, cover_rows = {}, {}
    # Fullscreen ImageViewer centers the half-height replacement on white.
    margin = b"\xff" * (size[0] * (size[1] // 4))
    expected_frames = {"retry": original, "resize": margin + replacement + margin}
    for row, stage in zip(views, ("retry", "resize")):
        require(len(row) == 7 and row[0] == stage, "Wrong cover viewer sequence")
        x, y, right, bottom = box(row[1:5], size)
        require(tuple(map(int, row[5:])) == ((x + right) // 2, (y + bottom) // 2), "Tap missed cover row")
        entry = pixels(folder, stage + "-bookinfo", size).crop((x, y, right, bottom))
        require(entry.getextrema() == (0, 255), "Blank cover row")
        cover_rows[stage] = digest(entry.tobytes())
        frame = pixels(folder, stage + "-visible", size).tobytes()
        require(frame == (old if baseline else expected_frames[stage]), f"{stage}: wrong visible cover after opening BookInfo")
        visible[stage] = digest(frame)
    return {"events": rows, "old": digest(old), "input": digest(original), "loaded": loaded,
            "views": views, "cover_rows": cover_rows, "visible": visible}


def clock(folder, size):
    from PIL import ImageChops
    rows = trace(folder, "clock")
    require(len(rows) == 7 and rows[-1] == ["closed", "true", "true"], "Missing clock frame or stale timer")
    before, after, closed, stale = [pixels(folder, name, size) for name in ("before", "after", "closed", "stale")]
    require(closed.tobytes() == stale.tobytes() and closed.tobytes() != after.tobytes(), "Stale timer repainted")
    diff = ImageChops.difference(before, after)
    dirty = []
    for i, role in enumerate(("top", "module")):
        old, new = rows[i], rows[i+4]
        require(old[:3] == ["before", role, "13:37"] and new[:3] == ["after", role, "13:38"], "Incorrect digits")
        a, b = box(old[3:], size), box(new[3:], size)
        area = (min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3]))
        require(area[3] - area[1] < size[1] // 3 and diff.crop(area).getbbox(), f"{role}: empty or non-local change")
        dirty.append(area)
        diff.paste(0, area)
    require(not diff.getbbox() and all(row[:2] == ["minute", "ui"] for row in rows[2:4])
            and sorted(box(row[2:], size) for row in rows[2:4]) == sorted(dirty), "Invalid clock refresh bounds")
    return {"trace": rows, "before": digest(before.tobytes()), "after": digest(after.tobytes())}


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
