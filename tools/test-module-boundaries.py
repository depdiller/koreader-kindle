#!/usr/bin/env python3
"""Exercise ownership and size controls on a small, isolated source tree."""
import io
import json
from zipfile import ZipFile
from pathlib import Path
import tempfile
import unittest

from check_module_boundaries import PLUGIN, REGISTRY, inspect_sources, patch_sizes
from delivery.proof.contracts import impact


class Boundaries(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.registry = {
            "surfaces": [{"id": name, "sources": [], "contracts": [name]} for name in ("chat", "book")],
            "sharedImpact": [{"sources": ["addons/modules/ui.lua", PLUGIN + "main.lua", PLUGIN + "view.lua",
                                          PLUGIN + "koassistant/app"], "consumers": ["chat"]}],
        }
        self.write(REGISTRY, json.dumps(self.registry))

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

    def test_same_limit_for_old_and_new_assistant_code(self):
        for name in ("main.lua", "koassistant/app/book.lua"):
            self.write(PLUGIN + name, "--\n" * 240)
        self.assertEqual(self.errors(), [])
        for name in ("main.lua", "koassistant/app/book.lua"):
            self.write(PLUGIN + name, "--\n" * 241)
        self.assertEqual(len(self.errors()), 2)

    def test_require_checks_module_exists_and_uses_only_one_cache_key(self):
        self.write(PLUGIN + "main.lua", 'return require("koassistant.app.book")')
        self.assertIn("imports missing", self.errors()[0])
        self.write(PLUGIN + "koassistant/app/book.lua", "return {}")
        self.assertEqual(self.errors(), [])
        self.write(PLUGIN + "view.lua", 'return require "koassistant/app/book"')
        self.assertIn("dotted", self.errors()[0])

    def test_package_registration_scopes_only_lua_in_that_domain(self):
        def scope(relative):
            return impact({"contracts": []}, self.registry, [PLUGIN + "koassistant/" + relative])
        self.assertEqual(scope("app/reader/book.lua")["surfaces"], ["chat"])
        for path in ("app2/book.lua", "app/icon.svg", "unknown.lua"):
            self.assertEqual(scope(path)["method"], "full")
        self.write(PLUGIN + "koassistant/other/book.lua", "return {}")
        self.assertIn("needs an owner", self.errors()[0])

    def test_single_cache_key_for_shared_controls(self):
        for name in ("ui.action_menu", "ui.action_grid", "ui.prompts_manager", "api.defaults"):
            self.write(PLUGIN + "view.lua", f'require("koassistant_{name}")')
            self.assertEqual(self.errors(), [])
            slash = name.replace(".", "/")
            self.write(PLUGIN + "view.lua", f"require 'koassistant_{slash}'")
            self.assertEqual(len(self.errors()), 1)

    def test_archive_has_exact_assistant_content_and_owners(self):
        from check_ui_inventory import verify_lua

        name = "plugins/koassistant.koplugin/koassistant/app/reader/book.lua"
        path = "addons/" + name
        # git hash-object --stdin </dev/null
        tracked = {path: "e69de29bb2d1d6434b8b29ae775ad8c2e48c5391"}
        owners = {PLUGIN + "koassistant/app": {"chat", "book"}}
        with ZipFile(io.BytesIO(), "w") as archive:
            with self.assertRaisesRegex(ValueError, "committed paths"):
                verify_lua(archive, tracked, owners)
            archive.writestr("koreader/" + name, b"")
            self.assertEqual(verify_lua(archive, tracked, owners), {path: ["book", "chat"]})
            with self.assertRaisesRegex(ValueError, "owners"):
                verify_lua(archive, tracked, {})
            with self.assertRaisesRegex(ValueError, "content differs"):
                verify_lua(archive, {path: "0" * 40}, owners)
            archive.writestr("koreader/" + name.replace("book", "extra"), b"")
            with self.assertRaisesRegex(ValueError, "committed paths"):
                verify_lua(archive, tracked, owners)

    def test_patch_counts_additions_per_upstream_file(self):
        header = "--- a/a.lua\n+++ b/a.lua\n@@ -1 +1 @@\n"
        diff = header + "-old\n+one\n" + header + "+two\n" + header.replace("a.lua", "b.lua") + "+three\n"
        self.assertEqual(patch_sizes(diff), {"b/a.lua": 2, "b/b.lua": 1})
        self.write("addons/overrides/x.patch", header + "+one\n" * 201)
        self.assertEqual(len(self.errors()), 1)


if __name__ == "__main__":
    unittest.main()
