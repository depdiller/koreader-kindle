#!/usr/bin/env python3
"""Verify normal note persistence using the actual saved PDFs and sidecar state."""

import argparse
import hashlib
import json
from pathlib import Path
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ui_test import APPIMAGE_SHA256, PROFILES
from ui.check_pdf_repair import read_markup
from ui.check_pencil_repair import describe


CONTRACT = "notes.pdf-annotation"
CASE = "pdf-save-delete"
ORACLE = "pdf-note-persistence-v1"
FIXTURES = ("tools/ui_test.py", "tools/ui/pdf-selection.lua", "tools/ui/highlight.lua")
NOTE = "Reviewing the coast"
MARKER = "Coastal marker without PDF markup"
EXPECTED_SIDECAR = {
    "saved": ("1", NOTE, "lighten", "1", "4"),
    "text-removed": ("1", "nil", "lighten", "1", "4"),
    "deleted": ("0", "nil", "nil", "nil", "nil"),
    "marker": ("1", MARKER, "none", "1", "1"),
    "marker-deleted": ("0", "nil", "nil", "nil", "nil"),
    "contiguous-saved": ("1", NOTE, "lighten", "3", "4"),
    "contiguous-deleted": ("0", "nil", "nil", "nil", "nil"),
}
MARKUP = {"saved": ("1", "3", "4"), "text-removed": ("1", "3", "4"), "contiguous-saved": ("3", "4")}


def evidence_files(directory, side):
    run = directory / side
    names = ("profile.json", "pdf-note-persistence.tsv", *(f"pdf-note-{stage}.pdf" for stage in EXPECTED_SIDECAR))
    return run / "run.log", [run / name for name in names]


def read_run(directory, profile):
    metadata = json.loads((directory / "profile.json").read_bytes())
    if (metadata["profile"] != profile or
            (metadata["width"], metadata["height"], metadata["dpi"]) != PROFILES[profile] or
            metadata["appimage_sha256"] != APPIMAGE_SHA256[metadata["core"]][metadata["arch"]] or
            not metadata["pdf_selection"] or metadata.get("pdf_write_failure")):
        raise ValueError(f"{directory}: wrong PDF persistence fixture or renderer")
    log = (directory / "run.log").read_text(encoding="utf-8")
    if log.splitlines().count("KINDLE_UI_TEST_OK") != 1 or "stack traceback:" in log:
        raise ValueError(f"{directory}: PDF persistence scenario did not finish")
    fields = [line.split("\t") for line in (directory / "pdf-note-persistence.tsv").read_text(encoding="utf-8").splitlines()]
    if fields != [[stage, *values] for stage, values in EXPECTED_SIDECAR.items()]:
        raise ValueError(f"{directory}: persisted sidecar differs from the planned transitions")
    pdfs = {stage: read_markup(directory / f"pdf-note-{stage}.pdf", MARKUP.get(stage, ()), allow_popups=False)
            for stage in EXPECTED_SIDECAR}
    for stage, annotations in pdfs.items():
        contents = "" if stage == "text-removed" else NOTE
        for page, markup in annotations.items():
            if markup["contents"] != contents or markup["rich_contents"] or not markup["quads"]:
                raise ValueError(f"{directory}: incorrect note content or highlight on {stage}, page {page}")
    for page, saved in pdfs["saved"].items():
        cleared = pdfs["text-removed"][page]
        if any(cleared[key] != value for key, value in saved.items() if key != "contents"):
            raise ValueError(f"{directory}: clearing note text changed markup on page {page}")
    unmarked = (directory / "pdf-note-deleted.pdf").read_bytes()
    if any((directory / f"pdf-note-{stage}.pdf").read_bytes() != unmarked for stage in ("marker", "marker-deleted")):
        raise ValueError(f"{directory}: marker-only operation modified the PDF")
    return metadata, {"sidecar": fields, "markup": pdfs, "marker_preserved_pdf_bytes": True}


def measure(directory, profile):
    base, baseline = read_run(directory / "base", profile)
    candidate, actual = read_run(directory / "candidate", profile)
    keys = ("arch", "core", "appimage_sha256", "width", "height", "dpi")
    environment = {key: base[key] for key in keys}
    if any(candidate[key] != base[key] for key in keys):
        raise ValueError("Both PDF persistence runs must share the same renderer")
    if actual != baseline:
        raise ValueError("The PDF note or sidecar result differs from the base archive")
    revisions = {side: {key: entry[key] for key in ("source", "distribution_sha256")}
                 for side, entry in (("base", base), ("candidate", candidate))}
    return {"oracle": ORACLE, "profile": profile, "environment": environment, "revisions": revisions, **actual}


def build_row(directory, profile, root, harness):
    measured = measure(directory, profile)
    comparison = directory / "pdf-note-persistence.json"
    comparison.write_text(json.dumps(measured, indent=2) + "\n", encoding="utf-8")
    fixture = hashlib.sha256()
    for path in FIXTURES:
        fixture.update(hashlib.sha256((harness / path).read_bytes()).digest())

    def evidence(side):
        log, files = evidence_files(directory, side)
        env = measured["environment"]
        return {
            "status": "pass", "command_or_steps": "tools/ui_test.py --distribution-zip … --pdf-selection",
            "log": describe(log, root), "observables": [describe(file, root) for file in files],
            "distribution_sha256": measured["revisions"][side]["distribution_sha256"],
            "appimage_sha256": env["appimage_sha256"], "koreader_version": env["core"],
            "environment": f"Linux {env['arch']}, SDL {env['width']}x{env['height']} at {env['dpi']} DPI",
        }

    return {"contract": CONTRACT, "case": CASE, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": fixture.hexdigest()}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root),
            "oracle_version": ORACLE, "normalization": [], "allowed_deltas": []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--evidence-root", type=Path, required=True)
    args = parser.parse_args()
    try:
        print(json.dumps(build_row(args.directory, args.profile, args.evidence_root.resolve(strict=True),
                                   Path(__file__).resolve().parents[2]), indent=2))
    except (OSError, KeyError, ValueError, TypeError) as error:
        parser.exit(1, f"PDF persistence evidence failed: {error}\n")


if __name__ == "__main__":
    main()
