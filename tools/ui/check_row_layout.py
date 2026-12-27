#!/usr/bin/env python3
"""Measure row allocation, navigation, rating dividers and quick panels from exact ZIPs."""

import argparse
from contextlib import redirect_stdout
import hashlib
import json
from pathlib import Path
import subprocess
import sys
import tempfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from delivery.proof.fixtures import fixture_sha256
import ui_test
from ui import check_assistant_integration as assistant
from ui import check_rendered_geometry as geometry
from ui.check_pencil_repair import describe
from ui.row_allocations import FIXTURE as ROW_FIXTURE, replay_allocations
from ui.observations.row_geometry import dictionary_rows, quick_rows, review_rows


CONTRACT = "ui.row-layout"
ORACLE = "action-row-layout-v1"
HOST, DICTIONARY, REVIEW, QUICK = CASES = (
    "allocations-and-thresholds", "dictionary-navigation", "review-rating-inset", "assistant-quick-grid",
)
FIXTURES = {
    HOST: (ROW_FIXTURE,),
    DICTIONARY: ("tools/ui_test.py", "tools/ui/dictionary-navigation.lua", "tools/ui/action-geometry.lua"),
    REVIEW: geometry.VOCABULARY,
    QUICK: (*assistant.FIXTURES, "tools/ui/assistant-chat.lua", "tools/ui/menu-design.lua"),
}
NORMALIZATIONS = {case: [] for case in CASES}
NORMALIZATIONS[DICTIONARY] = ["dictionary:row-origin"]
SIDES = ("base", "candidate")
ROOT = ui_test.ASSETS.parents[1]


def fixture_digest(case):
    return fixture_sha256(FIXTURES[case])


def require_shared_input(case, stamp):
    if case not in (QUICK, REVIEW):
        return
    if stamp.get("cycles") != 3 or stamp.get("legacy_russian_ui") is not False:
        raise ValueError(f"{case}: expected the complete three-cycle English run")
    if case == QUICK and (stamp.get("assistant_chat") != "en" or stamp.get("assistant_stream") is not False):
        raise ValueError("Quick Actions require the English chat")
    if case == REVIEW and stamp.get("vocabulary") != "definition":
        raise ValueError("Review requires the definition scenario")


def measure(directory, case, profile, archives, refs, root, write=False):
    runs, outcomes = {}, {}
    for side in SIDES:
        folder = directory / side
        archive = archives[side]
        digest = ui_test.checked_distribution(archive)
        if case == HOST:
            log = directory / f"{side}.tsv"
            raw = replay_allocations(archive)
            if write:
                log.write_bytes(raw)
            if log.read_bytes() != raw:
                raise ValueError(f"{side}: threshold results differ from exact replay")
            files, state = [archive], {"trace": hashlib.sha256(raw).hexdigest(), "checks": 139}
            metadata = {"core": "v2025.10", "arch": "LuaJIT", "distribution_sha256": digest}
        else:
            log = folder / "run.log"
            metadata = geometry.archive_metadata(folder, profile, None)
            if (metadata["source"], metadata["distribution_sha256"]) != (refs[side], digest):
                raise ValueError(f"{side}: wrong exact renderer installation")
            require_shared_input(case, metadata)
            inspector = {DICTIONARY: dictionary_rows, REVIEW: review_rows, QUICK: quick_rows}[case]
            state, files = inspector(folder, profile)
            files.append(folder / "profile.json")
            if case == QUICK:
                fallback = folder / "fallback"
                observed = assistant.inspect_actions(fallback, profile)
                if (observed.metadata["source"], observed.metadata["distribution_sha256"]) != (refs[side], digest):
                    raise ValueError(f"{side}: wrong standalone fallback installation")
                state["standalone"] = {"state": observed.state, "frames": observed.frames}
                fallback_log, fallback_files = assistant.evidence_files(folder, assistant.ACTION_CASE, "fallback")
                files.extend((fallback_log, *fallback_files))
        runs[side] = {
            "status": "pass", "command_or_steps": f"tools/ui/check_row_layout.py {case} {profile}",
            "log": describe(log, root), "observables": [describe(path, root) for path in files],
            "distribution_sha256": digest, "koreader_version": metadata["core"],
            "environment": "Host LuaJIT" if case == HOST else f"Linux {metadata['arch']} SDL {profile}",
        }
        if case != HOST:
            runs[side]["appimage_sha256"] = metadata["appimage_sha256"]
        outcomes[side] = state
    if outcomes["base"] != outcomes["candidate"]:
        raise ValueError(f"{case}: measured layout differs across ZIPs")
    return runs, {"oracle": ORACLE, "case": case, "profile": profile, "observed": outcomes["candidate"]}


def build_row(directory, case, profile, archives, refs, root, write=False):
    runs, measured = measure(directory, case, profile, archives, refs, root, write)
    comparison = directory / (case + ".json")
    if write:
        comparison.write_text(json.dumps(measured, ensure_ascii=False, indent=2) + "\n")
    if json.loads(comparison.read_bytes()) != json.loads(json.dumps(measured)):
        raise ValueError(f"{case}: stale comparison")
    return {
        "contract": CONTRACT, "case": case, "profile": profile, "mode": "parity",
        "input": {"fixture_sha256": fixture_digest(case)}, "base": runs["base"], "candidate": runs["candidate"],
        "comparison": describe(comparison, root), "oracle_version": ORACLE,
        "normalization": NORMALIZATIONS[case], "allowed_deltas": [],
    }


def run_dictionary(archive, ref, profile, appimage, output):
    with tempfile.TemporaryDirectory(prefix="kindlehf-dictionary-assets-") as work:
        assets = Path(work)
        original = ui_test.ASSETS
        for path in original.iterdir():
            source = original / "dictionary-navigation.lua" if path.name == "vocabulary.lua" else path
            (assets / path.name).symlink_to(source)
        ui_test.ASSETS = assets
        try:
            original_argv = sys.argv
            try:
                sys.argv = ["ui_test.py", "--appimage", str(appimage), "--ref", ref, "--distribution-zip", str(archive),
                            "--profile", profile, "--vocabulary", "manual", "--output", str(output)]
                with redirect_stdout(sys.stderr):
                    ui_test.main()
            finally:
                sys.argv = original_argv
        finally:
            ui_test.ASSETS = original


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--case", choices=CASES, required=True)
    parser.add_argument("--profile", choices=("host", *ui_test.PROFILES), required=True)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--appimage", type=Path, help="execute Dictionary before comparing")
    for side in SIDES:
        parser.add_argument("--" + side, required=True)
        parser.add_argument("--" + side + "-zip", required=True, type=Path)
    args = parser.parse_args()
    archives = {side: getattr(args, side + "_zip").resolve(strict=True) for side in SIDES}
    refs = {side: ui_test.git("rev-parse", "--verify", getattr(args, side) + "^{commit}").decode().strip()
            for side in SIDES}
    try:
        if (args.profile == "host") != (args.case == HOST):
            raise ValueError("Only the threshold allocations case uses a host profile")
        if args.appimage:
            if args.case != DICTIONARY:
                raise ValueError("--appimage executes the Dictionary route only")
            for side in SIDES:
                run_dictionary(archives[side], refs[side], args.profile, args.appimage, args.directory / side)
        print(json.dumps(build_row(args.directory, args.case, args.profile, archives, refs,
                                   args.evidence_root.resolve(strict=True), write=True), ensure_ascii=False, indent=2))
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Row layout evidence failed: {error}\n")


if __name__ == "__main__":
    main()
