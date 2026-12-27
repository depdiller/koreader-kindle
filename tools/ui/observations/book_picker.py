"""Book picker observations for KindleHF regression tests."""

import json
from pathlib import Path, PurePosixPath
import re
from typing import Any, TypedDict, cast

from delivery.proof.fixtures import fixture_sha256
import ui_test
from ui.observations.chat_stream import Metadata, metadata
from ui.observations.evidence import Artifact


SCENARIO = "assistant-book-picker.lua"
FIXTURES = ("tools/ui_test.py", "tools/ui/highlight.lua", "tools/ui/koassistant-four-actions.lua",
            "tools/ui/" + SCENARIO, "tools/ui/check_assistant_flows.py",
            "tools/ui/check_assistant_integration.py", "tools/ui/check_assistant_book_picker.py")


MATCHES = ["☐ Harbor Manual · Mira", "☐ Tide Atlas · Harbor Guild", "☐ Harbor Log · James"]
DRAFT = "Compare the maps."
EVENTS = (
    {"event": "history", "title": "History: All (0 selected)", "labels": ["☐ test-book", *MATCHES]},
    {"event": "search", "query": "hArBoR", "keyboard": True},
    {"event": "matches", "title": "History: All (0 selected)", "labels": MATCHES},
    {"event": "filter", "title": "Filter by status", "finished": "Finished (1)"},
    {"event": "finished", "title": "History: Finished (1 selected)", "labels": ["☐ Tide Atlas · Harbor Guild"]},
    {"event": "chosen", "title": "History: Finished (2 selected)", "labels": ["☑ Tide Atlas · Harbor Guild"]},
    {"event": "cancel-search", "title": "History: Finished (2 selected)", "query": "harbor",
     "labels": ["☑ Tide Atlas · Harbor Guild"]},
    {"event": "composer", "title": "Multi-Book: 2 books", "readiness_checks": 1},
    {"event": "composer-options", "option": "Show More Actions…", "draft": DRAFT},
    {"event": "composer-expanded", "title": "Multi-Book: 2 books", "draft": DRAFT},
    {"event": "reader", "return_to_reader": True, "readiness_checks": 1},
)
CONTROLS = {"search": "submit", "filter": "control", "composer-options": "control"}
BOOKS = ("HarborManual.txt", "TideAtlas.txt")
INPUTS = {
    "HarborManual": ("Harbor Manual", "Mira", "reading", 0.3, 1700000004),
    "TideAtlas": ("Tide Atlas", "Harbor Guild", "complete", 1, 1700000003),
    "HarborLog": ("Harbor Log", "James", "abandoned", 0.4, 1700000002),
    "HarborMissing": ("Harbor Missing", "Mira", "complete", 1, 1700000001),
}
INPUT_FOLDER = "picker-books"
INPUT_HISTORY = "picker-history.json"
READER_FIXTURE = "reader-input.txt"


class Observation(TypedDict):
    runtime: Metadata
    selected_books: list[str]
    states: list[dict[str, object]]
    controls: dict[str, list[int]]
    inputs: dict[str, dict[str, object]]
    reader_input_sha256: str
    artifacts: list[Artifact]


def describe(path: Path, root: Path) -> Artifact:
    file = path.resolve(strict=True)
    return {"path": file.relative_to(root).as_posix(), "sha256": ui_test.dependencies.sha256(file)}


def fixture_digest() -> str:
    return fixture_sha256(FIXTURES, ui_test.build.ROOT)


def inspect_inputs(
    directory: Path, root: Path,
) -> tuple[dict[str, dict[str, object]], dict[str, PurePosixPath], list[Artifact]]:
    history_path = directory / INPUT_HISTORY
    history = json.loads(history_path.read_bytes())
    fixture_history = [(PurePosixPath(entry["file"]), entry["time"]) for entry in history
                       if PurePosixPath(entry["file"]).parent.name == INPUT_FOLDER]
    expected_history = [(name + ".txt", values[-1]) for name, values in INPUTS.items()]
    if [(file.name, timestamp) for file, timestamp in fixture_history] != expected_history:
        raise ValueError(f"{directory}: wrong book paths, timestamps or order in the persisted reading history")
    if len({file.parent for file, _ in fixture_history}) != 1 or not all(
        file.is_absolute() for file, _ in fixture_history
    ):
        raise ValueError(f"{directory}: reading history did not use a single recorded fixture directory")
    sources = {file.name: file for file, _ in fixture_history}
    inputs: dict[str, dict[str, object]] = {}
    evidence = [describe(history_path, root)]
    for name, (title, author, status, progress, timestamp) in INPUTS.items():
        filename = name + ".txt"
        expected = name != "HarborMissing"
        book = directory / INPUT_FOLDER / filename
        if book.is_file() != expected or (expected and book.read_text(encoding="utf-8")
                                          != f"A local book for the KOAssistant picker: {title}\n"):
            raise ValueError(f"{directory}: wrong presence or contents for {filename}")
        if expected:
            evidence.append(describe(book, root))
        sidecar_relative = Path(name + ".sdr", "metadata.txt.lua")
        sidecar = directory / INPUT_FOLDER / sidecar_relative
        original = sources[filename]
        header, settings = sidecar.read_text(encoding="utf-8").split("\n", 1)
        if header != f"-- {original.parent / sidecar_relative.as_posix()}":
            raise ValueError(f"{sidecar}: sidecar belongs to another fixture directory")
        expected_settings = {"doc_path": str(original), "authors": author, "title": title,
                             "display_title": title, "percent_finished": progress, "status": status}
        for key, value in expected_settings.items():
            literal = json.dumps(value, ensure_ascii=False)
            if re.findall(rf'^\s*\["{key}"\] = (.*),$', settings, flags=re.MULTILINE) != [literal]:
                raise ValueError(f"{sidecar}: wrong recorded {key}")
        evidence.append(describe(sidecar, root))
        inputs[filename] = {"title": title, "author": author, "status": status, "progress": progress,
                            "time": timestamp, "exists": expected}
    return inputs, sources, evidence


