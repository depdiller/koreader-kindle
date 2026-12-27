"""Reader display observations for KindleHF regression tests."""

import hashlib
import re
import struct

import ui_test
from ui import check_locale_library as locale
from ui.check_locale_library import require
from ui.observations.kindle_input import MTK_PROFILES, host, mtk_commands


FLASHING_STREAM_BASE = "8d22a5eab309f27c028b3b543b36137b335de08f"
STREAM_REGIONS = {
    "compact": ((13, 159, 574, 481), (27, 221, 546, 339)),
    "paperwhite12": ((28, 336, 1216, 1024), (58, 470, 1156, 732)),
    "paperwhite12-landscape": ((38, 251, 1619, 770), (68, 385, 1559, 478)),
}


def settings(path, mode):
    """Read the fixed subset of KOReader's serialized settings, never execute uploaded Lua."""
    raw = path.read_text()
    def scalar(key, value):
        found = re.findall(r'^    \["' + key + r'"\] = (.*),$', raw, re.M)
        require(found == ([] if value is None else [value]), f"{path}: unexpected {key} {found}")
    language = mode == "ru-array"
    scalar("kindle_english_ui_migrated", "true")
    scalar("language", '"de"' if language else '"C"')
    scalar("keyboard_layout", '"ru"' if language else '"en"')
    scalar("kindle_content_locale", '"ru"' if language else None)
    if language:
        require('    ["keyboard_layouts"] = {\n        [1] = "en",\n        [2] = "ru",\n    },' in raw,
                f"{path}: keyboard list changed")
    scalar("kindle_library_legacy_projecttitle_migrated", "true" if mode == "library-legacy" else None)
    scalar("kindle_library_stock_coverbrowser_disabled", None)
    plugins = re.findall(r'^    \["plugins_disabled"\] = \{\n(.*?)^    \},$', raw, re.M | re.S)
    require(len(plugins) == 1, f"{path}: missing plugin flags")
    disabled = mode in ("library-legacy", "library/legacy-standard") or path.stem == "choose-standard"
    expected = '        ["qrclipboard"] = true,\n' + ('        ["simpleui"] = true,\n' if disabled else "")
    if mode == "library/legacy-standard":
        expected = '        ["projecttitle"] = true,\n' + expected
    require(plugins[0] == expected, f"{path}: wrong persisted plugins {plugins}")
    return {"language": "de" if language else "C", "keyboard": "ru" if language else "en",
            "legacy_migrated": mode == "library-legacy", "simpleui_disabled": disabled}


def screenshot(path, width, height):
    data = path.read_bytes()
    require(len(data) > 1024 and data.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR")
            and struct.unpack(">II", data[16:24]) == (width, height)
            and data.endswith(b"\x00\x00\x00\x00IEND\xaeB\x60\x82"), f"{path}: wrong frame")
    return hashlib.sha256(data).hexdigest()


def completed(folder):
    log = (folder / "run.log").read_text(errors="replace")
    require(log.splitlines().count("KINDLE_UI_TEST_OK") == 1 and "Patching failed:" not in log
            and "stack traceback:" not in log, f"{folder}: failed patch or incomplete test")


def library(folder, mode, width, height):
    if mode == "ru-array":
        completed(folder)
        rows = (folder / "state.tsv").read_text().splitlines()
        expected = [line.replace("\tC\t", "\tde\t").replace("\tClose\t", "\tSchließen\t")
                    for line in locale.expected_locale(mode, False)]
        require(rows == expected, f"{folder}: language preference did not survive restart")
        result = {"trace": rows, "frames": {"highlight": screenshot(folder / "highlight.png", width, height)}}
    else:
        result = locale.inspect(folder, mode.removesuffix("/initial"), mode.endswith("/initial"), width, height)
    if mode == "library":
        cover = screenshot(folder / "custom-cover.png", width, height)
        require(cover == result["frames"]["highlight"]
                and (folder / "run.log").read_text().splitlines().count("KINDLE_CUSTOM_COVER_OK") == 1,
                f"{folder}: locked document lost its custom cover or exposed the original")
        result["frames"]["custom-cover"] = cover
    names = locale.SWITCH_STAGES if mode == "library/restart" else ("saved",)
    result["settings"] = {name: settings(folder / (name + ".lua"), mode.removesuffix("/initial")) for name in names}
    return result


def stream(folder, width, height):
    completed(folder)
    names = ("before-stream", "after-stream", "returned")
    position = (folder / "reader.tsv").read_text().splitlines()
    require(position == [f"{name}\t1\t/FictionBook/body/pre[1]/text().0\t{width}\t{height}" for name in names],
            "Reading position or orientation changed")
    frames = {name: screenshot(folder / (name + ".png"), width, height)
              for name in (*names, "first-gesture", "stream-manual-latest", "stream-manual-scrolled",
                           "stream-threshold", "stream-avoid")}
    frames["stream-actions-rotated"] = screenshot(folder / "stream-actions-rotated.png", height, width)
    require(len({frames[name] for name in names}) == 1 and frames["first-gesture"] != frames["returned"]
            and frames["stream-manual-latest"] != frames["stream-manual-scrolled"], "Stream left stale pixels or blocked input")
    return {"frames": frames, "positions": position, "settings": {"saved": settings(folder / "saved.lua", "stream")}}


def verify_swipes(folder, profile, archive, legacy):
    # With the default limit of 6, 4 is the last count before promotion. 8d22a5e
    # consumes the reader's counter and flashes on swipe 3. New streams leave it alone.
    cycles = [(0, 1), (1, 2), (4, 5), (5, 0)] if legacy else [(0, 0), (0, 0), (4, 4), (4, 4)]
    cycles.extend([(4, 4), (4, 4)])
    counts = ["swipe\tavoid_flashing_ui\tlimit\tbefore\tafter"]
    counts.extend(f"{i}\t{str(i > 4).lower()}\t6\t{before}\t{after}" for i, (before, after) in enumerate(cycles, 1))
    require((folder / "stream-manual-cycle.tsv").read_text().splitlines() == counts,
            f"{folder}: wrong avoidance setting, starting count or counter after manual scroll")
    trace = folder / "stream-manual-refresh.tsv"
    regions = STREAM_REGIONS[profile] * 3
    modes = ("Partial", "Partial", "FlashUI" if legacy else "Partial", "Partial", "UI", "UI")
    updates = ["swipe\tmode\tx\ty\tw\th"]
    for index, (mode, (x, y, w, h)) in enumerate(zip(modes, regions, strict=True), 1):
        updates.append(f"{index}\t{mode.lower()}\t{x}\t{y}\t{w}\t{h}")
    require(trace.read_text().splitlines() == updates, f"{trace}: wrong swipe order, mode or region")
    observed = {"cycle": counts, "refresh": updates}
    # Compact is an SDL viewport. Only Paperwhite profiles model a Kindle MTK panel.
    if profile in MTK_PROFILES:
        landscape = profile.endswith("-landscape")
        if landscape:
            height = ui_test.PROFILES[profile][1]
            regions = tuple((height - y - h, x, h, w) for x, y, w, h in regions)
        commands = mtk_commands(zip(modes, regions, strict=True))
        replay = host(archive, False, trace, landscape)["stream-ioctl.tsv"]
        require((folder / "stream-ioctl.tsv").read_text() == replay and replay.splitlines() == commands,
                "Stream update disagrees with the extracted MTK adapter")
        observed["ioctl"] = commands
    return observed
