#!/usr/bin/env python3
"""Exercise the actual USB extension entry point and the stock v1 recovery path."""
from io import BytesIO
from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile

from delivery.archive.distribution import install_updater
from delivery.device.update_data import (ADDED, FIRST, LAUNCHER, LAUNCH_STUB, MENU, RETIRED, SCRIPT,
                                         SECOND, lines, expect, write)
from delivery.rollback.database_cases import DatabaseCases
from delivery.rollback.remote_cases import RemoteCases
from delivery.rollback.harness import Device
from delivery.rollback.usb_cases import UsbCases
from delivery.rollback.package import DB, KUAL, Release, assemble, compatible, digest, pack


def example(number, script):
    files = {DB: number.encode(), FIRST: number.encode(), SECOND: b"v" + number.encode(),
             LAUNCHER: LAUNCH_STUB + b'exit 0\n    ./reader.lua "$@" >>crash.log 2>&1\n',
             "koreader/patches/27-vocab-anki.lua": number.encode(),
             SCRIPT: script, "koreader/data/ca-bundle.crt": b"test", "koreader/ffi/util.lua": number.encode(),
             MENU: b"{}", (ADDED if number == "40" else RETIRED): b"unique"}
    manifest = lines(files).encode()
    header = f"{digest(manifest)}  koreader-kindlehf-v2025.10-{number}.zip\n".encode()
    return Release(number, header + manifest, manifest, {p: digest(data) for p, data in files.items()},
                   ZipFile(BytesIO(pack(files))))


