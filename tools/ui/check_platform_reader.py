#!/usr/bin/env python3
"""Replay platform.reader with the ZIP's Kindle adapter, and Linux SDL for live screens."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
from unittest.mock import patch
from zipfile import ZipFile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test
from ui import check_locale_library as locale
from ui.check_locale_library import require, SIDES
from ui.check_pencil_repair import describe

CONTRACT = "platform.reader"
INPUT, LOCKED, WAVE = CASES = ("input-and-wake", "locked-and-library", "waveform-contract")
ORACLE = "platform-reader-mtk-sdl-v2"
FLASHING_STREAM_BASE = "8d22a5eab309f27c028b3b543b36137b335de08f"
FIXTURES = (*locale.FIXTURES, "tools/test-scroll-reset.lua", "tools/test-locked-pdf-release.lua",
            "tools/ui/assistant-stream.lua", "tools/ui/platform-reader.lua", "tools/ui/platform-framebuffer.lua",
            "tools/ui/check_platform_reader.py")
ROOT = ui_test.build.ROOT
HOST = ("ui/event", "ui/geometry", "ui/hook_container", "ui/uimanager", "ui/screensaver",
        "device/input", "device/kindle/device", "apps/reader/modules/readerrolling",
        "apps/reader/modules/readerpaging", "apps/reader/readerui", "document/document",
        "document/pdfdocument", "ui/widget/inputdialog")
PATCHES = ("28-reset-scroll-on-input-reset", "29-refresh-after-kindle-screensaver", "291-locked-pdf-lifecycle")
STREAM_REGIONS = {
    "compact": ((13, 159, 574, 481), (27, 221, 546, 339)),
    "paperwhite12": ((28, 336, 1216, 1024), (58, 470, 1156, 732)),
    "paperwhite12-landscape": ((38, 251, 1619, 770), (68, 385, 1559, 478)),
}
MTK_PROFILES = ("paperwhite12", "paperwhite12-landscape")


def cases(profile):
    if profile == "host":
        return INPUT, WAVE
    return (LOCKED,) if profile == "compact" else (LOCKED, WAVE)


def fixture_digest():
    value = hashlib.sha256()
    for path in FIXTURES:
        value.update(hashlib.sha256((ROOT / path).read_bytes()).digest())
    return value.hexdigest()


def host(archive, locked, stream=None, landscape=False):
    """Run the same pinned fixture code on the methods in each ZIP. Only fixed paths are extracted."""
    with tempfile.TemporaryDirectory() as work, ZipFile(archive) as distribution:
        core = Path(work) / "runtime/kindlehf-v2025.10/koreader"
        def extract(name, path):
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(distribution.read("koreader/" + name + ".lua"))
        for name in HOST:
            extract("frontend/" + name, core / ("frontend/" + name + ".lua"))
        for name in PATCHES:
            extract("patches/" + name, Path(work) / "addons/patches" / (name + ".lua"))
        for name in ("blitbuffer", "framebuffer_mxcfb", "mxcfb_kindle_h"):
            extract("ffi/" + name, core / ("ffi/" + name + ".lua"))
        def run(script, folder, *arguments):
            return subprocess.check_output(["luajit", str(ROOT / "tools" / script), *map(str, arguments)],
                                           cwd=folder, timeout=30, text=True)
        if stream is not None:
            return {"stream-ioctl.tsv": run("ui/platform-framebuffer.lua", core, stream.resolve(), int(landscape))}
        if locked:
            return {"failed-open.log": run("test-locked-pdf-release.lua", work, "--trace")}
        trace = run("test-scroll-reset.lua", work, "--trace")
        log = Path(work) / "input.log"
        log.write_text(trace)
        return {"input.log": trace, "ioctl.tsv": run("ui/platform-framebuffer.lua", core, log)}


def checked_variants(directory, profile, root, archives):
    """Rebuild the producer's evidence, including its original frame and settings hashes."""
    row = locale.build_row(directory, profile, root, archives, locale.LIBRARY)
    require(row == json.loads((directory / f"row-{locale.LIBRARY}.json").read_bytes()),
            "Stale locale library evidence")
    root = root.resolve(strict=True)
    directory = directory.resolve(strict=True)
    variants = {}
    for side in SIDES:
        files = {root / item["path"]: item["sha256"] for item in row[side]["observables"]}
        variants[side] = {mode: {path: digest for path, digest in files.items()
                                 if path.parent == directory / side / mode} for mode in locale.VARIANTS}
    return variants


def copy_variants(directory, files):
    # SimpleUI itself is always live here: only this run installs the custom cover.
    live = json.loads((directory / "library/profile.json").read_bytes())
    for mode, layout in locale.VARIANTS.items():
        target = directory / mode
        target.mkdir()
        for path, digest in files[mode].items():
            data = path.read_bytes()
            require(hashlib.sha256(data).hexdigest() == digest, f"Changed library artifact: {path}")
            (target / path.name).write_bytes(data)
        require(json.loads((target / "profile.json").read_bytes()) == dict(live, library_layout=layout),
                f"{mode}: library input differs from live platform run")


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


