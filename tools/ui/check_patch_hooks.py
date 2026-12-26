#!/usr/bin/env python3
"""Verify actual patch execution and plugin ownership across reader reconstruction."""

import argparse
import csv
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import sys
from zipfile import ZipFile

from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ui.check_pencil_repair import describe
from ui_test import APPIMAGE_SHA256, PROFILES, checked_distribution

ORACLE = "patch-hooks-v1"
CONTRACT = "runtime.patch-hooks"
CASE = "order-and-repeat"
FIXTURES = ("tools/ui_test.py", "tools/test-patch-hooks.py",
            "tools/ui/patch-hooks-bootstrap.lua", "tools/ui/patch-hooks.lua")
SHIM = "2--hook-audit.lua"
NEIGHBORS = ("2--local-check.lua", "298-local-check.lua")
TAIL = "299-ui-test.lua"
MODES = ("clean", "legacy")
OWNERS = ("book-a", "library", "book-b")
HISTORICAL = "32335ffe8b81827dc6cb5f74f382a474c0b8328d"
REGISTRATIONS = (
    ("koassistant", "23-koa-popup.lua"),
    ("vocabbuilder", "27-vocab-anki.lua"),
)


def expected_trace(source):
    registrations = list(REGISTRATIONS)
    if source == HISTORICAL:
        registrations.insert(1, ("vocabbuilder", "26-vocab-notes.lua"))
    trace = [("local", "book-a", "patch", NEIGHBORS[0])]
    trace.extend(("register", "book-a", plugin, file) for plugin, file in registrations)
    trace.append(("local", "book-a", "patch", NEIGHBORS[1]))
    for owner in OWNERS:
        if owner == "library":
            trace.append(("close", owner, "reader", "nil"))
        for plugin in ("koassistant", "vocabbuilder"):
            trace.append(("construct", owner, plugin, "original-once"))
            trace.extend(("callback", owner, plugin, file) for name, file in registrations if name == plugin)
        trace.append(("ready", owner, "window", "correct-owner"))
    trace.append(("close", "cleanup", "reader", "false"))
    return trace


def order(archive):
    with ZipFile(archive) as bundle:
        patches = []
        for name in bundle.namelist():
            path = PurePosixPath(name)
            if path.parent.as_posix() == "koreader/patches" and re.fullmatch(r"[12]\d*-.+\.lua", path.name):
                patches.append(path.name)
    if not patches or {SHIM, TAIL, *NEIGHBORS}.intersection(patches):
        raise ValueError(f"{archive}: invalid packaged patch list")
    return sorted([*patches, SHIM, *NEIGHBORS, TAIL],
                  key=lambda name: (int(name[0]), int(name.partition("-")[0]), name.partition("-")[2]))


def evidence_files(directory, side, archive):
    clean, legacy = (directory / side / mode for mode in MODES)
    return clean / "run.log", [
        archive, legacy / "run.log", *(folder / name for folder in (clean, legacy)
                              for name in ("profile.json", "patch-hooks.tsv", "memory.tsv", "highlight.png")),
    ]


