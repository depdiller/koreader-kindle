"""Read the panel actually submitted by UIManager, including inter-probe paints."""
from dataclasses import dataclass
import math
import re


@dataclass(frozen=True)
class Update:
    size: tuple
    mode: str
    rect: tuple
    dither: bool
    quiet: bool


@dataclass(frozen=True)
class Frame:
    updates: tuple
    residual: int
    crc: str


@dataclass(frozen=True)
class Window:
    frames: tuple
    residual: int
    crc: str


def _update(row, size):
    width, height, mode, *coords, dither, quiet = row
    viewport = int(width), int(height)
    if viewport not in (size, size[::-1]) or len(coords) != 4:
        raise ValueError(f"invalid viewport {row}")
    # Movable containers can straddle the screen edge, or use fractional coordinates.
    x, y, w, h = rect = tuple(map(float, coords))
    if (not all(math.isfinite(v) for v in rect)
            or w < 1 or h < 1 or x >= viewport[0] or y >= viewport[1] or x+w <= 0 or y+h <= 0):
        raise ValueError(f"empty or offscreen update {row}")
    if mode not in ("ui", "[ui]", "partial", "fast", "flashui", "full"):
        raise ValueError(f"unexpected waveform {mode}")
    if not {dither, quiet} <= {"false", "true"}:
        raise ValueError(f"invalid refresh flags {row}")
    if quiet == "true" and mode in ("full", "flashui"):
        raise ValueError(f"flashing in quiet mode {row}")
    return Update(viewport, mode, rect, dither == "true", quiet == "true")


def read(path, size, labels, repairs):
    windows, frames, pending = {}, [], []
    number = elapsed = 0
    last_crc = None
    with path.open(encoding="utf-8") as trace:
        for index, line in enumerate(trace, 1):
            where = f"{path}:{index}"
            event, seq, *fields = line.rstrip("\n").split("\t")
            if ("end" in windows or not line.endswith("\n")
                    or int(seq) != number + (event != "probe")):
                raise ValueError(f"{where}: incomplete or out of order")
            if event == "update":
                stamp = int(fields[0])
                if stamp < elapsed:
                    raise ValueError(f"{where}: clock moved backwards")
                elapsed = stamp
                pending.append(_update(fields[1:], size))
                continue

            residual, crc = int(fields[-2]), fields[-1]
            if not (0 <= residual <= size[0] * size[1] and re.fullmatch("[0-9a-f]{8}", crc)):
                raise ValueError(f"{where}: invalid panel measurement")
            if event == "frame" and pending and len(fields) == 2:
                number += 1
                frames.append(Frame(tuple(pending), residual, crc))
                pending = []
            elif event == "probe" and not pending and len(fields) == 3:
                label = fields[0]
                if label in windows or (last_crc is not None and crc != last_crc):
                    raise ValueError(f"{where}: repeated probe or unsubmitted pixels at {label}")
                windows[label] = Window(tuple(frames), residual, crc)
                frames = []
            else:
                raise ValueError(f"{where}: unexpected {event} or unfinished frame")
            last_crc = crc

    fixes = {"repair-" + key for key in repairs}
    if (not number or not windows or list(windows)[-1] != "end" or set(windows) != set(labels) | fixes | {"end"}
            or [k for k in windows if k not in fixes and k != "end"] != list(labels)):
        raise ValueError(f"{path}: missing, extra or reordered display probes")
    return windows


def summary(windows):
    frames = [f for win in windows.values() for f in win.frames]
    updates = [u for frame in frames for u in frame.updates]
    return dict(frames=len(frames), submissions=len(updates),
                flashes=sum(u.mode == "flashui" for u in updates),
                full=sum(u.mode == "full" for u in updates),
                frames_with_residual=sum(f.residual > 0 for f in frames),
                max_residual=max(f.residual for f in frames))
