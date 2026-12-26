#!/usr/bin/env python3
"""Exercise the custom action editor and cold offline request on an exact distribution."""

import argparse
import hashlib
import json
from pathlib import Path
import platform
import re
import subprocess
import sys
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test
from ui.check_pencil_repair import describe

FIXTURE = ui_test.ASSETS / "assistant-action-edit.lua"
FILES = (Path(ui_test.__file__), ui_test.ASSETS / "koassistant-four-actions.lua", FIXTURE, Path(__file__),
         Path(__file__).resolve().parents[1] / "test-koassistant-backup-restore.lua")
CONTRACT = "assistant.action-repair"
CASE = "custom-action-rename"
ORACLE = "assistant-action-edit-v1"
ASSERTION = "ACTION_RENAME_LOSES_NEVER_AND_DICTIONARY_VIEW"
DELTAS = ["preserve-explicit-web-search-opt-out", "preserve-dictionary-view"]
SIDE_NAMES = ("base", "candidate")
OLD_NAME = "Offline fixture action"
NEW_NAME = "Renamed fixture action"
SNAPSHOTS = ("created", "renamed", "cold")


def fixture_digest():
    return hashlib.sha256(b"".join(hashlib.sha256(file.read_bytes()).digest() for file in FILES)).hexdigest()


def exercise(output, profile, source, archive, appimage, *, pinned=False):
    output = output.absolute()
    output.mkdir(parents=True)
    source_opt = ["--ref", source] if archive else ["--worktree"]
    archive_opt = ["--distribution-zip", str(archive)] if archive else []
    args = ui_test.argument_parser().parse_args([*source_opt, *archive_opt,
        "--menu-design", "project", "--appimage", str(appimage), "--profile", profile,
        "--cycles", "1", "--output", str(output)])
    launch = subprocess.run

    def audit(command, *args, **kwargs):
        if not isinstance(command, list) or command[0] != "./reader.lua":
            return launch(command, *args, **kwargs)
        env = kwargs["env"].copy()
        (Path(env["KO_HOME"]) / "patches/299-ui-test.lua").write_bytes(FIXTURE.read_bytes())
        env["KINDLE_ACTION_EDIT_PHASE"] = "write"
        if pinned:
            env["KINDLE_ACTION_EDIT_SCENARIO"] = "pinned"
        launch(command, *args, **{**kwargs, "env": env}).check_returncode()
        env["KINDLE_ACTION_EDIT_PHASE"] = "read"
        return launch(command, *args, **{**kwargs, "env": env})

    fixture = fixture_digest()
    core = json.loads(ui_test.git("show", f"{source}:{ui_test.dependencies.LOCK.as_posix()}"))["kindlehf"]
    digest = ui_test.APPIMAGE_SHA256[core["version"]][platform.machine()]
    distribution = ui_test.checked_distribution(archive) if archive else None
    with patch.object(subprocess, "run", audit):
        ui_test.exercise(args, output, core, source, digest, distribution)
    if fixture_digest() != fixture:
        raise ValueError("Fixtures changed during the scenario")
    (output / "runner.json").write_text(json.dumps({"source": source, "profile": profile,
            "distribution_sha256": distribution, "fixture_sha256": fixture}) + "\n")



def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def evidence_files(directory: Path) -> list[Path]:
    names = ("runner.json", "profile.json", "write.tsv", "read.tsv", "request.json", "assistant-settings.png")
    return [directory / name for name in (*names, *(stage + ".lua" for stage in SNAPSHOTS))]


def read_trace(path: Path, width: int, height: int) -> list[list[str]]:
    records = []
    for line in path.read_text().splitlines():
        fields = line.split("\t")
        if fields[0] == "reveal":
            require(len(fields) == 5 and fields[1] == "swipe" and 0 <= int(fields[2]) < width
                    and 0 < int(fields[4]) < int(fields[3]) < height, f"{path}: invalid dialog swipe")
            require(records and records[-1] == ["input", "tap", "○ Highlight"], "Unexpected dialog swipe")
            continue
        if fields[0] == "input":
            require(len(fields) == 5 and fields[1] in ("tap", "hold"), f"{path}: invalid gesture")
            require(0 <= int(fields[3]) < width and 0 <= int(fields[4]) < height, f"{path}: gesture off screen")
            fields = fields[:3]
        records.append(fields)
    return records