def measure(directory, profile, archives):
    width, height, dpi = PROFILES[profile]
    environment, observations = None, {}
    for side, archive in archives.items():
        expected_order = order(archive)
        digest = checked_distribution(archive)
        observations[side] = {}
        for mode in MODES:
            folder = directory / side / mode
            metadata = json.loads((folder / "profile.json").read_bytes())
            identity = {field: metadata[field] for field in
                        ("profile", "width", "height", "dpi", "arch", "core", "appimage_sha256")}
            if (identity["profile"] != profile or (identity["width"], identity["height"], identity["dpi"]) != (width, height, dpi)
                    or identity["appimage_sha256"] != APPIMAGE_SHA256[identity["core"]][identity["arch"]]
                    or environment is not None and environment != identity):
                raise ValueError(f"{folder}: renderer or viewport changed")
            environment = identity
            if (metadata["distribution_sha256"] != digest or metadata["legacy_russian_ui"] != (mode == "legacy")
                    or metadata["cycles"] != len(OWNERS)):
                raise ValueError(f"{folder}: wrong archive or profile history")
            if mode != MODES[0] and metadata["source"] != observations[side][MODES[0]]["source"]:
                raise ValueError(f"{folder}: mixed source checkouts")
            log = (folder / "run.log").read_text(encoding="utf-8")
            applied = re.findall(r"Applying patch: [^\n]*/patches/([^/\s]+\.lua)\s*$", log, re.MULTILINE)
            if applied != expected_order or log.count("KINDLE_UI_TEST_OK") != 1 or "Patching failed:" in log:
                raise ValueError(f"{folder}: wrong patch order or failed scenario")
            with (folder / "patch-hooks.tsv").open(newline="", encoding="utf-8") as file:
                header, *rows = [tuple(row) for row in csv.reader(file, delimiter="\t")]
            if header != ("event", "stage", "owner", "detail") or rows != expected_trace(metadata["source"]):
                raise ValueError(f"{folder}: wrong plugin registration, construction, or ownership trace")
            with (folder / "memory.tsv").open(newline="", encoding="utf-8") as file:
                table = csv.DictReader(file, delimiter="\t")
                samples = list(table)
            if (tuple(table.fieldnames or ()) != ("stage", "rss_kib", "lua_kib")
                    or tuple(sample["stage"] for sample in samples) != OWNERS
                    or any(not (int(sample["rss_kib"]) > 0 and 0 < float(sample["lua_kib"]) < float("inf"))
                           for sample in samples)):
                raise ValueError(f"{folder}: missing measurements for a real window")
            with Image.open(folder / "highlight.png") as image:
                gray = image.convert("L")
                if gray.size != (width, height) or gray.getextrema()[0] == gray.getextrema()[1]:
                    raise ValueError(f"{folder}: missing rendered book B")
                pixels = hashlib.sha256(gray.tobytes()).hexdigest()
            observations[side][mode] = {"source": metadata["source"], "distribution_sha256": digest,
                                         "loaded": applied, "book_b_pixels": pixels}
    for mode in MODES:
        baseline, candidate = (observations[side][mode] for side in ("base", "candidate"))
        if baseline["book_b_pixels"] != candidate["book_b_pixels"]:
            raise ValueError(f"{directory}: rebuilding the reader changed the rendered book in {mode}")
    return {"oracle": ORACLE, "environment": environment, "runs": observations}


def build_row(directory, profile, root, archives):
    measured = measure(directory, profile, archives)
    comparison = directory / "patch-hooks.json"
    comparison.write_text(json.dumps(measured, indent=2) + "\n", encoding="utf-8")
    sha = hashlib.sha256()
    for path in FIXTURES:
        sha.update(hashlib.sha256((Path(__file__).resolve().parents[2] / path).read_bytes()).digest())

    def evidence(side):
        log, files = evidence_files(directory, side, archives[side])
        env = measured["environment"]
        return {
            "status": "pass", "command_or_steps": "tools/test-patch-hooks.py with clean and migrated settings",
            "log": describe(log, root), "observables": [describe(file, root) for file in files],
            "distribution_sha256": measured["runs"][side]["clean"]["distribution_sha256"],
            "appimage_sha256": env["appimage_sha256"], "koreader_version": env["core"],
            "environment": f"Linux {env['arch']}, SDL {env['width']}x{env['height']} at {env['dpi']} DPI",
        }

    return {"contract": CONTRACT, "case": CASE, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": sha.hexdigest()}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root),
            "oracle_version": ORACLE, "normalization": [], "allowed_deltas": []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--base-zip", type=Path, required=True)
    parser.add_argument("--candidate-zip", type=Path, required=True)
    args = parser.parse_args()
    archives = {"base": args.base_zip, "candidate": args.candidate_zip}
    try:
        row = build_row(args.directory, args.profile, args.evidence_root.resolve(strict=True), archives)
        print(json.dumps(row, indent=2))
    except (OSError, KeyError, ValueError, TypeError) as error:
        parser.exit(1, f"Patch hook evidence failed: {error}\n")


if __name__ == "__main__":
    main()
