#!/usr/bin/env python3
"""Replay KOReader Statistics against the shared SyncService from both checked ZIPs."""

import argparse
from contextlib import closing
import json
from pathlib import Path
import sqlite3
import subprocess
import tempfile
from zipfile import ZipFile

from delivery.proof.fixtures import fixture_sha256
import dependencies
from ui.check_pencil_repair import describe
from delivery.archive.vocabulary import extract_storage
from ui_test import checked_distribution

ROOT = dependencies.ROOT
CONTRACT = "vocab.sync-shared-service"
CASE = "statistics-original-call"
ORACLE = "statistics-sync-v1"
FIXTURES = ("tools/test-vocab-sync.lua",)
DB_NAME = "statistics.sqlite3"
TRACE = ("statistics\tinitial-success-after-412\t2\t2\t3\n"
         "statistics\tidempotent-repeat\t1\t1\t3\n")
ARCHIVE_FILES = (
    "koreader/plugins/vocabbuilder.koplugin/db.lua",
    "koreader/plugins/statistics.koplugin/main.lua",
    "koreader/frontend/apps/cloudstorage/syncservice.lua",
    "koreader/common/json.lua",
    "koreader/ffi/sha2.lua",
)


def inspect_database(path):
    with closing(sqlite3.connect(path.resolve(strict=True).as_uri() + "?mode=ro", uri=True)) as connection:
        if connection.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
            raise ValueError(f"{path.name}: sync produced an invalid Statistics database")
        books = connection.execute(
            "SELECT md5, title, pages, total_read_pages, total_read_time FROM book"
        ).fetchall()
        pages = connection.execute(
            "SELECT id_book, page, start_time, duration, total_pages FROM page_stat_data ORDER BY page, start_time"
        ).fetchall()
        target = connection.execute(
            "SELECT name FROM sqlite_master WHERE name='kindlehf_sync_target'"
        ).fetchall()
    if (books != [("fixture-md5", "Fixture Book", 100, 3, 40)]
            or pages != [(1, 1, 100, 5, 100), (1, 2, 200, 10, 100), (1, 3, 200, 25, 100)]
            or target):
        raise ValueError(f"{path.name}: the original Statistics sync lost readings or used a Vocabulary target")
    return {"books": [list(row) for row in books], "pages": [list(row) for row in pages]}


def replay(archive):
    digest = checked_distribution(archive)
    with tempfile.TemporaryDirectory(prefix="verified-statistics-") as directory, ZipFile(archive) as distribution:
        root = Path(directory)
        known = [name for name in distribution.namelist()
                 if name.startswith(("koreader/common/lua-ljsqlite3/", "koreader/common/json/"))]
        for name in (*known, *ARCHIVE_FILES):
            distribution.extract(name, root)
        extract_storage(distribution, root / "koreader")
        scratch = root / "state"
        scratch.mkdir()
        result = subprocess.run(
            ["luajit", str(ROOT / FIXTURES[0]), str(root / "koreader"), str(scratch), "--statistics-only"],
            check=False, capture_output=True, text=True, timeout=30,
        )
        if result.returncode or result.stderr or result.stdout != TRACE:
            raise ValueError(f"{archive}: unexpected Statistics sync trace: {result.stderr or result.stdout}")
        files = (DB_NAME, DB_NAME + ".sync", "stats-accepted.sqlite3")
        states = {name: inspect_database(scratch / name) for name in files}
        if (scratch / (DB_NAME + ".temp")).exists() or (scratch / (DB_NAME + ".sync-stage")).exists():
            raise ValueError("Statistics left temporary or Vocabulary staging behind")
        return {"distribution_sha256": digest, "koreader_version": distribution.read("koreader/git-rev").decode().strip(),
                "databases": states}


def measure(directory, archives, write_logs=False):
    measured = {"oracle": ORACLE}
    for side, archive in archives.items():
        state = replay(archive)
        log = directory / f"{side}.log"
        if write_logs:
            log.write_text(TRACE, encoding="utf-8")
        elif log.read_text(encoding="utf-8") != TRACE:
            raise ValueError(f"{side}: Statistics log differs from fresh replay")
        measured[side] = state
    if measured["base"]["databases"] != measured["candidate"]["databases"]:
        raise ValueError("Statistics results differ between checked archives")
    return measured


def build_row(directory, root, archives):
    measured = measure(directory, archives, write_logs=True)
    comparison = directory / "statistics-sync.json"
    comparison.write_text(json.dumps(measured, indent=2) + "\n", encoding="utf-8")
    fixture = fixture_sha256(FIXTURES, ROOT)

    def evidence(side):
        return {
            "status": "pass", "command_or_steps": "tools/test-vocab-sync.lua --statistics-only",
            "log": describe(directory / f"{side}.log", root), "observables": [describe(archives[side], root)],
            "distribution_sha256": measured[side]["distribution_sha256"],
            "koreader_version": measured[side]["koreader_version"],
            "environment": "Host LuaJIT and SQLite with offline WebDAV responses",
        }

    return {"contract": CONTRACT, "case": CASE, "profile": "host", "mode": "parity",
            "input": {"fixture_sha256": fixture}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root),
            "oracle_version": ORACLE, "normalization": [], "allowed_deltas": []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--base-zip", type=Path, required=True)
    parser.add_argument("--candidate-zip", type=Path, required=True)
    args = parser.parse_args()
    args.directory.mkdir(parents=True, exist_ok=True)
    archives = {"base": args.base_zip, "candidate": args.candidate_zip}
    try:
        print(json.dumps(build_row(args.directory, args.evidence_root.resolve(strict=True), archives), indent=2))
    except (OSError, KeyError, ValueError, sqlite3.Error, subprocess.TimeoutExpired) as error:
        parser.exit(1, f"Statistics evidence failed: {error}\n")


if __name__ == "__main__":
    main()
