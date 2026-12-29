"""Regression cases for mounted storage and calibre's MTP object interface."""
import subprocess
import sys
from types import SimpleNamespace
from unittest.mock import Mock

from delivery.device.update_data import STATE, write
from .mtp import Mtp, open_kindle
from .package import FOLDER, ROOT, digest, pack
from .usb import PROBES, Volume, install, unpack
from .upgrade_cases import UpgradeCases


class FakeMtp:
    def __init__(self, release, fail_at=None):
        self.items = {path: release.archive.read(path) for path in PROBES}
        self.items["extensions"] = None
        self.writes = []
        self.fail_at = fail_at

    def get_metadata_by_name(self, storage, root, names):
        assert (storage, root) == (1, 0xFFFFFFFF)
        path = "/".join(names)
        if path in self.items:
            value = self.items[path]
            return {"id": path, "is_folder": value is None, "size": len(value or b"")}, []

    def get_file(self, key, stream):
        stream.write(self.items[key])
        return True, []

    def create_folder(self, storage, parent, leaf):
        assert self.items[parent] is None
        path = parent + "/" + leaf
        assert path not in self.items
        self.items[path] = None
        return {"id": path}, []

    def put_file(self, storage, parent, name, stream, size):
        assert self.items[parent] is None
        path = parent + "/" + name
        assert path not in self.items
        self.writes.append(path)
        data = stream.read()
        assert len(data) == size
        self.items[path] = data if name != self.fail_at else data[:-1] + bytes([data[-1] ^ 1])
        return {"id": path}, []

    def delete_object(self, key):
        assert key == FOLDER + "/menu.json"
        del self.items[key]
        return True, []


