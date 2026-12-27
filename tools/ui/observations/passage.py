"""Passage observations for KindleHF regression tests."""

from pathlib import Path
from typing import TYPE_CHECKING, Any

from ui.observations.evidence import require
from ui.observations.review_session import (
    SCENARIO, SELECTIONS, SourceInput, check_queue, load_json, sqlite_snapshot,
)


if TYPE_CHECKING:
    from PIL import Image


PNG_SUFFIXES = ("unhighlighted", "card-first", "card-next", "review-first", "review-next")


def pixels(path: Path) -> "Image.Image":
    from PIL import Image

    with Image.open(path) as image:
        require(image.format == "PNG", f"{path}: missing PNG")
        return image.convert("L")


def image_observations(folder: Path, format: str) -> dict[str, Any]:
    from PIL import ImageChops

    images = {suffix: pixels(folder / f"{format}-{suffix}.png") for suffix in PNG_SUFFIXES}
    first, following, plain = (images[name] for name in ("card-first", "card-next", "unhighlighted"))
    require(first.size == plain.size and first.tobytes() == images["review-first"].tobytes()
            and following.tobytes() == images["review-next"].tobytes()
            and first.tobytes() != following.tobytes(),
            f"{folder}: card and Review rendered different passages or next page repeated")
    diff = ImageChops.difference(first, plain)
    bbox = diff.getbbox()
    if bbox is None:
        raise ValueError(f"{folder}: {format.upper()} source highlight is missing from the rendered page")
    x0, y0, x1, y1 = bbox
    require(0 < x1 - x0 < first.width // 2 and 0 < y1 - y0 < first.height // 8,
            f"{folder}: {format.upper()} highlight is not confined to the selected line")
    shade = ImageChops.subtract(plain, first).crop(bbox)
    require(sum(shade.histogram()[12:]) > 12 and sum(ImageChops.subtract(first, plain).histogram()[12:]) == 0,
            f"{folder}: {format.upper()} unhighlighted control did not expose a darkened source range")
    return {"width": first.width, "height": first.height, "highlight": list(bbox)}


def passages(folder: Path, sources: dict[str, SourceInput]) -> dict[str, Any]:
    trace = load_json(folder / SCENARIO)
    records: dict[str, Any] = {}
    require(set(trace) == set(SELECTIONS), f"{folder}: EPUB and PDF observations required")
    ids: dict[str, str] = {}
    for format, (word, page) in SELECTIONS.items():
        seen = trace[format]
        db = sqlite_snapshot(folder / f"{format}-saved.sqlite3", sources, ids)
        for view in (seen["initial"], seen["card_return"]["review"], seen["review_return"]["review"]):
            check_queue(view, ids, [word])
        card = db[word]
        source = card["source"]
        if source is None:
            raise ValueError(f"{folder}: {format.upper()} card has no source")
        excerpt = "Midway continues" if format == "pdf" else word
        quote = f"Before 【{excerpt}】 after"
        expected = [excerpt, *source[6]]
        original = seen["origin"]
        review = {"id": word, "queue": [word], "index": 1, "word": word, "note": f"Saved definition for {word}",
                  "revealed": True, "total": 0, "correct": 0}
        returned = {"position": original, "selection": expected, "review": review}
        require(source[0] == f"selection.{format}" and source[3] == excerpt
                and card["note"] == review["note"] and card["due_time"] == 0
                and seen == {
                    "origin": original, "initial": review, "selection": expected,
                    "card_range": expected, "review_range": expected, "card_pages": [page, page + 1],
                    "review_pages": [page, page + 1], "card_return": returned, "review_return": returned,
                    "replaced_open": "This passage is no longer available.",
                    "replaced_quote": quote, "missing_quote": quote, "legacy_quote": quote,
                }, f"{folder}: {format.upper()} source, page, or return identity differs")
        if format == "epub":
            require(original["page"] == page and original["xpointer"] and original["history"] == 0
                    and all(isinstance(endpoint, str) for endpoint in expected[1:])
                    and source[2] == expected[1] and expected[1] != expected[2],
                    f"{folder}: invalid EPUB range")
        else:
            require(original == {"page": page, "xpointer": "", "history": 0} and source[2] == page
                    and all(len(endpoint) == 3 and endpoint[0] == page for endpoint in expected[1:])
                    and expected[1][1] < expected[2][1], f"{folder}: invalid PDF range")
        records[format] = {
            "view": seen, "sqlite": db, "images": image_observations(folder, format),
            "book": sources[f"selection.{format}"].sha256,
        }
    return records
