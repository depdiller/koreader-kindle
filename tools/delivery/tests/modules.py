"""Compatibility and rejection paths at the delivery module boundaries."""

from copy import deepcopy
from io import BytesIO
import json
import shutil
from zipfile import ZipFile, ZipInfo

import dependencies
from check_kual_commands import ROOT, TARGETS
from delivery.archive.distribution import install_updater
from delivery.archive.vocabulary import VOCABULARY, extract_storage, vocabulary_files
from delivery.device.launcher import MENU, package_menu, verify_menu


class ModuleChecks:
    def test_kual_menu_only_adds_rollback_after_update(self):
        current = json.loads((dependencies.ROOT / "addons/kual/menu.json").read_text())
        original = verify_menu(current, require_rollback=True)
        legacy = deepcopy(current)
        legacy["items"][0]["items"].pop()
        self.assertEqual(verify_menu(legacy), original)
        with self.assertRaisesRegex(ValueError, "missing KUAL rollback"):
            verify_menu(legacy, require_rollback=True)
        for index, key, value in ((0, "if", '"KindleVoyage" -m'), (1, "exitmenu", 0),
                                  (2, "params", "start_koreader"), (3, "action", "./other"),
                                  (4, "priority", 7), (4, "status", 0), (4, "if", ""),
                                  (4, "params", "confirm"), (4, "action", "./bin/rollback-v4.sh")):
            broken = deepcopy(current)
            broken["items"][0]["items"][index][key] = value
            with self.subTest(index=index, key=key), self.assertRaises(ValueError):
                verify_menu(broken)
        items = current["items"][0]["items"]
        items[3], items[4] = items[4], items[3]
        with self.assertRaises(ValueError):
            verify_menu(current)

    def test_kual_package_requires_a_matching_executable(self):
        current = json.loads((dependencies.ROOT / "addons/kual/menu.json").read_text())
        legacy = deepcopy(current)
        legacy["items"][0]["items"].pop()
        marker = (dependencies.ROOT / "addons/rollback/menu.json").read_bytes()

        def verify(document, mode, installed_menu=marker):
            kit = BytesIO()
            with ZipFile(kit, "w") as archive:
                script = ZipInfo("extensions/kindlehf-rollback/bin/rollback-v5.sh")
                script.external_attr = mode << 16
                archive.writestr(script, b"#!/bin/sh\n")
                archive.writestr("extensions/kindlehf-rollback/menu.json", installed_menu)
            with ZipFile(BytesIO(), "w") as bundle:
                bundle.writestr(MENU, json.dumps(document))
                if mode:
                    bundle.writestr("koreader/kindlehf-rollback/kit.zip", kit.getvalue())
                return package_menu(bundle)

        self.assertIsNone(verify(legacy, 0)[1])
        self.assertIsNotNone(verify(current, 0o100755)[1])
        for menu, mode, content in ((current, 0, marker), (current, 0o100644, marker),
                                    (current, 0o100755, b"{}"), (legacy, 0o100755, marker)):
            with self.assertRaises(ValueError):
                verify(menu, mode, content)

    def test_updater_keeps_pinned_worker_bytes_and_mode(self):
        source = dependencies.ROOT / "addons/kual/koreader-ext.sh"
        path = self.root / "installed"
        install_updater(source, path)
        mode, digest = TARGETS[ROOT + "bin/koreader-ext.sh"]
        self.assertEqual(dependencies.sha256(path), digest)
        self.assertEqual(bool(path.stat().st_mode & 0o100), bool(mode & 0o100))
        second = self.root / "historical"
        install_updater(path, second)
        self.assertEqual(path.read_bytes(), second.read_bytes())

    def test_updater_requires_each_module_once(self):
        source = self.root / "kual"
        shutil.copytree(dependencies.ROOT / "addons/kual", source)
        script = source / "koreader-ext.sh"
        body = script.read_bytes()
        line, = [line for line in body.splitlines(keepends=True) if b"/status.sh" in line]
        for count in (0, 2):
            script.write_bytes(body.replace(line, line * count))
            with self.assertRaisesRegex(ValueError, "KUAL include for status"):
                install_updater(script, self.root / "installed")

    def test_storage_uses_only_archive_modules_and_rejects_noncanonical_paths(self):
        path = self.root / "fixture.zip"
        for name in ("storage/../source.lua", "storage/foreign/name.lua", "storage/name.py", "//file.lua"):
            with ZipFile(path, "w") as archive:
                archive.writestr(VOCABULARY + name, b"")
            with ZipFile(path) as archive, self.assertRaisesRegex(ValueError, "Unexpected Vocabulary"):
                list(vocabulary_files(archive))
        with ZipFile(path, "w") as archive:
            archive.writestr(VOCABULARY + "storage/source.lua", b"packaged")
            archive.writestr(VOCABULARY + "card.lua", b"not storage")
        with ZipFile(path) as archive:
            extract_storage(archive, self.root)
        staged = self.root / "patches/kindlehf/vocabulary"
        self.assertEqual((staged / "storage/source.lua").read_bytes(), b"packaged")
        self.assertFalse((staged / "card.lua").exists())
