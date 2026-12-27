"""Editor observations for KindleHF regression tests."""

from collections.abc import Mapping
import hashlib
from pathlib import Path
from typing import TypedDict

from ui.observations.evidence import require


RESULTS = ("dictionary", "translate", "assistant")
BOOK_FRAMES = ("first-book", "marker-saved", "first-book-turn", "first-book-resume", "marker-reopened")
EDITOR_FRAMES = {"first": "editor-first", "second": "editor-second", "intersection-edit": "editor-intersection",
                 **{route: f"editor-{route}" for route in RESULTS}}


NOTE_FRAMES = ("note-before-save", "note-after-save")
FRAMES = (*BOOK_FRAMES, *EDITOR_FRAMES.values(), *NOTE_FRAMES)
Record = tuple[str, ...]


class EditorObservation(TypedDict):
    before: str
    after: str
    cursor: tuple[int, int]
    keyboard: tuple[int, int, int, int]
    panel: tuple[int, int, int, int]


def read_ledger(path: Path) -> dict[str, list[Record]]:
    result: dict[str, list[Record]] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        event, *fields = line.split("\t")
        require(bool(event and fields), f"{path}: malformed note-editor observation {line!r}")
        result.setdefault(event, []).append(tuple(fields))
    return result


def single(data: Mapping[str, list[Record]], event: str) -> Record:
    records = data[event]
    require(len(records) == 1, f"Expected one observation for {event}, got {len(records)}")
    return records[0]


def check_editor(fields: Record, expected: str, suffix: str, size: tuple[int, int]) -> EditorObservation:
    before, after, visible, focused, *coordinates = fields
    cursor, next_cursor, kx, ky, kw, kh, px, py, pw, ph = map(int, coordinates)
    width, height = size
    require((before, after) == (expected, expected + suffix), f"Incorrect focused text input: {fields}")
    require((visible, focused) == ("true", "true") and (cursor, next_cursor) == (len(before) + 1, len(after) + 1),
            f"Missing keyboard, focus or correct caret location: {fields}")
    require(0 <= py < py + ph <= ky < ky + kh == height and 0 <= px < px + pw <= width and 0 <= kx < kx + kw <= width,
            f"Editor overlaps the keyboard or screen edge: {fields}")
    return {"before": before, "after": after, "cursor": (cursor, next_cursor),
            "keyboard": (kx, ky, kx + kw, ky + kh), "panel": (px, py, px + pw, py + ph)}


def check_visuals(directory: Path, size: tuple[int, int], marker: Record,
                  editors: Mapping[str, EditorObservation], note_box: tuple[int, int, int, int]) -> dict[str, object]:
    from PIL import Image, ImageChops

    frames: dict[str, Image.Image] = {}
    for name in FRAMES:
        with Image.open(directory / f"{name}.png") as image:
            require(image.size == size, f"{name}: expected {size}, got {image.size}")
            frames[name] = image.convert("L")
    xb, wb, x, y, w, h = map(int, marker)
    marker_box = (xb, y, xb + wb, y + h)
    require(0 <= x < x + w <= size[0] and 0 <= y < y + h <= size[1] and x + w <= xb < xb + wb <= size[0],
            f"Marker overlaps the marked text or leaves the page: {marker}")
    bare, marked, reopened = (frames[name] for name in ("first-book", "marker-saved", "marker-reopened"))
    require(ImageChops.difference(bare, marked).crop((x, y, x + w, y + h)).getbbox() is None,
            "A marker-only note altered the pixels of the selected word")
    require(bare.crop(marker_box).getextrema() == (255, 255), "Bare page already contains ink in the note margin")
    mark_pixels, reopened_pixels = marked.crop(marker_box), reopened.crop(marker_box)
    require(mark_pixels.getextrema()[0] < 128 and ImageChops.difference(mark_pixels, reopened_pixels).getbbox() is None,
            "Note marker failed to render or changed after restarting")
    require(ImageChops.difference(frames["first-book-turn"], frames["first-book-resume"]).getbbox() is None,
            "Restart did not render the saved reading position")
    require(ImageChops.difference(bare, frames["first-book-turn"]).getbbox() is not None,
            "Fixture did not leave the annotation page before closing")
    note_images = {name: frames[name].crop(note_box) for name in NOTE_FRAMES}
    require(ImageChops.difference(*note_images.values()).getbbox() is not None
            and all(image.getextrema()[0] < 128 for image in note_images.values()),
            "The Book note text did not visibly change after Save")
    return {"marker_box": marker_box, "word_box": (x, y, x + w, y + h),
            "note_frames": {name: hashlib.sha256(image.tobytes()).hexdigest() for name, image in note_images.items()},
            "book_frames": {name: hashlib.sha256(frames[name].tobytes()).hexdigest() for name in BOOK_FRAMES},
            "editor_frames": {name: {"panel": hashlib.sha256(frames[name].crop(editors[route]["panel"]).tobytes()).hexdigest(),
                                     "keyboard": hashlib.sha256(frames[name].crop(editors[route]["keyboard"]).tobytes()).hexdigest()}
                              for route, name in EDITOR_FRAMES.items()}}
