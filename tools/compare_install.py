#!/usr/bin/env python3
"""Compare a mounted or copied Kindle installation with one or more build ZIPs."""

import argparse
import hashlib
import os
from pathlib import Path, PurePosixPath
import zipfile


ARCHIVE_ONLY = {"README-KINDLE.md", "KOReader-UPDATE.sha256"}
UPDATE_MARKER = PurePosixPath("koreader/update_once.marker")


def sha256(file):
    digest = hashlib.sha256()
    for chunk in iter(lambda: file.read(65536), b""):
        digest.update(chunk)
    return digest.hexdigest()


def read_references(archives):
    expected = {}
    for archive in archives:
        with zipfile.ZipFile(archive) as source:
            for info in source.infolist():
                if info.is_dir():
                    continue
                path = PurePosixPath(info.filename)
                if path.is_absolute() or ".." in path.parts or path.as_posix() != info.filename:
                    raise ValueError(f"{archive}: invalid file path {info.filename!r}")
                if path.parts[0] == "optional-plugins" or info.filename in ARCHIVE_ONLY:
                    continue
                with source.open(info) as file:
                    digest = sha256(file)
                if expected.setdefault(path, digest) != digest:
                    raise ValueError(f"References disagree on {path}")
    if not expected:
        raise ValueError("The reference archives contain no files")
    return expected


def compare(installation, expected):
    compared = missing = changed = 0
    for relative, digest in sorted(expected.items()):
        entry = installation / relative
        path = entry.resolve()
        if not path.is_relative_to(installation):
            raise ValueError(f"File resolves outside the installation: {relative}")
        # KUAL skips the marker. After a manual copy KOReader consumes it on startup.
        if relative == UPDATE_MARKER and not os.path.lexists(entry):
            continue
        compared += 1
        if not path.is_file():
            print(f"MISSING   {relative}")
            missing += 1
            continue
        with path.open("rb") as file:
            actual = sha256(file)
        if actual != digest:
            print(f"CHANGED   {relative}\n          installed {actual}\n          reference {digest}")
            changed += 1
    if not compared:
        raise ValueError("The reference archives contain no files to compare")
    print(f"Compared {compared} files: {compared - missing - changed} match, "
          f"{changed} changed, {missing} missing")
    return bool(missing or changed)


def report_unlisted_extensions(installation, expected):
    for directory, pattern in (
        ("koreader/patches", "*"),
        ("koreader/plugins", "*.koplugin"),
        ("koreader/icons", "hl.*.svg"),
    ):
        path = (installation / directory).resolve()
        if not path.is_relative_to(installation):
            raise ValueError(f"Directory resolves outside the installation: {directory}")
        path_parts = PurePosixPath(directory).parts
        known = {
            name.parts[len(path_parts)] for name in expected
            if len(name.parts) > len(path_parts) and name.parts[:len(path_parts)] == path_parts
        }
        for entry in sorted(path.glob(pattern)):
            if entry.name not in known and not entry.name.startswith("."):
                print(f"UNLISTED  {directory}/{entry.name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("installation", type=Path, help="directory containing koreader/")
    parser.add_argument("reference", type=Path, nargs="+", help="build ZIPs to compare by SHA-256")
    args = parser.parse_args()
    installation = args.installation.resolve()
    if not (installation / "koreader/git-rev").is_file():
        parser.error("the installation must contain koreader/git-rev")
    try:
        expected = read_references(args.reference)
        different = compare(installation, expected)
        report_unlisted_extensions(installation, expected)
    except (OSError, ValueError, zipfile.BadZipFile) as error:
        parser.exit(2, f"{error}\n")
    return int(different)


if __name__ == "__main__":
    raise SystemExit(main())