class Rollback(DatabaseCases, RemoteCases, UsbCases, unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        with tempfile.TemporaryDirectory() as tmp:
            worker = Path(tmp) / "worker"
            install_updater(KUAL / "koreader-ext.sh", worker)
            cls.stock39, cls.new = (example(v, worker.read_bytes()) for v in ("39", "40"))
        cls.old = compatible(cls.stock39, cls.new)
        cls.kit = assemble(cls.stock39, cls.new)

    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="kindlehf-rollback-")
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.device = Device(self.root, self.kit, self.new)

    def test_truncated_record_cannot_pass_verification(self):
        d = self.device
        d.state.write_bytes(b"".join(self.new.state.splitlines(keepends=True)[:2]))
        d.click("status", "incomplete installation record", True)
        d.click("choose 39", "incomplete installation record", True)

    def test_explicit_choice_lifetime(self):
        d = self.device
        d.click("confirm 39", "Prepare 39 again", True)
        d.click("choose 39", "Vocabulary sync stays available")
        d.click("confirm 40", "Prepare 40 again", True)
        d.click("choose 39", "Confirm 39")
        d.click("cancel", "cancelled")
        d.click("confirm 39", "Prepare 39 again", True)
        d.click("choose 39", "Confirm 39")
        d.ticket.write_text(d.ticket.read_text().split()[0] + " 1\n")
        d.click("confirm 39", "Prepare 39 again", True)
        d.verify(self.new, self.old)

    def test_preserve_local_content_and_recheck_after_selection(self):
        d = self.device
        d.click("choose 39", "Confirm 39")
        write(d.storage / FIRST, b"custom edit")
        d.click("confirm 39", "files changed", True)
        self.assertEqual((d.storage / FIRST).read_bytes(), b"custom edit")
        write(d.storage / FIRST, b"40")
        write(d.storage / RETIRED, b"private file")
        d.click("choose 39", "Local file in target path", True)
        self.assertEqual((d.storage / RETIRED).read_bytes(), b"private file")
        self.assertEqual(d.state.read_bytes(), self.new.state)

    def test_reject_faults_before_writes(self):
        d = self.device
        for fault, message in (("running", "Exit KOReader"), ("no-space", "32 MiB")):
            d.click("choose 39", message, True, fault)
        d.click("choose 40", "Requires 2025.10-39", True)
        write(d.root / "bin/v3-39.zip", b"truncated")
        d.click("choose 39", "Damaged rollback kit", True)
        d.verify(self.new, self.old)

    def test_mixed_records_return_and_normal_update(self):
        d = self.device
        d.state.write_bytes(self.old.state)
        d.usb.write_bytes(self.new.state)
        d.click("choose 39", "Confirm 39")
        d.click("confirm 39", "Installed v2025.10-39")
        d.verify(self.old, self.new)
        self.assertFalse(d.usb.exists())
        d.click("confirm 39", "Prepare 39 again", True)
        d.click("choose 40", "Confirm 40")
        d.click("confirm 40", "Installed v2025.10-40")
        d.verify(self.new, self.old)
        d.driver = d.stock
        d.tool("curl", 'while [ "$#" -gt 2 ]; do shift; done; head -1 "$TEST_ROOT/offered" > "$1"')
        write(d.base / "offered", self.stock39.state)
        expect(d.run(), 0, "Keeping installed KOReader 2025.10-40")
        d.verify(self.new, self.old)

    def test_older_manual_install_over_wifi(self):
        d = self.device
        d.click("choose 39", "Confirm 39")
        d.click("confirm 39", "Installed v2025.10-39")
        d.state.rename(d.usb)
        d.state.write_bytes(self.new.state)
        d.click("status", "Verified KOReader 2025.10-39")
        d.click("choose 40", "Confirm 40")
        d.click("confirm 40", "Installed v2025.10-40")
        d.verify(self.new, self.old)
        self.assertFalse(d.usb.exists())

    def test_private_profile_rejects_older_offers_and_accepts_official_release(self):
        d = self.device
        d.click("choose 39", "Confirm 39")
        d.click("confirm 39", "Installed v2025.10-39. Start KOReader in KUAL.")
        d.driver = d.stock
        d.install_tools()
        write(d.assets / "SHA256SUMS", self.stock39.state.splitlines(keepends=True)[0])
        expect(d.run(), 0, "Keeping installed KOReader 2025.10.0-40")
        d.verify(self.old, self.new)
        payload = {name: self.new.archive.read(name) for name in self.new.hashes}
        d.serve(files=payload, package="koreader-kindlehf-v2025.10-40.zip")
        expect(d.run(), 0, "2025.10-40 installed.")
        self.assertEqual(d.state.read_bytes().split(b"\n", 1)[1], self.new.manifest)
        self.assertEqual((d.storage / FIRST).read_bytes(), self.new.archive.read(FIRST))

    def test_stock_39_is_a_source_only(self):
        d = Device(self.root / "legacy", self.kit, self.stock39, usb=True)
        d.click("status", "39 (stock)")
        d.click("choose 40", "Confirm 40")
        d.click("confirm 40", "Installed v2025.10-40")
        d.verify(self.new, self.stock39)
        d.click("choose 39", "Confirm 39")
        d.click("confirm 39", "Installed v2025.10-39. Start KOReader in KUAL.")
        d.verify(self.old, self.new)
        self.assertEqual((d.storage / DB).read_bytes(), self.new.archive.read(DB))

    def test_backup_io_failure(self):
        d = self.device
        d.click("choose 39", "Confirm 39")
        d.tool("cp", 'case "$*" in *snapshot/*) exit 1 ;; esac\nexec /bin/cp "$@"')
        d.click("confirm 39", "Data backup failed", True)
        self.assertFalse((d.storage / ".kindlehf-rollback-backups").exists())
        d.verify(self.new, self.old)

    def test_refuse_pending_ota_and_concurrent_operations(self):
        import fcntl
        d = self.device
        with d.lock.open("w") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            d.click("choose 39", "another operation", True)
        write(d.storage / "koreader/ota/koreader.updated.tar", b"pending")
        d.click("choose 39", "Official OTA pending", True)
        d.verify(self.new, self.old)

    def test_write_failures_restore_source(self):
        d = self.device
        for fault in ("write", "state"):
            d.click("choose 39", "Confirm 39")
            d.click("confirm 39", "Switch failed", True, fault)
            d.verify(self.new, self.old)

    def test_interrupt_application_and_recovery_with_stock_start(self):
        d = self.device
        (d.storage / LAUNCHER).chmod(0o755)
        d.click("choose 39", "Confirm 39")
        d.cut_power("apply", "confirm 39")
        self.assertTrue(d.pending.exists())
        d.driver = d.stock
        d.cut_power("restore", "start_koreader")
        self.assertTrue(d.pending.exists())
        expect(d.run("", "start_koreader"), 0, "Recovering")
        self.assertFalse(d.pending.exists())
        d.verify(self.new, self.old)

    def test_interrupt_after_manual_record_retirement(self):
        d = self.device
        d.state.rename(d.usb)
        d.click("choose 39", "Confirm 39")
        wrapper = d.tools / "mv"
        wrapper.write_text(wrapper.read_text().replace("apply:*payload/koreader/first.lua*", "apply:*retired-usb-state*"))
        d.cut_power("apply", "confirm 39")
        self.assertFalse(d.usb.exists())
        d.verify(self.new, self.old)
        d.click("status", "Verified KOReader 2025.10-40")
        d.click("choose 39", "Confirm 39")
        d.click("confirm 39", "Installed v2025.10-39")
        d.verify(self.old, self.new)

    def test_denies_non_release_inputs(self):
        for number in ("39", "40"):
            with self.assertRaises(ValueError):
                Release.load(number, b"other release")
        with self.assertRaises(ValueError):
            assemble(self.new, self.old)


if __name__ == "__main__":
    unittest.main()
