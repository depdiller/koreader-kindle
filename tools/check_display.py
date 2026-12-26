"""Compare every submitted frame. Only named, measured repairs may change it."""
from dataclasses import replace
import math
import re

from display_trace import Update, Window, read, summary

# Zero-based frame and submission within the probe. All other fields, including
# intermediate pixels, must match the released installation.
QUIETER = {
    "notes": {"draft-cancel": (4, 0), "draft-hide-cancel": (5, 0), "draft-empty-save": (4, 0),
              **{name: (1, 0) for name in ("note-cancel", "bookmark-previous", "pdf-reopened-before-cancel",
                                           "pdf-reopened-after-cancel", "repair-cache-cancel")}},
    "lookup": {"dictionary-disabled-small": (0, 0), "dictionary-direct-large": (4, 0),
               "dictionary-russian-wrap": (0, 0), "dictionary-mirrored-many": (0, 0),
               "picker-long-columns": (11, 0), "html-short-to-short": (2, 0),
               "html-long-to-short": (0, 0), "wiki-image-offline": (2, 0),
               "dictionary-saved-first-book": (0, 1), "translate-error-dialog": (0, 0),
               "dictionary-update-failure": (0, 1)},
    "vocab": {"dictionary-details": (4, 0)},
    "assistant": {"explain": (1, 0), "dictionary": (1, 0), "translate": (1, 0),
                  "repair-late-first-reply": (1, 0), "end": (0, 0)},
    "history": {"xray-history": (0, 0), **{
        label: (0, 0) for pos in ("left", "right-two", "right-three", "right-four", "bottom")
        for label in (f"xray-word-{pos}", f"xray-{pos}-translate-menu", f"xray-{pos}-dismiss-menu")
        if label != "xray-left-dismiss-menu"}},
}


def quieter(group, key, old):
    pos = QUIETER.get(group, {}).get(key)
    if group == "lookup" and key.startswith("dictionary-language-"):
        pos = (0, 0)
    if pos is None:
        return old
    i, j = pos
    frames = list(old.frames)
    updates = list(frames[i].updates)
    if updates[j].mode != "flashui":
        raise ValueError(f"{key}: released flash missing")
    mode = {"translate-error-dialog": "[ui]", "end": "partial"}.get(key, "ui")
    updates[j] = replace(updates[j], mode=mode)
    frames[i] = replace(frames[i], updates=tuple(updates))
    return replace(old, frames=tuple(frames))


def modes(window):
    return [",".join(u.mode for u in f.updates) for f in window.frames]


def covered(window):
    return window.residual == 0 and all(f.residual == 0 for f in window.frames)


def translation(key, old, new, size):
    # The full movable frame includes all wrapped action rows, even when the
    # old submission missed the last row. The next selection closes that box.
    rect = {(600, 800): (13, 181, 574, 437), (1272, 1696): (28, 407, 1216, 882),
            (1696, 1272): (28, 322, 1640, 628)}[size]
    if len(new.frames) != len(old.frames) or len(new.frames) < 2:
        return False
    first, second = new.frames[:2]
    prev, close = old.frames[:2]
    if second.updates != (Update(size, "ui", rect, False, False),) or second.residual:
        return False
    if key == "translate-wrapped-selection":
        return (len(new.frames) == 2 and first == prev and close.residual > 0
                and old.residual == close.residual and not new.residual)
    return (prev.residual > 0 and not first.residual and first.updates == prev.updates
            and modes(old)[1] in ("fast,ui", "ui") and second.crc == close.crc
            and new.frames[2:] == old.frames[2:] and (new.crc, new.residual) == (old.crc, old.residual))


