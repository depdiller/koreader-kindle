#!/usr/bin/env python3
"""A good final PNG cannot excuse an extra flash or a stale intermediate pixel."""
from contextlib import redirect_stderr
from dataclasses import replace
from io import StringIO
import subprocess
from pathlib import Path
import tempfile
import unittest

import check_display
from run_acceptance import run_groups
from display_trace import Frame, Update, Window

TRACE = """update\t1\t0\t600\t800\tui\t0\t0\t100\t40\tfalse\tfalse
frame\t1\t0\t00000001
probe\t1\tmenu\t0\t00000001
update\t2\t10\t600\t800\tpartial\t0\t0\t600\t800\tfalse\tfalse
frame\t2\t0\t00000002
probe\t2\tbook\t0\t00000002
probe\t2\tend\t0\t00000002
"""


class DisplayTest(unittest.TestCase):
    def compare(self, candidate, base=TRACE, group="ui", labels=("menu", "book")):
        with tempfile.TemporaryDirectory() as root:
            pair = Path(root)
            for side, content in (("base", base), ("candidate", candidate)):
                (pair / side).mkdir()
                (pair / side / "display.tsv").write_text(content)
            return check_display.verify(pair, group, (600, 800), labels, {})

    def test_mixed_results_reject_profile_and_keep_independent_diagnostics(self):
        completed = []
        def check(group):
            if group == "ui":
                raise ValueError("unexpected flash")
            if group == "vocab":
                raise subprocess.CalledProcessError(1, ["reader.lua"])
            completed.append(group)

        output = StringIO()
        with redirect_stderr(output), self.assertRaisesRegex(ValueError, "compact: failed acceptance groups: ui, vocab"):
            run_groups("compact", ("ui", "notes", "vocab", "lookup"), check)
        self.assertEqual(completed, ["notes", "lookup"])
        self.assertIn("compact/ui: unexpected flash", output.getvalue())
        self.assertIn("compact/vocab: ", output.getvalue())

    def test_only_clock_can_vary(self):
        info = self.compare(TRACE.replace("\t10\t", "\t33\t"))
        self.assertEqual(info["candidate"]["submissions"], 2)

    def test_extra_flash_or_one_pixel(self):
        for change in (TRACE.replace("\tui\t", "\tflashui\t"), TRACE.replace("\t100\t", "\t99\t"),
                       TRACE.replace("00000001", "00000004"), TRACE.replace("menu\t0", "menu\t1"),
                       TRACE.replace("frame\t1\t0", "frame\t1\t1"),
                       TRACE.splitlines(keepends=True)[0] + TRACE):
            with self.subTest(change=change), self.assertRaises(ValueError):
                self.compare(change)

    def test_pdf_covers_only_the_missing_row(self):
        def window(y, height, residual, crc):
            update = Update((600, 800), "ui", (30, y, 540, height), False, False)
            return Window((Frame((update,), residual, crc),), residual, crc)

        old = window(389.5, 93, 532, "1e0a9031")
        new = window(389, 94, 0, "18b5d3dd")
        self.assertTrue(check_display.fractional_rows(old, new))
        for bad in (old, window(389, 95, 0, new.crc), window(390, 94, 0, new.crc),
                    window(389, 94, 1, new.crc), replace(new, frames=new.frames * 2)):
            self.assertFalse(check_display.fractional_rows(old, bad))

    def test_html_popup_and_feedback_cover_the_same_row(self):
        action = Update((600, 800), "ui", (45, 329.86, 160, 135), False, False)
        prior = Frame((), 36, "50f38f7b")
        menu = Frame((action,), 188, "9a4d6073")
        pressed = Frame((replace(action, mode="fast"),), 188, "ceec03cb")
        old = Window((prior,) * 4 + (menu, pressed, prior), 0, "f1168d29")
        fixed = Frame((replace(action, rect=(45, 329, 160, 136)),), 36, "334d1f4f")
        fast = replace(pressed, residual=36, crc="67ec7cf7")
        new = replace(old, frames=(prior,) * 4 + (fixed, fast, prior))
        self.assertTrue(check_display.html_popup(old, new))
        for bad in (pressed, replace(fast, residual=37), replace(fast, crc="67ec7cf8"),
                    replace(fast, updates=fixed.updates)):
            self.assertFalse(check_display.html_popup(old, replace(new, frames=new.frames[:5] + (bad, prior))))

    def test_rotation_must_send_the_actual_page_in_the_first_full_refresh(self):
        full = Update((800, 600), "full", (0, 0, 800, 600), False, False)
        stale = Frame((full,), 0, "39a6c7da")
        page = Frame((replace(full, mode="ui"),), 0, "16278d22")
        current = replace(page, crc="edd0a59e")
        old = Window((stale, page, current), 0, current.crc)
        first = replace(page, updates=(full,))
        new = replace(old, frames=(first, current))
        def valid(candidate):
            return check_display.rotated_preview(old, candidate, (600, 800), stale.crc)
        self.assertTrue(valid(new))
        note = Window((stale, page), 0, page.crc)
        restored = Window((first,), 0, page.crc)
        for candidate in (note, restored, new):
            self.assertEqual(check_display.rotated_preview(note, candidate, (600, 800), stale.crc, reopen=False),
                             candidate == restored)
        for frames in (old.frames, (stale, current), (page, current), (first, page, current),
                       (replace(first, residual=1), current), (first, stale)):
            self.assertFalse(valid(replace(new, frames=frames)))

    def test_symmetric_bad_traces(self):
        for broken in (TRACE.rsplit("probe", 1)[0], TRACE.replace("end", "menu"),
                       TRACE.replace("\t10\t", "\t-1\t"), TRACE.replace("\t40\t", "\t0\t"),
                       TRACE.replace("ui\t0", "ghost\t0"), TRACE.replace("600", "601"),
                       TRACE.replace("ui\t0", "flashui\t0").replace("false\n", "true\n"),
                       TRACE.replace("menu\t0\t00000001", "menu\t0\t00000002"),
                       TRACE.replace("frame\t1", "frame\t3"), TRACE.replace("\tbook\t", "\tother\t"),
                       TRACE.split("\n", 1)[1]):
            with self.subTest(broken=broken), self.assertRaises(ValueError):
                self.compare(broken, broken)

    def test_named_removal_is_mandatory_and_exact(self):
        new = TRACE.replace("menu", "dictionary-disabled-small")
        old = new.replace("\tui\t", "\tflashui\t")
        labels = ("dictionary-disabled-small", "book")
        self.compare(new, old, "lookup", labels)
        for bad in (old, new.replace("\t40\t", "\t41\t"), new.replace("ui\t", "fast\t")):
            with self.assertRaises(ValueError):
                self.compare(bad, old, "lookup", labels)


if __name__ == "__main__":
    unittest.main()
