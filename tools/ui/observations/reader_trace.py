"""Reader trace observations for KindleHF regression tests."""

import math
from pathlib import Path
import re

from ui.observations.evidence import require
from ui.observations.reader_geometry import (
    Fields, check_geometry, clipped_rectangle, measure_xray_corners, png_digest, read_trace,
    rectangle,
)


CASES = {"epub-selection": "epub-selection", "pdf-range": "pdf-selection", "xray-details": "xray"}
FRAMES = {
    "epub-selection": ("epub-opening-page", "epub-saved-selection", "epub-linked-selection",
                       "epub-rtl-scroll-selection", "epub-rtl-multiline", "epub-rtl-rotated", "epub-annotation-return"),
    "pdf-range": ("pdf-selection-end", "pdf-saved-selection-end", "pdf-reflow-selection"),
    "xray-details": ("xray-bottom-right", "xray-closed-after-settings", "xray-connections-linked",
                     "xray-rotation-before", "xray-rotation-after"),
}
ROTATED = {"epub-rtl-rotated", "xray-rotation-after"}
PANEL_FRAMES = {"epub-annotation-return", "pdf-saved-selection-end"}


def check_trace(case: str, directory: Path, width: int, height: int, dpi: int) -> tuple[dict[str, object], list[Path]]:
    path = directory / "reader-variants.tsv"
    trace = read_trace(path)
    files = [path]
    refresh = trace.pop("frame")
    require(tuple(row[0] for row in refresh) == FRAMES[case], f"Wrong frame sequence: {refresh}")
    frames = {}
    refreshes = []
    for name, w, h, mode, region in refresh:
        expected = (height, width) if name in ROTATED else (width, height)
        require((int(w), int(h)) == expected, f"Wrong {name} viewport {w}x{h}")
        require(mode in {"ui", "[ui]", "partial", "[partial]", "fast", "full", "flashui", "flashpartial", "a2"},
                f"Wrong refresh mode {mode}")
        refreshes.append((name, mode, clipped_rectangle(region, *expected)))
        path = directory / (name + ".png")
        digest = png_digest(path, expected)
        files.append(path)
        if name not in PANEL_FRAMES:
            frames[name] = digest

    def single(event: str) -> Fields:
        rows = trace.pop(event)
        require(len(rows) == 1, f"Expected one {event} observation, got {len(rows)}")
        return rows[0]

    def panel_frame(name: str) -> str:
        panel, = single(name)
        _, _, panel_w, panel_h = rectangle(panel, width, height)
        path = directory / (name + ".png")
        frames[name] = png_digest(path, (int(panel_w), int(panel_h)))
        files.append(path)
        return panel

    measured: dict[str, object] = {"frames": frames, "refresh": refreshes}
    if case == "xray-details":
        repaint_log = directory / "xray-repaint.tsv"
        repaint = read_trace(repaint_log)
        require(set(repaint) == {"xray-corner"}, "Unexpected X-Ray repaint observations")
        corners, corner_files = measure_xray_corners(directory, repaint["xray-corner"], width, height, dpi)
        measured["corners"] = corners
        files.extend([repaint_log, *corner_files])
        count, retained, before, after, on_top = single("xray-closed")
        require(int(count) >= 4 and retained == "0" and bool(before) and before == after and on_top == "true",
                f"X-Ray retained closed Details or changed reading position: {(count, retained, before, after, on_top)}")
        words = trace.pop("xray-dictionary")
        require(len(words) == 3 and re.findall(r"[^\W_]+", words[1][0])[:1] == [words[0][0]]
                and len(re.findall(r"[^\W_]+", words[1][0])) == 2 and words[2][0] == "Reader"
                and all(phase == "xray-bottom-right" for _, phase in words),
                f"Incorrect X-Ray Dictionary payloads: {words}")
        geometry = directory / "xray-geometry.tsv"
        files.append(geometry)
        measured.update(xray_closed=(count, retained, before, after), dictionary=words,
                        geometry=check_geometry(geometry, width, height, dpi))
    else:
        selections: dict[str, Fields] = {}
        for name, selected, position, first, last, range_counts, panel, actions in trace.pop("selection"):
            require(name not in selections and bool(selected and position and first and last), f"Incomplete selection {name}")
            rectangle(panel, width, height)
            buttons = {}
            for entry in actions.split("|"):
                name_or_label, state, bounds = entry.split(":")
                require(state in {"true", "false"}, f"Unknown {name_or_label} state in {name}")
                _, _, w, h = rectangle(bounds, width, height)
                require(min(w, h) >= math.floor(9.6 * dpi / 25.4), f"Undersized action in {name}: {name_or_label}")
                buttons[name_or_label] = state
            require(buttons.get("lookup_book_selection") == "true", f"Missing Dictionary action in {name}: {buttons}")
            is_saved = name in {"epub-saved-selection", "pdf-saved-selection-end"}
            require(buttons.get("save_book_highlight") == ("false" if is_saved else "true")
                    and buttons.get("extend_book_selection") == ("true" if is_saved else None)
                    and "Follow Link" not in buttons, f"Wrong selection actions in {name}: {buttons}")
            selections[name] = (selected, position, first, last, range_counts, panel, actions)
        measured["selection"] = selections
        if case == "epub-selection":
            saved = selections["epub-saved-selection"]
            linked = selections["epub-linked-selection"]
            rtl = selections["epub-rtl-scroll-selection"]
            multiline = selections["epub-rtl-multiline"]
            require(saved[0] == "Anchorage" and linked[0] == "Harbour" and rtl[0] == "مرفأ"
                    and "Harbour" in multiline[0] and "مرفأ" in multiline[0] and multiline[2] != multiline[3],
                    f"EPUB actions used the wrong source or range: {selections}")
            boxes, y1, y2 = map(int, single("epub-multiline"))
            require(boxes > 1 and y1 != y2, "EPUB range does not span multiple visible lines")
            rotation = single("epub-rotated")
            require(rotation == (str(height), str(width), "false"),
                    f"EPUB did not rotate: {rotation}")
            position = single("epub-position")
            require(position == (linked[1], linked[1]), f"Rotation moved the linked EPUB position: {position}")
            annotation = single("epub-annotation")
            require(annotation == ("1", "true", "Anchorage", "A note on the opening page.", saved[2], saved[3]),
                    f"EPUB saved annotation changed: {annotation}")
            link = trace.pop("epub-link")
            require(len(link) == 2 and link[0] == link[1] and link[0][1] == saved[1]
                    and link[0][2:] == (linked[1], "true"), f"EPUB lost the original hyperlink: {link}")
            page, count, source_page, active_page, xpointer = single("epub-source")
            require(page == source_page == link[0][0] and active_page != page and int(count) >= int(active_page)
                    and xpointer == linked[1], "EPUB source preview replaced the destination or opened the wrong page")
            measured.update(multiline=(boxes, y1, y2), rotated=rotation, position=position, annotation=annotation,
                            link=link, source=(page, count, source_page, active_page, xpointer),
                            note_panel=panel_frame("epub-note-panel"))
        else:
            fresh, saved, reflow = (selections[name] for name in FRAMES[case])
            require(panel_frame("pdf-saved-panel") == saved[5], "Saved PDF crop missed the selection menu")
            require(fresh[:5] == saved[:5] and fresh[1] == "4"
                    and tuple(value.split(",")[0] for value in fresh[2:4]) == ("1", "4")
                    and all(word in fresh[0] for word in ("Anchorage", "Midway", "Harbour")),
                    "Fresh and reopened PDF selections disagree on text, coordinates, range or viewport")
            counts = list(map(int, fresh[4].split(",")))
            require(len(counts) == 4 and counts[1] == 0 and all(counts[i] > 0 for i in (0, 2, 3)),
                    f"The blank PDF page contributed boxes or nonblank pages lost text: {counts}")
            lookups = trace.pop("pdf-dictionary")
            require(tuple(row[0] for row in lookups) == (*FRAMES[case], "pdf-reflow-selection")
                    and lookups[0][1:] == lookups[1][1:] and lookups[2][1] == lookups[3][1],
                    f"Wrong fresh/saved PDF anchor sequence: {lookups}")
            for phase, text, anchors in lookups:
                require(text == (reflow[0] if phase == "pdf-reflow-selection" else fresh[0]), f"Wrong PDF lookup source in {phase}")
                for anchor in anchors.split("|"):
                    rectangle(anchor, width, height)
            displayed, anchors, panel, before, after, dismissed = single("pdf-dictionary-open")
            require((displayed, anchors) == lookups[0][1:] and before == after == "4" and dismissed == "true",
                    "Live PDF Dictionary lost the selected phrase, anchor or return position")
            rectangle(panel, width, height)
            persisted = directory / "pdf-note-persistence.tsv"
            files.append(persisted)
            stored = persisted.read_text(encoding="utf-8").splitlines()[0].split("\t")
            require(stored == ["saved", "1", "Reviewing the coast", "lighten", "1", "4"],
                    f"PDF reopen did not retain the saved range: {stored}")
            measured["dictionary"] = lookups
            measured["dictionary_opened"] = (displayed, anchors, before, after)
            measured["reopened"] = stored
    require(not trace, f"Unexpected {case} observations: {sorted(trace)}")
    return measured, files
