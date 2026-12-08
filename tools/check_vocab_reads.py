#!/usr/bin/env python3
"""Replay shipped Vocabulary reads with SQLite and check each observed row."""

import argparse
import hashlib
import json
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import unicodedata
from zipfile import ZipFile

import dependencies
from ui.check_pencil_repair import describe
from ui_test import checked_distribution


CONTRACT = "vocab.storage-and-review"
CASE = "read-query"
ORACLE = "vocabulary-read-sqlite-v1"
SIDES = ("base", "candidate")
FIXTURES = ("tools/test-vocab-read-parity.lua", "tools/check_vocab_reads.py")
ROOT = dependencies.ROOT
OVERLAY = (
    "common/lua-ljsqlite3/init.lua", "ffi/utf8proc.lua", "ffi/utf8proc_h.lua",
    "patches/27-vocab-anki.lua", "patches/kindlehf/vocabulary/sqlite.lua",
    "patches/kindlehf/vocabulary/queries.lua",
)
SCENARIOS = ("empty", "large", "legacy")
TERMS = ("alpha", "hidden", "future", "STRASSE", "Straße", "alpha' OR TRUE --")
QUERIES = {"all": "", "normalized": "STRASSE", "russian": "МОСКВА", "literal": "%_"}
SPECIAL = (
    ("alpha", None, 100, None, 100, None, None, None, None, None, None, None),
    ("hidden", 2, 100, 25, 30, 2, 1, None, None, None, None, None),
    ("future", 1, 200, 99, 101, 2, 1, None, None, None, None, None),
    ("Straße", 1, 100, 50, 100, 3, 2, "note", "dictionary", "before", "after", "highlight"),
    ("Москва", 1, 100, 50, 100, 3, 2, None, None, None, None, None),
    ("literal %_ value", 1, 150, 88, 99, 1, 0, None, None, None, None, None),
)


def seed(database, scenario):
    with sqlite3.connect(database) as db:
        db.execute("CREATE TABLE title (id INTEGER PRIMARY KEY, name TEXT, filter INTEGER)")
        db.executemany("INSERT INTO title VALUES (?, ?, ?)", [(1, "Visible", 1), (2, "Hidden", 0), (3, "Legacy", None)])
        columns = ["word TEXT PRIMARY KEY", "title_id INTEGER", "create_time INTEGER", "review_time INTEGER",
                   "due_time INTEGER", "review_count INTEGER", "streak_count INTEGER"]
        if scenario != "legacy":
            columns.extend(f"{field} TEXT" for field in ("note", "source", "prev_context", "next_context", "highlight"))
        db.execute(f"CREATE TABLE vocabulary ({', '.join(columns)})")
        records = list(SPECIAL) if scenario != "empty" else []
        if scenario == "large":
            records.extend((f"seed-{i:04}", [None, 1, 2, 3][i % 4], i % 177, None, 80 + i % 40,
                            None, None, None, None, None, None, None) for i in range(1024))
        db.executemany(f"INSERT INTO vocabulary VALUES ({','.join('?' for _ in columns)})",
                       [record[:len(columns)] for record in records])
        return dict((key, tuple(value)) for key, *value in db.execute("SELECT id, name, filter FROM title")), records


def limit_utf8proc(text):
    return unicodedata.normalize("NFKC", text).casefold()


def expected_records(titles, records, scenario):
    def title(record):
        return titles.get(record[1], (None, None))[0]

    def tsv(*fields):
        return "\t".join(r"\N" if field is None else str(field) for field in fields)

    visible = [record for record in records if titles.get(record[1], (None, None))[1] != 0]
    ordered = sorted(visible, key=lambda record: (-record[2], record[0].encode("utf-8")))
    lines = []
    for label, term in QUERIES.items():
        matches = [record for record in ordered if limit_utf8proc(term) in limit_utf8proc(record[0])]
        lines.append(tsv("list", label, len(matches)))
        lines.extend(tsv("word", record[0], record[4], title(record)) for record in matches)
    due = sorted((record for record in visible if record[4] <= 100), key=lambda record: (record[4], record[0].encode("utf-8")))
    lines.append(tsv("due", len(due), " ".join(record[0] for record in due)))
    lines.append(tsv("summary", len(records), len(due), min((record[4] for record in visible if record[4] > 100), default=None)))
    by_word = {record[0]: record for record in due}
    for term in TERMS:
        record = by_word.get(term)
        if scenario == "legacy":
            lines.append(tsv("card", term, "missing-note-column"))
        elif record:
            lines.append(tsv("card", term, *record[2:5], record[5] or 0, record[6] or 0, *record[7:], title(record)))
        else:
            lines.append(tsv("card", term, "false"))
    lines.extend(["failure\topen\tclosed", "opened\t12"])
    return ("\n".join(lines) + "\n").encode()


def replay(archive):
    logs = {}
    with tempfile.TemporaryDirectory(prefix="kindlehf-reads-") as work, ZipFile(archive) as distribution:
        root = Path(work)
        for relative in OVERLAY:
            name = "koreader/" + relative
            if name in distribution.namelist():
                path = root / relative
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(distribution.read(name))
        for scenario in SCENARIOS:
            database = root / f"{scenario}.sqlite3"
            titles, records = seed(database, scenario)
            before = dependencies.sha256(database)
            mode = "legacy" if scenario == "legacy" else "current"
            trace = subprocess.check_output(["luajit", str(ROOT / FIXTURES[0]), str(root), str(database), mode], timeout=30)
            expected = expected_records(titles, records, scenario)
            if trace != expected:
                actual_lines, expected_lines = trace.decode().splitlines(), expected.decode().splitlines()
                difference = next(((a, b) for a, b in zip(actual_lines, expected_lines) if a != b),
                                  (len(actual_lines), len(expected_lines)))
                raise ValueError(f"{scenario}: packaged Vocabulary results differ from fixture model: {difference!r}")
            if before != dependencies.sha256(database) or {p.name for p in root.glob(database.name + "*")} != {database.name}:
                raise ValueError(f"{scenario}: read query wrote SQLite state")
            logs[scenario] = trace
        core = distribution.read("koreader/git-rev").decode("ascii").strip()
    return core, logs


def build_row(directory, root, archives, write=False):
    runs = {}
    measured = {}
    for side in SIDES:
        archive = archives[side]
        core, traces = replay(archive)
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
    if measured["base"] != measured["candidate"]:
        raise ValueError("Vocabulary reads differ across exact ZIPs")
    comparison = directory / f"{CASE}.json"
    expected = {"oracle": ORACLE, "traces": measured["candidate"]}
    if write:
        comparison.write_text(json.dumps(expected, indent=2) + "\n")
    if json.loads(comparison.read_bytes()) != expected:
        raise ValueError("Stale Vocabulary read comparison")
    fixture = hashlib.sha256(b"".join(hashlib.sha256((ROOT / path).read_bytes()).digest() for path in FIXTURES))
    return {"contract": CONTRACT, "case": CASE, "profile": "host", "mode": "parity",
            "input": {"fixture_sha256": fixture.hexdigest()}, "base": runs["base"], "candidate": runs["candidate"],
            "comparison": describe(comparison, root), "oracle_version": ORACLE, "normalization": [], "allowed_deltas": []}


def main():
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