class UsbCases(UpgradeCases):
    mtp_device = FakeMtp

    @property
    def usb_files(self):
        return unpack(self.kit, digest(self.kit))

    def test_usb_check_does_not_claim_a_release_from_shared_files(self):
        volume = self.root / "volume41"
        for path in self.new.hashes:
            write(volume / path, self.new.archive.read(path))
        # Releases 40 and 41 have identical files at all four USB probe paths.
        write(volume / STATE, f"{'f'*64}  koreader-kindlehf-v2025.10-41.zip\n".encode() + self.new.manifest)
        kit = self.root / "kit.zip"
        kit.write_bytes(self.kit)
        output = subprocess.check_output([sys.executable, "-B", ROOT / "tools/install_rollback.py",
                                          kit, "--sha256", digest(self.kit), "--volume", volume], text=True)
        self.assertIn("USB compatibility check passed", output)
        self.assertNotIn("KindleHF 40", output)
        self.assertIn("Rollback v5", output)
        self.assertIn("Dry run", output)
        self.assertFalse((volume / FOLDER).exists())

    def test_upgrade_rejects_unexpected_zip_paths(self):
        files = {FOLDER + "/" + name: data for name, data in self.usb_files.items()}
        for name in ("bin/../menu.json", "bin/v3-41.zip", "bin/v3-01.zip", "bin/v3-1.zip", "bin/unknown.lua"):
            blob = pack({**files, FOLDER + "/" + name: b"extra"})
            with self.assertRaisesRegex(ValueError, "Unexpected kit"):
                unpack(blob, digest(blob))
        files[FOLDER + "/bin/v3-38.zip"] = self.usb_files["bin/v3-39.zip"]
        blob = pack(files)
        self.assertEqual(len(unpack(blob, digest(blob))), len(files))

    def test_device_selection_and_storage(self):
        raw = FakeMtp(self.new)
        lib = SimpleNamespace(Device=Mock(return_value=raw), LIBMTP_FILES_AND_FOLDERS_ROOT=0xFFFFFFFF)
        kindle = SimpleNamespace(busnum=8, devnum=9, vendor_id=0x1949, product_id=12,
                                 manufacturer=b"Amazon", product=b"Kindle Paperwhite", serial="fixture")
        other = SimpleNamespace(vendor_id=0x1949, product="Other")
        for devices in ([], [other], [kindle, kindle]):
            with self.assertRaisesRegex(ValueError, "one USB Kindle"):
                open_kindle(devices, lib)
        lib.Device.assert_not_called()
        raw.storage_info = [{"id": 2, "rw": False}, {"id": 1, "rw": True}]
        storage = open_kindle([other, kindle], lib)
        lib.Device.assert_called_once_with(8, 9, 0x1949, 12, "Amazon", "Kindle Paperwhite", "fixture")
        self.assertEqual(install(storage, self.kit, digest(self.kit)), ("40", len(self.usb_files)))
        for stores in ([], [{"rw": False}], [{"rw": True}, {"rw": True}]):
            raw.storage_info = stores
            with self.assertRaisesRegex(ValueError, "one writable"):
                open_kindle([kindle], lib)
        self.assertFalse(raw.writes)

    def test_mtp_install_and_repeat(self):
        for release, label in ((self.stock39, "39 (stock)"), (self.new, "40"), (self.old, "39 + Sync")):
            dev = FakeMtp(release)
            storage = Mtp(dev, 1, 0xFFFFFFFF)
            args = storage, self.kit, digest(self.kit)
            self.assertEqual(install(*args), (label, len(self.usb_files)))
            self.assertFalse(dev.writes)
            self.assertEqual(install(*args, apply=True), (label, len(self.usb_files)))
            self.assertEqual(dev.writes[-1], FOLDER + "/config.xml")
            self.assertEqual(install(*args, apply=True), (label, 0))
            self.assertEqual(len(dev.writes), len(self.usb_files))

    def test_mtp_reconnect_only_writes_remaining_files(self):
        dev = FakeMtp(self.new)
        storage = Mtp(dev, 1, 0xFFFFFFFF)
        args = storage, self.kit, digest(self.kit)
        original = dev.put_file

        def disconnect(*params):
            original(*params)
            raise OSError("USB disconnected before acknowledgement")

        dev.put_file = disconnect
        with self.assertRaisesRegex(OSError, "USB disconnected"):
            install(*args, apply=True)
        self.assertNotIn(FOLDER + "/config.xml", dev.items)
        dev.put_file = original
        resumed = Mtp(dev, 1, 0xFFFFFFFF)
        self.assertEqual(install(resumed, *args[1:], apply=True), ("40", len(self.usb_files) - 1))
        self.assertEqual(dev.writes, [FOLDER + "/" + name for name in self.usb_files])
        self.assertEqual(install(resumed, *args[1:]), ("40", 0))

    def test_mtp_never_publishes_corrupt_or_unverified_kit(self):
        dev = FakeMtp(self.new, "v3-39.zip")
        storage = Mtp(dev, 1, 0xFFFFFFFF)
        with self.assertRaises(ValueError):
            install(storage, self.kit, "not verified", apply=True)
        self.assertFalse(dev.writes)
        with self.assertRaises(OSError):
            install(storage, self.kit, digest(self.kit), apply=True)
        self.assertNotIn(FOLDER + "/config.xml", dev.items)
        before = dict(dev.items)
        with self.assertRaises(ValueError):
            install(storage, self.kit, digest(self.kit), apply=True)
        self.assertEqual(before, dev.items)

    def test_mount_isolation_and_incomplete_install(self):
        root = self.root / "volume"
        for name in PROBES:
            (root / name).parent.mkdir(parents=True, exist_ok=True)
            (root / name).write_bytes(self.new.archive.read(name))
        volume = Volume(root)
        args = volume, self.kit, digest(self.kit)
        (root / FOLDER).symlink_to(self.root, target_is_directory=True)
        with self.assertRaises(ValueError):
            install(*args, apply=True)
        (root / FOLDER).unlink()
        install(*args, apply=True)
        self.assertEqual(install(*args), ("40", 0))
        (root / FOLDER / "menu.json").unlink()
        with self.assertRaises(ValueError):
            install(*args, apply=True)
        (root / PROBES[0]).write_bytes(b"custom")
        with self.assertRaisesRegex(ValueError, "Expected KindleHF"):
            install(*args, apply=True)
