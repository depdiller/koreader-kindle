"""Assistant panels observations for KindleHF regression tests."""

import hashlib
import math
from pathlib import Path
import re

from ui.observations.assistant_trace import (
    ButtonMeasurement, Observed, events, frame, inspect_log, metadata, tsv,
)


ROTATION_CASES = {"keep-reply-draft": "draft", "restore-picker-child": "picker"}
REPAIR_ASSERTIONS = {
    "keep-reply-draft": "STANDALONE_HISTORY_DRAFT_LOST_ON_ROTATION",
    "restore-picker-child": "STANDALONE_HISTORY_PICKER_CONFIRMATION_LOST_ON_ROTATION",
}
ACTION_INPUT = "standalone-input.tsv"
ACTION_PANELS = "standalone-panels.tsv"
ACTION_FRAMES = tuple(f"standalone-{panel}-{position}.png"
                      for panel in ("settings", "actions") for position in ("first", "last"))


HISTORY_EVENTS = "standalone-history.tsv"
HISTORY_CLIPBOARD = "standalone-history-clipboard.md"
HISTORY_NOTEBOOK = "standalone-notebook.md"
HISTORY_EXPORT = Path("standalone-history-export")
HISTORY_FRAMES = ("standalone-history-entry.png", "standalone-history-draft.png")
EXPORT_NAME = "Origin_Harbour_Harbour_history_20240102_030405.md"
RETRY_NAME = EXPORT_NAME.removesuffix(".md") + "_2.md"
DRAFT = "Unsent harbour reply"
SETTINGS = (
    "Provider: Anthropic", "Model: claude-sonnet-4-20250514", "Behavior: Claude Style (Full)",
    "Domain: None", "Temp: 0.7", "Reasoning: OFF", "Web Search: OFF", "Text Extraction: OFF",
    "Skip highlight menu: OFF", "AI word lookup: OFF", "Fallback: English", "Translation: English ↵",
    "AI lookup: Follow Input", "Chat History", "Browse Notebooks", "Browse Artifacts",
    "Multi-Book Actions", "General Chat/Action", "Continue Last Chat", "Book Chat/Action",
    "Manage Actions", "Quick Actions...", "More Settings...",
)


def inspect_actions(directory: Path, profile: str) -> Observed:
    data = metadata(directory, profile)
    inspect_log(directory, "STANDALONE_ACTIONS_OK")
    input_events = events(directory / ACTION_INPUT)
    scrolled = {panel: int(input_events.pop(f"{panel}-scroll")) for panel in ("settings", "actions")}
    threshold = [int(value) for value in input_events.pop("threshold").split(",")]
    width, left, right, frame_width = threshold
    if not (0 < left < right and frame_width > 0 and width == left + right + frame_width):
        raise ValueError(f"{directory}: incorrect asymmetric widths at the fallback threshold")
    expected = {"threshold-rows": "short,long", "below-threshold-rows": "short|long",
                "provider-anchor": SETTINGS[0], "last-setting": SETTINGS[-1],
                "first-action": "ui_1", "last-action": "ui_24"}
    if input_events != expected:
        raise ValueError(f"{directory}: incorrect fallback wrapping, anchor or dispatch events: {input_events}")

    panels: dict[str, list[list[ButtonMeasurement]]] = {"Quick Settings": [], "Quick Actions": []}
    target = math.ceil(8.5 * data["dpi"] / 25.4)
    for panel, row_text, label, button_width_text, button_height_text in tsv(
            directory / ACTION_PANELS, ("panel", "row", "label", "width", "height")):
        rows = panels[panel]
        row, button_width, button_height = map(int, (row_text, button_width_text, button_height_text))
        if row == len(rows) + 1:
            rows.append([])
        if (row != len(rows) or not rows or len(rows[-1]) >= 2 or min(button_width, button_height) < target
                or button_width > data["width"] or button_height > data["height"]):
            raise ValueError(f"{directory}: malformed row or undersized action {label}")
        rows[-1].append({"label": label, "width": button_width, "height": button_height})
    for panel, labels in (("Quick Settings", SETTINGS), ("Quick Actions", tuple(f"Local action {i}" for i in range(1, 25)))):
        if tuple(button["label"] for row in panels[panel] for button in row) != labels:
            raise ValueError(f"{directory}: unexpected labels or order in {panel}")
        if any(sum(button["width"] for button in row) >= data["width"] for row in panels[panel]):
            raise ValueError(f"{directory}: {panel} row exceeds the viewport")
    frames = {name: frame(directory / name, data["width"], data["height"]) for name in ACTION_FRAMES}
    if frames["standalone-settings-first.png"] == frames["standalone-actions-first.png"]:
        raise ValueError(f"{directory}: settings and actions display the same pixels")
    for panel, delta in scrolled.items():
        changed = frames[f"standalone-{panel}-first.png"] != frames[f"standalone-{panel}-last.png"]
        if delta < 0 or (delta > 0 and not changed):
            raise ValueError(f"{directory}: {panel} displayed pixels disagree with its scroll offset")
    return Observed(data, {"threshold": threshold, "calls": input_events, "panels": panels, "scroll": scrolled}, frames)


