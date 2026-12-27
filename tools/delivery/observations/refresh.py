"""Exact refresh corrections for fractional rows, HTML and page rotation."""

from dataclasses import replace
import math

from display_trace import Update


def modes(window):
    return [",".join(u.mode for u in f.updates) for f in window.frames]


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
