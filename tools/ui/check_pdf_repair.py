#!/usr/bin/env python3
"""Verify book-note failure, cancellation and retry from independent PDF reads."""

import argparse
import hashlib
import json
from pathlib import Path
import re

from pypdf import PdfReader

if __package__:
    from .check_pencil_repair import describe, tsv
else:
    from check_pencil_repair import describe, tsv


ORACLE = "pdf-note-rollback-v1"
FIXTURES = ("tools/ui_test.py", "tools/ui/pdf-selection.lua", "tools/ui/highlight.lua", "tools/ui/check_pdf_repair.py")
ASSERTIONS = {
    "cancel": "PDF_PARTIAL_PAGE_WRITE_PERSISTED",
    "retry": "PDF_PARTIAL_PAGE_WRITE_BEFORE_RETRY",
}
ALLOWED_DELTAS = ["failed-pdf-pages-restored"]
PAGES = ("1", "3", "4")
STATES = ("seeded", "after-failure", "reopened")
PDFS = tuple(f"pdf-write-{state}.pdf" for state in STATES)
ARTIFACTS = ("profile.json", "pdf-write.tsv", *PDFS)
PHASES = ("before", "after")
METADATA_KEYS = ("source", "distribution_sha256", "appimage_sha256", "core", "profile", "width", "height", "dpi", "arch")
DRAFT = "Draft for all pages"
PREVIOUS_SIDECAR = "Original note in sidecar"


def read_markup(path, expected_pages=PAGES, allow_popups=True):
    reader = PdfReader(path, strict=True)
    if len(reader.pages) != 4:
        raise ValueError(f"{path}: missing pages")
    annotations = {}
    for number, page in enumerate(reader.pages, 1):
        for reference in page.get("/Annots", []):
            annot = reference.get_object()
            if allow_popups and annot["/Subtype"] == "/Popup":
                continue
            key = str(number)
            if annot["/Subtype"] != "/Highlight" or key in annotations:
                raise ValueError(f"{path}: unexpected annotation on page {number}")
            appearance = annot["/AP"].get("/N") if "/AP" in annot else None
            annotations[key] = {
                "contents": str(annot.get("/Contents", "")),
                "author": str(annot.get("/T", "")),
                "rich_contents": str(annot.get("/RC", "")),
                "identity": reference.idnum,
                "quads": [float(x) for x in annot["/QuadPoints"]],
                "appearance_sha256": hashlib.sha256(appearance.get_object().get_data()).hexdigest() if appearance else None,
            }
    if tuple(annotations) != expected_pages:
        raise ValueError(f"{path}: unexpected highlight pages {list(annotations)}, expected {list(expected_pages)}")
    return annotations


def read_run(directory, phase, action):
    profile = json.loads((directory / "profile.json").read_bytes())
    for name in ("source", "distribution_sha256", "appimage_sha256"):
        length = 40 if name == "source" else 64
        if not re.fullmatch(rf"[0-9a-f]{{{length}}}", profile.get(name, "")):
            raise ValueError(f"{directory}: missing {name}")
    if not profile["pdf_selection"] or profile["pdf_write_failure"] != f"{phase}-{action}":
        raise ValueError(f"{directory}: unexpected fault scenario")
    rows = tsv(directory / "pdf-write.tsv", ["page", "seeded", "failed", "reopened"], [*PAGES, "sidecar"])
    expected = [PREVIOUS_SIDECAR, PREVIOUS_SIDECAR, PREVIOUS_SIDECAR if action == "cancel" else DRAFT]
    if rows["sidecar"] != expected:
        raise ValueError(f"{directory}: sidecar did not follow the expected transaction")
    measurements = dict(zip(STATES, (read_markup(directory / name) for name in PDFS), strict=True))
    for page in PAGES:
        actual = [measurements[state][page]["contents"] for state in STATES]
        if rows[page] != actual or actual[0] != f"Original content on page {page}":
            raise ValueError(f"{directory}: Lua and PDF parser disagree on page {page}")
        for state in ("after-failure", "reopened"):
            for name in ("identity", "quads", "author"):
                if measurements[state][page][name] != measurements["seeded"][page][name]:
                    raise ValueError(f"{directory}: changed {name} on page {page}")
    return profile, (directory / "run.log").read_text(errors="replace"), measurements


