"""Data overrides observations for KindleHF regression tests."""

import hashlib
import re

from ui.check_locale_library import require


OPERATIONS = ("copy", "move", "write", "rename", "stock", "delete")


def trace(folder, name):
    return [line.split("\t") for line in (folder / (name + ".tsv")).read_text().splitlines()]


def process(folder, log):
    rows = trace(folder, "process")
    expected = [("success", 0, "success-reply"), ("failure", 37 << 8, ""),
                ("cancel", 9, ""), ("repeat", 0, "repeat-reply")]
    require(len(rows) == len(expected) and log.count("Subprocess, file-copy descriptor and metadata write checks passed") == 1,
            "Incomplete process checks")
    for row, (mode, status, body) in zip(rows, expected):
        require(len(row) == 11 and row[:6] == [mode, str(status), str(mode == "cancel").lower(), body, "true", "true"],
                f"{mode}: wrong waitpid result, payload or reap")
        before, after, children, pending, final = row[6:]
        require(before == after and re.fullmatch(r"0,1,2(?:,\d+)+", before) and not children
                and pending.isdigit() and pending == final, f"{mode}: leaked descriptors, children or callbacks")
    return {"runs": [row[:6] for row in rows]}


def digest(raw):
    return hashlib.sha256(raw).hexdigest()


def sidecars(folder, log, baseline):
    require(log.count("DocSettings: Could not copy custom sidecar") == 2 and log.count("injected short write") == 1
            and log.count("injected rename") == 1, "Missing or unexpected sidecar error")
    require(log.count("DELETE_FAILURE") == int(baseline) and log.count("table index is nil") == int(baseline),
            "Wrong deletion outcome")
    book = (folder / "copy/before-from/book.txt").read_bytes()
    require(digest(book) == "1123e0038e503780792beaaf40ac6105c76ae88e9e456a5da19e93c5cfd3e9fb", "Unexpected book")
    covers = {key: (folder / name).read_bytes() for key, name in (("first", "highlight.png"), ("second", "other.png"))}
    require(covers["first"] != covers["second"], "Identical cover seeds")
    expected, states = [], {}
    for mode in OPERATIONS:
        work = folder / mode
        failed = mode in ("write", "rename")
        copy = mode in ("stock", "copy")
        purged = mode in ("move", "delete") or (baseline and mode == "copy")
        for stage in ("before", "after"):
            if stage == "after":
                expected.append([mode, "faults", str(int(failed)), str(not (baseline and mode == "delete")).lower()])
            for label in ("from", "to"):
                path = work / (stage + "-" + label)
                source = label == "from"
                original = stage == "before" or mode == "delete"
                has_book = not source or stage == "before" or copy
                has_settings = not (stage == "after" and source and purged)
                has_index = source if original or copy and not purged else not source
                has_notebook = has_index and mode != "delete"
                files = {"local.user": label.encode()}
                value = "second" if original and not source else "first"
                if has_book:
                    files["book.txt"] = book if value == "first" else b"previous"
                if has_notebook:
                    files["koassistant_notebook.md"] = b"# First notebook\n"
                fields = ["false"] * 4
                if has_settings:
                    size = "30" if value == "first" else "20"
                    annotation = value + "-annotation"
                    fields = ["true", size, annotation, "true"]
                    files["custom_metadata.lua"] = ('return {title="' + value + '"}\n').encode()
                    cover = "second" if failed and not source else value
                    files["cover.png"] = covers[cover]
                    metadata = (path / "metadata.txt.lua").read_text()
                    header = metadata.splitlines()[0]
                    suffix = f"/{mode}/{label}.sdr/metadata.txt.lua"
                    require(header.startswith("-- /") and header.endswith(suffix), f"{path}: wrong sidecar header")
                    prefix = header[3:-len(suffix)]
                    files["metadata.txt.lua"] = (
                        header + '\nreturn {\n    ["annotations"] = {\n        [1] = {\n'
                        + '            ["text"] = "' + annotation + '",\n        },\n    },\n'
                        + '    ["doc_path"] = "' + prefix + f'/{mode}/{label}.txt",\n'
                        + '    ["font_size"] = ' + size + ',\n}\n').encode()
                expected.append([mode, stage, label, *fields, str(has_index).lower()])
                require({p.name: p.read_bytes() for p in path.iterdir()} == files, f"{path}: wrong disk snapshot")
                if stage == "after":
                    actual = {p.name: p.read_bytes() for p in (work / (label + ".sdr")).iterdir()}
                    if (work / (label + ".txt")).exists():
                        actual["book.txt"] = (work / (label + ".txt")).read_bytes()
                    require(actual == files, f"{path}: staged file, missing data or snapshot mismatch")
                states[f"{mode}/{stage}/{label}"] = sorted(files)
    require(expected == trace(folder, "sidecar"), "Unexpected settings, annotations or index ownership")
    return {"files": states, "settings": expected, "cover_seeds": {key: digest(data) for key, data in covers.items()}}


