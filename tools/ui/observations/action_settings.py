"""Action settings observations for KindleHF regression tests."""

import json
from pathlib import Path
import re

from delivery.proof.fixtures import fixture_sha256
import ui_test
from ui.observations.evidence import require


FIXTURE = ui_test.ASSETS / "assistant-action-edit.lua"
FILES = (Path(ui_test.__file__), ui_test.ASSETS / "koassistant-four-actions.lua", FIXTURE, ui_test.ASSETS / "check_assistant_action_edit.py",
         ui_test.ASSETS.parent / "test-koassistant-backup-restore.lua")


OLD_NAME = "Offline fixture action"
NEW_NAME = "Renamed fixture action"
SNAPSHOTS = ("created", "renamed", "cold")


def fixture_digest():
    return fixture_sha256(FILES)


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
