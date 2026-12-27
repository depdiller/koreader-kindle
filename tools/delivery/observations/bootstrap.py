"""Replay the Vocabulary bootstrap and bind its output to the packaged modules."""

import json
from pathlib import Path
import platform
import subprocess
import tempfile
from zipfile import ZipFile

from delivery.proof.fixtures import fixture_sha256
import dependencies
from ui.check_pencil_repair import describe
from ui_test import checked_distribution

from delivery.archive.vocabulary import vocabulary_files


ORACLE = "archive-package-v1"
BOOTSTRAP = "failed-bootstrap"
BOOTSTRAP_FIXTURE = ("tools/test-module-bootstrap.lua", "tools/delivery/archive/vocabulary.py",
                     "tools/delivery/observations/bootstrap.py")
BOOTSTRAP_OUTPUT = (
    b"Packaged Vocabulary rejects a missing or failing module before activating hooks\n"
    b"Packaged Vocabulary installs its own hook once per class without replacing UIManager.show\n"
)
ROOT = dependencies.ROOT


def bootstrap_files(root):
    stage = root / "checked-package"
    return stage / "package-evidence/failed-bootstrap.log", stage / "kindle.zip"


def replay_bootstrap(path):
    required = ("koreader/frontend/userpatch.lua", "koreader/frontend/sort.lua",
                "koreader/patches/2-quote-style.lua", "koreader/patches/27-vocab-anki.lua",
                "koreader/patches/kindlehf/ui/action-strip.lua")
    with tempfile.TemporaryDirectory(prefix="kindlehf-verified-bootstrap-") as directory, ZipFile(path) as archive:
        root = Path(directory)
        install = root / "install"
        scratch = root / "fixture"
        for folder in ("vocabulary", "ui"):
            (scratch / "patches/kindlehf" / folder).mkdir(parents=True)
        for name in (*required, *vocabulary_files(archive)):
            target = install / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(archive.read(name))
        output = subprocess.check_output(
            ["luajit", str(ROOT / BOOTSTRAP_FIXTURE[0]), str(install / "koreader"), str(scratch)], cwd=ROOT)
        return output


def measure_bootstrap(root, replay=False):
    log, path = bootstrap_files(root)
    digest = checked_distribution(path)
    if log.read_bytes() != BOOTSTRAP_OUTPUT:
        raise ValueError("Vocabulary bootstrap suite did not complete as expected")
    if replay and replay_bootstrap(path) != BOOTSTRAP_OUTPUT:
        raise ValueError("Independently replayed bootstrap reported a different result")
    return {"oracle": ORACLE, "case": BOOTSTRAP, "distribution_sha256": digest,
            "verified": ["failure-isolation", "neighbor-loaded", "hook-after-module-recovery", "plugin-window-hook"]}


def build_bootstrap_row(root):
    log, archive = bootstrap_files(root)
    checked_distribution(archive)
    log.write_bytes(replay_bootstrap(archive))
    result = measure_bootstrap(root)
    comparison = log.with_suffix(".json")
    comparison.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    fixture = fixture_sha256(BOOTSTRAP_FIXTURE, ROOT)
    return {
        "contract": "runtime.module-install", "case": BOOTSTRAP, "profile": "host", "mode": "candidate-only",
        "base_absence_reason": "The original patch loads no separately packaged Vocabulary modules",
        "input": {"fixture_sha256": fixture}, "base": None,
        "candidate": {
            "status": "pass", "command_or_steps": BOOTSTRAP_FIXTURE[0],
            "log": describe(log, root), "observables": [describe(archive, root)],
            "distribution_sha256": result["distribution_sha256"], "koreader_version": "v2025.10",
            "environment": f"{platform.system()} {platform.machine()}, LuaJIT",
        },
        "comparison": describe(comparison, root), "oracle_version": ORACLE,
        "normalization": [], "allowed_deltas": [],
    }
