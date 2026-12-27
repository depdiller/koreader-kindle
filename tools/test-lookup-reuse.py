#!/usr/bin/env python3
"""Check one-pass stacked lookup evidence and independent remeasurement."""

from collections import Counter
import csv
import hashlib
import json
from pathlib import Path
import struct
import tempfile
import unittest
from unittest.mock import patch
import zlib

from ui import check_lookup_results as lookup


PROFILE = "compact"
ROOT = Path(__file__).resolve().parents[1]


def frame(gray):
    width, height, _ = lookup.PROFILES[PROFILE]

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data))

    header = struct.pack(">IIBBBBB", width, height, 8, 0, 0, 0, 0)
    pixels = (b"\x00" + bytes([gray]) * width) * height
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + chunk(b"IDAT", zlib.compress(pixels)) + chunk(b"IEND", b"")


def trace(path):
    with path.open("w", newline="") as out:
        row = csv.writer(out, delimiter="\t").writerow
        row(lookup.FIELDS)
        for surface in lookup.SURFACES:
            states = dict(source="Reader", scroll="0,1,0", swipe="advances,returns", clear="true")
            if surface == "dictionary":
                states["articles"] = "2"
            for key, value in states.items():
                row([surface, "state", key, *([-1] * 6), value])
            for edge in lookup.EDGES:
                row([surface, edge, "lookup", 0, 0, 8, 8, *lookup.Rect(0, 0, 8, 8).edge(edge), "person"])
                row([surface, edge, "focus", *([-1] * 6), "owner"])
                row([surface, edge, "rect-lookup_selection", 0, 0, 8, 8, -1, -1, "enabled"])
                row([surface, edge, "rect-close", 8, 0, 8, 8, -1, -1, "enabled"])


class LookupReuse(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.inputs = []
        width, height, dpi = lookup.PROFILES[PROFILE]
        for i, side in enumerate(lookup.SIDES, 1):
            folder = self.root / side
            folder.mkdir()
            archive = folder / "test.zip"
            archive.write_bytes(side.encode())
            digest = hashlib.sha256(archive.read_bytes()).hexdigest()
            (folder / "SHA256SUMS").write_text(f"{digest}  test.zip\n")
            ref = str(i) * 40
            self.inputs.append(lookup.Input(ref, archive))
            metadata = dict(profile=PROFILE, width=width, height=height, dpi=dpi, source=ref,
                            distribution_sha256=digest, menu="four-actions", selection_results=True,
                            legacy_russian_ui=False, core="v2025.10", arch="x86_64",
                            appimage_sha256=lookup.APPIMAGE_SHA256["v2025.10"]["x86_64"])
            (folder / "profile.json").write_text(json.dumps(metadata))
            (folder / "run.log").write_text("LOOKUP_RESULTS_STACKED_OK\nKINDLE_UI_TEST_OK\n")
            trace(folder / lookup.TRACE)
            for n, name in enumerate(lookup.PNG_NAMES, 1):
                (folder / name).write_bytes(frame(0 if name.startswith("result-") else n))

    def produce(self):
        with patch.object(lookup, "git", side_effect=lambda *args: args[-1][:40].encode()), \
                patch.object(lookup.subprocess, "run"):
            return lookup.run_exact(self.root, PROFILE, ROOT, 90, tuple(self.inputs))

    def test_reads_each_frame_once_then_rechecks_download(self):
        reads = Counter()
        read = Path.read_bytes

        def counted(path):
            if path.suffix == ".png":
                reads[path] += 1
            return read(path)

        with patch.object(Path, "read_bytes", counted):
            row = lookup.build_row(self.root, PROFILE, self.root, ROOT, self.produce())
            self.assertEqual(reads, Counter(self.root.glob("*/*.png")))
            reads.clear()
            measured = lookup.measure(self.root, PROFILE)
            self.assertEqual(reads, Counter(self.root.glob("*/*.png")))
        self.assertEqual(measured, json.loads((self.root / row["comparison"]["path"]).read_text()))
        for side in lookup.SIDES:
            for item in row[side]["observables"]:
                self.assertEqual(item, lookup.describe(self.root / item["path"], self.root))
        quote = self.root / "candidate" / lookup.QUOTE_PNGS[0]
        quote.write_bytes(frame(250))
        with self.assertRaisesRegex(ValueError, "different source quote"):
            lookup.measure(self.root, PROFILE)
        quote.write_bytes(b"bad")
        with self.assertRaisesRegex(ValueError, "malformed frame"):
            lookup.build_row(self.root, PROFILE, self.root, ROOT)

    def test_runner_and_later_metadata_changes(self):
        expected = self.produce()
        path = self.root / "base/profile.json"
        for key, value in (("source", "f" * 40), ("distribution_sha256", "f" * 64), ("appimage_sha256", "f" * 64)):
            with self.subTest(key=key):
                path.write_text(json.dumps({**expected["base"], key: value}))
                with self.assertRaises(ValueError):
                    self.produce()
                with self.assertRaises(ValueError):
                    lookup.build_row(self.root, PROFILE, self.root, ROOT, expected)


if __name__ == "__main__":
    unittest.main()
