"""Book actions observations for KindleHF regression tests."""

import hashlib
import json
from pathlib import Path, PurePosixPath
from typing import Any
from xml.etree import ElementTree
import zipfile

from delivery.proof.fixtures import fixture_sha256
import ui_test
from ui.observations.evidence import require


FIXTURES = ("tools/ui_test.py", "tools/ui/koassistant-four-actions.lua",
            "tools/ui/file-manager-actions.lua", "tools/ui/check_file_manager_actions.py")


BOOKS = {"Ada Finch - Tide Atlas of Harbours and River Crossings in the Northern Provinces "
         "and Along the Atlantic Coast.epub": ("Tide Atlas", "Ada Finch"),
         "Ben Marsh - River Notes.epub": ("River Notes", "Ben Marsh")}


FOLDER = "Empty folder"
COMPARE = "Compare with KOAssistant"
STATES = ("library", "folder-menu", "empty-selection", "book-menu", "one-book", "minimum",
          "selected", "two-books", "composer", "draft", "returned", "exit-selection", "single-book", "single-return")


def fixture_digest() -> str:
    return fixture_sha256(FIXTURES)


def evidence_files(directory: Path) -> list[Path]:
    frames = [(("assistant-settings" if state == "library" else "file-actions-" + state) + ".png") for state in STATES]
    return [directory / name for name in ("profile.json", "fixture.sha256", "file-actions.json", *frames,
                                          *("books/" + name for name in BOOKS))]


def read_books(directory: Path) -> dict[str, str]:
    digests = {}
    for name, (title, author) in BOOKS.items():
        path = directory / "books" / name
        with zipfile.ZipFile(path) as book:
            require(book.namelist()[0] == "mimetype" and book.read("mimetype") == b"application/epub+zip"
                    and book.testzip() is None, f"{path}: invalid EPUB container")
            require(b'full-path="package.opf"' in book.read("META-INF/container.xml"), f"{path}: invalid EPUB root")
            metadata = ElementTree.fromstring(book.read("package.opf"))
            namespace = "{http://purl.org/dc/elements/1.1/}"
            require(metadata.findtext(".//" + namespace + "title") == title
                    and metadata.findtext(".//" + namespace + "creator") == author, f"{path}: wrong book metadata")
        digests[name] = hashlib.sha256(path.read_bytes()).hexdigest()
    return digests


