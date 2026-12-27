"""Compatibility and rejection paths at the delivery module boundaries."""

import shutil
from zipfile import ZipFile

import dependencies
from check_kual_commands import ROOT, TARGETS
from delivery.archive.distribution import install_updater
from delivery.archive.vocabulary import VOCABULARY, extract_storage, vocabulary_files


class ModuleChecks:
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
