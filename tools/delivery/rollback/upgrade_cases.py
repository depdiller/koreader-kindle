"""Faults at the v2/v3 KUAL menu handoff, using isolated storage only."""
from pathlib import Path
from unittest.mock import patch

from . import usb
from .mtp import Mtp
from .package import FOLDER, digest, pack


MENU = FOLDER + "/menu.json"


class UpgradeCases:
    def previous_install(self):
        # Synthetic v2 ZIP for CI. Only this fixture substitutes the pinned digest.
        files = {f"{FOLDER}/{name}": self.usb_files.get(name, b"legacy " + name.encode())
                 for name in usb.PREVIOUS_FILES}
        files[MENU] = b'{"items":[]}'
        self.previous = pack(files)
        pinned = patch.object(usb, "PREVIOUS_SHA256", digest(self.previous))
        pinned.start()
        self.addCleanup(pinned.stop)
        self.raw = self.mtp_device(self.new)
        self.raw.items.update(files)
        self.raw.items[FOLDER] = self.raw.items[FOLDER + "/bin"] = None
        self.raw.items[FOLDER + "/notes.txt"] = b"private"
        self.original = self.raw.items.copy()
        self.storage = Mtp(self.raw, 1, 0xFFFFFFFF)
        self.count = len(self.usb_files) - 2  # config.xml and schema.lua are shared

    def upgrade(self, apply=True, restore=False):
        return usb.install(self.storage, self.kit, digest(self.kit), apply, self.previous, restore)

    def test_upgrade_round_trip_only_swaps_menu(self):
        self.previous_install()
        self.assertEqual(self.upgrade(apply=False), ("40", self.count))
        self.assertEqual(self.original, self.raw.items)
        self.assertEqual(self.upgrade(), ("40", self.count))
        self.assertEqual(self.raw.writes[-1], MENU)
        self.assertEqual(self.raw.items[MENU], self.usb_files["menu.json"])
        for path, data in self.original.items():
            if path != MENU:
                self.assertEqual(self.raw.items[path], data)
                self.assertNotIn(path, self.raw.writes)
        self.assertEqual(self.upgrade(), ("40", 0))
        self.assertEqual(usb.install(self.storage, self.kit, digest(self.kit)), ("40", 0))
        self.assertEqual(self.upgrade(apply=False, restore=True), ("40", 1))
        self.assertEqual(len(self.raw.writes), self.count)
        self.assertEqual(self.upgrade(restore=True), ("40", 1))
        self.assertEqual(self.raw.items[MENU], self.original[MENU])
        self.assertEqual(self.upgrade(restore=True), ("40", 0))
        self.assertEqual(self.upgrade(), ("40", 1))
        self.assertEqual(self.raw.writes[self.count:], [MENU, MENU])

    def test_upgrade_requires_two_verified_archives_and_known_files(self):
        self.previous_install()
        for previous in (None, self.previous + b"bad"):
            with self.assertRaises(ValueError):
                usb.install(self.storage, self.kit, digest(self.kit), True, previous)
        for name in (*usb.PREVIOUS_FILES, "bin/rollback.sh"):
            for value in (None, b"local modification"):
                if value is None and name == "bin/rollback.sh":
                    continue
                self.raw.items = self.original.copy()
                path = FOLDER + "/" + name
                if value is None:
                    del self.raw.items[path]
                else:
                    self.raw.items[path] = value
                before = self.raw.items.copy()
                with self.assertRaises(ValueError, msg=name):
                    self.upgrade()
                self.assertEqual(self.raw.items, before)
        self.assertFalse(self.raw.writes)

    def test_upgrade_rejects_unexpected_zip_paths(self):
        files = {FOLDER + "/" + name: data for name, data in self.usb_files.items()}
        for name in ("bin/../menu.json", "bin/v3-41.zip", "bin/v3-01.zip", "bin/v3-1.zip", "bin/unknown.lua"):
            blob = pack({**files, FOLDER + "/" + name: b"extra"})
            with self.assertRaisesRegex(ValueError, "Unexpected kit"):
                usb.unpack(blob, digest(blob))
        files[FOLDER + "/bin/v3-38.zip"] = self.usb_files["bin/v3-39.zip"]
        blob = pack(files)
        self.assertEqual(len(usb.unpack(blob, digest(blob))), len(files))

    def test_upgrade_lost_payload_ack_keeps_old_menu(self):
        self.previous_install()
        put = self.raw.put_file

        def disconnect(*args):
            put(*args)
            raise OSError("USB disconnected")

        with patch.object(self.raw, "put_file", disconnect), self.assertRaises(OSError):
            self.upgrade()
        self.assertEqual(self.raw.items[MENU], self.original[MENU])
        self.assertEqual(self.upgrade(), ("40", self.count - 1))
        self.assertEqual(len(self.raw.writes), self.count)

    def test_upgrade_lost_menu_ack_preserves_verified_upload(self):
        self.previous_install()
        put = self.raw.put_file

        def disconnect(*args):
            result = put(*args)
            if args[2] == "menu.json":
                raise OSError("USB disconnected")
            return result

        with patch.object(self.raw, "put_file", disconnect), self.assertRaises(OSError):
            self.upgrade()
        self.assertEqual(self.raw.items[MENU], self.usb_files["menu.json"])
        self.assertEqual(self.upgrade(), ("40", 0))

    def test_upgrade_rechecks_payload_before_publication(self):
        self.previous_install()
        put = self.raw.put_file

        def changed(*args):
            result = put(*args)
            self.raw.items[FOLDER + "/bin/schema.lua"] = b"local edit"
            return result

        with patch.object(self.raw, "put_file", changed), self.assertRaisesRegex(OSError, "Payload changed"):
            self.upgrade()
        self.assertEqual(self.raw.items[MENU], self.original[MENU])

    def test_upgrade_disconnect_between_menus(self):
        self.previous_install()
        delete = self.raw.delete_object

        def disconnect(key):
            delete(key)
            raise OSError("USB disconnected")

        publish = self.raw.put_file

        def offline(*args):
            if MENU not in self.raw.items:
                raise OSError("USB offline")
            return publish(*args)

        with patch.object(self.raw, "delete_object", disconnect), patch.object(self.raw, "put_file", offline):
            with self.assertRaises(OSError):
                self.upgrade()
        self.assertNotIn(MENU, self.raw.items)
        with self.assertRaises(ValueError):
            usb.install(self.storage, self.kit, digest(self.kit), True)
        self.assertEqual(self.upgrade(), ("40", 1))
        self.assertEqual(self.upgrade(), ("40", 0))

    def test_upgrade_mtp_corrupt_menu_restores_source_then_retries(self):
        self.previous_install()
        put = self.raw.put_file

        def corrupt(*args):
            result = put(*args)
            if args[2] == "menu.json" and self.raw.items[MENU] != self.original[MENU]:
                self.raw.items[MENU] = b"corrupt"
            return result

        with patch.object(self.raw, "put_file", corrupt), self.assertRaisesRegex(OSError, "read-back"):
            self.upgrade()
        self.assertEqual(self.raw.items[MENU], self.original[MENU])
        self.assertEqual(self.upgrade(), ("40", 1))

    def test_upgrade_changed_menu_after_preflight(self):
        self.previous_install()
        publish = self.storage.replace_menu

        def changed(*args):
            self.raw.items[MENU] = b"local edit"
            publish(*args)

        with patch.object(self.storage, "replace_menu", changed), self.assertRaises(OSError):
            self.upgrade()
        self.assertEqual(self.raw.items[MENU], b"local edit")

    def test_upgrade_mount_atomic_replace_failure_and_retry(self):
        self.previous_install()
        root = self.root / "volume"
        for name, data in self.original.items():
            if data is not None:
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_bytes(data)
        self.storage = usb.Volume(root)
        with patch.object(Path, "replace", side_effect=OSError("cannot publish")), self.assertRaises(OSError):
            self.upgrade()
        self.assertEqual((root / MENU).read_bytes(), self.original[MENU])
        self.assertFalse(list((root / FOLDER).glob(".menu-*")))
        self.assertEqual(self.upgrade(), ("40", 1))
        self.assertEqual(self.upgrade(restore=True), ("40", 1))
        for name, data in self.original.items():
            if data is not None:
                self.assertEqual((root / name).read_bytes(), data)
