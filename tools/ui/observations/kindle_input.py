"""Kindle input observations for KindleHF regression tests."""

import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
from zipfile import ZipFile

import ui_test
from ui import check_locale_library as locale
from ui.check_locale_library import require, SIDES


INPUT, LOCKED, WAVE = CASES = ("input-and-wake", "locked-and-library", "waveform-contract")
ROOT = ui_test.build.ROOT
HOST = ("ui/event", "ui/geometry", "ui/hook_container", "ui/uimanager", "ui/screensaver",
        "device/input", "device/kindle/device", "apps/reader/modules/readerrolling",
        "apps/reader/modules/readerpaging", "apps/reader/readerui", "document/document",
        "document/pdfdocument", "ui/widget/inputdialog")


PATCHES = ("28-reset-scroll-on-input-reset", "29-refresh-after-kindle-screensaver", "291-locked-pdf-lifecycle")
MTK_PROFILES = ("paperwhite12", "paperwhite12-landscape")


def cases(profile):
    if profile == "host":
        return INPUT, WAVE
    return (LOCKED,) if profile == "compact" else (LOCKED, WAVE)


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
