"""Reader geometry observations for KindleHF regression tests."""

import math
from pathlib import Path
import struct

import ui_test
from ui.observations.evidence import require


Fields = tuple[str, ...]


def read_trace(path: Path) -> dict[str, list[Fields]]:
    trace: dict[str, list[Fields]] = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        event, *fields = line.split("\t")
        require(bool(event and fields), f"Invalid observation: {line!r}")
        trace.setdefault(event, []).append(tuple(fields))
    return trace


def rectangle(text: str, width: int, height: int) -> tuple[float, float, float, float]:
    x, y, w, h = map(float, text.split(","))
    require(min(x, y) >= 0 and min(w, h) > 0 and x + w <= width and y + h <= height,
            f"Offscreen or empty rectangle {text!r} in {width}x{height}")
    return x, y, w, h


def clipped_rectangle(text: str, width: int, height: int) -> tuple[float, float, float, float]:
    x, y, w, h = map(float, text.split(","))
    left, top = max(x, 0), max(y, 0)
    right, bottom = min(x + w, width), min(y + h, height)
    return rectangle(f"{left},{top},{right - left},{bottom - top}", width, height)


def png_digest(path: Path, size: tuple[int, int]) -> str:
    header = path.read_bytes()[:24]
    require(header[:8] == b"\x89PNG\r\n\x1a\n" and struct.unpack(">II", header[16:24]) == size,
            f"Wrong PNG dimensions in {path}")
    return ui_test.dependencies.sha256(path)


def check_geometry(path: Path, width: int, height: int, dpi: int) -> list[Fields]:
    header, *lines = path.read_text(encoding="utf-8").splitlines()
    require(header == "position\tregion\tx\ty\tw\th", "Unexpected X-Ray geometry header")
    rows = [tuple(line.split("\t")) for line in lines]
    phases = {"top-left", "top-right-2", "top-right-3", "top-right-4", "bottom-right"}
    for phase in phases:
        regions = [row[1] for row in rows if row[0] == phase]
        require(set(regions) == {"menu", "title", "dock", "close", "settings", "selection"},
                f"Missing X-Ray geometry at {phase}")
    minimum = math.ceil(9.6 * dpi / 25.4)
    for phase, region, *box in rows:
        if phase in phases and region in {"menu", "selection"}:
            rectangle(",".join(box), width, height)
        if phase in {"before-settings", "after-settings"}:
            x, y, w, h = map(int, box)
            require(min(min(x + w, width) - max(x, 0), min(y + h, height) - max(y, 0)) >= minimum,
                    f"X-Ray control below 9.6 mm at {phase}: {region}")
    for phase in ("before-settings", "after-settings"):
        controls = {row[1] for row in rows if row[0] == phase}
        require({"left_button", "right_button"} <= controls and any(b.startswith("dock-") for b in controls),
                f"Missing X-Ray main controls at {phase}")
    return rows


def measure_xray_corners(directory: Path, stages: list[Fields], width: int, height: int, dpi: int):
    from PIL import Image, ImageChops

    require([parts[0] for parts in stages] == ["before", "after"], "Missing X-Ray corner bounds")
    observations, files = {}, []
    for stage, recorded_limit in stages:
        w, h = (width, height) if stage == "before" else (height, width)
        limit = int(recorded_limit)
        require(0 < limit <= math.ceil(10 * max(min(w, h) / 600, dpi / 160)), "Invalid native X-Ray corner radius")
        paths = [directory / f"xray-{kind}-{stage}.png" for kind in ("rotation", "gray", "framebuffer")]
        images = []
        for path in paths:
            png_digest(path, (w, h))
            with Image.open(path) as source:
                images.append(source.convert("L"))
        canonical, gray, actual = images
        background = ImageChops.difference(canonical, gray)
        framebuffer = ImageChops.difference(canonical, actual)
        corners = [(x, y, x + limit, y + limit) for x in (0, w - limit) for y in (0, h - limit)]
        changed = []
        for box in corners:
            changed.append(sum(background.crop(box).histogram()[1:]))
            background.paste(0, box)
        require(background.getbbox() is None, "X-Ray Details exposed the previous background outside its native corners")
        observations[stage] = {"corner_pixels_by_quadrant": changed,
                               "framebuffer_difference": sum(framebuffer.histogram()[1:]), "corner_limit": limit}
        files.extend(paths[1:])
    return observations, files