def verify_pinned(directory: Path, profile: str, regression: bool) -> None:
    width, height, _ = ui_test.PROFILES[profile]
    write = read_trace(directory / "write.tsv", width, height)
    read = read_trace(directory / "read.tsv", width, height)
    name = "Charlie" if regression else "Bravo"
    prompt = f"Only {name} {{highlighted_text}}"
    menus = ("getHighlightMenuActionObjects", "getDictionaryPopupActionObjects")
    for menu in menus:
        require(["resolved", "seed", menu, "ui_2", "Bravo", "Only Bravo {highlighted_text}"] in write,
                "The seeded pins must initially resolve to Bravo")
        require(["resolved", "deleted", menu, "ui_2", name, prompt] in write
                and ["resolved", "cold", menu, "ui_2", name, prompt] in read,
                "The observed pin resolution does not match the expected deletion and cold replay")
    require(["input", "hold", "☑  ★ Alpha"] in write
            and ["input", "tap", "Delete"] in write
            and ["input", "tap", "OK"] in write
            and ["notice", "Action deleted successfully"] in write,
            "The original action was not deleted through the real menu")
    require([entry for entry in read if entry[0] == "dispatch"] == [["dispatch", "ui_2", name, prompt, "Harbour"]],
            "The Dictionary action dispatched a different payload after restarting")
    require(read[-1] == ["oracle", "WRONG_PINNED_ACTION" if regression else "PASS"],
            "Unexpected pinned action result")


def verify_settings(directory: Path, regression: bool) -> None:
    settings = {}
    for stage in SNAPSHOTS:
        header, data = (directory / (stage + ".lua")).read_text().split("\n", 1)
        require(re.fullmatch(r"-- /.*/profile/settings/koassistant_settings\.lua", header) is not None
                and data.startswith("return {\n"), f"{stage}: bad settings file")
        settings[stage] = data
    created = settings["created"]
    web = '            ["enable_web_search"] = false,\n'
    view = '            ["dictionary_view"] = true,\n'
    require(all(created.count(value) == 1 for value in (web, view, OLD_NAME, '        ["enable_web_search"] = true,\n'))
            and '["context"] = "highlight"' in created and 'Explain {highlighted_text} privately.' in created,
            "The original action was not saved as Never and Dictionary with global search On")
    expected = created.replace(OLD_NAME, NEW_NAME)
    if regression:
        expected = expected.replace(web, "").replace(view, "")
    require(settings["renamed"] == expected and settings["cold"] == expected,
            "Unexpected settings delta during the rename or restart")


def identity(directory: Path, profile: str, ref: str, archive: Path | None) -> dict:
    runner = json.loads((directory / "runner.json").read_bytes())
    distribution = ui_test.checked_distribution(archive) if archive else None
    require(runner == {"source": ref, "profile": profile, "distribution_sha256": distribution,
                       "fixture_sha256": fixture_digest()}, f"{directory}: wrong run identity")
    width, height, dpi = ui_test.PROFILES[profile]
    metadata = json.loads((directory / "profile.json").read_bytes())
    image = ui_test.APPIMAGE_SHA256[metadata["core"]][metadata["arch"]]
    require(all(metadata.get(key) == value for key, value in {
        "source": ref, "profile": profile, "width": width, "height": height, "dpi": dpi,
        "appimage_sha256": image, "distribution_sha256": distribution, "cycles": 1,
        "menu_design": "project", "menu": "four-actions", "library": False,
        "legacy_russian_ui": False, "avoid_flashing_ui": False,
    }.items()), f"{directory}: wrong profile metadata")
    log = (directory / "run.log").read_text(errors="replace").splitlines()
    markers = {"ACTION_EDIT_WRITE_OK", "KINDLE_UI_TEST_OK"}
    require([line for line in log if line in markers] == ["ACTION_EDIT_WRITE_OK", "KINDLE_UI_TEST_OK"]
            and not any("Patching failed:" in line or "stack traceback:" in line for line in log),
            "The edit and the cold reopen did not both complete")
    return metadata


