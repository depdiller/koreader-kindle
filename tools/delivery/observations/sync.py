"""Verify persisted Vocabulary rows and compatibility with earlier SQLite schemas."""

from contextlib import closing
import sqlite3
import subprocess

import dependencies


ROOT = dependencies.ROOT
FAULTS, MIXED = "transport-faults", "mixed-versions"
FIXTURES = {
    FAULTS: ("tools/test-vocab-sync.lua", "tools/test-vocab-transports.lua"),
    MIXED: ("tools/test-vocab-sync.lua", "tools/test-vocab-mixed.lua", "tools/test-vocab-transports.lua"),
}


WORDS = {
    "device": ["durable WAL definition", "local source", 5, 50],
    "shared": ["newer server copy", "new server source", 5, 50],
}
MIXED_WORDS = {
    "origin": ["the old definition", "old source", 5, 50],
    "remote_word": ["saved remotely", "remote source", 22, 52],
    "local_word": ["saved locally", "local source", 21, 51],
}


def observe_database(path, expected, local_marker=False):
    with closing(sqlite3.connect(path.resolve(strict=True).as_uri() + "?mode=ro", uri=True)) as db:
        if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
            raise ValueError(f"{path.name}: invalid SQLite database")
        marker = db.execute(
            "SELECT name FROM sqlite_master WHERE name='kindlehf_sync_target'"
        ).fetchall()
        if bool(marker) != local_marker:
            raise ValueError(f"{path.name}: wrong ownership of the cached target")
        rows = {word: list(fields) for word, *fields in db.execute(
            "SELECT word, note, source, create_time, due_time FROM vocabulary ORDER BY word"
        )}
    if rows != expected:
        raise ValueError(f"{path.name}: wrong persisted definitions, sources or schedule: {rows}")
    return rows


def run(install, scratch, expected, *args):
    scratch.mkdir()
    result = subprocess.run(
        ["luajit", str(ROOT / FIXTURES[FAULTS][0]), str(install), str(scratch), *args],
        check=False, capture_output=True, text=True, timeout=30,
    )
    if result.returncode or result.stderr or result.stdout != expected:
        raise ValueError(f"Unexpected {scratch.name} replay: {result.stderr or result.stdout}")
    for name in ("old-remote", "old-local"):
        path = (scratch / f"{name}.db").resolve(strict=True)
        with closing(sqlite3.connect(path.as_uri() + "?mode=ro", uri=True)) as db:
            if db.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
                raise ValueError(f"{path.name}: old schema no longer opens")
            if name == "old-remote":
                columns = {record[1] for record in db.execute("PRAGMA table_info(vocabulary)")}
                if {"note", "highlight"} & columns:
                    raise ValueError("The archived client did not encounter the old remote schema")
            elif db.execute("SELECT word, note FROM vocabulary").fetchall() != [("legacy", "downloaded definition")]:
                raise ValueError("The legacy vocabulary lost its downloaded definition")