def mtk_commands(requests):
    """Expected waveform, marker order and waits, independent of the extracted adapter."""
    modes = {"Fast": (1, 0, 2), "Partial": (4, 1, 0), "Full": (2, 1, 0), "UI": (257, 0, 0), "FlashUI": (257, 1, 0)}
    expected = []
    pending = False
    for marker, (mode, rect) in enumerate(requests, 1):
        wave, update, flags = modes[mode]
        if pending and mode in ("Full", "FlashUI", "UI"):
            expected.append(f"submit\t{marker-1}")
        if pending and mode in ("Full", "Partial", "FlashUI"):
            expected.append(f"complete\t{marker-1}")
        expected.append("\t".join(map(str, ("send", marker, wave, update, *rect, flags))))
        pending = not update
        if update:
            expected.append(f"complete\t{marker}")
    return expected


def verify_host(directory, archive, case):
    actual = host(archive, case == LOCKED)
    for name, result in actual.items():
        require((directory / name).read_text() == result, f"Replay mismatch for {directory / name}")
    if case == LOCKED:
        failures = actual["failed-open.log"].splitlines()
        require(failures == ["failed-open\tsole\t0\t1", "failed-open\tshared\t1\t0",
                             "Locked PDF release and cover extraction verified"], "Wrong PDF release counts")
        return {"failed_open": failures}
    lines = actual["input.log"].splitlines()
    positions = [f"position\t{avoid}\t{kind}\t180\t{pointer}\tfalse"
                 for avoid in ("false", "true") for kind, pointer in (("rolling", "position-180"), ("paging", "nil"))]
    require([line for line in lines if line.startswith("position\t")] == positions, "Reading position or inertia changed")
    result = {"events": lines}
    if case == WAVE:
        # Derive the expected MTK ioctl sequence independently from each measured frontend request.
        full = (0, 0, 1272, 1696)
        requests = [(line.split("\t")[-1], full) for line in lines
                    if line.startswith("refresh\t") and not line.endswith("\tnil")]
        require(len(requests) == 116, "Missing refresh requests")
        for clipped, rotated in (((0, 24, 104, 80), (300, 41, 98, 121)), ((1168, 0, 80, 104), (1110, 300, 121, 98))):
            requests.extend([("UI", clipped), ("Partial", rotated), ("Full", full)])
        expected = mtk_commands(requests)
        require(actual["ioctl.tsv"].splitlines() == expected, "MTK waveform, marker order, region or rotation changed")
        result["ioctl"] = expected
    return result


def settings(path, mode):
    """Read the fixed subset of KOReader's serialized settings, never execute uploaded Lua."""
    raw = path.read_text()
    def scalar(key, value):
        found = re.findall(r'^    \["' + key + r'"\] = (.*),$', raw, re.M)
        require(found == ([] if value is None else [value]), f"{path}: unexpected {key} {found}")
    language = mode == "ru-array"
    scalar("kindle_english_ui_migrated", "true")
    scalar("language", '"de"' if language else '"C"')
    scalar("keyboard_layout", '"ru"' if language else '"en"')
    scalar("kindle_content_locale", '"ru"' if language else None)
    if language:
        require('    ["keyboard_layouts"] = {\n        [1] = "en",\n        [2] = "ru",\n    },' in raw,
                f"{path}: keyboard list changed")
    scalar("kindle_library_legacy_projecttitle_migrated", "true" if mode == "library-legacy" else None)
    scalar("kindle_library_stock_coverbrowser_disabled", None)
    plugins = re.findall(r'^    \["plugins_disabled"\] = \{\n(.*?)^    \},$', raw, re.M | re.S)
    require(len(plugins) == 1, f"{path}: missing plugin flags")
    disabled = mode in ("library-legacy", "library/legacy-standard") or path.stem == "choose-standard"
    expected = '        ["qrclipboard"] = true,\n' + ('        ["simpleui"] = true,\n' if disabled else "")
    if mode == "library/legacy-standard":
        expected = '        ["projecttitle"] = true,\n' + expected
    require(plugins[0] == expected, f"{path}: wrong persisted plugins {plugins}")
    return {"language": "de" if language else "C", "keyboard": "ru" if language else "en",
            "legacy_migrated": mode == "library-legacy", "simpleui_disabled": disabled}


def screenshot(path, width, height):
    data = path.read_bytes()
    require(len(data) > 1024 and data.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR")
            and struct.unpack(">II", data[16:24]) == (width, height)
            and data.endswith(b"\x00\x00\x00\x00IEND\xaeB\x60\x82"), f"{path}: wrong frame")
    return hashlib.sha256(data).hexdigest()


