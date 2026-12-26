#!/usr/bin/env python3
"""Replay integrated KOAssistant flows and document lifetime on two exact KindleHF packages."""

import argparse
import hashlib
from io import BytesIO
import json
import os
from pathlib import Path
import re
import subprocess
import sys
from typing import TypedDict, cast
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from ui.check_assistant_integration import HARNESS, PROFILE_NAMES, RUNNER, SIDES, Input, describe, frame, tsv
from ui_test import APPIMAGE_SHA256, PROFILES, checked_distribution, git


CHAT = "chat-and-stream"
DOCUMENT = "document-lifetime"
CONTRACT = "assistant.flows"
CASES = (CHAT, DOCUMENT)
ORACLE = "integrated-assistant-flows-v2"
SINGLE_CARD_BASE = "32335ffe8b81827dc6cb5f74f382a474c0b8328d"
SCENARIOS = ("en", "ru", "stream")
DOCUMENT_SCENARIO = "tools/ui/assistant-document-lifetime.lua"
CASE_NORMALIZATIONS = {
    CHAT: ["history:creation-minute", "more:revision-specific-close-mode"],
    DOCUMENT: ["book-text:pagination-whitespace"],
}
ALLOWED_DELTAS: dict[str, list[str]] = {case: [] for case in CASES}
FIXTURES = (RUNNER, "tools/ui/highlight.lua", "tools/ui/assistant-chat.lua", "tools/ui/assistant-stream.lua",
            "tools/ui/assistant-source.lua", "tools/ui/assistant-history-bulk.lua", "tools/ui/quote-scroll.lua",
            "tools/ui/koassistant-four-actions.lua", DOCUMENT_SCENARIO,
            "tools/ui/check_assistant_integration.py", "tools/ui/check_assistant_flows.py")
CHAT_FRAMES = ("chat-reply-rotated.png", "ai-switch-action-failed.png", "ai-switch-action-success.png",
               "chat-multi-book-history-export.png", "quick-define-selection.png", "reply.png")
STREAM_FRAMES = ("stream-actions.png", "stream-actions-rotated.png", "stream-manual-scrolled.png",
                 "answer-selection-menu.png")
DOCUMENT_LABELS = ("single", "all-flow", "visible-flow", "xray-flow")
SINGLE_TEXT = "OnePageOpening. The Reader waits at the harbour. OnePageEnding."
EPUB_MARKERS = ("HarbourOpening", "InvisibleFootnote", "LastHarbourChapter", "VeryLastHarbourWord")
EPUB_FIRST = "The Reader sees the boats in the quiet harbour."
EPUB_HIDDEN = "The Reader can skip this nonlinear page."
EPUB_LAST = "The Reader counts the lamps as the harbour goes dark."
DRAFT = "Сохранённый черновик. Draft text."
ENTRY = "界" * 15
MINUTE = r"\d{4}-\d\d-\d\d \d\d:\d\d"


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
    assistant_chat: str | None
    assistant_stream: bool
    legacy_russian_ui: bool


def ebook_bytes() -> bytes:
    content = BytesIO()
    container = ('<?xml version="1.0"?><container version="1.0"'
                 ' xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
                 '<rootfiles><rootfile full-path="package.opf"'
                 ' media-type="application/oebps-package+xml"/></rootfiles></container>')
    opf = ('<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf"'
           ' version="2.0" unique-identifier="bookid">'
           '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
           '<dc:identifier id="bookid">urn:kindlehf:harbour-flow-fixture</dc:identifier>'
           '<dc:title>Harbour flows</dc:title><dc:language>en</dc:language></metadata>'
           '<manifest><item id="toc" href="toc.ncx" media-type="application/x-dtbncx+xml"/>'
           '<item id="first" href="first.xhtml" media-type="application/xhtml+xml"/>'
           '<item id="hidden" href="hidden.xhtml" media-type="application/xhtml+xml"/>'
           '<item id="last" href="last.xhtml" media-type="application/xhtml+xml"/>'
           '</manifest><spine toc="toc"><itemref idref="first"/><itemref idref="hidden" linear="no"/>'
           '<itemref idref="last"/></spine></package>')
    toc = ('<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">'
           '<head/><docTitle><text>Harbour flows</text></docTitle><navMap>'
           '<navPoint id="first" playOrder="1"><navLabel><text>Harbour</text></navLabel>'
           '<content src="first.xhtml"/></navPoint>'
           '<navPoint id="last" playOrder="2"><navLabel><text>End of harbour</text></navLabel>'
           '<content src="last.xhtml"/></navPoint></navMap></ncx>')
    chapters = {
        "first": [EPUB_MARKERS[0], *(" ".join([EPUB_FIRST] * 4) for _ in range(32))],
        "hidden": [EPUB_MARKERS[1], EPUB_HIDDEN],
        "last": [EPUB_MARKERS[2], *(" ".join([EPUB_LAST] * 4) for _ in range(28)), EPUB_MARKERS[3]],
    }
    with zipfile.ZipFile(content, "w") as archive:
        def add(name: str, content: str) -> None:
            archive.writestr(zipfile.ZipInfo(name), content.encode())

        add("mimetype", "application/epub+zip")
        add("META-INF/container.xml", container)
        add("package.opf", opf)
        add("toc.ncx", toc)
        for tag, paragraphs in chapters.items():
            body = "".join(f"<p>{text}</p>" for text in paragraphs)
            add(f"{tag}.xhtml", '<html xmlns="http://www.w3.org/1999/xhtml">'
                               f"<head><title>{tag}</title></head><body>{body}</body></html>")
    return content.getvalue()


