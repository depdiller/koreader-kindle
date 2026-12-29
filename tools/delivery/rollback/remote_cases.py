"""Exercise a later compatible release via the real catalog and downloader."""
import json

from delivery.device.update_data import FIRST, MENU, write
from .catalog_cases import bridge, index_row, select
from .package import DB, KUAL, ROOT, digest


class RemoteCases:
    def future_device(self, **changes):
        d = self.device
        bridge(d)
        d.install_tools()
        write(d.storage / "koreader/common/dkjson.lua",
              (ROOT / "runtime/kindlehf-v2025.10/koreader/common/dkjson.lua").read_bytes())
        d.state.write_bytes(f"{'f'*64}  koreader-kindlehf-v2025.10-42.zip\n".encode() + self.new.manifest)
        files = {path: self.new.archive.read(path) for path in self.new.hashes}
        package = "koreader-kindlehf-v2025.10-41.zip"
        d.serve(files=files | {FIRST: b"target"} | changes, package=package)
        rows = [index_row("42", "f"*64), index_row("41", digest((d.assets / package).read_bytes()))]
        (d.assets / "releases").write_text(json.dumps(rows))
        return d

    def test_future_release_from_feed(self):
        d = self.future_device()
        select(d, "42", ["41"], "41")
        self.assertEqual((d.storage / FIRST).read_bytes(), b"target")
        self.assertEqual(d.state.read_bytes().splitlines()[0], (d.assets / "SHA256SUMS").read_bytes().strip())
        for path, data in d.personal.items():
            self.assertEqual((d.storage / path).read_bytes(), data, path)

    def test_future_selection_rechecks_sync_writer(self):
        d = self.future_device(**{DB: b"changed"})
        record = d.state.read_bytes()
        (d.base / "answer").write_text("41\n")
        d.click("open", "Cannot verify the release", True)
        self.assertEqual(d.state.read_bytes(), record)
        self.assertEqual((d.storage / FIRST).read_bytes(), self.new.archive.read(FIRST))
        self.assertFalse((d.storage / ".kindlehf-rollback-backups").exists())

    def test_unknown_remote_menu_cannot_replace_the_local_action(self):
        d = self.future_device(**{MENU: b"unreviewed"})
        record = d.state.read_bytes()
        (d.base / "answer").write_text("41\n")
        d.click("open", "Cannot verify the release", True)
        self.assertEqual(d.state.read_bytes(), record)
        self.assertEqual((d.storage / MENU).read_bytes(), self.new.archive.read(MENU))
        self.assertFalse((d.storage / ".kindlehf-rollback-backups").exists())

    def test_edited_local_menu_blocks_switch_before_writes(self):
        d = self.future_device()
        record = d.state.read_bytes()
        write(d.storage / MENU, b"local")
        (d.base / "answer").write_text("41\n")
        d.click("open", "Installed files changed", True)
        self.assertEqual(d.state.read_bytes(), record)
        self.assertEqual((d.storage / MENU).read_bytes(), b"local")
        self.assertFalse((d.storage / ".kindlehf-rollback-backups").exists())

    def test_retained_menu_survives_consecutive_offline_switches(self):
        d = self.device
        menu = (KUAL / "menu.json").read_bytes()
        write(d.storage / MENU, menu)

        def state(version):
            old = (version.hashes[MENU] + "  " + MENU).encode()
            self.assertEqual(version.state.count(old), 1)
            return version.state.replace(old, (digest(menu) + "  " + MENU).encode())

        d.state.write_bytes(state(self.new))
        for target in (self.old, self.new):
            d.click("choose " + target.number, "Confirm " + target.number)
            d.click("confirm " + target.number, "Installed v2025.10-" + target.number)
            self.assertEqual(d.state.read_bytes(), state(target))
            self.assertEqual((d.storage / MENU).read_bytes(), menu)
            d.click("status", "Verified KOReader")
