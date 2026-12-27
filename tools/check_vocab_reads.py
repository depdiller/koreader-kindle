#!/usr/bin/env python3
"""Replay shipped Vocabulary reads with SQLite and check each observed row."""

import argparse
from contextlib import closing
import hashlib
import json
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
from zipfile import ZipFile

from delivery.proof.fixtures import fixture_sha256
import dependencies
from ui.check_pencil_repair import describe
from ui_test import checked_distribution

from delivery.archive.vocabulary import extract_storage
from delivery.observations.cards import (
    Card, DUPLICATES, INCOMPLETE, QUERIES, SHARED, SOURCE, SPECIAL, TERMS, TITLES,
    expected_records, limit_utf8proc, seed,
)


__all__ = [
    "CONTRACT", "CASE", "ORACLE", "SIDES", "FIXTURES", "ROOT", "OVERLAY", "MODULES", "ID_OVERLAY", "SHARED",
    "TERMS", "QUERIES", "SOURCE", "TITLES", "Card", "SPECIAL", "DUPLICATES", "INCOMPLETE", "seed",
    "limit_utf8proc", "expected_records", "replay", "build_row", "main",
]


CONTRACT = "vocab.storage-and-review"
CASE = "read-query"
ORACLE = "vocabulary-read-sqlite-v2"
SIDES = ("base", "candidate")
FIXTURES = ("tools/test-vocab-read-parity.lua", "tools/check_vocab_reads.py",
            "tools/delivery/observations/cards.py", "tools/delivery/archive/vocabulary.py")
ROOT = dependencies.ROOT
OVERLAY = (
    "common/lua-ljsqlite3/init.lua", "ffi/utf8proc.lua", "ffi/utf8proc_h.lua",
    "patches/27-vocab-anki.lua",
)
MODULES = (
    "patches/kindlehf/vocabulary/card.lua", "patches/kindlehf/vocabulary/sqlite.lua",
    "patches/kindlehf/vocabulary/queries.lua",
)
ID_OVERLAY = ("common/dkjson.lua", "patches/26-vocab-notes.lua", "plugins/vocabbuilder.koplugin/db.lua")


def replay_scenario(root, scenario, by_id):
    database = root / scenario / "vocabulary_builder.sqlite3"
    database.parent.mkdir()
    records = seed(database, scenario, by_id)
    terms = TERMS
    if scenario == "duplicates":
        terms += tuple(r.key for r in (*DUPLICATES, *INCOMPLETE))
    command = ["luajit", str(ROOT / FIXTURES[0]), str(root), str(database)]
    schema = "id" if by_id else "word"
    if scenario == "legacy" and by_id:
        # The plugin migrates before the first read. Keep setup outside the read-only window.
        subprocess.run([*command, "migrate", schema], check=True, timeout=30)
        with closing(sqlite3.connect(database.as_uri() + "?mode=ro", uri=True)) as db:
            rows = db.execute("SELECT id, word FROM vocabulary ORDER BY word").fetchall()
            if rows != sorted(((f"legacy:{r.create_time}:{r.word.encode().hex().upper()}", r.word)
                               for r in SPECIAL), key=lambda row: row[1]):
                raise ValueError("Legacy migration changed card identity")
        terms += tuple(key for key, _ in rows)
    before = {p.name: dependencies.sha256(p) for p in database.parent.iterdir()}
    trace = subprocess.check_output([*command, scenario, schema, *terms], timeout=30)
    expected = expected_records(records, terms, scenario == "legacy" and not by_id)
    if trace != expected:
        actual_lines, expected_lines = trace.decode().splitlines(), expected.decode().splitlines()
        difference = next(((a, b) for a, b in zip(actual_lines, expected_lines) if a != b),
                          (len(actual_lines), len(expected_lines)))
        raise ValueError(f"{scenario}: packaged Vocabulary results differ from fixture model: {difference!r}")
    if before != {p.name: dependencies.sha256(p) for p in database.parent.iterdir()}:
        raise ValueError(f"{scenario}: read query wrote SQLite state")
    return trace