def ebook_fixtures(directory: Path) -> tuple[Path, Path]:
    directory.mkdir(parents=True, exist_ok=True)
    single, epub = directory / "single.txt", directory / "flows.epub"
    single.write_text(SINGLE_TEXT + "\n", encoding="utf-8")
    epub.write_bytes(ebook_bytes())
    return single, epub


def metadata(directory: Path, profile: str, scenario: str) -> Metadata:
    data: Metadata = json.loads((directory / "profile.json").read_bytes())
    if (data["profile"] != profile or (data["width"], data["height"], data["dpi"]) != PROFILES[profile]
            or data["assistant_chat"] != (None if scenario == "stream" else scenario)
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
    actual[-1]["entry"] = ENTRY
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
        {"event": "saved-history", "entry": ENTRY, "book_count": 2, "general_same": True},
    ]
    if actual != expected:
        raise ValueError(f"{directory}: chat events changed: {actual}")
    content = (directory / "assistant-chat-history.md").read_text(encoding="utf-8")
    history, dates = re.subn(r"(?m)^\*\*Date:\*\* " + MINUTE + "$", "**Date:**", content)
    required = (f"# {ENTRY}", '**Books:**', '1. "The First Harbour" by First Author',
                '2. "The Second Harbour" by Second Author', "### Highlighted", "### User",
                "How do the two descriptions differ?", "### KOAssistant",
                "Both books describe the same harbour from different perspectives.")
    ordered_text(history, required, directory)
    if dates != 1:
        raise ValueError(f"{directory}: history did not export its creation date")
    frames = {name: frame(directory / name, width, height) for name in CHAT_FRAMES}
    return {"events": actual, "history": history, "refresh": refresh(directory / "more-refresh.tsv", "phase",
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


def ordered_text(text: str, required: tuple[str, ...], directory: Path) -> None:
    start = 0
    for value in required:
        index = text.find(value, start)
        if index < 0:
            raise ValueError(f"{directory}: missing or unordered text {value!r}")
        start = index + len(value)


def inspect_document(directory: Path, profile: str) -> dict[str, object]:
    width, height, _ = PROFILES[profile]
    state = json.loads((directory / "assistant-document.json").read_bytes())
    observed: dict[str, object] = {}
    if set(state) != {*DOCUMENT_LABELS, "lookup", "closed"}:
        raise ValueError(f"{directory}: missing document observations")
    if (state["lookup"] != {"dictionary_source": True, "visible_detail": True, "actions_closed": True}
            or state["closed"] != {"replaced_by_book": True, "browser_detached": True, "dictionary_hidden": True,
                                   "details_hidden": True, "menu_hidden": True, "retained": 0}):
        raise ValueError(f"{directory}: lookup did not launch or closing Reader retained an owner")
    for label in DOCUMENT_LABELS:
        item = state[label]
        raw = (directory / f"{label}.txt").read_bytes()
        text = " ".join(raw.decode().split())
        hidden = label in ("visible-flow", "xray-flow")
        if (not item["before"] or item["before"] != item["after"] or item["hidden"] != hidden
                or item["bytes"] != len(raw) or item["page"] < 1 or item["page"] > item["pages"]):
            raise ValueError(f"{directory}: parsing {label} moved the reader or reported incomplete text")
        if label == "single":
            if item["pages"] != 1 or text != SINGLE_TEXT:
                raise ValueError(f"{directory}: one-page extraction lost content")
        else:
            first, hidden_marker, last, ending = EPUB_MARKERS
            hidden_flow = () if hidden else (hidden_marker, EPUB_HIDDEN)
            expected = " ".join((first, *([EPUB_FIRST] * 128), *hidden_flow,
                                 last, *([EPUB_LAST] * 112), ending))
            if item["pages"] < 3 or text != expected:
                raise ValueError(f"{directory}: {label} lost EPUB text or ignored its hidden flow")
        observed[label] = {"page": item["page"], "pages": item["pages"], "pointer": item["before"],
                           "hidden": hidden, "text_sha256": hashlib.sha256(text.encode()).hexdigest()}
    return {**observed, "lookup": state["lookup"], "closed": state["closed"],
            "frames": {"dictionary-xray.png": frame(directory / "dictionary-xray.png", width, height)}}


def evidence_files(directory: Path, case: str, side: str) -> tuple[Path, list[Path]]:
    folder = directory / side
    if case == DOCUMENT:
        names = ("profile.json", "assistant-document.json", "dictionary-xray.png",
                 *(f"{name}.txt" for name in DOCUMENT_LABELS))
        return folder / "run.log", ([folder / name for name in names]
                                     + [directory / "fixture" / name for name in ("single.txt", "flows.epub")])
    chat_names = ("profile.json", "assistant-chat-events.jsonl", "assistant-chat-history.md", "more-refresh.tsv",
                  *CHAT_FRAMES)
    stream_names = ("run.log", "profile.json", "assistant-stream-events.jsonl", "stream-manual-refresh.tsv",
                    *STREAM_FRAMES)
    return folder / "en/run.log", ([folder / "en" / name for name in chat_names]
                                  + [folder / "ru" / name for name in (*chat_names, "run.log")]
                                  + [folder / "stream" / name for name in stream_names])


def measure(directory: Path, case: str, profile: str) -> dict[str, object]:
    if case == DOCUMENT:
        fixture = directory / "fixture"
        if ((fixture / "single.txt").read_bytes() != (SINGLE_TEXT + "\n").encode()
                or (fixture / "flows.epub").read_bytes() != ebook_bytes()):
            raise ValueError(f"{fixture}: document fixture bytes differ")
    revisions: dict[str, dict[str, str]] = {}
    frames: dict[str, dict[str, dict[str, str]]] = {}
    observations: dict[str, dict[str, object]] = {}
    for side in SIDES:
        folder = directory / side
        data = metadata(folder if case == DOCUMENT else folder / "en", profile, "en")
        revision = {"source": data["source"], "distribution_sha256": data["distribution_sha256"]}
        if case == DOCUMENT:
            log = (folder / "run.log").read_text(encoding="utf-8").splitlines()
            if log.count("ASSISTANT_DOCUMENT_LIFETIME_OK") != 1:
                raise ValueError(f"{folder}: document close did not finish")
            reports = {DOCUMENT: inspect_document(folder, profile)}
        else:
            for scenario in SCENARIOS[1:]:
                other = metadata(folder / scenario, profile, scenario)
                if any(other[key] != data[key] for key in (*revision, "appimage_sha256")):
                    raise ValueError(f"{folder}: locales or transports used different packages")
            reports = {lang: inspect_chat(folder / lang, profile, lang) for lang in SCENARIOS[:2]}
            reports["stream"] = inspect_stream(folder / "stream", profile)
        revisions[side] = revision
        frames[side] = {key: cast(dict[str, str], report.pop("frames")) for key, report in reports.items()}
        observations[side] = reports
    close_modes: dict[str, dict[str, str]] = {}
    if case == CHAT:
        # 32335ff uses ButtonDialog's default close. Since 8d22a5e showActionsMenu
        # requests a non-flashing repaint. Check each mode before comparing regions.
        for side in SIDES:
            expected = "flashui" if revisions[side]["source"] == SINGLE_CARD_BASE else "ui"
            close_modes[side] = {}
            for language in SCENARIOS[:2]:
                trace = cast(list[list[str]], observations[side][language]["refresh"])
                closing = [row for row in trace if row[0] == "close"]
                if len(closing) != 1 or closing[0][1] != expected:
                    raise ValueError(f"{directory}: {side}/{language} expected one More close in {expected}: {closing}")
                close_modes[side][language] = closing[0][1]
                closing[0][1] = "verified-close"
    if observations["base"] != observations["candidate"]:
        raise ValueError(f"{directory}: {case} observations changed across the exact packages")
    for route, base_frames in frames["base"].items():
        candidate_frames = frames["candidate"][route]
        for name, digest in base_frames.items():
            # The History PNG contains the exported chat's actual creation minute.
            if name != "chat-multi-book-history-export.png" and digest != candidate_frames[name]:
                raise ValueError(f"{directory}: {route}/{name} changed across the exact packages")
    return {"oracle": ORACLE, "revisions": revisions, "frames": frames, "observed": observations["base"],
            "more_close_modes": close_modes}


def build_row(directory: Path, case: str, profile: str, root: Path) -> dict[str, object]:
    comparison = directory / f"{case}.json"
    comparison.write_text(json.dumps(measure(directory, case, profile), ensure_ascii=False, indent=2) + "\n",
                          encoding="utf-8")
    fixture_hash = hashlib.sha256(b"".join(hashlib.sha256((HARNESS / p).read_bytes()).digest() for p in FIXTURES))

    def run(side: str) -> dict[str, object]:
        log, files = evidence_files(directory, case, side)
        data = metadata(log.parent, profile, "en")
        return {"status": "pass", "command_or_steps": f"tools/ui/check_assistant_flows.py --run --case {case}",
                "log": describe(log, root), "observables": [describe(path, root) for path in files],
                "distribution_sha256": data["distribution_sha256"], "appimage_sha256": data["appimage_sha256"],
                "koreader_version": data["core"],
                "environment": f"Linux {data['arch']}, SDL {data['width']}x{data['height']} at {data['dpi']} DPI"}

    return {"contract": CONTRACT, "case": case, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": fixture_hash.hexdigest()}, "base": run("base"), "candidate": run("candidate"),
            "comparison": describe(comparison, root), "oracle_version": ORACLE,
            "normalization": CASE_NORMALIZATIONS[case], "allowed_deltas": ALLOWED_DELTAS[case]}


def run_exact(directory: Path, case: str, profile: str, appimage: Path, timeout: int,
              inputs: tuple[Input, Input]) -> None:
    env = {key: value for key, value in os.environ.items() if not key.startswith("KINDLE_ASSISTANT_")}
    env["KINDLE_ASSISTANT_FLOW_EVIDENCE"] = "1"
    if case == DOCUMENT:
        single, epub = ebook_fixtures(directory / "fixture")
        env.update(KINDLE_ASSISTANT_DOCUMENT_SCENARIO=str(HARNESS / DOCUMENT_SCENARIO),
                   KINDLE_ASSISTANT_SINGLE_BOOK=str(single), KINDLE_ASSISTANT_FLOW_BOOK=str(epub))
    for side, supplied in zip(SIDES, inputs):
        archive = supplied.archive.resolve(strict=True)
        digest = checked_distribution(archive)
        commit = git("rev-parse", "--verify", "--end-of-options", supplied.ref + "^{commit}").decode().strip()
        for scenario in SCENARIOS if case == CHAT else ("en",):
            output = directory / side / scenario if case == CHAT else directory / side
            flags = ["--assistant-stream"] if scenario == "stream" else ["--assistant-chat", scenario]
            subprocess.run([sys.executable, str(HARNESS / RUNNER), "--ref", commit,
                            "--distribution-zip", str(archive), "--appimage", str(appimage),
                            "--profile", profile, "--timeout", str(timeout), "--output", str(output), *flags],
                           env=env, stdout=sys.stderr, check=True)
            data = metadata(output, profile, scenario)
            if data["source"] != commit or data["distribution_sha256"] != digest:
                raise ValueError(f"{output}: runner used a different revision or ZIP")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--case", choices=CASES, required=True)
    parser.add_argument("--profile", choices=PROFILE_NAMES, required=True)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--run", action="store_true")
    parser.add_argument("--base-ref")
    parser.add_argument("--candidate-ref")
    parser.add_argument("--base-zip", type=Path)
    parser.add_argument("--candidate-zip", type=Path)
    parser.add_argument("--appimage", type=Path)
    parser.add_argument("--timeout", type=int, default=120)
    args = parser.parse_args()
    exact_args = (args.base_ref, args.base_zip, args.candidate_ref, args.candidate_zip, args.appimage)
    if (args.run and not all(exact_args)) or (not args.run and any(exact_args)):
        parser.error("--run requires both ZIPs, both refs and the pinned AppImage")
    if args.timeout < 1:
        parser.error("--timeout must be positive")
    try:
        root = args.evidence_root.resolve(strict=True)
        directory = args.directory.resolve()
        directory.relative_to(root)
        if args.run:
            directory.mkdir(parents=True, exist_ok=True)
            run_exact(directory, args.case, args.profile, args.appimage.resolve(strict=True), args.timeout,
                      (Input(args.base_ref, args.base_zip), Input(args.candidate_ref, args.candidate_zip)))
        print(json.dumps(build_row(directory, args.case, args.profile, root), indent=2, ensure_ascii=False))
    except (OSError, KeyError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Integrated KOAssistant flows failed: {error}\n")


if __name__ == "__main__":
    main()