def observe(directory: Path, profile: str, ref: str, archive: Path) -> dict[str, Any]:
    from PIL import Image, ImageChops

    require((directory / "fixture.sha256").read_text().strip() == fixture_digest(), "Stale SDL fixture")
    size = ui_test.PROFILES[profile][:2]
    width, height, dpi = ui_test.PROFILES[profile]
    metadata = json.loads((directory / "profile.json").read_bytes())
    appimage_digest = ui_test.APPIMAGE_SHA256[metadata["core"]][metadata["arch"]]
    require(all(metadata.get(key) == value for key, value in {
        "source": ref, "profile": profile, "width": width, "height": height, "dpi": dpi,
        "appimage_sha256": appimage_digest, "distribution_sha256": ui_test.checked_distribution(archive),
        "cycles": 1, "menu_design": "project", "menu": "four-actions", "library": False,
        "legacy_russian_ui": False, "avoid_flashing_ui": False,
    }.items()), f"{directory}: wrong profile metadata")
    lines = (directory / "run.log").read_text(errors="replace").splitlines()
    require(lines.count("KINDLE_UI_TEST_OK") == 1
            and not any("Patching failed:" in line or "FILE_ACTIONS_ERROR:" in line or "stack traceback:" in line for line in lines),
            f"{directory}: clean FileManager run did not finish")
    trace = json.loads((directory / "file-actions.json").read_bytes())
    base = PurePosixPath(trace["root"])
    require(base.is_absolute() and base.name == "comparison-books", "Invalid fixture book directory")
    first, second = BOOKS
    paths = [str(base / name) for name in BOOKS]
    states: dict[str, dict[str, Any]] = {}
    inputs: list[dict[str, Any]] = []
    for record in trace["events"]:
        require(record.pop("library") is True and record.pop("reader") is False and record.pop("history") == 0,
                "FileManager was replaced or a book opened")
        event = record.pop("event")
        if event == "input":
            x, y = record["hit"]
            left, top, w, h = record["bounds"]
            require(w > 0 and h > 0 and (x, y) == (left + w // 2, top + h // 2)
                    and 0 <= x < width and 0 <= y < height, f"Touch missed the viewport: {record}")
            inputs.append(record)
        else:
            require(event not in states, f"Duplicate UI state {event}")
            states[event] = record
    require(tuple(states) == STATES, f"Unexpected state sequence {tuple(states)}")
    expected_input = [("hold", FOLDER), ("tap", "Select"), ("tap", "Library control"), ("tap", "Exit select mode"),
                      ("hold", first), ("tap", "Select"), ("tap", "Library control"), ("tap", COMPARE),
                      ("tap", "Dismiss minimum selection"), ("tap", second), ("tap", "Library control"),
                      ("tap", COMPARE), ("tap", "Comparison draft"), ("tap", "Close composer"),
                      ("tap", "Library control"), ("tap", "Exit select mode"),
                      ("hold", first), ("tap", "Chat/Action (KOA)"), ("tap", "Close single-book composer"),
                      ("tap", "Outside file menu")]
    require([(record["gesture"], record["label"]) for record in inputs] == expected_input,
            "Unexpected visible gestures in the file selection or composer")
    composer = states["composer"]
    config = composer.pop("config")
    require(config.get("multi") is True and config.get("single") is False and config.get("general") is False,
            "The dialog opened in the wrong context")
    entries = config["books"]
    comparison_fields = {name: tuple(reversed(Path(name).stem.split(" - ", 1))) for name in BOOKS}
    require(len(entries) == len(BOOKS) and {entry["file"]: (entry["title"], entry["authors"]) for entry in entries}
            == {str(base / name): fields for name, fields in comparison_fields.items()},
            "Comparison omitted or mismatched the file-name fallback")
    expected_context = "\n".join(f'{index}. "{entry["title"]}" by {entry["authors"]}'
                                 for index, entry in enumerate(entries, 1))
    require(config["context"] == "Selected 2 books for comparison:\n\n" + expected_context,
            "Comparison prompt lost or reordered its recorded book list")
    heading = states["book-menu"]
    x, y, w, h = heading["heading"]
    require(0 <= x < x + w <= width and 0 <= y < y + h <= heading["chat_top"] < height
            and heading["lines"] > 1 and h >= heading["lines"] * heading["line_height"],
            "The wrapped filename was clipped or overlapped the Chat/Action button")
    expected = {
        "library": {"path": str(base), "books": list(BOOKS), "folder": FOLDER, "dns_checks": 0},
        "folder-menu": {"title": "\u2066\u2068" + FOLDER + "\u2069\u2069", "assistant_action": False},
        "empty-selection": {"title": "No files selected", "compare": False},
        "book-menu": {"title": "\u2068" + Path(first).stem + "\u2069.epub", "assistant_action": "Chat/Action (KOA)",
                      **{key: heading[key] for key in ("heading", "lines", "line_height", "chat_top")}},
        "one-book": {"title": "1 file selected", "files": paths[:1], "compare": COMPARE},
        "minimum": {"text": "Please select at least 2 books to compare", "composer": False, "dns_checks": 0},
        "selected": {"files": paths},
        "two-books": {"title": "2 files selected", "files": paths, "compare": COMPARE},
        "composer": {"title": "Multi-Book: 2 books", "owner": True, "draft": "", "dns_checks": 1},
        "draft": {"keyboard": True, "draft": "Compare the maps."},
        "returned": {"path": str(base), "files": paths, "composer": False, "keyboard": False},
        "exit-selection": {"path": str(base), "active": False},
        "single-book": {"title": "KOAssistant Actions", "single": True, "multi": False, "general": False,
                        "file": paths[0], "book_title": Path(first).stem, "author": "", "dns_checks": 2},
        "single-return": {"path": str(base), "composer": False},
    }
    for event, fields in expected.items():
        require(states[event] == fields, f"Unexpected {event}: {states[event]}")
        if "path" in fields:
            states[event]["path"] = "."
        if "files" in fields:
            states[event]["files"] = [PurePosixPath(name).name for name in states[event]["files"]]
        if "file" in fields:
            states[event]["file"] = PurePosixPath(states[event]["file"]).name
    frames = {}
    for state, path in zip(STATES, evidence_files(directory)[3: 3 + len(STATES)]):
        with Image.open(path) as frame:
            require(frame.format == "PNG" and frame.size == size, f"{path}: wrong screen format or dimensions")
            frames[state] = frame.convert("L")
        darkest, lightest = frames[state].getextrema()
        require(darkest < 64 and lightest > 200, f"{path}: expected a painted screen")
    for left, right in (("library", "folder-menu"), ("book-menu", "one-book"), ("one-book", "minimum"),
                        ("two-books", "composer"), ("composer", "draft"), ("draft", "returned"),
                        ("library", "single-book")):
        require(ImageChops.difference(frames[left], frames[right]).getbbox() is not None, f"{right} did not repaint")
    for before, after in (("selected", "returned"), ("library", "exit-selection"), ("library", "single-return")):
        require(ImageChops.difference(frames[before], frames[after]).getbbox() is None, f"{after} changed the library pixels")
    return {"runtime": metadata, "book_sha256": read_books(directory), "states": states, "gestures": inputs,
            "comparison_books": {name: {"title": title, "author": author}
                                 for name, (title, author) in comparison_fields.items()}}