def observe(directory: Path, profile: str, ref: str, archive: Path | None, regression: bool) -> dict:
    metadata = identity(directory, profile, ref, archive)
    distribution, image = metadata["distribution_sha256"], metadata["appimage_sha256"]
    width, height, dpi = ui_test.PROFILES[profile]
    verify_settings(directory, regression)

    web, view = ("nil", "nil") if regression else ("false", "true")
    policy, label = ("Global", "Standard") if regression else ("Never", "Dictionary")
    create = ["Web Search: OFF", "+ Add Action", "Context: Not set", "○ Highlight", "View: Standard", "○ Dictionary",
              "Next →", "● Use global setting", "Next →", "Web Search: Global", "○ Never use web search", "Create"]
    expected_write = [["input", "tap", button] for button in create] + [
        ["notice", "Action added successfully"], ["saved", "created", OLD_NAME, "false", "true"],
        ["input", "hold", "☑  ★ " + OLD_NAME], ["input", "tap", "Quick Edit"], ["input", "tap", "Full Editor"],
        ["input", "tap", "Next →"], ["input", "tap", "● Use global setting"], ["input", "tap", "Next →"],
        ["rename-web", "Web Search: " + policy], ["input", "tap", "Save"], ["notice", "Action updated successfully"],
        ["saved", "renamed", NEW_NAME, web, view],
    ]
    expected_read = [
        ["saved", "cold", NEW_NAME, web, view], ["input", "hold", "☑  ★ " + NEW_NAME], ["input", "tap", "Quick Edit"],
        ["cold-fields", "Web: " + policy, "View: " + label], ["loaded", web, view],
        ["request", web, view, str(regression).lower()], ["response", "offline-response"],
    ]
    require(read_trace(directory / "write.tsv", width, height) == expected_write, "Unexpected create or rename trace")
    require(read_trace(directory / "read.tsv", width, height) == expected_read, "Unexpected cold action or request trace")
    body = json.loads((directory / "request.json").read_bytes())
    require("Explain isolated selected words privately." in body["messages"][-1]["content"],
            "The generated request omitted the selected action or its text")
    if regression:
        require(body.get("tools") == [{"type": "web_search_20250305", "name": "web_search", "max_uses": 5}],
                "The old request did not enable the actual Web Search tool")
    else:
        require("tools" not in body, "The corrected request still included a Web Search tool")
    return {"source": ref, "distribution_sha256": distribution, "environment": {
        "profile": profile, "width": width, "height": height, "dpi": dpi, "core": metadata["core"],
        "arch": metadata["arch"], "appimage_sha256": image},
        "cold": {"web_search": web, "dictionary_view": view, "request_tools": body.get("tools", [])}}


BACKUP_ERRORS = {
    "mixed": "BACKUP_REPLACE_LOST_OPTED_OUT_KEY",
    "missing": "BACKUP_MISSING_CHAT_SILENT",
    "partial": "BACKUP_PARTIAL_REPORTED_AS_SUCCESS",
}


def backup_observations(path, scenario, regression):
    lines = path.read_text().splitlines()
    prefix = "BACKUP_RESTORE\t" + scenario + "\t"
    values = {}
    for line in lines:
        if line.startswith(prefix):
            key, value = line[len(prefix):].split("\t", 1)
            require(key not in values, f"{path}: duplicate {key}")
            values[key] = value
    require({"result", "profile", "settings-key", "index-present-book", "index-missing-book"} <= values.keys(),
            f"{path}: missing restore measurements")
    marker = "BACKUP_SAFE_OK\t" + scenario
    if regression:
        require(sum(line.endswith(": " + BACKUP_ERRORS[scenario]) for line in lines) == 1 and marker not in lines,
                f"{path}: incorrect historical failure")
        return BACKUP_ERRORS[scenario]
    require(lines.count(marker) == 1 and "stack traceback:" not in lines, f"{path}: restore incomplete")
    if scenario == "partial":
        require(values["result"] == "false" and values["rolled-back"] == "true"
                and int(values["write-failure-count"]) > 0 and values["first-durable"] != values["failing-location"]
                and values["profile"] == "current" and values["index-present-book"] == "current-present-book"
                and values["settings-key"] == "current-fake-key", f"{path}: invalid rollback")
    elif scenario == "mixed":
        require(values["result"] == "true" and values["settings-key"] == "current-fake-key"
                and values["config-key"] == "current-file-fake-key" and values["profile"] == "archive",
                f"{path}: incorrect restore or excluded keys")
    else:
        require(values["result"] == "true" and "Skipped chats for missing document: " in values["warnings"]
                and values["missing-sidecar-unchanged"] == "true", f"{path}: missing document handling")
    return "PASS"


def compact_evidence(directory, side, ref, archive, environment):
    pinned = directory / ("pinned-" + side)
    regression = side == "base"
    metadata = identity(pinned, "compact", ref, archive)
    require(all(metadata.get(k) == v for k, v in environment.items()), "Wrong pinned action renderer")
    verify_pinned(pinned, "compact", regression)
    paths = [pinned / name for name in ("runner.json", "profile.json", "run.log", "write.tsv", "read.tsv",
                                        "delete-action.png", "assistant-settings.png")]
    backup = directory.parents[1] / "assistant-backup"
    archive_name = "checked-baseline" if regression else "checked-package"
    report = backup / "distributions.txt"
    lines = [line.split(maxsplit=1) for line in report.read_text().splitlines()]
    require(len(lines) == 2 and sum(digest == metadata["distribution_sha256"]
            and name.endswith("/" + archive_name + "/kindle.zip") for digest, name in lines) == 1,
            f"{archive_name}: invalid backup source")
    paths.append(report)
    outcomes = {"pinned": "WRONG_PINNED_ACTION" if regression else "PASS"}
    for scenario in BACKUP_ERRORS:
        path = backup / f"{archive_name}-{scenario}.log"
        outcomes[scenario] = backup_observations(path, scenario, regression)
        paths.append(path)
    return outcomes, paths


