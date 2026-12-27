#!/usr/bin/env python3
"""Check launcher traces and replayed override composition against both release ZIPs."""

import argparse
import json
from pathlib import Path
import runpy
import subprocess
import sys
import tempfile
from zipfile import ZipFile

import dependencies
from check_build_composition import manifest
from delivery.proof.fixtures import BUILD_MODULES, LAUNCH_MODULES, UPDATE_MODULES, fixture_sha256
from regression_evidence import commit_id, file_inventory, read_json
from ui.check_pencil_repair import describe
from ui_test import checked_distribution

ROOT = dependencies.ROOT
CONTRACT = "release.input-overrides"
COMPOSITION = "apply-order-and-composition"
LAUNCHER = "launcher-and-ota"
COMMANDS = {
    COMPOSITION: ("tools/build.py", "tools/check_build_composition.py"),
    LAUNCHER: ("tools/test-kindle-launch.py", "tools/test-kual-update.py"),
}
CASES = {
    COMPOSITION: (*COMMANDS[COMPOSITION], *BUILD_MODULES),
    LAUNCHER: (*COMMANDS[LAUNCHER], *LAUNCH_MODULES, *UPDATE_MODULES),
}
ORACLE = "release-inputs-v1"
SIDES = ("base", "candidate")
PID_NORMALIZATION = "launcher.json:process_id,parent_process_id"
UPDATER_SUCCESS = b"KUAL release, start lock, preserved files, and interrupted recovery verified\n"


def evidence_paths(directory, case, side):
    if case == COMPOSITION:
        return directory / f"{side}-composition.json", ()
    return directory / f"{side}-launcher.json", (directory / f"{side}-upgrade.log",)


def check_launches(directory, archives):
    probe = runpy.run_path(str(ROOT / CASES[LAUNCHER][0]))
    archive_report, baseline_trace = {}, None
    for side in SIDES:
        archive = archives[side]
        log, (upgrade,) = evidence_paths(directory, LAUNCHER, side)
        archive_sha = checked_distribution(archive)
        summary = read_json(log)
        notice = "Exit KOReader and use KOReader → Update KOReader in KUAL."
        if summary["zipSha256"] != archive_sha or summary["otaMenuNotice"] != notice:
            raise ValueError(f"{side}: launcher trace has a different archive or update notice")
        with ZipFile(archive) as bundle:
            probe["verify_menu"](json.loads(bundle.read(probe["MENU"])))
            version = bundle.read("koreader/git-rev").decode().strip()
        cases = summary["cases"]
        expected = {"voyage-reader-restart", "manual-start-existing-profile"}
        for label in ("normal", "without-framework"):
            expected.update(label + suffix for suffix in ("", "-old-reader-refusal", "-reader-failure", "-pending-ota-refusal"))
        if set(cases) != expected:
            raise ValueError(f"{side}: incomplete offline launcher trace")
        normalized = {}
        for case, records in cases.items():
            commands = []
            for name, pid, parent, *arguments in records:
                if int(pid) <= 1 or int(parent) <= 0:
                    raise ValueError(f"{side}/{case}: invalid process identifier")
                commands.append([name, *arguments])
            if case.endswith("-old-reader-refusal"):
                if ([command[0] for command in commands] != ["pidof"] + ["eips"] * 6
                        or "Exit KOReader before continuing." not in commands[1]):
                    raise ValueError(f"{side}/{case}: an existing reader was not protected")
            elif case.endswith("-pending-ota-refusal"):
                if ([command[0] for command in commands] != ["pidof", "usleep", "fbink"] * 2 or
                        not all("An official KOReader OTA" in commands[index][-1] for index in (2, 5))):
                    raise ValueError(f"{side}/{case}: pending official OTA was not protected")
            else:
                halted = case.startswith("without-framework") or case == "manual-start-existing-profile"
                probe["verify_framework_commands"](commands, halted, 2 if case == "voyage-reader-restart" else 1)
            normalized[case] = commands
        if baseline_trace is not None and normalized != baseline_trace:
            raise ValueError("Both archives must use the same commands and order")
        baseline_trace = normalized
        actual = subprocess.check_output([sys.executable, "-B", str(ROOT / CASES[LAUNCHER][1]), str(archive)], cwd=ROOT)
        if upgrade.read_bytes() != UPDATER_SUCCESS or actual != UPDATER_SUCCESS:
            raise ValueError(f"{side}: updater recovery did not pass on this archive")
        archive_report[side] = {"distribution_sha256": archive_sha, "koreader_version": version}
    return {"oracle": ORACLE, "case": LAUNCHER, "archives": archive_report, "commands": baseline_trace}


