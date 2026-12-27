#!/usr/bin/env python3
"""Exercise ownership and size controls on a small, isolated source tree."""
import json
from pathlib import Path
import tempfile
import unittest

from check_module_boundaries import LIMITS, PLUGIN, REGISTRY, compare_limits, inspect_sources, patch_sizes


class Boundaries(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.write(REGISTRY, json.dumps({"surfaces": [], "sharedImpact": [{"sources": ["addons/modules/ui.lua"]}]}))
        self.write(LIMITS, "{}")

    def write(self, name, data):
        file = self.root / name
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(data)

    def errors(self):
        return inspect_sources(self.root)[1]

    def test_owner_and_physical_lines(self):
        self.write("addons/modules/ui.lua", "--\n" * 200)
        self.write("tools/test-scenario.lua", "--\n" * 240)
        self.assertEqual(self.errors(), [])
        self.write("addons/modules/ui.lua", "--\n" * 201)
        self.write("tools/test-scenario.lua", "--\n" * 241)
        self.write("addons/patches/unowned.lua", "return {}")
        errors = self.errors()
        self.assertEqual(len(errors), 3)
        self.assertTrue(any("unowned.lua needs an owner" in e for e in errors))

    def test_vendor_budget_cannot_hide_new_components(self):
        self.write(LIMITS, '{"main.lua": 311}')
        self.write(PLUGIN + "main.lua", "--\n" * 311)
        self.assertEqual(self.errors(), [])
        self.write(PLUGIN + "main.lua", "--\n" * 312)
        self.write(PLUGIN + "added.lua", "--\n" * 241)
        self.assertEqual(len(self.errors()), 2)
        self.write(PLUGIN + "main.lua", "return {}")
        self.assertTrue(any("no longer needs" in error for error in self.errors()))

    def test_editing_the_table_cannot_authorize_growth(self):
        before = {"main.lua": 311, "small.lua": 80}
        self.assertEqual(compare_limits({"main.lua": 311}, before), [])
        self.assertEqual(compare_limits({"main.lua": 300}, before), [])
        for name in ("main.lua", "small.lua", "new.lua"):
            with self.subTest(name=name):
                self.assertEqual(len(compare_limits({name: 312}, before)), 1)

    def test_shrinking_a_file_lowers_its_limit(self):
        self.write(PLUGIN + "main.lua", "--\n" * 280)
        self.write(LIMITS, '{"main.lua": 300}')
        self.assertIn("Lower the limit", self.errors()[0])
        self.write(LIMITS, '{"main.lua": 280}')
        self.assertEqual(self.errors(), [])

    def test_single_cache_key_for_shared_controls(self):
        for name in ("action_menu", "action_grid"):
            self.write(PLUGIN + "view.lua", f'require("koassistant_ui.{name}")')
            self.assertEqual(self.errors(), [])
            self.write(PLUGIN + "view.lua", f"require 'koassistant_ui/{name}'")
            self.assertEqual(len(self.errors()), 1)

    def test_patch_counts_additions_per_upstream_file(self):
        header = "--- a/a.lua\n+++ b/a.lua\n@@ -1 +1 @@\n"
        diff = header + "-old\n+one\n" + header + "+two\n" + header.replace("a.lua", "b.lua") + "+three\n"
        self.assertEqual(patch_sizes(diff), {"b/a.lua": 2, "b/b.lua": 1})
        self.write("addons/overrides/x.patch", header + "+one\n" * 201)
        self.assertEqual(len(self.errors()), 1)


if __name__ == "__main__":
    unittest.main()
