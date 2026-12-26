#!/usr/bin/env python3
"""Measure reproducible builds, updater recovery and manual copies from the checked ZIPs."""

import argparse
import hashlib
import json
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tempfile
from zipfile import ZipFile

import dependencies
import native_pdf_evidence as native_pdf
from regression_evidence import read_file_inventory, read_json
from ui.check_pencil_repair import describe
from ui_test import checked_distribution


ORACLE = "archive-package-v1"
SIDES = ("base", "candidate")
CASES = {
    "distribution": ("tools/check.sh", "tools/build.py", "tools/test-pdf-note-native.py",
                     "tools/native_pdf_evidence.py", "tools/test-pdf-note-native.lua",
                     "tools/ui/fixtures/pdf-note-transaction.pdf"),
    "upgrade-rollback": ("tools/test-kual-update.py",),
    "manual-overlay": ("tools/test-manual-install.py", "tools/compare_install.py"),
}
BOOTSTRAP = "failed-bootstrap"
BOOTSTRAP_FIXTURE = ("tools/test-module-bootstrap.lua",)
BOOTSTRAP_OUTPUT = (
    b"Packaged Vocabulary rejects a missing or failing module before activating hooks\n"
    b"Packaged Vocabulary installs its own hook once per class without replacing UIManager.show\n"
)
ROOT = dependencies.ROOT


def proof_root(comparison, case):
    root = comparison.parents[2]
    if comparison != root / "checked-package" / "package-evidence" / f"{case}.json":
        raise ValueError(f"Unexpected packaging comparison path: {comparison}")
    return root


def files(root, case, side):
    stage = root / ("main-reference" if side == "base" else "checked-package")
    archive = stage / "kindle.zip"
    proof = root / "checked-package/package-evidence"
    if case == "distribution":
        log = stage / "SHA256SUMS"
        observed = [archive, stage / "repeat-kindle.zip"]
        if side == "candidate":
            observed.extend(native_pdf.evidence_files(stage / "arm-pdf"))
    elif case == "upgrade-rollback":
        log = proof / f"{side}-upgrade.log"
        observed = [archive]
    else:
        log = root / "checked-package/manual-install.json"
        descriptor = (stage / "addons-only.json" if side == "base"
                      else stage / "inventory/addons-only-candidate.json")
        observed = [archive, descriptor]
    return log, observed


def replay_manual(root, archives):
    with tempfile.TemporaryDirectory(prefix="kindlehf-verified-overlay-") as directory:
        args = [sys.executable, "-B", str(ROOT / "tools/test-manual-install.py")]
        for side in SIDES:
            _, (_, descriptor) = files(root, "manual-overlay", side)
            destination = Path(directory) / side
            with ZipFile(archives[side]) as bundle:
                for name, (digest, mode) in read_file_inventory(descriptor).items():
                    target = destination / name
                    target.parent.mkdir(parents=True, exist_ok=True)
                    with bundle.open(name) as source, target.open("wb") as stream:
                        shutil.copyfileobj(source, stream)
                    if dependencies.sha256(target) != digest:
                        raise ValueError(f"{side}: manual add-on bytes differ for {name}")
                    target.chmod(mode)
            args.extend((f"--{side}-zip", str(archives[side]), f"--{side}-addons", str(destination)))
        return json.loads(subprocess.check_output(args, cwd=ROOT))