def build_row(directory: Path, profile: str, root: Path, base_zip: Path, base_ref: str,
              candidate_zip: Path, candidate_ref: str, *, write: bool = False) -> dict:
    runs = {"base": observe(directory / "base", profile, base_ref, base_zip, regression=True),
            "candidate": observe(directory / "candidate", profile, candidate_ref, candidate_zip, regression=False)}
    require(runs["base"]["environment"] == runs["candidate"]["environment"], "Different renderers or profiles")
    supplemental = {side: [] for side in SIDE_NAMES}
    if profile == "compact":
        for side, ref, archive in (("base", base_ref, base_zip), ("candidate", candidate_ref, candidate_zip)):
            runs[side]["additional"], supplemental[side] = compact_evidence(
                directory, side, ref, archive, runs[side]["environment"])
    comparison = directory / (CASE + ".json")
    measured = {"oracle": ORACLE, "fixture_sha256": fixture_digest(), "runs": runs}
    if write:
        comparison.write_text(json.dumps(measured, indent=2) + "\n")
    else:
        require(json.loads(comparison.read_bytes()) == measured, "The action comparison is stale")

    def evidence(side: str) -> dict:
        run = runs[side]
        folder = directory / side
        env = run["environment"]
        result = {"status": "pass", "command_or_steps": f"tools/ui/check_assistant_action_edit.py run --profile {profile}",
                  "log": describe(folder / "run.log", root),
                  "observables": [describe(file, root) for file in (*evidence_files(folder), *supplemental[side])],
                  "distribution_sha256": run["distribution_sha256"], "appimage_sha256": env["appimage_sha256"],
                  "environment": f"Linux {env['arch']} SDL {profile}", "koreader_version": env["core"]}
        if side == "base":
            result.update(status="expected-fail", assertion=ASSERTION)
        return result

    return {"contract": CONTRACT, "case": CASE, "profile": profile, "mode": "repair",
            "input": {"fixture_sha256": measured["fixture_sha256"]}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root), "oracle_version": ORACLE,
            "normalization": ["ignore isolated KO_HOME only in the settings header"], "allowed_deltas": DELTAS}


def source_ref(ref: str) -> str:
    return ui_test.git("rev-parse", "--verify", "--end-of-options", ref + "^{commit}").decode().strip()


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    run = commands.add_parser("run")
    compare = commands.add_parser("compare")
    for command in (run, compare):
        command.add_argument("--profile", choices=ui_test.PROFILES, required=True)
    run.add_argument("--output", type=Path, required=True)
    run.add_argument("--ref", required=True)
    source = run.add_mutually_exclusive_group(required=True)
    source.add_argument("--distribution-zip", type=Path)
    source.add_argument("--worktree", action="store_true", help="development run without release evidence")
    run.add_argument("--appimage", type=Path, required=True)
    run.add_argument("--expect-regression", action="store_true")
    run.add_argument("--pinned", action="store_true", help="delete another action, then invoke a saved pin")
    compare.add_argument("directory", type=Path)
    compare.add_argument("--evidence-root", type=Path, required=True)
    for side in SIDE_NAMES:
        compare.add_argument("--" + side + "-ref", required=True)
        compare.add_argument("--" + side + "-zip", required=True, type=Path)
    args = parser.parse_args()
    try:
        if args.command == "run":
            ref = source_ref(args.ref)
            exercise(args.output, args.profile, ref, args.distribution_zip, args.appimage, pinned=args.pinned)
            if args.pinned:
                verify_pinned(args.output, args.profile, args.expect_regression)
            else:
                observe(args.output, args.profile, ref, args.distribution_zip, args.expect_regression)
        else:
            row = build_row(args.directory, args.profile, args.evidence_root.resolve(strict=True), args.base_zip, source_ref(args.base_ref),
                            args.candidate_zip, source_ref(args.candidate_ref), write=True)
            (args.directory / ("row-" + CASE + ".json")).write_text(json.dumps(row, indent=2) + "\n")
    except (OSError, KeyError, ValueError, TypeError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Custom action editor evidence failed: {error}\n")


if __name__ == "__main__":
    main()