def history(key, old, new, size):
    # Existing tag used to throw before opening the chooser. A successful
    # selection shows the changed tag and returns to the same history.
    if key in ("repair-existing-tag", "history-existing-tag"):
        title, menu, row, selected, restored = {
            (600, 800): ((194,5,212,56), (30,236,540,327), (34,429,532,40), (209,5,182,56), (30,259,540,282)),
            (1272, 1696): ((403,11,466,121), (64,487,1144,722), (73,913,1126,87), (437,11,398,121), (64,537,1144,622)),
            (1696, 1272): ((615,11,466,121), (276,275,1144,722), (285,701,1126,87), (649,11,398,121), (276,325,1144,622)),
        }[size]
        def ui(box, mode="ui"):
            return Update(size, mode, box, False, False)
        if key == "repair-existing-tag":
            expected = [(ui(title), ui(menu)), (ui(row, "fast"),), (ui(menu, "flashui"), ui(selected))]
        else:
            expected = [(ui(selected), ui(restored, "flashui"))]
            if new.crc != old.crc:
                return False
        return covered(new) and [frame.updates for frame in new.frames] == expected
    match = re.fullmatch("(repair-align|notebook)-(right|left|justify)", key)
    if not match:
        return old == new
    editor, anchor, widths = {
        (600, 800): ((13,5,574,777), (26,5,305), (397,356,376)),
        (1272, 1696): ((28,11,1216,1641), (56,11,614), (875,789,803)),
        (1696, 1272): ((38,11,1619,1233), (66,11,599), (1033,963,1005)),
    }[size]
    if match[1] == "repair-align":
        return (modes(new) == ["ui", "fast", "ui"] and new.frames[:-1] == old.frames[:-1]
                and new.frames[-1].updates == (Update(size, "ui", editor, False, False),)
                and not new.frames[-1].residual and not new.residual)
    x, y, h = anchor
    width = widths[("right", "left", "justify").index(match[2])]
    return new == replace(old, frames=(replace(old.frames[0], updates=(Update(size, "ui", (x,y,width,h), False, False),)),))


def fractional_rows(old, new, prior_residual=0):
    # The release requests fractional PDF menu rows. Cover the last pixel
    # without moving the widget, changing any waveform or adding a paint.
    if len(new.frames) != len(old.frames):
        return False
    adjusted = 0
    for before, after in zip(old.frames, new.frames):
        expected = []
        for u in before.updates:
            x, y, w, h = u.rect
            if y % 1 == 0.5:
                adjusted += 1
                u = replace(u, rect=(x, y - 0.5, w, h + 1))
            expected.append(u)
        if tuple(expected) != after.updates:
            return False
        if before.updates == after.updates or before.residual == 0:
            if (before.residual, before.crc) != (after.residual, after.crc):
                return False
        elif after.residual != prior_residual:
            return False
    if not adjusted:
        return old == new
    return new.residual == 0 and (old.residual > 0 or new.crc == old.crc)


def html_popup(old, new):
    # The popup adds a missing bottom row. Feedback paints within the popup,
    # leaving exactly the same change to the panel in both frames (CRC is affine).
    if len(old.frames) != 7 or len(new.frames) != 7:
        return False
    menu, pressed = old.frames[4:6]
    shown, feedback = new.frames[4:6]
    prior = old.frames[3].residual
    if len(menu.updates) != 1 or modes(old)[4:6] != ["ui", "fast"]:
        return False
    update = menu.updates[0]
    x, y, w, h = update.rect
    top = math.floor(y)
    covered_box = (x, top, w, math.ceil(y + h) - top)
    def delta(frame, corrected):
        return int(frame.crc, 16) ^ int(corrected.crc, 16)
    return (top != y and menu.residual == pressed.residual > prior
            and delta(menu, shown) == delta(pressed, feedback) != 0
            and shown.updates == (replace(update, rect=covered_box),)
            and pressed.updates == feedback.updates and shown.residual == feedback.residual == prior
            and new == replace(old, frames=old.frames[:4] + (shown, feedback) + old.frames[6:]))