def check_composition(directory, archives, revisions, replay):
    measured = {}
    if replay:
        with tempfile.TemporaryDirectory(prefix="verified-kindlepkg-") as work:
            output = Path(work)
            command = [sys.executable, "-B", str(ROOT / CASES[COMPOSITION][1]),
                       "--base", revisions["base"], "--candidate", revisions["candidate"],
                       "--output", str(output)]
            subprocess.run(command, cwd=ROOT, check=True, stdout=subprocess.DEVNULL)
            measured = {side: read_json(evidence_paths(output, COMPOSITION, side)[0]) for side in SIDES}
    archive_report = {}
    for side in SIDES:
        archive = archives[side]
        recorded = read_json(evidence_paths(directory, COMPOSITION, side)[0])
        if replay and recorded != measured[side]:
            raise ValueError(f"{side}: composition differs from the independently rebuilt archives")
        digest = checked_distribution(archive)
        if recorded["revision"] != revisions[side] or recorded["builds"]["distribution"]["distribution_sha256"] != digest:
            raise ValueError(f"{side}: composition was measured on a different commit or ZIP")
        manifest(archive, file_inventory(archive))
        with ZipFile(archive) as bundle:
            version = bundle.read("koreader/git-rev").decode().strip()
        archive_report[side] = {"distribution_sha256": digest, "koreader_version": version,
                                "variants": {variant: data["files"] for variant, data in recorded["builds"].items()}}
    return {"oracle": ORACLE, "case": COMPOSITION, "archives": archive_report}


def measure(directory, case, archives, revisions, replay=False):
    if case == COMPOSITION:
        return check_composition(directory, archives, revisions, replay)
    return check_launches(directory, archives)


def build_row(directory, root, case, archives, revisions):
    result = measure(directory, case, archives, revisions)
    comparison = directory / f"{case}.json"
    comparison.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
    fixture = fixture_sha256(CASES[case], ROOT)

    def evidence(side):
        log, files = evidence_paths(directory, case, side)
        return {
            "status": "pass", "command_or_steps": " and ".join(COMMANDS[case]),
            "log": describe(log, root), "observables": [describe(file, root) for file in (*files, archives[side])],
            **{name: result["archives"][side][name] for name in ("distribution_sha256", "koreader_version")},
            "environment": "Linux Docker without network" if case == LAUNCHER else "Git archive and clean staging",
        }

    return {"contract": CONTRACT, "case": case, "profile": "host", "mode": "parity",
            "input": {"fixture_sha256": fixture}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root), "oracle_version": ORACLE,
            "normalization": [PID_NORMALIZATION] if case == LAUNCHER else [], "allowed_deltas": []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--evidence-root", type=Path, required=True)
    for side in SIDES:
        parser.add_argument(f"--{side}", required=True)
        parser.add_argument(f"--{side}-zip", type=Path, required=True)
    args = parser.parse_args()
    archives = {side: getattr(args, f"{side}_zip").resolve(strict=True) for side in SIDES}
    revisions = {side: commit_id(getattr(args, side)) for side in SIDES}
    for case in CASES:
        row = build_row(args.directory, args.evidence_root.resolve(strict=True), case, archives, revisions)
        (args.directory / f"{case}-row.json").write_text(json.dumps(row, indent=2) + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
