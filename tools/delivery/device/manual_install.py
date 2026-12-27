"""Check the real menu and launcher from a manual copy on an isolated volume."""

from contextlib import redirect_stdout
import io
import json
from pathlib import Path, PurePosixPath
import shutil
import subprocess
from tempfile import TemporaryDirectory

import compare_install
from dependencies import ROOT, sha256
from .update_data import MENU, SCRIPT
from .update_fixture import Fixture


LAYOUT_TEST = ROOT / "tools/test-action-layout-compat.lua"
GRID = "koreader/plugins/koassistant.koplugin/koassistant_ui/action_grid.lua"
MODULES = tuple(PurePosixPath("koreader/patches/kindlehf/ui") / name for name in (
    "action-labels.lua", "action-rows.lua", "action-placement.lua",
))
KUAL_SOURCE = ROOT / "addons/kual/koreader-ext.sh"


def check_copy(volume, expected, issue=None):
    output = io.StringIO()
    with redirect_stdout(output):
        differs = compare_install.compare(volume.resolve(), expected)
    if differs != bool(issue) or (issue and issue not in output.getvalue().splitlines()):
        raise ValueError(f"Expected {issue or 'matching installed files'}, got {output.getvalue()}")


def run_layout(volume, missing=None):
    result = subprocess.run(["luajit", LAYOUT_TEST, volume / "koreader"], cwd=volume,
                            capture_output=True, text=True, timeout=30)
    if missing:
        if not result.returncode or f"cannot open {volume / missing}:" not in result.stderr:
            raise ValueError(f"The menu must fail loading {missing}: {result.stderr}")
        return
    rows = result.stdout.splitlines()
    if result.returncode or len(rows) != 140 or rows[-1] != "PASSED\t7\t120\t6\t6":
        raise ValueError(f"Installed menu layout checks incomplete: {result.stderr}")
    return rows[-1]


def run_kual(volume, work, *, assembled):
    menu = json.loads((volume / MENU).read_text(encoding="utf-8"))
    start = menu["items"][0]["items"][0]
    if start["action"] != "./bin/koreader-ext.sh" or start["params"] != "start_koreader --kual":
        raise ValueError("Unexpected KUAL start command")
    # Substitute a recording reader and private storage. Never run Kindle binaries.
    fixture = Fixture(work, payload={SCRIPT: (volume / SCRIPT).read_bytes()})
    code, message = fixture.run("", *start["params"].split())
    fixture.clean()
    args = work / "args"
    if not assembled:
        if not code or "status.sh" not in message or args.exists():
            raise ValueError(f"Expected the standalone source to fail before launch: {message}")
        return "missing status.sh"
    if code or args.read_bytes() != b"--kual\n":
        raise ValueError(f"KUAL failed to launch the installed reader: {message}")
    return start["params"]


def partial_copies(volume, work, expected):
    # All omissions and substitutions happen in a disposable copy.
    partial = work / "incomplete"
    patches = "koreader/patches"
    shutil.copytree(volume / patches, partial / patches)
    for name in (MENU, GRID):
        target = partial / name
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(volume / name, target)
    failures = []
    for module in MODULES:
        if module not in expected:
            raise ValueError(f"Release lacks menu dependency {module}")
        omitted = (partial / module).rename(work / module.name)
        check_copy(partial, {module: expected[module]}, f"MISSING   {module}")
        run_layout(partial, missing=module)
        omitted.rename(partial / module)
        failures.append(str(module))
    run_layout(partial)

    script = PurePosixPath(SCRIPT)
    (partial / script).parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(KUAL_SOURCE, partial / script)
    check_copy(partial, {script: expected[script]}, f"CHANGED   {script}")
    failure = run_kual(partial, work / "source", assembled=False)
    return {"missing_modules": failures, "source_launcher": failure, "source_sha256": sha256(KUAL_SOURCE)}


def verify_runbook(volume, archive, *, check_partial=False):
    expected = {name: digest for name, digest in compare_install.read_references([archive]).items()
                if name.as_posix().startswith(("koreader/", "extensions/koreader/"))}
    check_copy(volume, expected)
    with TemporaryDirectory(prefix="kindlehf-manual-probes-") as directory:
        work = Path(directory)
        observations = {"layout": run_layout(volume), "layout_test_sha256": sha256(LAYOUT_TEST),
                        "launch": run_kual(volume, work / "packaged", assembled=True)}
        if check_partial:
            observations["rejected"] = partial_copies(volume, work, expected)
    return observations
