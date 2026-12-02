#!/usr/bin/env python3
"""Inspect pinned KindleHF dependencies or fingerprint a clean import."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import stat
import subprocess


ROOT = Path(__file__).resolve().parents[1]
LOCK = Path("runtime/dependencies.json")
SUBMODULE = "upstream/koreader"


def sha256(path):
    digest = hashlib.sha256()
    with path.open("rb") as file:
        for chunk in iter(lambda: file.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def fingerprint(directory):
    if not directory.is_dir() or directory.is_symlink():
        raise ValueError(f"Expected a package directory: {directory}")
    digest = hashlib.sha256()
    for path in sorted(directory.rglob("*"), key=lambda item: item.relative_to(directory).as_posix()):
        mode = path.lstat().st_mode
        if stat.S_ISDIR(mode):
            continue
        if not stat.S_ISREG(mode):
            raise ValueError(f"Expected a regular package file: {path}")
        executable = "x" if mode & stat.S_IXUSR else "-"
        name = path.relative_to(directory).as_posix()
        digest.update(f"{name}\0{executable}\0{sha256(path)}\n".encode("utf-8"))
    return digest.hexdigest()


def read_lock(root):
    return json.loads((root / LOCK).read_text(encoding="utf-8"))


def verify(sources, packages, commit):
    core = packages["kindlehf"]
    git_rev = (sources / core["path"] / "koreader/git-rev").read_text(encoding="utf-8").strip()
    if git_rev != core["version"]:
        raise ValueError(f"KindleHF git-rev is {git_rev}, expected {core['version']}")
    if commit is None:
        command = ["git", "ls-files", "--stage", "--", SUBMODULE]
    else:
        command = ["git", "ls-tree", commit, "--", SUBMODULE]
    entries = subprocess.check_output(command, cwd=ROOT, text=True).splitlines()
    expected = f"160000 {core['commit']} 0\t{SUBMODULE}"
    if commit is not None:
        expected = f"160000 commit {core['commit']}\t{SUBMODULE}"
    if entries != [expected]:
        raise ValueError(f"{SUBMODULE} must pin {core['commit']} for KindleHF {git_rev}")

    assistant = packages["koassistant"]
    metadata = (sources / assistant["path"] / "_meta.lua").read_text(encoding="utf-8")
    version = re.search(r"""(?m)^\s*version\s*=\s*(['"])([^'"]+)\1""", metadata)
    if not version or version.group(2).removeprefix("v") != assistant["version"].removeprefix("v"):
        raise ValueError(f"KOAssistant _meta.lua must declare {assistant['version']}")

    for name, package in packages.items():
        required = package.get("requires_kindlehf")
        if required and required != git_rev:
            raise ValueError(f"{name} {package['version']} requires KindleHF {required}, found {git_rev}")
        if "tree_sha256" in package and fingerprint(sources / package["path"]) != package["tree_sha256"]:
            raise ValueError(f"{name} files differ from the pinned snapshot ({package['path']})")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    status = commands.add_parser("status", help="show current pins")
    status.add_argument("--upstream", action="store_true", help="also query latest GitHub releases with gh")
    tree = commands.add_parser("fingerprint", help="hash names, contents and executable bits")
    tree.add_argument("directory", type=Path)
    archive = commands.add_parser("verify-archive", help="check an original ZIP against its recorded hash")
    archive.add_argument("package")
    archive.add_argument("file", type=Path)
    args = parser.parse_args()
    try:
        if args.command == "fingerprint":
            print(fingerprint(args.directory))
            return
        packages = read_lock(ROOT)
        if args.command == "verify-archive":
            package = packages.get(args.package)
            if package is None:
                parser.error(f"unknown package: {args.package}")
            if sha256(args.file) != package["archive_sha256"]:
                parser.error(f"SHA-256 mismatch: {args.file}")
            print(f"Verified {args.file}")
            return

        failure = False
        for name, package in packages.items():
            current = f"{name}: {package['version']} ({package['commit'][:12]})"
            if package.get("requires_kindlehf"):
                current += f" | requires KindleHF {package['requires_kindlehf']}"
            if package.get("compatibility"):
                current += f" | compatibility: {package['compatibility']}"
            if args.upstream:
                release = subprocess.run(
                    ["gh", "api", f"repos/{package['repository']}/releases/latest",
                     "--jq", '[.tag_name, .html_url] | join(" ")'],
                    text=True, capture_output=True,
                )
                if release.returncode:
                    failure = True
                    print(f"{current} | upstream query failed: {release.stderr.strip()}")
                    continue
                current += f" | latest upstream candidate: {release.stdout.strip()}"
            print(current)
        return int(failure)
    except (OSError, ValueError, KeyError) as error:
        parser.error(str(error))


if __name__ == "__main__":
    raise SystemExit(main())
