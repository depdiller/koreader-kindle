"""Exercise the v2, v3 and v4 handoffs to v5 using isolated storage only."""
from functools import wraps
from pathlib import Path
from unittest.mock import patch

from . import usb
from .first_start import previous_menu
from .mtp import Mtp
from .package import FOLDER, digest, pack


MENU = FOLDER + "/menu.json"


def previous_versions(test):
    @wraps(test)
    def run(self):
        for version in ("v2", "v3", "v4"):
            with self.subTest(previous=version):
                self.previous_install(version)
                # Synthetic archives are only trusted for this test case.
                with patch.dict(usb.PREVIOUS_SHA256, {digest(self.previous): version}):
                    test(self)
    return run


class UpgradeCases:
    def previous_install(self, version):
        self.version = version
        self.names = usb.PREVIOUS_FILES[version]
        current = self.usb_files
        files = {f"{FOLDER}/{name}": current.get(name, b"legacy " + name.encode()) for name in self.names}
        files[MENU] = previous_menu(version)
        self.previous = pack(files)
        self.raw = self.mtp_device(self.new)
        self.raw.items.update(files)
        self.raw.items[FOLDER] = self.raw.items[FOLDER + "/bin"] = None
        self.raw.items[FOLDER + "/notes.txt"] = b"private"
        if version == "v3":
            self.raw.items[FOLDER + "/bin/switch.sh"] = b"inactive v2"
        self.original = self.raw.items.copy()
        self.storage = Mtp(self.raw, 1, 0xFFFFFFFF)
        # v2 shares schema and config. v4 also shares all profiles and Lua modules.
        self.count = {"v2": len(current) - 2, "v3": 5, "v4": 2}[version]

    def upgrade(self, apply=True, restore=False):
        return usb.install(self.storage, self.kit, digest(self.kit), apply, self.previous, restore)

    @previous_versions
    def test_upgrade_round_trip_only_swaps_menu(self):
        self.assertEqual(self.upgrade(apply=False), ("40", self.count))
        self.assertEqual(self.original, self.raw.items)
        self.assertEqual(self.upgrade(), ("40", self.count))
        self.assertEqual(self.raw.writes[-1], MENU)
        if self.version == "v3":
            programs = ("rollback-v5.sh", "catalog-v4.lua", "picker-v4.lua", "dialog-v4.lua")
            self.assertCountEqual(self.raw.writes[:-1], [FOLDER + "/bin/" + name for name in programs])
        elif self.version == "v4":
            self.assertEqual(self.raw.writes, [FOLDER + "/bin/rollback-v5.sh", MENU])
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

    @previous_versions
    def test_upgrade_requires_two_verified_archives_and_known_files(self):
        for previous in (None, self.previous + b"bad"):
            with self.assertRaises(ValueError):
                usb.install(self.storage, self.kit, digest(self.kit), True, previous)
        for name in (*self.names, "bin/rollback-v5.sh"):
            for value in (None, b"local modification"):
                if value is None and name == "bin/rollback-v5.sh":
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

    @previous_versions
    def test_upgrade_rejects_change_to_shared_payload(self):
        shared = {"v2": "bin/schema.lua", "v3": "bin/v3-39.zip", "v4": "bin/catalog-v4.lua"}[self.version]
        files = {FOLDER + "/" + name: data for name, data in self.usb_files.items()}
        files[FOLDER + "/" + shared] += b"changed"
        blob = pack(files)
        with self.assertRaisesRegex(ValueError, "Changed shared file"):
            usb.install(self.storage, blob, digest(blob), True, self.previous)
        self.assertEqual(self.original, self.raw.items)
        self.assertFalse(self.raw.writes)

    @previous_versions
    def test_upgrade_recheck_inactive_program_before_restore(self):
        self.upgrade()
        command = {"v2": "switch.sh", "v3": "rollback.sh", "v4": "rollback-v4.sh"}[self.version]
        path = FOLDER + "/bin/" + command
        self.raw.items[path] = b"changed after upgrade"
        before = self.raw.items.copy()
        with self.assertRaisesRegex(ValueError, "Unverified previous installation"):
            self.upgrade(restore=True)
        self.assertEqual(self.raw.items, before)
        self.assertEqual(len(self.raw.writes), self.count)

    @previous_versions
    def test_upgrade_lost_payload_ack_keeps_old_menu(self):
        put = self.raw.put_file

        def disconnect(*args):
            put(*args)
            raise OSError("USB disconnected")

        with patch.object(self.raw, "put_file", disconnect), self.assertRaises(OSError):
            self.upgrade()
        self.assertEqual(self.raw.items[MENU], self.original[MENU])
        self.assertEqual(self.upgrade(), ("40", self.count - 1))
        self.assertEqual(len(self.raw.writes), self.count)

    @previous_versions
    def test_upgrade_lost_menu_ack_preserves_verified_upload(self):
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

    @previous_versions
    def test_upgrade_rechecks_payload_before_publication(self):
        put = self.raw.put_file

        def changed(*args):
            result = put(*args)
            self.raw.items[FOLDER + "/bin/schema.lua"] = b"local edit"
            return result

        with patch.object(self.raw, "put_file", changed), self.assertRaisesRegex(OSError, "Payload changed"):
            self.upgrade()
        self.assertEqual(self.raw.items[MENU], self.original[MENU])

    @previous_versions
    def test_upgrade_disconnect_between_menus(self):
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

    @previous_versions
    def test_upgrade_mtp_corrupt_menu_restores_source_then_retries(self):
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

    @previous_versions
    def test_upgrade_changed_menu_after_preflight(self):
        publish = self.storage.replace_menu

        def changed(*args):
            self.raw.items[MENU] = b"local edit"
            publish(*args)

        with patch.object(self.storage, "replace_menu", changed), self.assertRaises(OSError):
            self.upgrade()
        self.assertEqual(self.raw.items[MENU], b"local edit")

    @previous_versions
    def test_upgrade_mount_atomic_replace_failure_and_retry(self):
        root = self.root / self.version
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
