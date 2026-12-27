#!/usr/bin/env python3
"""Replay this pair even after the development branch has moved on."""
from argparse import ArgumentParser
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from delivery.rollback.package import RELEASES, ROOT, digest


REFS = {"39": "8d22a5eab309f27c028b3b543b36137b335de08f",
        "40": "d1a9b6d1943f494761385dba6757f7da885791da"}


def run(script, *args):
    subprocess.run([sys.executable, "-B", ROOT / "tools" / script, *args],
                   check=True, cwd=ROOT, env=dict(os.environ, TZ="UTC"))


def check(tmp, inputs):
    available = {digest(path.read_bytes()): path.resolve() for path in inputs}
    releases = []
    for number, ref in REFS.items():
        path = available.get(RELEASES[number])
        if path is None:
            run("build.py", "--ref", ref, "--distribution", "--package", "kindle.zip",
                "--output", tmp / number)
            path = tmp / number / "kindle.zip"
        releases.append(path)
    kit = tmp / "KindleHF-Rollback-39-Sync-40-USB.zip"
    run("build_rollback.py", "--from-39", releases[0], "--from-40", releases[1], "--output", kit)
    run("test-rollback-releases.py", *releases, kit)
    return kit


def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("archives", type=Path, nargs="*", help="Reuse matching release archives")
    parser.add_argument("--output", type=Path, help="Keep a verified USB ZIP at a new path")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="kindlehf-rollback-") as directory:
        kit = check(Path(directory), args.archives)
        if args.output:
            with kit.open("rb") as source, args.output.open("xb") as dest:
                shutil.copyfileobj(source, dest)


if __name__ == "__main__":
    main()