def completed(folder):
    log = (folder / "run.log").read_text(errors="replace")
    require(log.splitlines().count("KINDLE_UI_TEST_OK") == 1 and "Patching failed:" not in log
            and "stack traceback:" not in log, f"{folder}: failed patch or incomplete test")


def library(folder, mode, width, height):
    if mode == "ru-array":
        completed(folder)
        rows = (folder / "state.tsv").read_text().splitlines()
        expected = [line.replace("\tC\t", "\tde\t").replace("\tClose\t", "\tSchließen\t")
                    for line in locale.expected_locale(mode, False)]
        require(rows == expected, f"{folder}: language preference did not survive restart")
        result = {"trace": rows, "frames": {"highlight": screenshot(folder / "highlight.png", width, height)}}
    else:
        result = locale.inspect(folder, mode.removesuffix("/initial"), mode.endswith("/initial"), width, height)
    if mode == "library":
        cover = screenshot(folder / "custom-cover.png", width, height)
        require(cover == result["frames"]["highlight"]
                and (folder / "run.log").read_text().splitlines().count("KINDLE_CUSTOM_COVER_OK") == 1,
                f"{folder}: locked document lost its custom cover or exposed the original")
        result["frames"]["custom-cover"] = cover
    names = locale.SWITCH_STAGES if mode == "library/restart" else ("saved",)
    result["settings"] = {name: settings(folder / (name + ".lua"), mode.removesuffix("/initial")) for name in names}
    return result


def stream(folder, width, height):
    completed(folder)
    names = ("before-stream", "after-stream", "returned")
    position = (folder / "reader.tsv").read_text().splitlines()
    require(position == [f"{name}\t1\t/FictionBook/body/pre[1]/text().0\t{width}\t{height}" for name in names],
            "Reading position or orientation changed")
    frames = {name: screenshot(folder / (name + ".png"), width, height)
              for name in (*names, "first-gesture", "stream-manual-latest", "stream-manual-scrolled",
                           "stream-threshold", "stream-avoid")}
    frames["stream-actions-rotated"] = screenshot(folder / "stream-actions-rotated.png", height, width)
    require(len({frames[name] for name in names}) == 1 and frames["first-gesture"] != frames["returned"]
            and frames["stream-manual-latest"] != frames["stream-manual-scrolled"], "Stream left stale pixels or blocked input")
    return {"frames": frames, "positions": position, "settings": {"saved": settings(folder / "saved.lua", "stream")}}


def verify_swipes(folder, profile, archive, legacy):
    # With the default limit of 6, 4 is the last count before promotion. 8d22a5e
    # consumes the reader's counter and flashes on swipe 3. New streams leave it alone.
    cycles = [(0, 1), (1, 2), (4, 5), (5, 0)] if legacy else [(0, 0), (0, 0), (4, 4), (4, 4)]
    cycles.extend([(4, 4), (4, 4)])
    counts = ["swipe\tavoid_flashing_ui\tlimit\tbefore\tafter"]
    counts.extend(f"{i}\t{str(i > 4).lower()}\t6\t{before}\t{after}" for i, (before, after) in enumerate(cycles, 1))
    require((folder / "stream-manual-cycle.tsv").read_text().splitlines() == counts,
            f"{folder}: wrong avoidance setting, starting count or counter after manual scroll")
    trace = folder / "stream-manual-refresh.tsv"
    regions = STREAM_REGIONS[profile] * 3
    modes = ("Partial", "Partial", "FlashUI" if legacy else "Partial", "Partial", "UI", "UI")
    updates = ["swipe\tmode\tx\ty\tw\th"]
    for index, (mode, (x, y, w, h)) in enumerate(zip(modes, regions, strict=True), 1):
        updates.append(f"{index}\t{mode.lower()}\t{x}\t{y}\t{w}\t{h}")
    require(trace.read_text().splitlines() == updates, f"{trace}: wrong swipe order, mode or region")
    observed = {"cycle": counts, "refresh": updates}
    # Compact is an SDL viewport. Only Paperwhite profiles model a Kindle MTK panel.
    if profile in MTK_PROFILES:
        landscape = profile.endswith("-landscape")
        if landscape:
            height = ui_test.PROFILES[profile][1]
            regions = tuple((height - y - h, x, h, w) for x, y, w, h in regions)
        commands = mtk_commands(zip(modes, regions, strict=True))
        replay = host(archive, False, trace, landscape)["stream-ioctl.tsv"]
        require((folder / "stream-ioctl.tsv").read_text() == replay and replay.splitlines() == commands,
                "Stream update disagrees with the extracted MTK adapter")
        observed["ioctl"] = commands
    return observed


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
