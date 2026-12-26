#!/usr/bin/env python3
"""Measure SQLite convergence across archived clients, transport errors, and publish failures."""

import argparse
from contextlib import closing
import hashlib
import json
from pathlib import Path
import sqlite3
import subprocess
import tempfile
from zipfile import ZipFile

import dependencies
from ui.check_pencil_repair import describe
from ui_test import checked_distribution

ROOT = dependencies.ROOT
CONTRACT = "vocab.sync-compatibility"
ORACLE = "vocabulary-sync-compatibility-v2"
FAULTS, MIXED = "transport-faults", "mixed-versions"
FIXTURES = {
    FAULTS: ("tools/test-vocab-sync.lua", "tools/test-vocab-transports.lua"),
    MIXED: ("tools/test-vocab-sync.lua", "tools/test-vocab-mixed.lua", "tools/test-vocab-transports.lua"),
}
SIDES = ("base", "candidate")
PROVIDERS = ("webdav", "dropbox")
FAILURES = ("commit", "rename")
ORIGINS = ("other-provider", "older-unbound")
ARCHIVE_FILES = (
    "koreader/plugins/vocabbuilder.koplugin/db.lua",
    "koreader/frontend/apps/cloudstorage/syncservice.lua",
    "koreader/frontend/apps/cloudstorage/dropboxapi.lua",
    "koreader/frontend/apps/cloudstorage/webdavapi.lua",
    "koreader/common/ltn12.lua",
    "koreader/common/socket/url.lua",
    "koreader/common/json.lua",
    "koreader/ffi/sha2.lua",
)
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


def extract(archives, directory):
    installs, metadata = {}, {}
    for side, archive in archives.items():
        with ZipFile(archive) as distribution:
            temporary = directory / side
            sources = [name for name in distribution.namelist()
                       if name.startswith(("koreader/common/lua-ljsqlite3/", "koreader/common/json/"))]
            for name in (*sources, *ARCHIVE_FILES):
                distribution.extract(name, temporary)
            installs[side] = temporary / "koreader"
            metadata[side] = {"distribution_sha256": checked_distribution(archive),
                              "koreader_version": distribution.read("koreader/git-rev").decode().strip()}
    return installs, metadata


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


def transport_replay(install, scratch, *, modern=True, switch=False):
    tries, writes = (1, 2) if modern else (2, 3)
    trace = "".join(f"{provider}\twal-conflict-accepted-loss\t{tries}\t3\t{writes}\n"
                    f"{provider}\tidempotent-repeat\t4\t{writes + 1}\n" for provider in PROVIDERS)
    if switch:
        trace += "".join(f"{origin}\tnew-provider-protected\t1\t1\n" for origin in ORIGINS)
    run(install, scratch, trace, "--transport-faults", "candidate-switch" if switch else "normal")
    snapshots = {}
    for provider in PROVIDERS:
        paths = {name: scratch / f"{provider}-{name}.db" for name in ("local", "remote", "accepted")}
        paths["ancestor"] = paths["local"].with_suffix(".db.sync")
        snapshots[provider] = {
            name: observe_database(path, WORDS, modern and name == "ancestor") for name, path in paths.items()
        }
    if switch:
        for origin in ORIGINS:
            local = scratch / f"switch-{origin}.db"
            for name, path in (("local", local), ("ancestor", local.with_suffix(".db.sync")),
                               ("remote", local.with_name(local.stem + "-remote.db"))):
                observe_database(path, WORDS, name == "ancestor")
    return snapshots, trace