def observe(directory: Path, profile: str, source: str, archive: Path, root: Path) -> Observation:
    from PIL import Image, ImageChops

    run = metadata(directory, profile, "en", cycles=1)
    if (run["source"], run["distribution_sha256"]) != (source, ui_test.checked_distribution(archive)):
        raise ValueError(f"{directory}: wrong source revision or distribution")
    if (directory / "fixture.sha256").read_text(encoding="ascii").strip() != fixture_digest():
        raise ValueError(f"{directory}: wrong fixture revision")
    size = run["width"], run["height"]
    log = (directory / "run.log").read_text(encoding="utf-8")
    inputs, sources, input_evidence = inspect_inputs(directory, root)
    dispatched = re.findall(r"KOAssistant: Selected file \d+: ([^\r\n]+)", log)
    if (sorted(file.rstrip() for file in dispatched) != sorted(str(sources[book]) for book in BOOKS)
            or log.count("Got 6 prompts from input context: multi_book") != 2):
        raise ValueError(f"{directory}: composer received the wrong selected books or context")

    observations = directory / "book-picker.json"
    records: list[dict[str, Any]] = json.loads(observations.read_bytes())
    if len(records) != len(EVENTS):
        raise ValueError(f"{directory}: incomplete picker and composer route")
    frames: dict[str, Image.Image] = {}
    evidence = [describe(directory / name, root) for name in ("profile.json", "fixture.sha256", "book-picker.json")]
    reader_fixture = directory / READER_FIXTURE
    reader_text = reader_fixture.read_text(encoding="utf-8")
    if not reader_text.startswith("A Reader opens a book") or not reader_text.endswith("Harbour marks the end of the passage.\n"):
        raise ValueError(f"{directory}: wrong initial Reader document")
    reader_input = describe(reader_fixture, root)
    geometry: dict[str, list[int]] = {}
    for expected, observed in zip(EVENTS, records):
        event = expected["event"]
        bounds = observed.pop(CONTROLS[event]) if event in CONTROLS else None
        keyboard = observed.pop("keyboard_top") if event == "search" else size[1]
        if observed != expected:
            raise ValueError(f"{directory}/{event}: wrong UI state {observed}")
        path = directory / f"book-picker-{event}.png"
        with Image.open(path) as opened:
            if opened.format != "PNG" or opened.size != size:
                raise ValueError(f"{path}: wrong screenshot format or dimensions")
            picture = opened.convert("L")
        frames[event] = picture
        evidence.append(describe(path, root))
        if event in CONTROLS:
            if not isinstance(bounds, list) or len(bounds) != 4 or any(type(n) is not int for n in bounds):
                raise ValueError(f"{directory}/{event}: invalid control coordinates {bounds}")
            x, y, width, height = bounds
            if (not 0 <= x < x + width <= size[0]
                    or not 0 <= y < y + height <= keyboard <= size[1]):
                raise ValueError(f"{directory}/{event}: clipped control {bounds} adjacent to {keyboard}")
            extrema = picture.crop((x, y, x + width, y + height)).getextrema()
            dark, light = cast(tuple[int, int], extrema)
            if dark >= 128 or light <= 200:
                raise ValueError(f"{directory}/{event}: screenshot did not draw the visible control")
            geometry[event] = bounds
    for first, second in (("history", "matches"), ("matches", "finished"), ("finished", "chosen"),
                          ("composer", "composer-options"), ("composer-expanded", "reader")):
        if ImageChops.difference(frames[first], frames[second]).getbbox() is None:
            raise ValueError(f"{directory}: {first} and {second} render as the same state")
    if ImageChops.difference(frames["chosen"], frames["cancel-search"]).getbbox() is not None:
        raise ValueError(f"{directory}: cancelling the search changed the selected view")
    return {"runtime": run, "selected_books": sorted(BOOKS), "states": records, "controls": geometry,
            "inputs": inputs, "reader_input_sha256": reader_input["sha256"],
            "artifacts": [*evidence, reader_input, *input_evidence]}
