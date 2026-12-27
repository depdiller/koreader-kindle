#!/usr/bin/env python3
"""Verify library input matching and artifact integrity without extracting KOReader."""
from contextlib import redirect_stdout
from io import StringIO
import json
from pathlib import Path
import struct
import tempfile
import unittest
from unittest.mock import patch
import zlib

import ui_test
from ui import check_locale_library as locale, check_platform_reader as platform


def frame(gray):
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))
    header = struct.pack(">IIBBBBB", 600, 800, 8, 0, 0, 0, 0)
    pixels = (b"\0" + bytes([gray]) * 600) * 800
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b"")


class LibraryReuse(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.source = self.root / "locale"
        self.archives = {}
        self.live = {}
        toolbar, reader, error = map(frame, (0, 127, 255))
        for side in locale.SIDES:
            folder = self.source / side
            folder.mkdir(parents=True)
            archive = self.archives[side] = folder / "kindle.zip"
            archive.write_text(side)
            digest = ui_test.dependencies.sha256(archive)
            (folder / "SHA256SUMS").write_text(f"{digest}  kindle.zip\n")
            self.live[side] = dict(profile="compact", width=600, height=800, dpi=160, cycles=1, menu="four-actions",
                core="v2025.10", arch="x86_64", appimage_sha256=ui_test.APPIMAGE_SHA256["v2025.10"]["x86_64"],
                source=digest[:40], distribution_sha256=digest, library=True, library_layout="simpleui",
                legacy_russian_ui=False, avoid_flashing_ui=False, assistant_stream=False)
            for mode in locale.modes(locale.LIBRARY):
                path = folder / mode
                path.mkdir()
                if "/" not in mode:
                    (path / "runner.json").write_text(json.dumps(dict(mode=mode, fixture_sha256=locale.fixture_digest())))
                (path / "profile.json").write_text(json.dumps(dict(self.live[side], library=mode != "custom",
                                                                   library_layout=locale.LAYOUTS.get(mode))))
                if mode == "custom":
                    (path / "initial").mkdir()
                for target in (path, path / "initial") if mode == "custom" else (path,):
                    (target / "run.log").write_text("KINDLE_UI_TEST_OK\n")
                    (target / "highlight.png").write_bytes(toolbar)
                    rows = locale.expected_locale(mode, False) if mode == "custom" else locale.expected_library(mode)
                    (target / "state.tsv").write_text("\n".join(rows))
                if mode != "custom":
                    (path / "library-reader.png").write_bytes(reader)
                    for row in rows:
                        name = row.split("\t")[0]
                        (path / (name + ".png")).write_bytes(error if name == "pdf-error" else reader)
                    for name in locale.SWITCH_STAGES if mode == "library/restart" else ("saved",):
                        (path / (name + ".lua")).write_text(name)
            (folder / "library/library-reselect-grid.txt").write_text("mosaic_text\n")
        self.args = self.source, "compact", self.root, self.archives
        row = locale.build_row(*self.args, locale.LIBRARY, write=True)
        (self.source / f"row-{locale.LIBRARY}.json").write_text(json.dumps(row))

    def test_plans(self):
        variants = platform.checked_variants(*self.args)
        calls = []

        def capture(args, output, *unused, **kwargs):
            calls.append(args.library_layout if args.library else output.name)
            (output / "profile.json").write_text(json.dumps(self.live["base"]))

        lock = b'{"kindlehf":{"version":"v2025.10"}}'
        with (patch.object(platform, "host", return_value={}), patch.object(ui_test, "exercise", capture),
              patch.object(ui_test.platform, "system", return_value="Linux"),
              patch.object(ui_test.platform, "machine", return_value="x86_64"),
              patch.object(ui_test, "git", return_value=lock), redirect_stdout(StringIO())):
            for plan, extra in ((None, ["switch", "standard", "legacy-manual"]), (variants["base"], [])):
                calls.clear()
                target = self.root / str(len(extra))
                platform.exercise(target, "compact", "HEAD", self.archives["base"], "image", plan)
                self.assertEqual(calls, ["ru-array", "simpleui", *extra, "stream"])
        for mode, files in variants["base"].items():
            for path in files:
                copied = target / mode / path.name
                self.assertEqual(copied.read_bytes(), path.read_bytes())
                self.assertFalse(copied.samefile(path))

    def test_wrong_side_and_changed_files(self):
        variants = platform.checked_variants(*self.args)
        target = self.root / "platform"
        (target / "library").mkdir(parents=True)
        (target / "library/profile.json").write_text(json.dumps(self.live["candidate"]))
        with self.assertRaisesRegex(ValueError, "input differs"):
            platform.copy_variants(target, variants["base"])
        for name in ("library/restart/choose-standard.lua", "library/restart/run.log",
                     "library-legacy/state.tsv", "library/legacy-standard/library-reader.png", "library/runner.json"):
            path = self.source / "base" / name
            original = path.read_bytes()
            path.write_bytes(original + b" ")
            with self.subTest(name=name), self.assertRaises(ValueError):
                platform.checked_variants(*self.args)
            path.write_bytes(original)

    def test_change_between_verification_and_copy(self):
        variants = platform.checked_variants(*self.args)
        target = self.root / "platform"
        (target / "library").mkdir(parents=True)
        (target / "library/profile.json").write_text(json.dumps(self.live["base"]))
        (self.source / "base/library/restart/choose-simpleui.lua").write_text("different")
        with self.assertRaisesRegex(ValueError, "Changed library artifact"):
            platform.copy_variants(target, variants["base"])


if __name__ == "__main__":
    unittest.main()
