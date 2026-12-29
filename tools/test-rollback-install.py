#!/usr/bin/env python3
"""Check the first normal Start after Update, never opening the rollback picker."""
import fcntl
import os
from pathlib import Path
import sys
from tempfile import TemporaryDirectory
import unittest

from delivery.device.update_data import LAUNCHER, LAUNCH_STUB, MANIFEST, MANUAL_STATE, lines, write
from delivery.rollback.first_start import BUNDLE, FirstStart, distribution, previous_menu
from delivery.rollback.package import FOLDER, digest, pack


class Install(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with TemporaryDirectory() as work:
            cls.candidate = distribution(RELEASE, Path(work))
        print("Rollback install kit", digest(cls.candidate[BUNDLE + "kit.zip"]))

    def device(self, update=False):
        temporary = TemporaryDirectory(prefix="kindlehf-install-test-")
        self.addCleanup(temporary.cleanup)
        d = FirstStart(Path(temporary.name).resolve(), self.candidate)
        if update:
            d.state.write_bytes(d.original_state + lines({LAUNCHER: LAUNCH_STUB}).encode())
            release = d.base / "release.zip"
            release.write_bytes(pack({**d.payload, MANIFEST: lines(d.payload).encode()}, {LAUNCHER}))
            d.serve(reference=release)
            code, status = d.run()
            self.assertEqual(code, 0, status)
            self.assertIn("installed. Start KOReader", status)
            self.assertFalse(d.root.exists())
            d.instrument()
        else:
            d.install()
        return d

    def snapshot(self, root):
        return {p.relative_to(root).as_posix(): (p.read_bytes(), p.stat().st_ino, p.stat().st_mtime_ns)
                for p in root.rglob("*") if not p.is_symlink() and p.is_file()}

    def start(self, d, fault="", deferred=False):
        before = self.snapshot(d.storage)
        code, message = d.run(fault, "start_koreader")
        self.assertEqual(code, 0, message)
        self.assertIn("Reader started", message)
        self.assertEqual("installation deferred" in message, deferred, message)
        self.assertFalse((d.base / "network").exists())
        self.assertFalse((d.base / "action").exists())
        d.clean()
        after = self.snapshot(d.storage)
        for key in before.keys() | after.keys():
            if not key.startswith(FOLDER + "/") and not key.endswith(".part"):
                self.assertEqual(before.get(key), after.get(key), key)
        return d.events.read_text().splitlines()

    def verify_install(self, d):
        before = self.snapshot(d.root)
        log = self.start(d)
        writes = [event for event in log if event.startswith("mv ")]
        self.assertEqual(writes[-1], f"mv {d.root}/menu.json")
        self.assertEqual(len(writes), len(d.files.keys() - before.keys()) + int("menu.json" in before))
        after = self.snapshot(d.root)
        for key, data in d.files.items():
            self.assertEqual(after[key][0], data, key)
        for key, data in before.items():
            if key != "menu.json":
                self.assertEqual(after[key], data, key)
        self.assertEqual(after.keys(), before.keys() | d.files.keys())
        d.events.write_text("")
        log = self.start(d)
        self.assertFalse(any("kit.zip" in e or e == "unzip" or e.startswith("mv ") for e in log), log)
        self.assertEqual(after, self.snapshot(d.root))
        self.assertFalse(list(d.storage.glob("*.part")))

    def test_real_update_then_start(self):
        d = self.device(update=True)
        (d.storage / MANUAL_STATE).write_bytes(d.original_state)
        self.verify_install(d)

    def test_migrations_and_newer_manual_record(self):
        for version in ("v2", "v3", "v4"):
            with self.subTest(version=version):
                d = self.device()
                d.legacy(version)
                (d.storage / MANUAL_STATE).write_bytes(d.state.read_bytes())
                d.state.write_bytes(d.original_state)
                self.verify_install(d)

    def test_only_default_kindle_home_with_lock(self):
        d = self.device()
        for fault in ("sdl", "profile", "unlocked", "no-fd"):
            self.start(d, fault, deferred=fault == "no-fd")
            self.assertFalse(d.root.exists())
        self.start(d, "same")
        self.assertEqual((d.root / "menu.json").read_bytes(), d.files["menu.json"])

    def test_competing_start(self):
        d = self.device()
        with d.lock.open("a") as busy:
            fcntl.flock(busy, fcntl.LOCK_EX | fcntl.LOCK_NB)
            code, message = d.run("", "start_koreader")
        self.assertNotEqual(code, 0)
        self.assertIn("running or an update", message)
        self.assertFalse(d.root.exists())
        self.verify_install(d)

    def test_restore_incomplete_v5_without_replacing_active_menu(self):
        d = self.device()
        self.start(d)
        before = self.snapshot(d.root)
        for key in ("config.xml", "bin/rollback-v5.sh", "bin/v3-37.zip"):
            (d.root / key).unlink()
        self.start(d)
        repaired = self.snapshot(d.root)
        self.assertEqual({name: row[0] for name, row in repaired.items()}, d.files)
        self.assertEqual(before["menu.json"], repaired["menu.json"])
        script = d.root / "bin/rollback-v5.sh"
        script.chmod(0o644)
        self.start(d)
        self.assertTrue(os.access(script, os.X_OK))
        script.chmod(0o644)
        script.write_bytes(b"custom")
        self.start(d, deferred=True)
        self.assertFalse(os.access(script, os.X_OK))
        self.assertEqual(script.read_bytes(), b"custom")

    def test_mixed_records_and_unowned_program(self):
        d = self.device()
        records = d.state.read_bytes().splitlines(keepends=True)
        for partial in ([], [b"kit.zip"], [b"install.sh"]):
            d.state.write_bytes(b"".join(row for row in records if any(s in row for s in partial)))
            (d.storage / MANUAL_STATE).write_bytes(b"".join(row for row in records if b"kit.zip" not in row))
            self.start(d, deferred=True)
            self.assertFalse(d.root.exists())
        d.state.write_bytes(b"".join(records))
        (d.kit / "install.sh").write_bytes(b'touch "$TEST_ROOT/action"\n')
        self.start(d, deferred=True)

    def test_bad_archive_and_checksum(self):
        d = self.device()
        for name in ("kit.sha256", "kit.zip"):
            file = d.kit / name
            data = file.read_bytes()
            file.write_bytes(data + b"bad")
            self.start(d, deferred=True)
            self.assertFalse(d.root.exists())
            file.write_bytes(data)
        for name in ("bin/foreign", "menu.json"):
            d.payload[BUNDLE + "kit.zip"] = data = pack({
                FOLDER + "/" + key: body for key, body in (d.files | {name: b"bad"}).items()
            })
            d.payload[BUNDLE + "kit.sha256"] = (digest(data) + "\n").encode()
            d.install()
            self.start(d, deferred=True)
            self.assertFalse(d.root.exists())

    def test_foreign_content_preserved_before_any_publication(self):
        for key in ("menu.json", "config.xml", "bin/rollback-v5.sh", "bin/schema.lua",
                    "bin/v3-40.zip", "bin/picker-v4.lua"):
            with self.subTest(file=key):
                d = self.device()
                d.legacy("v4")
                write(d.root / key, b"private")
                before = self.snapshot(d.root)
                self.start(d, deferred=True)
                self.assertEqual(self.snapshot(d.root), before)

    def test_symlinks(self):
        for name in (FOLDER, FOLDER + "/bin", FOLDER + "/menu.json", FOLDER + "/bin/schema.lua",
                     BUNDLE.rstrip("/"), BUNDLE + "kit.zip", BUNDLE + "install.sh"):
            with self.subTest(path=name):
                d = self.device()
                alias, original = d.storage / name, d.base / "private"
                if alias.exists():
                    alias.rename(original)
                else:
                    alias.parent.mkdir(parents=True, exist_ok=True)
                alias.symlink_to(original)
                self.start(d, deferred=True)
                self.assertTrue(alias.is_symlink())
                self.assertFalse((d.root / "menu.json").is_file())

    def test_partial_write_interruption_and_replay(self):
        for version in ("v3", "v4"):
            for fault in ("full", "replace", "cut"):
                with self.subTest(version=version, fault=fault):
                    d = self.device()
                    d.legacy(version)
                    before = self.snapshot(d.root)
                    self.start(d, fault, deferred=True)
                    after = self.snapshot(d.root)
                    self.assertEqual({name: after[name] for name in before}, before)
                    d.events.write_text("")
                    self.verify_install(d)

    def test_reread_all_files_and_menu_before_publication(self):
        for fault in ("corrupt", "edit", "staged"):
            d = self.device()
            d.legacy("v2")
            self.start(d, fault, deferred=True)
            expected = b"user\n" if fault == "edit" else previous_menu("v2")
            self.assertEqual((d.root / "menu.json").read_bytes(), expected)


if __name__ == "__main__":
    RELEASE = Path(sys.argv.pop(1)) if len(sys.argv) > 1 and sys.argv[1].endswith(".zip") else None
    unittest.main()
