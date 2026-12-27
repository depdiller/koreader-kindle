"""Library observations for KindleHF regression tests."""

import hashlib
import struct

from ui.observations.evidence import require


LOCALE, LIBRARY = CASES = ("legacy-locale-idempotent", "library-recovery")
SIDES = ("base", "candidate")
LOCALES = ("ru-map", "ru-array", "en")
VARIANTS = {"library/restart": "switch", "library/legacy-standard": "standard", "library-legacy": "legacy-manual"}
LAYOUTS = {"library": "simpleui", **VARIANTS}
LIBRARIES = tuple(LAYOUTS)
SWITCH_STAGES = ("choose-standard", "choose-simpleui", "verify-simpleui")
CUSTOM = ('return require("ui/widget/container/widgetcontainer"):extend'
          '{name="projecttitle",local_fixture=true}\n')


HISTORICAL = "d0ee38248c1792f8dae2ac629c8dd1d721c9d695bb51949757b2757f1c3b8209"


def expected_locale(mode, initial):
    if mode == "custom":
        return ["projecttitle\t1\ttrue\tlocal-value"]
    english = mode == "en"
    final = "C\tde\ten,de\tnil\ttrue" if english else "C\tru\ten,ru\tru\ttrue"
    before = ("en\tde\ten,de\tnil\tfalse" if english else "ru\tnil\t\tnil\tfalse") if initial else final
    after = final.replace("en,ru", "map:en,ru") if initial and mode == "ru-map" else final
    return ["before\t" + before, f"writes\t{int(initial)}", "after\t" + after, "live\t" + final,
            "translations\tClose\tStop\ten\tnil\ttrue\t" + ("English" if english else "Russian")]


def expected_library(mode):
    if mode == "library":
        frames = ("simple-ui-active", "library-layout-menu", "library-reselect-grid", "simple-ui-pending",
                  "pdf-password", "pdf-full-name", "pdf-error", "simple-ui-return", "pdf-unlocked",
                  "library-history", "library-return-from-history")
    elif mode == "library/restart":
        frames = ("choose-standard", "choose-simpleui", "library-history", "library-restart-complete")
    else:
        frames = ("library-selected-layout", "library-history", "library-return-from-history")
    rows = []
    for frame in frames:
        locked = frame in ("pdf-password", "pdf-full-name", "pdf-error")
        unlocked = frame == "pdf-unlocked"
        disabled = mode in ("library/legacy-standard", "library-legacy") or frame in ("simple-ui-pending", "choose-standard")
        fields = (locked, unlocked, disabled, False, mode == "library-legacy")
        rows.append("\t".join((frame, str(int(locked or unlocked)), *(str(field).lower() for field in fields))))
    return rows


def modes(case):
    if case == LOCALE:
        return LOCALES
    require(case == LIBRARY, f"Unknown locale/library case: {case}")
    return (*LIBRARIES, "custom")


def inspect(folder, mode, initial, width, height):
    log = (folder / "run.log").read_text(errors="replace")
    require(log.splitlines().count("KINDLE_UI_TEST_OK") == 1 and "Patching failed:" not in log
            and "stack traceback:" not in log, f"{folder}: missing completion or failed patch")
    rows = (folder / "state.tsv").read_text().splitlines()
    library = mode in LIBRARIES
    expected = expected_library(mode) if library else expected_locale(mode, initial)
    require(rows == expected, f"{folder}: wrong trace {rows!r}, expected {expected!r}")
    frames = ["highlight"]
    if library:
        frames.append("library-reader")
        frames.extend(row.split("\t")[0] for row in rows)
    images = {}
    for frame in frames:
        image = (folder / f"{frame}.png").read_bytes()
        require(len(image) > 40 and image[:16] == b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR"
                and struct.unpack(">II", image[16:24]) == (width, height)
                and image.endswith(b"\x00\x00\x00\x00IEND\xaeB\x60\x82"), f"{folder}: bad {frame} screenshot")
        images[frame] = hashlib.sha256(image).hexdigest()
    if mode == "library":
        require((folder / "library-reselect-grid.txt").read_text() == "mosaic_text\n", "Grid changed on reselection")
        require(images["pdf-error"] != images["pdf-password"], "Wrong password did not change the prompt")
    return {"trace": rows, "frames": images}


def compare_library_frames(runs):
    # The single-card toolbar starts with Dictionary, newer toolbars with Search.
    # Require exact replay within each ZIP, and across ZIPs of the same generation.
    historical = "32335ffe8b81827dc6cb5f74f382a474c0b8328d"
    for side in SIDES:
        results = runs[side]["results"]
        toolbar = results["library"]["frames"]["highlight"]
        for mode in LIBRARIES:
            frames = results[mode]["frames"]
            require(frames["highlight"] == toolbar and frames["library-reader"] != toolbar,
                    f"{side}/{mode}: inconsistent selection toolbar or missing dismissal")
    base, candidate = runs["base"], runs["candidate"]
    if (base["source"] == historical) == (candidate["source"] == historical):
        require(base["results"]["library"]["frames"]["highlight"] ==
                candidate["results"]["library"]["frames"]["highlight"], "Selection toolbar changed")
    for mode in LIBRARIES:
        before = base["results"][mode]["frames"]
        after = candidate["results"][mode]["frames"]
        for frame in ("library-reader", "pdf-full-name", "pdf-unlocked"):
            if frame in before:
                require(before[frame] == after[frame], f"{mode}: changed {frame} screen")
