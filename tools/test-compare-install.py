"""Exercise the installation comparison CLI on temporary release and volume copies."""

from hashlib import sha256
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from zipfile import ZipFile


SCRIPT = Path(__file__).with_name("compare_install.py")
MARKER = "koreader/update_once.marker"
MANIFEST = "KOReader-UPDATE.sha256"
MENU = "extensions/koreader/menu.json"
PAYLOAD = {"koreader/git-rev": b"v1", "koreader/reader.lua": b"reader", MENU: b"{}"}


class CompareInstall(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        root = Path(work.name)
        self.volume = root / "volume"
        self.archive = root / "kindle.zip"
        manifest = "".join(f"{sha256(data).hexdigest()}  {name}\n" for name, data in PAYLOAD.items())
        with ZipFile(self.archive, "w") as bundle:
            bundle.writestr(MANIFEST, manifest)
            bundle.writestr("README-KINDLE.md", "instructions")
            bundle.writestr("optional-plugins/extra.koplugin/main.lua", "optional")
            bundle.writestr(MARKER, "once")
            for name, data in PAYLOAD.items():
                bundle.writestr(name, data)
                target = self.volume / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(data)

    def compare(self, code, *archives):
        result = subprocess.run([sys.executable, SCRIPT, self.volume, *(archives or [self.archive])],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, code, result.stdout + result.stderr)
        return result.stdout + result.stderr

    def test_kual_installs_manifest_payload_only(self):
        (self.volume / "koreader/patches").mkdir()
        (self.volume / "koreader/patches/2-local.lua").touch()
        self.assertEqual(self.compare(0).splitlines(), [
            "Compared 3 files: 3 match, 0 changed, 0 missing",
            "UNLISTED  koreader/patches/2-local.lua",
        ])

    def test_manual_copy_before_and_after_first_start(self):
        marker = self.volume / MARKER
        marker.write_bytes(b"once")
        self.assertEqual(self.compare(0).strip(), "Compared 4 files: 4 match, 0 changed, 0 missing")
        marker.write_bytes(b"modified")
        self.assertIn(f"CHANGED   {MARKER}", self.compare(1))
        marker.unlink()
        self.assertEqual(self.compare(0).strip(), "Compared 3 files: 3 match, 0 changed, 0 missing")

    def test_broken_marker_link_is_not_an_absent_marker(self):
        (self.volume / MARKER).symlink_to("missing-target")
        self.assertIn(f"MISSING   {MARKER}", self.compare(1))

    def test_missing_and_changed_payload_still_fail(self):
        (self.volume / MENU).unlink()
        (self.volume / "koreader/reader.lua").write_bytes(b"modified")
        output = self.compare(1)
        self.assertIn(f"MISSING   {MENU}", output)
        self.assertIn("CHANGED   koreader/reader.lua", output)
        self.assertIn("Compared 3 files: 1 match, 1 changed, 1 missing", output)

    def test_only_exact_metadata_paths_are_exempt(self):
        extra = self.archive.with_name("overlay.zip")
        with ZipFile(extra, "w") as bundle:
            bundle.writestr("koreader/" + MANIFEST, "required")
            bundle.writestr("koreader/sub/update_once.marker", "required")
        output = self.compare(1, self.archive, extra)
        self.assertIn(f"MISSING   koreader/{MANIFEST}", output)
        self.assertIn("MISSING   koreader/sub/update_once.marker", output)
        self.assertIn("Compared 5 files: 3 match, 0 changed, 2 missing", output)

    def test_metadata_only_archive_cannot_pass(self):
        extra = self.archive.with_name("metadata.zip")
        with ZipFile(extra, "w") as bundle:
            bundle.writestr(MANIFEST, "")
            bundle.writestr(MARKER, "once")
        self.assertIn("no files", self.compare(2, extra))


if __name__ == "__main__":
    unittest.main()