def pixels(folder, name, size):
    from PIL import Image
    with Image.open(folder / (name + ".png")) as image:
        require(image.size == size and image.mode == "L" and image.format == "PNG",
                f"{folder}/{name}: wrong viewport or bitmap format")
        return image.copy()


def box(fields, size):
    x, y, w, h = map(int, fields)
    require(min(x, y) >= 0 and min(w, h) > 0 and x + w <= size[0] and y + h <= size[1],
            f"Out-of-bounds rectangle {fields}")
    return x, y, x + w, y + h


def covers(folder, size, baseline):
    rows = trace(folder, "cover")
    original, old = (pixels(folder, name, size).tobytes() for name in ("highlight", "dialog"))
    require(len(rows) == 3 and original != old, "Insufficient cover observations")
    expected = (["failure", "false", "true", "true", "flush"],
                ["retry", "false", "false", "false", "flush,invalidate,changed"],
                ["same", "true", "true", "false", "flush,invalidate,changed"])
    loaded = {}
    for row, prefix in zip(rows, expected):
        stage = prefix[0]
        require(len(row) == 10 and row[:5] == prefix and row[-1] == "1759844279", f"{stage}: wrong flush or notifications")
        box(row[5:9], size)

        def frame(name):
            return pixels(folder, stage + "-" + name, size).tobytes()

        require(frame("input") == original and frame("disk") == (old if stage == "failure" else original),
                f"{stage}: saved image corrupted")
        if stage != "retry":
            require(frame("retained") == original, f"{stage}: source not retained")
        else:
            require(not (folder / "retry-retained.png").exists(), "Successful screenshot was not consumed")
        loaded[stage] = digest(frame("loaded"))
        require(loaded[stage] == digest(old if baseline or stage == "failure" else original),
                f"{stage}: wrong custom cover returned by BookInfo")
    require(rows[0][5:] == rows[1][5:], "Retry moved the chooser")
    cropped = (size[0], size[1] // 2)
    replacement = pixels(folder, "resize-input", cropped).tobytes()
    require(replacement == original[:len(replacement)] and pixels(folder, "resize-disk", cropped).tobytes() == replacement,
            "Wrong resized file installed")
    resized = pixels(folder, "resize-loaded", size if baseline else cropped)
    require(resized.tobytes() == (old if baseline else replacement), "Stale dimensions or tile after resizing")
    loaded["resize"] = digest(resized.tobytes())
    views = trace(folder, "cover-view")
    require(len(views) == 2, "Missing BookInfo reopen")
    visible, cover_rows = {}, {}
    # Fullscreen ImageViewer centers the half-height replacement on white.
    margin = b"\xff" * (size[0] * (size[1] // 4))
    expected_frames = {"retry": original, "resize": margin + replacement + margin}
    for row, stage in zip(views, ("retry", "resize")):
        require(len(row) == 7 and row[0] == stage, "Wrong cover viewer sequence")
        x, y, right, bottom = box(row[1:5], size)
        require(tuple(map(int, row[5:])) == ((x + right) // 2, (y + bottom) // 2), "Tap missed cover row")
        entry = pixels(folder, stage + "-bookinfo", size).crop((x, y, right, bottom))
        require(entry.getextrema() == (0, 255), "Blank cover row")
        cover_rows[stage] = digest(entry.tobytes())
        frame = pixels(folder, stage + "-visible", size).tobytes()
        require(frame == (old if baseline else expected_frames[stage]), f"{stage}: wrong visible cover after opening BookInfo")
        visible[stage] = digest(frame)
    return {"events": rows, "old": digest(old), "input": digest(original), "loaded": loaded,
            "views": views, "cover_rows": cover_rows, "visible": visible}


def clock(folder, size):
    from PIL import ImageChops
    rows = trace(folder, "clock")
    require(len(rows) == 7 and rows[-1] == ["closed", "true", "true"], "Missing clock frame or stale timer")
    before, after, closed, stale = [pixels(folder, name, size) for name in ("before", "after", "closed", "stale")]
    require(closed.tobytes() == stale.tobytes() and closed.tobytes() != after.tobytes(), "Stale timer repainted")
    diff = ImageChops.difference(before, after)
    dirty = []
    for i, role in enumerate(("top", "module")):
        old, new = rows[i], rows[i+4]
        require(old[:3] == ["before", role, "13:37"] and new[:3] == ["after", role, "13:38"], "Incorrect digits")
        a, b = box(old[3:], size), box(new[3:], size)
        area = (min(a[0], b[0]), min(a[1], b[1]), max(a[2], b[2]), max(a[3], b[3]))
        require(area[3] - area[1] < size[1] // 3 and diff.crop(area).getbbox(), f"{role}: empty or non-local change")
        dirty.append(area)
        diff.paste(0, area)
    require(not diff.getbbox() and all(row[:2] == ["minute", "ui"] for row in rows[2:4])
            and sorted(box(row[2:], size) for row in rows[2:4]) == sorted(dirty), "Invalid clock refresh bounds")
    return {"trace": rows, "before": digest(before.tobytes()), "after": digest(after.tobytes())}
