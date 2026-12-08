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
from regression_evidence import read_file_inventory, read_json
from ui.check_pencil_repair import describe
from ui_test import checked_distribution


ORACLE = "archive-package-v1"
SIDES = ("base", "candidate")
CASES = {
    "distribution": ("tools/check.sh", "tools/build.py"),
    "upgrade-rollback": ("tools/test-kual-update.py",),
    "manual-overlay": ("tools/test-manual-install.py", "tools/compare_install.py"),
}
ROOT = dependencies.ROOT


def files(root, case, side):
    stage = root / ("checked-baseline" if side == "base" else "checked-package")
    archive = stage / "kindle.zip"
    proof = root / "checked-package/package-evidence"
    if case == "distribution":
        log = stage / "SHA256SUMS"
        observed = [archive, stage / "repeat-kindle.zip"]
    elif case == "upgrade-rollback":
        log = proof / f"{side}-upgrade.log"
        observed = [archive]
    else:
        log = root / "checked-package/manual-install.json"
        observed = [archive, root / f"checked-package/inventory/addons-only-{side}.json"]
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
            _, (_, repeat) = files(root, case, side)
            if dependencies.sha256(repeat) != digests[side]:
                raise ValueError(f"{side}: builds in UTC and Honolulu differ")
            with ZipFile(archives[side]) as archive:
                if archive.testzip() is not None:
                    raise ValueError(f"{side}: broken ZIP payload")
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
        return {
            "status": "pass", "command_or_steps": " and ".join(CASES[case]),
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    args = parser.parse_args()
    try:
        root = args.root.resolve(strict=True)
        proof = root / "checked-package/package-evidence"
        for case in CASES:
            row = build_row(root, case)
            (proof / f"{case}-row.json").write_text(json.dumps(row, indent=2) + "\n", encoding="utf-8")
    except (OSError, KeyError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Packaging evidence failed: {error}\n")


if __name__ == "__main__":
    main()