def inspect_history(directory: Path, profile: str) -> Observed:
    data = metadata(directory, profile)
    inspect_log(directory, "STANDALONE_HISTORY_EXPORT_OK")
    result = events(directory / HISTORY_EVENTS)
    expected = {
        "entry-title": "Harbour history", "loaded-book": "Origin Harbour", "draft-reopened": DRAFT,
        "notebook-status": "Saved to notebook", "clipboard-status": "Chat copied to clipboard",
        "failed-write-attempts": "1", "failed-write-staged-content": "true",
        "failed-write-status": "Failed to save", "failed-write-files": EXPORT_NAME,
        "switched-book": "Other Book", "retry-status": "Saved to:", "retry-files": f"{EXPORT_NAME},{RETRY_NAME}",
        "delete-status": "Chat deleted", "deleted-session-reload": "missing", "other-session-reload": "Other history",
    }
    if result != expected:
        raise ValueError(f"{directory}: incorrect History action outcome {result}")
    prefix = ('# Harbour history\n**Date:** 2024-01-02 03:04\n**Book:** "Origin Harbour" by Archive Author\n'
              '**Tags:** harbour, local\n**Model:** fixture-model\n\n### Highlighted\n'
              'Chart from the original book.\n\n### User\nWhich record documents the entrance to the harbour?\n\n'
              '### KOAssistant\n')
    answer = "\n\n".join(["The outer harbour uses a chart kept beside the north entrance."] * 30
                         + ["End of the local answer."])
    clipboard = (directory / HISTORY_CLIPBOARD).read_bytes()
    export_dir = directory / HISTORY_EXPORT
    if (clipboard != (prefix + answer + "\n").encode()
            or sorted(path.name for path in export_dir.iterdir()) != [EXPORT_NAME, RETRY_NAME]
            or (export_dir / RETRY_NAME).read_bytes() != clipboard
            or (export_dir / EXPORT_NAME).read_bytes() != b"Existing standalone export\n"):
        raise ValueError(f"{directory}: incorrect exported content or overwrote the earlier file")
    notebook = (directory / HISTORY_NOTEBOOK).read_text(encoding="utf-8")
    normalized, dates = re.subn(r"(?m)^\*\*\[\d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2}\]\*\*$", "**[date]**", notebook)
    page_progress = 50 if data["width"] > data["height"] else 100
    expected_note = ("# Notebook: test-book\n\n---\n\n**[date]**\n\n"
                     f"Page 1 ({page_progress}%) • \n\n**KOAssistant Chat**\n\n**KOAssistant:**\n")
    if dates != 1 or normalized != expected_note + answer + "\n\n---\n":
        raise ValueError(f"{directory}: note does not retain exactly the saved response")
    frames = {name: frame(directory / name, data["width"], data["height"]) for name in HISTORY_FRAMES}
    if len(set(frames.values())) != len(HISTORY_FRAMES):
        raise ValueError(f"{directory}: history entry and typed reply must be distinct frames")
    return Observed(data, {"history": result, "export_sha256": hashlib.sha256(clipboard).hexdigest(),
                           "notebook_sha256": hashlib.sha256(normalized.encode()).hexdigest()}, frames)


def inspect_rotation(directory: Path, case: str, profile: str, is_base: bool) -> Observed:
    data = metadata(directory, profile)
    kind = ROTATION_CASES[case]
    if is_base:
        inspect_log(directory, REPAIR_ASSERTIONS[case], expected_failure=True)
    else:
        inspect_log(directory, f"STANDALONE_HISTORY_{kind.upper()}_ROTATION_OK")
    observed = events(directory / HISTORY_EVENTS)
    expected = {"entry-title": "Harbour history", "loaded-book": "Origin Harbour"}
    if kind == "draft":
        expected.update({"draft-rotation-reopened": "false" if is_base else "true",
                         "draft-rotation-text": "<missing>" if is_base else DRAFT,
                         "draft-rotation-cursor": "<missing>" if is_base else "8",
                         "draft-rotation-keyboard": "false" if is_base else "true"})
        if not is_base:
            expected["draft-rotation-overlay"] = "restored"
    else:
        expected.update({"draft-reopened": DRAFT, "notebook-status": "Saved to notebook",
                         "clipboard-status": "Chat copied to clipboard",
                         "picker-rotation-size": f"{data['height']}x{data['width']}",
                         "picker-rotation-same-path": "true", "picker-rotation-reopened-confirmation": "false" if is_base else "true",
                         "picker-rotation-old-confirmation-visible": "true" if is_base else "false"})
        if not is_base:
            expected.update({"picker-rotation-direct-close": "cleared", "picker-rotation-save-status": "Saved to:",
                             "picker-rotation-files": f"{EXPORT_NAME},{RETRY_NAME}"})
            saved = (directory / HISTORY_EXPORT / RETRY_NAME).read_bytes()
            if ((directory / HISTORY_EXPORT / EXPORT_NAME).read_bytes() != b"Existing standalone export\n"
                    or saved != (directory / HISTORY_CLIPBOARD).read_bytes()
                    or not saved.endswith(b"End of the local answer.\n")
                    or sorted(path.name for path in (directory / HISTORY_EXPORT).iterdir()) != [EXPORT_NAME, RETRY_NAME]):
                raise ValueError(f"{directory}: rotated export did not save a new copy of the complete conversation")
    if observed != expected:
        raise ValueError(f"{directory}: rotation state differs from the expected repair outcome: {observed}")
    before_name = HISTORY_FRAMES[1] if kind == "draft" else HISTORY_FRAMES[0]
    after_name = f"standalone-history-rotated-{kind}.png"
    frames = {before_name: frame(directory / before_name, data["width"], data["height"]),
              after_name: frame(directory / after_name, data["height"], data["width"])}
    return Observed(data, observed, frames)
