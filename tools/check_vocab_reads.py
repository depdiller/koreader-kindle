#!/usr/bin/env python3
"""Replay shipped Vocabulary reads with SQLite and check each observed row."""

import argparse
from collections import Counter
from contextlib import closing
import hashlib
import json
from pathlib import Path
import sqlite3
import subprocess
import tempfile
from typing import NamedTuple
import unicodedata
from zipfile import ZipFile

import dependencies
from ui.check_pencil_repair import describe
from ui_test import checked_distribution


CONTRACT = "vocab.storage-and-review"
CASE = "read-query"
ORACLE = "vocabulary-read-sqlite-v2"
SIDES = ("base", "candidate")
FIXTURES = ("tools/test-vocab-read-parity.lua", "tools/check_vocab_reads.py")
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
SHARED = ("empty", "large")
TERMS = ("alpha", "hidden", "future", "STRASSE", "Straße", "alpha' OR TRUE --")
QUERIES = {"all": "", "normalized": "STRASSE", "russian": "МОСКВА", "literal": "%_"}
SOURCE = '["/book","hash",1,"quote","title","author"]'
TITLES = {1: ("Visible", 1), 2: ("Hidden", 0), 3: ("Legacy", None)}


class Card(NamedTuple):
    word: str
    title_id: int | None
    create_time: int
    review_time: int | None
    due_time: int
    review_count: int | None = None
    streak_count: int | None = None
    note: str | None = "definition"
    source: str | None = SOURCE
    prev_context: str | None = None
    next_context: str | None = None
    highlight: str | None = None
    id: str | None = None
    definition_kind: str | None = None
    definition_word: str | None = None

    @property
    def key(self):
        # On the common subset there is exactly one complete card per word.
        return self.id or self.word

    @property
    def title(self):
        return TITLES.get(self.title_id, (None, None))


SPECIAL = (
    Card("alpha", None, 100, None, 100),
    Card("hidden", 2, 100, 25, 30, 2, 1),
    Card("future", 1, 200, 99, 101, 2, 1),
    Card("Straße", 1, 100, 50, 100, 3, 2, "note", SOURCE, "before", "after", "highlight"),
    Card("Москва", 1, 100, 50, 100, 3, 2),
    Card("literal %_ value", 1, 150, 88, 99, 1, 0),
)
# Deliberately reverse insertion order, tie both timestamps and use non-word keys.
DUPLICATES = (
    Card("Straße", 1, 100, 50, 100, note="Z" * 201, id="z", definition_kind="ai", definition_word="road"),
    Card("Straße", 1, 100, 50, 100, note="путь" * 60, id="a", definition_kind="dictionary", definition_word="Straße"),
    Card("alpha", 3, 110, None, 101, id="single"),
    Card("alpha", 2, 105, None, 90, id="filtered"),
)
INCOMPLETE = (
    Card("alpha", 1, 120, None, 95, id="blank", note=" \u00a0 "),
    Card("alpha", 1, 130, None, 95, id="broken", source="invalid"),
    Card("alpha", 1, 140, None, 95, id="missing", source=None),
    Card("alpha", 1, 150, None, 95, id="position", source='["/book","hash",0,"quote","",""]'),
)


def seed(database, scenario, by_id):
    records = list(SPECIAL) if scenario != "empty" else []
    if scenario == "large":
        records.extend(Card(f"seed-{i:04}", [None, 1, 2, 3][i % 4], i % 177, None, 80 + i % 40)
                       for i in range(1024))
    if scenario == "duplicates":
        records = [*DUPLICATES, *INCOMPLETE]
    modern = by_id and scenario != "legacy"
    with closing(sqlite3.connect(database)) as db, db:
        db.execute("CREATE TABLE title (id INTEGER PRIMARY KEY, name TEXT, filter INTEGER)")
        db.executemany("INSERT INTO title VALUES (?, ?, ?)", [(key, *row) for key, row in TITLES.items()])
        columns = ["word TEXT NOT NULL" if modern else "word TEXT PRIMARY KEY", "title_id INTEGER",
                   "create_time INTEGER", "review_time INTEGER", "due_time INTEGER",
                   "review_count INTEGER", "streak_count INTEGER"]
        if scenario != "legacy":
            columns.extend(f"{field} TEXT" for field in ("note", "source", "prev_context", "next_context", "highlight"))
        if modern:
            columns.extend(("id TEXT PRIMARY KEY", "definition_kind TEXT", "definition_word TEXT"))
        db.execute(f"CREATE TABLE vocabulary ({', '.join(columns)})")
        db.executemany(f"INSERT INTO vocabulary VALUES ({','.join('?' for _ in columns)})",
                       [record._replace(id=record.key)[:len(columns)] for record in records])
    if scenario == "duplicates":
        return DUPLICATES
    if scenario == "legacy" and by_id:
        return ()  # Migration retains rows, but they lack both a source and a definition.
    return records


def limit_utf8proc(text):
    return unicodedata.normalize("NFKC", text).casefold()


def expected_records(records, terms, missing_note):
    def tsv(*fields):
        return "\t".join(r"\N" if field is None else str(field) for field in fields)

    visible = [r for r in records if r.title[1] != 0]
    counts = Counter(r.word for r in visible)
    ordered = sorted(visible, key=lambda r: (-r.create_time, r.word, r.key))
    lines = []
    for label, term in QUERIES.items():
        matches = [r for r in ordered if limit_utf8proc(term) in limit_utf8proc(r.word)]
        lines.append(tsv("list", label, len(matches)))
        for r in matches:
            excerpt = r.note[:200] if counts[r.word] > 1 else ""
            lines.append(tsv("word", r.word, r.due_time, r.title[0] or "", r.key, excerpt))
    due = sorted((r for r in visible if r.due_time <= 100), key=lambda r: (r.due_time, r.word, r.key))
    lines.append(tsv("due", len(due), " ".join(r.key for r in due)))
    lines.append(tsv("summary", len(records), len(due), min((r.due_time for r in visible if r.due_time > 100), default=None)))
    by_key = {r.key: r for r in due}
    for term in terms:
        r = by_key.get(term)
        if missing_note:
            lines.append(tsv("card", term, "missing-note-column"))
        elif r:
            lines.append(tsv("card", term, r.word, r.create_time, r.review_time, r.due_time,
                             r.review_count or 0, r.streak_count or 0, r.note, r.source, r.prev_context,
                             r.next_context, r.highlight, r.title[0], r.definition_kind, r.definition_word))
        else:
            lines.append(tsv("card", term, "false"))
    lines.extend(["failure\topen\tclosed", tsv("opened", len(QUERIES) + 2 + len(terms))])
    return ("\n".join(lines) + "\n").encode()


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
        scenarios = [*SHARED, "legacy"]
        if by_id:
            scenarios.append("duplicates")
        for scenario in scenarios:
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
            logs[scenario] = trace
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
    fixture = hashlib.sha256(b"".join(hashlib.sha256((ROOT / path).read_bytes()).digest() for path in FIXTURES))
    return {"contract": CONTRACT, "case": CASE, "profile": "host", "mode": "parity",
            "input": {"fixture_sha256": fixture.hexdigest()}, "base": runs["base"], "candidate": runs["candidate"],
            "comparison": describe(comparison, root), "oracle_version": ORACLE, "normalization": [
                "word schema: key=word, excerpt=empty, missing list title=empty",
            ], "allowed_deltas": []}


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