def measure(root, case, replay=False):
    archives = {side: files(root, case, side)[1][0] for side in SIDES}
    digests = {side: checked_distribution(path) for side, path in archives.items()}
    result = {"oracle": ORACLE, "case": case, "distribution_sha256": digests}
    if case == "distribution":
        for side in SIDES:
            repeat = archives[side].with_name("repeat-kindle.zip")
            if dependencies.sha256(repeat) != digests[side]:
                raise ValueError(f"{side}: builds in UTC and Honolulu differ")
            with ZipFile(archives[side]) as archive:
                if archive.testzip() is not None:
                    raise ValueError(f"{side}: broken ZIP payload")
        directory = archives["candidate"].parent / "arm-pdf"
        result["native_pdf"] = native_pdf.verify(
            directory, archives["candidate"], digests["candidate"], read_json(directory / "native-pdf.json"),
            replay=replay)
    elif case == "upgrade-rollback":
        for side in SIDES:
            log, _ = files(root, case, side)
            expected = b"KUAL release, start lock, preserved files, and interrupted recovery verified\n"
            if log.read_bytes() != expected:
                raise ValueError(f"{side}: rollback suite did not complete as expected")
            if replay:
                actual = subprocess.check_output(
                    [sys.executable, "-B", str(ROOT / CASES[case][0]), str(archives[side])], cwd=ROOT)
                if actual != expected:
                    raise ValueError(f"{side}: the verification run reported a different result")
    elif case == "manual-overlay":
        log, _ = files(root, case, "base")
        recorded = read_json(log)
        for side, digest in digests.items():
            if recorded[f"{side}_zip_sha256"] != digest:
                raise ValueError(f"{side}: manual copy used a different ZIP")
        if replay and recorded != replay_manual(root, archives):
            raise ValueError("Manual copy report differs from independently replayed results")
        result["copy"] = recorded
    else:
        raise ValueError(f"Unknown packaging case: {case}")
    return result


def build_row(root, case):
    proof = root / "checked-package/package-evidence"
    result = measure(root, case)
    comparison = proof / f"{case}.json"
    comparison.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    sha = hashlib.sha256()
    for path in CASES[case]:
        sha.update(hashlib.sha256((ROOT / path).read_bytes()).digest())

    def run(side):
        log, observed = files(root, case, side)
        steps = CASES[case]
        if case == "distribution":
            steps = steps[:3] if side == "candidate" else steps[:2]
        return {
            "status": "pass", "command_or_steps": " and ".join(steps),
            "log": describe(log, root), "observables": [describe(path, root) for path in observed],
            "distribution_sha256": result["distribution_sha256"][side], "koreader_version": "v2025.10",
            "environment": f"{platform.system()} {platform.machine()}, isolated temporary install volume",
        }

    return {
        "contract": "release.package", "case": case, "profile": "host", "mode": "parity",
        "input": {"fixture_sha256": sha.hexdigest()}, "base": run("base"), "candidate": run("candidate"),
        "comparison": describe(comparison, root), "oracle_version": ORACLE,
        "normalization": [], "allowed_deltas": [],
    }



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
        dependencies_to_load = [name for name in archive.namelist()
                                if name.startswith("koreader/patches/kindlehf/vocabulary/")]
        for name in (*required, *dependencies_to_load):
            if name not in required and (not name.endswith(".lua")
                                         or Path(name).parent.as_posix() != "koreader/patches/kindlehf/vocabulary"):
                raise ValueError(f"Unexpected Vocabulary module path: {name}")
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
    sha = hashlib.sha256()
    for path in BOOTSTRAP_FIXTURE:
        sha.update(hashlib.sha256((ROOT / path).read_bytes()).digest())
    return {
        "contract": "runtime.module-install", "case": BOOTSTRAP, "profile": "host", "mode": "candidate-only",
        "base_absence_reason": "The original patch loads no separately packaged Vocabulary modules",
        "input": {"fixture_sha256": sha.hexdigest()}, "base": None,
        "candidate": {
            "status": "pass", "command_or_steps": BOOTSTRAP_FIXTURE[0],
            "log": describe(log, root), "observables": [describe(archive, root)],
            "distribution_sha256": result["distribution_sha256"], "koreader_version": "v2025.10",
            "environment": f"{platform.system()} {platform.machine()}, LuaJIT",
        },
        "comparison": describe(comparison, root), "oracle_version": ORACLE,
        "normalization": [], "allowed_deltas": [],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    try:
        root = args.root.resolve(strict=True)
        proof = root / "checked-package/package-evidence"
        rows = [build_row(root, case) for case in CASES] + [build_bootstrap_row(root)]
        for row in rows:
            case = row["case"]
            (proof / f"{case}-row.json").write_text(json.dumps(row, indent=2) + "\n", encoding="utf-8")
    except (OSError, KeyError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Packaging evidence failed: {error}\n")


if __name__ == "__main__":
    main()
