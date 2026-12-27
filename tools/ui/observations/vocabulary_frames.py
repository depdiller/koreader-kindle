"""Vocabulary frames observations for KindleHF regression tests."""

import hashlib
from PIL import ImageChops

from ui.observations.action_pixels import box_pil, contained, read_pixels


BACKDROP_STATES = ("before", "overlay", "after")
BACKDROP_FILES = tuple(f"vocabulary-backdrop-{state}.png" for state in BACKDROP_STATES) + (
    "vocabulary-backdrop-refresh.tsv",
)
REVIEW_SHOTS = ("review-long-excerpt", "review-excerpt-end", "review-back", "review-scroll", "no-due")
SEARCH_SHOTS = ("long-search", "search-editor", "no-matches", "book-filter", "filter-empty")
REVIEW_REFRESH = "vocabulary-review-excerpt-refresh.tsv"


def read_backdrop(directory, size):
    region = (0, 0, 8, 8)
    before, overlay, after = (read_pixels(directory / file, size) for file in BACKDROP_FILES[:-1])
    bbox = box_pil(region)
    if ImageChops.difference(before, overlay).getbbox() != bbox:
        raise ValueError(f"{directory}: the overlay did not cover exactly the probe bounds")
    tone = 0 if before.getpixel(bbox[:2]) > 127 else 255
    if overlay.crop(bbox).getextrema() != (tone, tone):
        raise ValueError(f"{directory}: the probe did not paint the expected contrasting tone")
    if ImageChops.difference(before, after).getbbox() is not None:
        raise ValueError(f"{directory}: the frame did not recover after the overlay closed")
    refresh = (directory / BACKDROP_FILES[-1]).read_text(encoding="utf-8").splitlines()
    if refresh != ["mode\tx\ty\tw\th", "ui\t" + "\t".join(map(str, region))]:
        raise ValueError(f"{directory}: closing the overlay did not request exactly one regional UI update")
    return {
        "probe_bounds": list(region),
        "region_pixels_sha256": {state: hashlib.sha256(frame.crop(bbox).tobytes()).hexdigest()
                                 for state, frame in zip(BACKDROP_STATES, (before, overlay, after), strict=True)},
        "closing_refresh": [{"mode": "ui", "bounds": list(region)}],
        "frame_restored": True,
    }


def difference_bounds(frames, first, second):
    bbox = ImageChops.difference(frames[first], frames[second]).getbbox()
    if bbox is None:
        raise ValueError(f"{first} → {second}: no changed pixels")
    x, y, right, bottom = bbox
    return (x, y, right - x, bottom - y)


def frame_digests(frames):
    return {name: hashlib.sha256(frame.tobytes()).hexdigest() for name, frame in frames.items()}


def require_faults(directory, expected):
    lines = (directory / "run.log").read_text(encoding="utf-8").splitlines()
    counts = {marker: sum(marker in line for line in lines) for marker in expected}
    if counts != expected:
        raise ValueError(f"{directory}: wrong runtime fault counts: {counts}")
    return counts


def read_review_prompt(directory, size):
    frames = {name: read_pixels(directory / f"vocabulary-{name}.png", size) for name in REVIEW_SHOTS}
    lines = (directory / REVIEW_REFRESH).read_text(encoding="utf-8").splitlines()
    if len(lines) != 2 or lines[0] != "mode\tx\ty\tw\th":
        raise ValueError(f"{directory}: expected one Review excerpt update")
    mode, *values = lines[1].split("\t")
    bounds = tuple(map(int, values))
    if len(bounds) != 4 or mode not in ("ui", "partial") or not contained(bounds, (0, 0, *size)):
        raise ValueError(f"{directory}: invalid Review excerpt refresh")
    excerpt = difference_bounds(frames, "review-long-excerpt", "review-excerpt-end")
    if not contained(excerpt, bounds):
        raise ValueError(f"{directory}: reaching the end of the excerpt changed unrelated pixels")
    return {
        "read_faults": require_faults(directory, {"injected read failure for current Review card": 1}),
        "excerpt_update": {"mode": mode, "bounds": list(bounds)},
        "excerpt_change": list(excerpt),
        "answer_change": list(difference_bounds(frames, "review-long-excerpt", "review-back")),
        "answer_scroll_change": list(difference_bounds(frames, "review-back", "review-scroll")),
        "empty_due_change": list(difference_bounds(frames, "review-back", "no-due")),
        "frames": frame_digests(frames),
    }


def read_search_and_filter(directory, size):
    frames = {name: read_pixels(directory / f"vocabulary-{name}.png", size) for name in SEARCH_SHOTS}
    no_matches = difference_bounds(frames, "long-search", "no-matches")
    x, _, width, height = no_matches
    if x <= 0 or x + width >= size[0] or height * 2 >= size[1]:
        raise ValueError(f"{directory}: no-match feedback exceeds its compact overlay bounds")
    return {
        "faults": require_faults(directory, {
            "Vocab Words: unable to search": 2,
            "test rejection after the first filter write": 1,
            "UNIQUE constraint failed: title.name": 1,
        }),
        "no_matches_overlay": list(no_matches),
        "editor_change": list(difference_bounds(frames, "long-search", "search-editor")),
        "filter_change": list(difference_bounds(frames, "book-filter", "filter-empty")),
        "frames": frame_digests(frames),
    }