def replay(archive, candidate):
    logs = {}
    with tempfile.TemporaryDirectory(prefix="kindlehf-reads-") as work, ZipFile(archive) as distribution:
        root = Path(work)
        modular = "koreader/patches/kindlehf/vocabulary/queries.lua" in distribution.namelist()
        if candidate and not modular:
            raise ValueError("Candidate is missing the packaged Vocabulary queries module")
        by_id = modular or b"local function getDueCardIds(" in distribution.read("koreader/patches/27-vocab-anki.lua")
        overlay = OVERLAY + (MODULES if modular else ())
        for relative in overlay + (ID_OVERLAY if by_id else ()):
            path = root / relative
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(distribution.read("koreader/" + relative))
        extract_storage(distribution, root)
        scenarios = [*SHARED, "legacy"]
        if by_id:
            scenarios.append("duplicates")
        for scenario in scenarios:
            logs[scenario] = replay_scenario(root, scenario, by_id)
        core = distribution.read("koreader/git-rev").decode("ascii").strip()
    return core, logs


def build_row(directory, root, archives, write=False):
    runs = {}
    measured = {}
    for side in SIDES:
        archive = archives[side]
        core, traces = replay(archive, side == "candidate")
        files = []
        for scenario, raw in traces.items():
            path = directory / f"{side}-{scenario}.tsv"
            if write:
                path.write_bytes(raw)
            if path.read_bytes() != raw:
                raise ValueError(f"{side}: stored Vocabulary read results differ for {scenario}")
            files.append(path)
        measured[side] = {case: hashlib.sha256(raw).hexdigest() for case, raw in traces.items()}
        runs[side] = {
            "status": "pass", "command_or_steps": "tools/check_vocab_reads.py",
            "log": describe(files[0], root), "observables": [describe(file, root) for file in files[1:] + [archive]],
            "environment": "Host LuaJIT, native SQLite and utf8proc", "koreader_version": core,
            "distribution_sha256": checked_distribution(archive),
        }
    # A word-keyed ZIP cannot represent duplicates or read the migrated schema.
    compared = list(measured["base"]) if "duplicates" in measured["base"] else list(SHARED)
    for case in compared:
        if measured["base"][case] != measured["candidate"][case]:
            raise ValueError(f"{case}: Vocabulary reads differ across exact ZIPs")
    comparison = directory / f"{CASE}.json"
    expected = {"oracle": ORACLE, "compared": compared, "traces": measured}
    if write:
        comparison.write_text(json.dumps(expected, indent=2) + "\n")
    if json.loads(comparison.read_bytes()) != expected:
        raise ValueError("Stale Vocabulary read comparison")
    fixture = fixture_sha256(FIXTURES, ROOT)
    return {"contract": CONTRACT, "case": CASE, "profile": "host", "mode": "parity",
            "input": {"fixture_sha256": fixture}, "base": runs["base"], "candidate": runs["candidate"],
            "comparison": describe(comparison, root), "oracle_version": ORACLE, "normalization": [
                "word schema: key=word, excerpt=empty, missing list title=empty",
            ], "allowed_deltas": []}


def main():
    if sys.argv[1:2] == ["--check-archive"]:
        check = argparse.ArgumentParser(description="Verify the candidate before launching UI tests.")
        check.add_argument("--check-archive", required=True, type=Path)
        _, traces = replay(check.parse_args().check_archive, candidate=True)
        if "legacy" not in traces or "duplicates" not in traces:
            check.error("Incomplete packaged Vocabulary read replay")
        print("Packaged Vocabulary migration and read-only traces verified")
        return
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--evidence-root", type=Path, required=True)
    for side in SIDES:
        parser.add_argument(f"--{side}-zip", type=Path, required=True)
    args = parser.parse_args()
    archives = {side: getattr(args, side + "_zip") for side in SIDES}
    try:
        args.directory.mkdir(parents=True, exist_ok=True)
        print(json.dumps(build_row(args.directory, args.evidence_root.resolve(strict=True), archives, write=True), indent=2))
    except (OSError, KeyError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Vocabulary read evidence failed: {error}\n")


if __name__ == "__main__":
    main()
