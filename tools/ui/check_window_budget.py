#!/usr/bin/env python3
"""Verify the repeated window resource measurements for two archived revisions."""

import argparse
import csv
import hashlib
import json
import math
from pathlib import Path
import statistics
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ui_test import APPIMAGE_SHA256, PROFILES
from ui.check_pencil_repair import describe


CONTRACT = "runtime.resource-budget"
CASE = "cycles-after-warmup"
ORACLE = "window-budget-v1"
FIXTURES = ("tools/ui_test.py", "tools/ui/lifecycle.lua", "tools/ui/highlight.lua")
FIELDS = ("round", "rss_kib", "lua_kib", "open_fds", "retained_widgets", "child_processes", "cycle_ms")
LOG_MARKERS = (
    "Page preview retry, obsolete result and rotation passed",
    "Stock PageBrowser rendered a tile, preserved reading position and released its requests",
    "Measured 10 warmup and 100 window lifecycle cycles",
)
# These are Linux runner allowances. Samples include resident/native allocations and Lua GC.
ALLOWANCES = {"rss_p90_kib": (8192, 0.10), "lua_p90_kib": (512, 0.10), "cycle_p90_ms": (25, 0.20)}


def read_run(directory, profile):
    metadata = json.loads((directory / "profile.json").read_bytes())
    if (metadata["profile"] != profile or
            (metadata["width"], metadata["height"], metadata["dpi"]) != PROFILES[profile] or
            metadata["appimage_sha256"] != APPIMAGE_SHA256[metadata["core"]][metadata["arch"]] or
            metadata["lifecycle_cycles"] != 110 or metadata.get("lifecycle_budget") is not True):
        raise ValueError(f"{directory}: wrong window budget fixture or renderer")
    log = (directory / "run.log").read_text(encoding="utf-8")
    if any(log.count(marker) != 1 for marker in LOG_MARKERS) or "stack traceback:" in log:
        raise ValueError(f"{directory}: window and page preview checks did not finish")
    with (directory / "dialog-memory.tsv").open(newline="", encoding="utf-8") as file:
        reader = csv.DictReader(file, delimiter="\t")
        rows = list(reader)
        if tuple(reader.fieldnames or ()) != FIELDS:
            raise ValueError(f"{directory}: unexpected window measurements")
    if [row["round"] for row in rows] != [str(i) for i in range(111)] + ["final"]:
        raise ValueError(f"{directory}: expected 10 warmup and 100 measured cycles plus final cleanup")

    samples = rows[11:-1]
    measured = [rows[10], *samples, rows[-1]]
    fd_count = int(measured[0]["open_fds"])
    if fd_count <= 0 or any(int(row["open_fds"]) != fd_count for row in measured):
        raise ValueError(f"{directory}: open descriptor count grew after warmup")
    if any(int(row["retained_widgets"]) or int(row["child_processes"]) for row in measured):
        raise ValueError(f"{directory}: a closed widget or child process was retained")

    def metric(name):
        values = [float(row[name]) for row in samples]
        if any(not math.isfinite(value) or value <= 0 for value in values):
            raise ValueError(f"{directory}: invalid {name} sample")
        return values

    def p90(values):
        return sorted(values)[89]

    rss = metric("rss_kib")
    lua = metric("lua_kib")
    resource = {"rss_p90_kib": p90(rss), "lua_p90_kib": p90(lua),
                "cycle_p90_ms": p90(metric("cycle_ms")), "open_fds": fd_count,
                "after_cleanup": {field: float(rows[-1][field]) for field in ("rss_kib", "lua_kib")}}
    for name, values, field in (("rss_p90_kib", rss, "rss_kib"), ("lua_p90_kib", lua, "lua_kib")):
        earlier = statistics.median(values[:25])
        absolute, fraction = ALLOWANCES[name]
        limit = earlier + max(absolute, earlier * fraction)
        if (statistics.median(values[-25:]) > limit
                or not math.isfinite(resource["after_cleanup"][field])
                or not 0 < resource["after_cleanup"][field] <= limit):
            raise ValueError(f"{directory}: {field} grew beyond the lifecycle allowance")
    return metadata, resource


def evidence_files(directory, side):
    first, second = (directory / f"{side}-{number}" for number in (1, 2))
    names = ("profile.json", "dialog-memory.tsv")
    return first / "run.log", [second / "run.log", *(folder / name for folder in (first, second) for name in names)]


def measure(directory, profile):
    runs = {side: [read_run(directory / f"{side}-{number}", profile) for number in (1, 2)]
            for side in ("base", "candidate")}
    metadata = runs["base"][0][0]
    environment = {key: metadata[key] for key in ("profile", "width", "height", "dpi", "arch", "core", "appimage_sha256")}
    revisions = {}
    for side, side_runs in runs.items():
        revisions[side] = {key: side_runs[0][0][key] for key in ("source", "distribution_sha256")}
        for profile_data, _ in side_runs:
            if any(profile_data[key] != value for key, value in (environment | revisions[side]).items()):
                raise ValueError("Both runs of each archive must share profile, renderer, revision and ZIP")

    summary = {side: [values for _, values in sides] for side, sides in runs.items()}
    fd_counts = {run["open_fds"] for repeats in summary.values() for run in repeats}
    if len(fd_counts) != 1:
        raise ValueError("The archives leave different numbers of open file descriptors")
    limits = {}
    for metric, (absolute, fraction) in ALLOWANCES.items():
        base = max(run[metric] for run in summary["base"])
        limit = base + max(absolute, base * fraction)
        if max(run[metric] for run in summary["candidate"]) > limit:
            raise ValueError(f"The candidate exceeds the base window budget for {metric} ({limit:.1f})")
        limits[metric] = limit
    return {"oracle": ORACLE, "profile": profile, "environment": environment, "revisions": revisions,
            "repeats": summary, "limits": limits}


def build_row(directory, profile, root, harness):
    measured = measure(directory, profile)
    comparison = directory / "window-budget.json"
    comparison.write_text(json.dumps(measured, indent=2) + "\n", encoding="utf-8")
    fixture = hashlib.sha256()
    for path in FIXTURES:
        fixture.update(hashlib.sha256((harness / path).read_bytes()).digest())

    def evidence(side):
        log, files = evidence_files(directory, side)
        environment = measured["environment"]
        return {
            "status": "pass",
            "command_or_steps": "2 runs of tools/ui_test.py --distribution-zip … --lifecycle 110 --lifecycle-budget",
            "log": describe(log, root), "observables": [describe(file, root) for file in files],
            "distribution_sha256": measured["revisions"][side]["distribution_sha256"],
            "appimage_sha256": environment["appimage_sha256"], "koreader_version": environment["core"],
            "environment": f"Linux {environment['arch']}, SDL {environment['width']}x{environment['height']} at {environment['dpi']} DPI",
        }

    return {"contract": CONTRACT, "case": CASE, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": fixture.hexdigest()}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root),
            "oracle_version": ORACLE, "normalization": [], "allowed_deltas": []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--profile", choices=("paperwhite12", "paperwhite12-landscape"), required=True)
    parser.add_argument("--evidence-root", type=Path, required=True)
    args = parser.parse_args()
    try:
        print(json.dumps(build_row(args.directory, args.profile, args.evidence_root.resolve(strict=True),
                                   Path(__file__).resolve().parents[2]), indent=2))
    except (OSError, KeyError, ValueError, TypeError) as error:
        parser.exit(1, f"Window budget evidence failed: {error}\n")


if __name__ == "__main__":
    main()