def mixed_replay(installs, workspace, side):
    shared = workspace / "shared"
    shared.mkdir()
    seed = "".join(f"{case}\tlegacy-seeded\n" for case in FAILURES)
    recover = "".join(f"{case}\taccepted-then-failed\t1\t1\n{case}\trecovered\t1\t1\n" for case in FAILURES)
    old = "".join(f"{case}\tlegacy-peer-converged\t1\t1\n{case}\tlegacy-peer-idempotent\t1\t1\n"
                  for case in FAILURES)
    for client, phase, trace in (("legacy", "seed", seed), (side, "recover", recover), ("legacy", "consume", old)):
        run(installs[client], workspace / phase, trace, "--mixed-versions", phase, str(shared))
    snapshots = {}
    for failure in FAILURES:
        directory = shared / failure
        states = {}
        for file in ("accepted.db", "remote.db", "legacy/vocabulary_builder.sqlite3",
                     "legacy/vocabulary_builder.sqlite3.sync", "modern/vocabulary_builder.sqlite3",
                     "modern/vocabulary_builder.sqlite3.sync", "local-after-failure.db", "ancestor-after-failure.db"):
            expected = MIXED_WORDS
            if file == "ancestor-after-failure.db":
                expected = {"origin": MIXED_WORDS["origin"]}
            elif file == "local-after-failure.db" and failure == "commit":
                expected = {key: value for key, value in MIXED_WORDS.items() if key != "remote_word"}
            marker = file == "modern/vocabulary_builder.sqlite3.sync"
            states[file] = observe_database(directory / file, expected, marker)
        snapshots[failure] = states
    _, switched = transport_replay(installs[side], workspace / "switch", switch=True)
    return snapshots, seed + recover + old + switched


def measure(directory, case, archives, write_logs=False):
    output = {"oracle": ORACLE, "case": case}
    with tempfile.TemporaryDirectory(prefix="verified-vocab-compat-") as work:
        root = Path(work)
        installs, metadata = extract(archives, root)
        if case == MIXED:
            # Keep the old client's lost-response retry as a control, outside modern parity.
            states, trace = transport_replay(installs["legacy"], root / "legacy-control", modern=False)
            output["legacy"] = {**metadata["legacy"], "databases": states, "trace": trace}
        for side in SIDES:
            workdir = root / f"{case}-{side}"
            if case == MIXED:
                workdir.mkdir()
                snapshots, trace = mixed_replay(installs, workdir, side)
            else:
                snapshots, trace = transport_replay(installs[side], workdir)
            log = directory / f"{side}.log"
            if write_logs:
                log.write_text(trace, encoding="utf-8")
            elif log.read_text(encoding="utf-8") != trace:
                raise ValueError(f"{side}: recorded {case} trace differs from fresh replay")
            output[side] = {**metadata[side], "databases": snapshots}
    if output["base"]["databases"] != output["candidate"]["databases"]:
        raise ValueError(f"{case}: persisted rows differ across the two ZIP clients")
    return output


def build_row(directory, root, case, archives):
    measured = measure(directory, case, archives, write_logs=True)
    comparison = directory / f"{case}.json"
    comparison.write_text(json.dumps(measured, indent=2) + "\n", encoding="utf-8")
    sha = hashlib.sha256()
    for path in FIXTURES[case]:
        sha.update(hashlib.sha256((ROOT / path).read_bytes()).digest())

    def evidence(side):
        observed = [archives[side]]
        if case == MIXED:
            observed.append(archives["legacy"])
        return {
            "status": "pass", "command_or_steps": "tools/test-vocab-sync.lua --" + case,
            "log": describe(directory / f"{side}.log", root), "observables": [describe(file, root) for file in observed],
            "distribution_sha256": measured[side]["distribution_sha256"],
            "koreader_version": measured[side]["koreader_version"],
            "environment": "Host LuaJIT and SQLite with local HTTP responses",
        }

    return {"contract": CONTRACT, "case": case, "profile": "host", "mode": "parity",
            "input": {"fixture_sha256": sha.hexdigest()}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root),
            "oracle_version": ORACLE, "normalization": [], "allowed_deltas": []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("case", choices=FIXTURES)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--base-zip", type=Path, required=True)
    parser.add_argument("--candidate-zip", type=Path, required=True)
    parser.add_argument("--legacy-zip", type=Path, help="Historical peer for mixed-versions seed and consume")
    args = parser.parse_args()
    if args.case == MIXED and not args.legacy_zip:
        parser.error("mixed-versions requires --legacy-zip")
    args.directory.mkdir(parents=True, exist_ok=True)
    archives = {"base": args.base_zip, "candidate": args.candidate_zip}
    if args.case == MIXED:
        archives["legacy"] = args.legacy_zip
    try:
        row = build_row(args.directory, args.evidence_root.resolve(strict=True), args.case, archives)
        print(json.dumps(row, indent=2))
    except (OSError, KeyError, ValueError, sqlite3.Error, subprocess.TimeoutExpired) as error:
        parser.exit(1, f"Vocabulary compatibility evidence failed: {error}\n")


if __name__ == "__main__":
    main()
