#!/usr/bin/env python3
"""Replay both orders of Vocabulary Builder schedule sync on the checked archives."""

import argparse
from contextlib import closing
import hashlib
import json
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import zipfile

from delivery.proof.fixtures import fixture_sha256
from ui.check_pencil_repair import describe
from delivery.archive.vocabulary import extract_storage


CONTRACT = "vocab.sync-reset"
CASE = "unilateral-reset"
ORACLE = "vocabulary-sync-reset-sql-v1"
BASE_ASSERTION = "SYNC_RESET_RESTORED_REMOTE_SCHEDULE"
ALLOWED_DELTAS = ["preserve-unilateral-reset"]
FIXTURES = ("tools/test-vocab-sync.lua",)
DB_NAME = "vocabulary_builder.sqlite3"
REVIEWED = [3000, 4, 3, 500]
RESET = [1000, 0, 0, 500]
ORDERS = {
    "reset-device": ("a", "b", "a"),
    "unchanged-device": ("b", "a", "b", "a"),
}


def read_schedule(path, marker):
    with closing(sqlite3.connect(path.resolve(strict=True).as_uri() + "?mode=ro", uri=True)) as conn:
        if conn.execute("PRAGMA integrity_check").fetchall() != [("ok",)]:
            raise ValueError(f"{path.name}: SQLite integrity check failed")
        target = conn.execute("SELECT count(*) FROM sqlite_master WHERE name='kindlehf_sync_target'").fetchone()[0]
        if target != int(marker):
            raise ValueError(f"{path.name}: sync target is missing or leaked into a portable database")
        rows = conn.execute("""
            SELECT word, note, create_time, due_time, review_count, streak_count, review_time
            FROM vocabulary ORDER BY word
        """).fetchall()
    if len(rows) != 1 or rows[0][:3] != ("word", "base", 5):
        raise ValueError(f"{path.name}: sync altered the identity or definition")
    return list(rows[0][3:])


def replay(archive, harness, failing):
    with tempfile.TemporaryDirectory(prefix="vocab-reset-") as directory, zipfile.ZipFile(archive) as distribution:
        root = Path(directory)
        for name in distribution.namelist():
            if name.startswith(("koreader/common/lua-ljsqlite3/", "koreader/common/json/")) or name in (
                    "koreader/frontend/apps/cloudstorage/syncservice.lua",
                    "koreader/ffi/sha2.lua",
                    "koreader/common/json.lua",
                    "koreader/plugins/vocabbuilder.koplugin/db.lua"):
                distribution.extract(name, root)
        extract_storage(distribution, root / "koreader")
        scratch = root / "state"
        scratch.mkdir()
        result = subprocess.run(
            ["luajit", str(harness / FIXTURES[0]), str(root / "koreader"), str(scratch), "--reset-only"],
            check=False, capture_output=True, text=True, timeout=30,
        )
        expected_error = BASE_ASSERTION + "\n" if failing else ""
        if result.returncode != int(failing) or result.stderr != expected_error:
            raise ValueError(f"{archive.name}: unexpected LuaJIT result: {result.stderr or result.stdout}")
        rows = []
        states = {}
        for order, devices in ORDERS.items():
            uploads = []
            for index, device in enumerate(devices, 1):
                measured = read_schedule(scratch / f"reset-upload-{order}-{index}.db", False)
                expected = REVIEWED if failing or (order == "unchanged-device" and index == 1) else RESET
                if measured != expected:
                    raise ValueError(f"{order}: wrong accepted schedule on upload {index}")
                rows.append(["reset_sync", order, str(index), device, *map(str, measured), "1", "1"])
                uploads.append({"device": device, "schedule": measured})
            rows.append(["reset_complete", order, str(not failing).lower()])
            paths = [scratch / f"reset-remote-{order}.db",
                     *(scratch / f"reset-{device}-{order}" / DB_NAME for device in "ab")]
            final = {name: read_schedule(path, False) for name, path in zip(("remote", "a", "b"), paths)}
            for device, path in zip("ab", paths[1:]):
                final[device + "_ancestor"] = read_schedule(Path(str(path) + ".sync"), not failing)
            if set(map(tuple, final.values())) != {tuple(uploads[-1]["schedule"])}:
                raise ValueError(f"{order}: the devices, remote and ancestors did not converge")
            states[order] = {"uploads": uploads, "final": final}
        expected_stdout = "".join("\t".join(row) + "\n" for row in rows)
        if result.stdout != expected_stdout:
            raise ValueError("LuaJIT request trace differs from the accepted SQLite snapshots")
        metadata = {"distribution_sha256": hashlib.sha256(archive.read_bytes()).hexdigest(),
                    "koreader_version": distribution.read("koreader/git-rev").decode("ascii").strip()}
        return {**metadata, "orders": states}, expected_stdout + expected_error


def measure(directory, archives, harness, write_logs=False):
    compared = {"oracle": ORACLE}
    for side, archive in archives.items():
        state, trace = replay(archive, harness, side == "base")
        log = directory / f"{side}.log"
        if write_logs:
            log.write_text(trace, encoding="utf-8")
        elif log.read_text(encoding="utf-8") != trace:
            raise ValueError(f"{side}: recorded sync trace differs from the fresh archive replay")
        compared[side] = state
    return compared


def build_row(directory, root, archives, harness):
    measured = measure(directory, archives, harness, write_logs=True)
    comparison = directory / "sync-reset.json"
    comparison.write_text(json.dumps(measured, indent=2) + "\n", encoding="utf-8")
    fixture = fixture_sha256(FIXTURES, harness)

    def evidence(side):
        failed = side == "base"
        result = {
            "status": "expected-fail" if failed else "pass",
            "command_or_steps": "tools/test-vocab-sync.lua --reset-only against the archived SQLite integration",
            "environment": "Host LuaJIT and SQLite with scripted local WebDAV transport",
            "log": describe(directory / f"{side}.log", root),
            "observables": [describe(archives[side], root)],
            "distribution_sha256": measured[side]["distribution_sha256"],
            "koreader_version": measured[side]["koreader_version"],
        }
        if failed:
            result["assertion"] = BASE_ASSERTION
        return result

    return {"contract": CONTRACT, "case": CASE, "profile": "host", "mode": "repair",
            "input": {"fixture_sha256": fixture}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root),
            "oracle_version": ORACLE, "normalization": [], "allowed_deltas": ALLOWED_DELTAS}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--base-zip", type=Path, required=True)
    parser.add_argument("--candidate-zip", type=Path, required=True)
    args = parser.parse_args()
    try:
        args.directory.mkdir(parents=True, exist_ok=True)
        harness = Path(__file__).resolve().parents[1]
        archives = {side: getattr(args, side + "_zip").resolve(strict=True) for side in ("base", "candidate")}
        print(json.dumps(build_row(args.directory, args.evidence_root.resolve(strict=True), archives, harness), indent=2))
    except (OSError, KeyError, ValueError, sqlite3.Error, zipfile.BadZipFile, subprocess.TimeoutExpired) as error:
        parser.exit(1, f"Vocabulary reset evidence failed: {error}\n")


if __name__ == "__main__":
    main()
