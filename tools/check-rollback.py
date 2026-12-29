#!/usr/bin/env python3
"""Replay the pinned releases even after the development branch has moved on."""
from argparse import ArgumentParser
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from delivery.rollback.bundled import release_paths
from delivery.rollback.package import ROOT


def run(script, *args):
    subprocess.run([sys.executable, "-B", ROOT / "tools" / script, *args],
                   check=True, cwd=ROOT, env=dict(os.environ, TZ="UTC"))


def check(tmp, inputs, distribution=None):
    os.environ.setdefault("KINDLEHF_ROLLBACK_CACHE", str(tmp))
    releases = release_paths(tmp, inputs)
    kit = tmp / "KindleHF-Rollback-USB.zip"
    history = [n for n in releases if int(n) < 39]
    args = [v for n in history for v in ("--history", n, releases[n])]
    run("build_rollback.py", "--from-39", releases["39"], "--from-40", releases["40"], "--output", kit, *args)
    comparison = [distribution.resolve(), kit] if distribution else []
    run("test-rollback-distribution.py", *comparison)
    run("test-rollback-releases.py", releases["39"], releases["40"], kit, *(releases[n] for n in history))
    if distribution:
        run("test-rollback-update.py", distribution.resolve(), *(releases[n] for n in sorted(releases)))
    return kit


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("archives", type=Path, nargs="*", help="Reuse matching release archives")
    parser.add_argument("--distribution-zip", type=Path, help="Compare the packaged rollback files with the USB kit")
    parser.add_argument("--output", type=Path, help="Keep a verified USB ZIP at a new path")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="kindlehf-rollback-") as directory:
        kit = check(Path(directory), args.archives, args.distribution_zip)
        if args.output:
            with kit.open("rb") as source, args.output.open("xb") as dest:
                shutil.copyfileobj(source, dest)


if __name__ == "__main__":
    main()
