#!/usr/bin/env python3
"""Check that split fixture bodies are bound to the immutable harness commit."""

import hashlib
from pathlib import Path
import tempfile
import unittest

from delivery.proof.fixtures import CommittedHarness, fixture_sha256, fixture_sources
from regression_evidence import verify_fixture
from ui.check_pencil_repair import FIXTURES, vocabulary_fixtures
import ui_test


class FixtureSources(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.files = ("tools/ui_test.py", "tools/ui/acceptance/reading.lua", "tools/test-vocab-sync.lua")
        for path in self.files:
            self.write(path)

    def write(self, name):
        path = self.root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(name)
        return path

    def snapshot(self):
        # The checked-out files can disappear or diverge after this point.
        tree = {file.relative_to(self.root).as_posix(): file.read_bytes()
                for file in self.root.rglob("*") if file.is_file()}

        def git(command, *args):
            if command == "ls-tree":
                self.assertEqual(args, ("-rz", "--name-only", "pinned", "--", "tools"))
                return b"\0".join(name.encode() for name in reversed(tree)) + b"\0"
            self.assertEqual(command, "show")
            self.assertTrue(args[0].startswith("pinned:"))
            return tree[args[0].removeprefix("pinned:")]

        return CommittedHarness("pinned", git)

    def test_flat_inputs_keep_original_order_and_hash(self):
        paths = (*self.files, self.files[0])
        expected = hashlib.sha256(b"".join(hashlib.sha256(name.encode()).digest() for name in paths))
        self.assertEqual(fixture_sources(paths, self.root), paths)
        self.assertEqual(fixture_sha256(paths, self.root), expected.hexdigest())
        self.assertEqual(fixture_sha256([self.root / p for p in paths], self.root), expected.hexdigest())

    def test_reject_stale_or_substituted_parts(self):
        for name in ("tools/ui/acceptance/reading/cases/menu.lua", "tools/test-vocab-sync/db.lua",
                     "tools/ui/observations/reader.py", "tools/delivery/desktop/books.py",
                     "tools/delivery/proof/inputs.py"):
            with self.subTest(name=name):
                part = self.write(name)
                pinned = self.snapshot()
                digest = fixture_sha256(self.files, self.root)
                row = {"contract": "test", "case": "split", "input": {"fixture_sha256": digest}}
                verify_fixture(row, pinned, self.files)
                part.write_text("changed")
                with self.assertRaisesRegex(ValueError, "Wrong fixture hash"):
                    verify_fixture(row, self.snapshot(), self.files)
                part.write_text(name)
                renamed = part.rename(part.with_name("renamed" + part.suffix))
                self.assertNotEqual(fixture_sha256(self.files, self.root), digest)
                renamed.unlink()
                row["input"]["fixture_sha256"] = fixture_sha256(self.files, self.root)
                with self.assertRaisesRegex(ValueError, "Wrong fixture hash"):
                    verify_fixture(row, pinned, self.files)

    def test_indirect_suites_and_sorted_unique_sources(self):
        acceptance = "tools/ui/acceptance.lua"
        host = "tools/check.sh"
        parts = ("tools/ui/translation/body.lua", "tools/ui/acceptance/reading/taps.lua",
                 "tools/test-reading-adapter/repaint.lua")
        for name in (*parts, "tools/ui/observations/__pycache__/stale.pyc", host, acceptance):
            self.write(name)
        files = (*self.files, acceptance, host)
        expected = (*files, *sorted(parts))
        self.assertEqual(fixture_sources(files, self.root), expected)
        self.assertEqual(fixture_sources(files, read_harness=self.snapshot()), expected)
        self.assertNotIn(parts[0], fixture_sources(self.files, self.root))

    def test_shared_retention_probe_is_part_of_host_and_ui_checks(self):
        from ui.check_assistant_flows import FIXTURES as flows
        from ui.check_window_stack import FIXTURES as stack
        helper = "tools/ui/window-stack/retention.lua"
        self.write(helper)
        for suite in (("tools/check.sh",), flows, stack):
            with self.subTest(suite=suite[0]):
                self.assertEqual(fixture_sources(suite, self.root).count(helper), 1)
                self.assertEqual(fixture_sources(suite, read_harness=self.snapshot()).count(helper), 1)

    def test_historical_vocabulary_uses_only_the_staged_probe_versions(self):
        for name in FIXTURES:
            self.write(name)
        parts = {path: self.write(path[:-4] + "/body.lua") for path in FIXTURES if path.endswith(".lua")}
        for scenario in ("pencil", "bootstrap", "words-boundary"):
            with self.subTest(scenario=scenario):
                measured = {"base": {"source": ui_test.HISTORICAL}, "candidate": {"source": "current"}}
                digest = vocabulary_fixtures(measured, scenario, self.snapshot())
                base = measured["fixtures"]["base"]
                candidate = measured["fixtures"]["candidate"]
                historical = ui_test.git("show", f"{ui_test.HISTORICAL}:tools/ui/highlight.lua")
                self.assertEqual(base["tools/ui/highlight.lua"]["sha256"], hashlib.sha256(historical).hexdigest())
                if scenario != "pencil":
                    staged = ui_test.historical_vocabulary_probe(scenario)
                    self.assertEqual(base["tools/ui/vocabulary.lua"]["sha256"], hashlib.sha256(staged).hexdigest())
                for name, path in parts.items():
                    part = path.relative_to(self.root).as_posix()
                    self.assertIn(part, candidate)
                    if name.endswith("/highlight.lua"):
                        self.assertEqual(base[name]["revision"], ui_test.HISTORICAL)
                        self.assertNotIn(part, base)
                    elif scenario == "pencil":
                        self.assertEqual(base[part], candidate[part])
                    else:
                        self.assertEqual(base[name]["revision"], ui_test.VOCABULARY_PROBES)
                        self.assertNotIn(part, base)
                self.assertEqual(digest, vocabulary_fixtures(
                    measured, scenario, lambda name: (self.root / name).read_bytes(), self.root))


if __name__ == "__main__":
    unittest.main()