def compare(directory, action):
    results = {}
    profiles = {}
    for phase in PHASES:
        for side in ("base", "candidate"):
            run = directory / f"{side}-{phase}-{action}"
            profile, log, pdfs = read_run(run, phase, action)
            passed = "KINDLE_UI_TEST_OK" in log.splitlines()
            failed_at_assertion = ASSERTIONS[action] in log
            if (passed, failed_at_assertion) != (side == "candidate", side == "base"):
                raise ValueError(f"{run}: wrong renderer outcome")
            seeded, failed, reopened = (pdfs[state] for state in STATES)
            changed = [page for page in PAGES if failed[page]["contents"] != seeded[page]["contents"]]
            expected = [] if side == "candidate" else ["1"] if phase == "before" else ["1", "3"]
            if changed != expected or any(failed[page]["contents"] != DRAFT for page in changed):
                raise ValueError(f"{run}: unexpected pages after failed Save")
            if side == "candidate" and failed != seeded:
                raise ValueError(f"{run}: failed Save affected annotation fields or appearance")
            if action == "cancel":
                if reopened != failed:
                    raise ValueError(f"{run}: Cancel altered the PDF markup")
            elif any(page["contents"] != DRAFT or page["rich_contents"] for page in reopened.values()):
                raise ValueError(f"{run}: successful retry did not persist the new note")
            data = {field: profile[field] for field in METADATA_KEYS}
            if profile.get("pdf_note_wrapper_sha256"):
                data["pdf_note_wrapper_sha256"] = profile["pdf_note_wrapper_sha256"]
            if side == "candidate" and not re.fullmatch("[0-9a-f]{64}", data.get("pdf_note_wrapper_sha256", "")):
                raise ValueError(f"{run}: missing the verified desktop wrapper")
            if profiles.setdefault(side, data) != data:
                raise ValueError(f"{run}: different environment or artifacts in the two fault phases")
            results[f"{side}-{phase}"] = {"changed_on_failure": changed, "annotations": pdfs}
    environments = ("appimage_sha256", "core", "profile", "width", "height", "dpi", "arch")
    if any(profiles["base"][key] != profiles["candidate"][key] for key in environments):
        raise ValueError("Both runs must use the same renderer and profile")
    return {
        "oracle": ORACLE, "action": action, "profile": profiles["candidate"]["profile"],
        **profiles, "results": results,
    }


def evidence_files(directory, side, action):
    before, after = (directory / f"{side}-{phase}-{action}" for phase in PHASES)
    return after / "run.log", [before / "run.log", *(path / name for path in (before, after) for name in ARTIFACTS)]


def build_row(directory, action, comparison, root):
    data = compare(directory, action)
    comparison.write_text(json.dumps(data, indent=2) + "\n")

    def evidence(side):
        profile = data[side]
        log, files = evidence_files(directory, side, action)
        result = {
            "status": "expected-fail" if side == "base" else "pass",
            "command_or_steps": f"tools/ui_test.py --distribution-zip … --pdf-selection --pdf-write-failure before-{action}/after-{action}",
            "log": describe(log, root),
            "observables": [describe(path, root) for path in files],
            "distribution_sha256": profile["distribution_sha256"],
            "appimage_sha256": profile["appimage_sha256"],
            "koreader_version": profile["core"],
            "environment": f"Linux {profile['arch']}, SDL {profile['width']}x{profile['height']} at {profile['dpi']} DPI",
        }
        if side == "base":
            result["assertion"] = ASSERTIONS[action]
        return result

    harness = Path(__file__).resolve().parents[2]
    fixture = hashlib.sha256()
    for filename in FIXTURES:
        fixture.update(hashlib.sha256((harness / filename).read_bytes()).digest())
    return {
        "contract": "notes.pdf-partial-write", "case": f"fail-then-{action}", "profile": data["profile"], "mode": "repair",
        "input": {"fixture_sha256": fixture.hexdigest()},
        "base": evidence("base"), "candidate": evidence("candidate"), "comparison": describe(comparison, root),
        "oracle_version": ORACLE, "normalization": [], "allowed_deltas": ALLOWED_DELTAS,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("action", choices=ASSERTIONS)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--comparison", type=Path, required=True)
    args = parser.parse_args()
    try:
        print(json.dumps(build_row(args.directory, args.action, args.comparison, args.evidence_root.resolve(strict=True)),
                         indent=2))
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"PDF repair evidence failed: {error}\n")


if __name__ == "__main__":
    main()