def rotated_preview(old, new, size, previous=None, *, reopen=True):
    # The release flashes the old preview, closes it on nextTick, then
    # submits the rotated page. Send that exact page in the full refresh.
    start = 0 if previous is not None else 8
    if len(old.frames) != start + 2 + int(reopen):
        return False
    stale, page = old.frames[start:start + 2]
    prior = previous if previous is not None else old.frames[start - 1].crc
    rotated = size[::-1]
    full = Update(rotated, "full", (0, 0, *rotated), False, False)
    if (stale.updates != (full,) or page.updates != (replace(full, mode="ui"),)
            or stale.residual or page.residual or stale.crc != prior or page.crc == prior):
        return False
    expected = old.frames[:start] + (replace(page, updates=(full,)),) + old.frames[start + 2:]
    return new == replace(old, frames=expected)


def matches(group, key, base, candidate, size):
    old, new = quieter(group, key, base[key]), candidate[key]
    if group == "notes" and key == "note-preview-rotated":
        return rotated_preview(old, new, size, base["note-preview-loading"].crc, reopen=False)
    if group == "ui" and key == "preview-replaced-after-rotation":
        return rotated_preview(old, new, size, base["preview-before-rotation"].crc)
    if group == "vocab" and key == "rotated-after-late-tile":
        return rotated_preview(old, new, size)
    if ((group == "reading" and re.fullmatch(r"pdf-page-((choose|style|more)-(invert|strikeout|underscore|lighten)|color-red)", key))
            or (group == "notes" and key == "pdf-reflow")):
        return fractional_rows(old, new)
    mixed = re.fullmatch(r"mixed-(?:note|highlight)-(9|1[0-6])", key)
    if group == "reading" and mixed and size == (600, 800):
        # The clipped chooser retains its rounded corners from the previous
        # paint. Row feedback must cover the last row without touching them.
        row = base["mixed-row-" + mixed[1]]
        return (old.frames[0].residual > row.residual and new.frames[0].residual == row.residual
                and fractional_rows(old, new, row.residual))
    if group == "history":
        return history(key, old, new, size)
    if group == "lookup" and key in ("html-short-to-short", "html-long-to-short"):
        return html_popup(old, new)
    if group == "lookup" and key in ("translate-wrapped-selection", "translate-nbsp"):
        return translation(key, old, new, size)
    if group == "assistant":
        if key == "repair-late-first-reply":
            return (len(old.frames) == 5 and modes(old)[-1] == "ui" and covered(new)
                    and new == Window(old.frames[:-1], 0, base["current-viewer"].crc))
        if key == "current-viewer":
            return modes(old) == ["ui"] and new == replace(old, frames=())
    if group == "vocab":
        if key == "repair-words-orphan":
            return (modes(old) == ["ui"] and modes(new) == ["flashui"] and covered(new)
                    and new.frames[0].updates == base["late-go"].frames[-1].updates
                    and new.crc == base["late-go"].crc)
        if key == "late-go":
            return modes(old) == ["fast", "flashui"] and new == replace(old, frames=())
    return old == new


def verify(pair, group, size, labels, repairs, validate=None):
    base, candidate = [read(pair / side / "display.tsv", size, labels, repairs) for side in ("base", "candidate")]
    if list(base) != list(candidate):
        raise ValueError(f"{pair}: display probe order changed")
    for key in base:
        if not matches(group, key, base, candidate, size):
            old, new = quieter(group, key, base[key]), candidate[key]
            mismatch = next((f"frame {i}: {a} -> {b}" for i, (a, b) in
                             enumerate(zip(old.frames, new.frames)) if a != b),
                            f"frames {len(old.frames)} -> {len(new.frames)}, "
                            f"end {(old.residual, old.crc)} -> {(new.residual, new.crc)}")
            raise ValueError(f"{pair}/{key}: update, intermediate panel or uncovered pixels differ "
                             f"{modes(old)} -> {modes(new)}. First difference: {mismatch}")
    if validate:
        for label in labels:
            # PNG equality has been checked already. Decode each pair once.
            validate(pair / "base" / f"probe-{label}.png", label, (base[label], candidate[label]))
        for side, windows in (("base", base), ("candidate", candidate)):
            for name in repairs:
                key = "repair-" + name
                validate(pair / side / f"{key}.png", key, (windows[key],))
    return {"base": summary(base), "candidate": summary(candidate)}
