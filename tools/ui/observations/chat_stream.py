"""Chat stream observations for KindleHF regression tests."""

import json
from pathlib import Path
import re
from typing import TypedDict

from ui.observations.assistant_trace import frame, tsv
from ui_test import APPIMAGE_SHA256, PROFILES
from ui.observations.chat_books import DRAFT, ENTRY, MINUTE, ordered_text


CHAT_FRAMES = ("chat-reply-rotated.png", "ai-switch-action-failed.png", "ai-switch-action-success.png",
               "chat-multi-book-history-export.png", "quick-define-selection.png", "reply.png")


STREAM_FRAMES = ("stream-actions.png", "stream-actions-rotated.png", "stream-manual-scrolled.png",
                 "answer-selection-menu.png")


class Metadata(TypedDict):
    source: str
    distribution_sha256: str
    profile: str
    width: int
    height: int
    dpi: int
    core: str
    arch: str
    appimage_sha256: str
    cycles: int
    assistant_chat: str | None
    assistant_stream: bool
    legacy_russian_ui: bool


def metadata(directory: Path, profile: str, scenario: str, *, cycles: int) -> Metadata:
    data: Metadata = json.loads((directory / "profile.json").read_bytes())
    if (data["profile"] != profile or (data["width"], data["height"], data["dpi"]) != PROFILES[profile]
            or data["cycles"] != cycles or data["assistant_chat"] != (None if scenario == "stream" else scenario)
            or data["assistant_stream"] != (scenario == "stream") or data["legacy_russian_ui"] != (scenario == "ru")
            or data["appimage_sha256"] != APPIMAGE_SHA256[data["core"]][data["arch"]]
            or not re.fullmatch(r"[a-f0-9]{40}", data["source"])
            or not re.fullmatch(r"[a-f0-9]{64}", data["distribution_sha256"])):
        raise ValueError(f"{directory}: wrong exact-run metadata")
    log = (directory / "run.log").read_text(encoding="utf-8").splitlines()
    patches = {Path(line.split("Applying patch: ", 1)[1].strip()).name
               for line in log if "Applying patch: " in line}
    if log.count("KINDLE_UI_TEST_OK") != 1 or "299-ui-test.lua" not in patches or len(patches) < 3:
        raise ValueError(f"{directory}: incomplete or non-project UI run")
    return data


def json_lines(path: Path) -> list[dict[str, object]]:
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines()]


def refresh(path: Path, field: str, phases: tuple[str, ...], profile: str) -> list[list[str]]:
    width, height, _ = PROFILES[profile]
    rows = tsv(path, (field, "mode", "x", "y", "w", "h"))
    if tuple(dict.fromkeys(row[0] for row in rows)) != phases or [row[0] for row in rows] != sorted(
            (row[0] for row in rows), key=phases.index):
        raise ValueError(f"{path}: wrong order or missing refresh")
    for _, mode, *rectangle in rows:
        x, y, w, h = map(int, rectangle)
        if (mode not in ("fast", "ui", "flashui", "partial") or min(x, y) < 0
                or not (0 < w < width and 0 < h < height and x + w <= width and y + h <= height)):
            raise ValueError(f"{path}: invalid or fullscreen refresh {mode, rectangle}")
    return rows


def inspect_chat(directory: Path, profile: str, language: str) -> dict[str, object]:
    width, height, _ = PROFILES[profile]
    actual = json_lines(directory / "assistant-chat-events.jsonl")
    if len(actual) != 8:
        raise ValueError(f"{directory}: missing chat events")
    entry = actual[-1].get("entry")
    if not isinstance(entry, str) or not re.fullmatch(f"{ENTRY} · {MINUTE}", entry):
        raise ValueError(f"{directory}: wrong reopened history entry")
    expected = [
        {"event": "connection-failure", "message": "Simulated connection error\n\nIncomplete analysis",
         "previous": "Previous definition\n\n"},
        {"event": "retried-answer", "answer": "Completed linguistic analysis\n\n", "old_visible": False},
        {"event": "closed-chat", "viewer_active": False, "returned_to_book": True},
        {"event": "selected-action", "quote": "Unique reading term", "fragment": "Completed"},
        {"event": "keyboard-draft", "layout": language, "draft": DRAFT, "sent": DRAFT},
        {"event": "rotation-draft", "draft": "Single reply during rotation", "keyboard": True, "nearby": True},
        {"event": "rotation-reply", "requests": 2, "turns": 2, "draft": "",
         "answer": "▶ User:\n\nOriginal question\n\n---\n\n◉ KOAssistant:\n\nOriginal answer before rotation.\n\n"
                   "---\n\n▶ User:\n\nSingle reply during rotation\n\n---\n\n◉ KOAssistant:\n\n"
                   "Reply arrived while rotating.\n\n"},
        {"event": "saved-history", "entry": f"{ENTRY} · {MINUTE}", "book_count": 2, "general_same": True},
    ]
    if actual != expected:
        raise ValueError(f"{directory}: chat events changed: {actual}")
    content = (directory / "assistant-chat-history.md").read_text(encoding="utf-8")
    dates = content.splitlines().count(f"**Date:** {MINUTE}")
    required = (f"# {ENTRY}", '**Books:**', '1. "The First Harbour" by First Author',
                '2. "The Second Harbour" by Second Author', "### Highlighted", "### User",
                "How do the two descriptions differ?", "### KOAssistant",
                "Both books describe the same harbour from different perspectives.")
    ordered_text(content, required, directory)
    if dates != 1:
        raise ValueError(f"{directory}: history did not export its creation date")
    frames = {name: frame(directory / name, width, height) for name in CHAT_FRAMES}
    return {"events": actual, "history": content, "refresh": refresh(directory / "more-refresh.tsv", "phase",
                                                                  ("open", "close"), profile), "frames": frames}


def inspect_stream(directory: Path, profile: str) -> dict[str, object]:
    width, height, _ = PROFILES[profile]
    fixture = "fixture"
    disconnected = "Connection error: disconnected"
    cancelled = "Request cancelled by user."
    parts = (
        (fixture, "", "", ""), (fixture, "", "reason", ""), ("<3", "", "", ""), ("<", "", "", ""),
        ("", "Failed to parse the AI response", "", fixture),
        (fixture, "", "", ""), (fixture, "", "", ""), (fixture, "", "", ""),
        ("", "provider failed", "", fixture), ("", "provider failed", "", fixture),
        ("", disconnected, "", fixture), ("", disconnected, "", ""), ("", "provider failed", "", ""),
        ("", cancelled, "", ""), ("", cancelled, "", fixture),
        ("", cancelled, "", "A streamed line of the fixture.\n" * 140 + "Last streamed line."),
        ("", cancelled, "", fixture), ("", cancelled, "", fixture),
    )
    actual = json_lines(directory / "assistant-stream-events.jsonl")
    expected = [
        dict(index=index, ok=bool(text), text=text, error=error, reasoning=reasoning, partial=partial,
             stopped=error == cancelled, active=False, callbacks=0, returned_to_book=True)
        for index, (text, error, reasoning, partial) in enumerate(parts, 1)
    ]
    if actual != expected:
        raise ValueError(f"{directory}: unexpected transport result, order or cleanup")
    frames = {name: frame(directory / name, *((height, width) if "rotated" in name else (width, height)))
              for name in STREAM_FRAMES}
    return {"events": actual, "refresh": refresh(directory / "stream-manual-refresh.tsv", "swipe",
                                                ("1", "2"), profile), "frames": frames}
