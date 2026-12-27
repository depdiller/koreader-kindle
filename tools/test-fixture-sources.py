#!/usr/bin/env python3
"""Check that split fixture bodies are bound to the immutable harness commit."""

import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from delivery.desktop.vocabulary import install_vocabulary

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

    def test_historical_vocabulary_uses_the_checked_out_probes(self):
        for scenario in ("pencil", "bootstrap", "words-boundary"):
            with self.subTest(scenario=scenario):
                home = self.root / scenario
                (home / "settings").mkdir(parents=True)
                (home / "settings.reader.lua").write_text("return {}")
                env = {}
                assets = self.root / "tools/ui"
                # A squash merge may discard all intermediate PR commits.
                with patch("subprocess.check_output", side_effect=AssertionError("unexpected checkout")):
                    install_vocabulary(env, scenario, home, ui_test.HISTORICAL, assets)
                self.assertEqual(env["KINDLE_VOCABULARY_SCENARIO"], str(assets / "vocabulary.lua"))
                self.assertEqual(env.get("KINDLE_VOCABULARY_SINGLE_CARD"),
                                 "1" if scenario == "words-boundary" else None)

    def test_vocabulary_proof_binds_both_sides_to_the_same_split_probes(self):
        for name in FIXTURES:
            self.write(name)
        parts = {path: self.write(path[:-4] + "/body.lua") for path in FIXTURES if path.endswith(".lua")}
        measured = {"base": {"source": ui_test.HISTORICAL}, "candidate": {"source": "current"}}
        historical = ui_test.git("show", f"{ui_test.HISTORICAL}:tools/ui/highlight.lua")
        with patch.object(ui_test, "git", return_value=historical) as checkout:
            digest = vocabulary_fixtures(measured, self.snapshot())
            checkout.assert_called_once_with("show", f"{ui_test.HISTORICAL}:tools/ui/highlight.lua")
        base, candidate = (measured["fixtures"][key] for key in ("base", "candidate"))
        self.assertEqual(base["tools/ui/highlight.lua"]["sha256"], hashlib.sha256(historical).hexdigest())
        for name, path in parts.items():
            part = path.relative_to(self.root).as_posix()
            self.assertIn(part, candidate)
            if name.endswith("/highlight.lua"):
                self.assertEqual(base[name]["revision"], ui_test.HISTORICAL)
                self.assertNotIn(part, base)
            else:
                self.assertEqual(base[name], candidate[name])
                self.assertEqual(base[part], candidate[part])
        self.assertEqual(digest, vocabulary_fixtures(
            measured, lambda name: (self.root / name).read_bytes(), self.root))
        parts["tools/ui/vocabulary.lua"].write_text("changed gesture")
        self.assertNotEqual(digest, vocabulary_fixtures(measured, self.snapshot()))
        for side in ("base", "candidate"):
            self.assertEqual(measured["fixtures"][side]["tools/ui/vocabulary/body.lua"]["sha256"],
                             hashlib.sha256(b"changed gesture").hexdigest())


if __name__ == "__main__":
    unittest.main()
