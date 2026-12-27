#!/usr/bin/env python3
"""Exercise the job cache with a tiny local distribution and executable image."""
from concurrent.futures import ThreadPoolExecutor
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
import json
import os
from pathlib import Path
import subprocess
import tempfile
from types import SimpleNamespace
import unittest
from unittest.mock import patch
import zipfile

from delivery.desktop.environment import stage_assistant_ui
from dependencies import sha256
import run_acceptance
import ui_test


class StageTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory(prefix="ui-stage-test-")
        self.addCleanup(tmp.cleanup)
        self.root = Path(tmp.name)
        self.cache = self.root / "job"
        self.counter = self.root / "extracts"
        self.image = self.root / "image"
        self.image.write_text("""#!/bin/sh
set -eu
test "$1" = --appimage-extract
echo extract >> "$COUNT_EXTRACTS"
mkdir squashfs-root
cd squashfs-root
echo v1 > git-rev
echo pristine > runtime
ln -s runtime link
""")
        self.pin = sha256(self.image)
        self.archive = self.root / "kindle.zip"
        self.package()
        # Substitute only the large source checkout. Keep ZIP comparisons,
        # subprocess execution, extraction, permissions and hashing real.
        (self.root / "tools").mkdir()
        (self.root / "tools/build.py").write_text("""
from pathlib import Path
import sys
patches = Path(sys.argv[-1]) / "koreader/patches"
patches.mkdir(parents=True)
(patches / "test.lua").write_text("verified")
""")
        for change in (patch.object(ui_test.build, "ROOT", self.root),
                       patch.dict(os.environ, KINDLEHF_UI_CACHE=str(self.cache), COUNT_EXTRACTS=str(self.counter))):
            change.start()
            self.addCleanup(change.stop)

    def package(self, content="verified", extra=False):
        with zipfile.ZipFile(self.archive, "w") as archive:
            archive.writestr("koreader/patches/test.lua", content)
            if extra:
                archive.writestr("manifest.txt", "new build")
        (self.root / "SHA256SUMS").write_text(f"{sha256(self.archive)}  kindle.zip\n")

    def prepare(self, ref="a", version="v1", **changes):
        args = ui_test.argument_parser().parse_args([
            "--appimage", str(self.image), "--distribution-zip", str(self.archive),
            "--output", str(self.root), "--profile", "compact",
        ])
        vars(args).update(changes)
        workspace = Path(tempfile.mkdtemp(dir=self.root))
        digest = ui_test.checked_distribution(args.distribution_zip) if args.distribution_zip else None
        ui_test.prepare_workspace(workspace, args, ref, version, self.pin, digest, None)
        return workspace

    def test_standalone_menu_preserves_nested_imports_from_only_the_requested_source(self):
        plugin = self.root / "addons/plugins/koassistant.koplugin"
        ui = plugin / "koassistant_ui"
        (ui / "export").mkdir(parents=True)
        (plugin / "main.lua").write_text("error('not a standalone UI module')")
        (ui / "action_menu.lua").write_text('return require("koassistant_ui.export.chooser")')
        nested = ui / "export/chooser.lua"
        nested.write_text("return 'pinned'")
        subprocess.run(["git", "init", "-q"], cwd=self.root, check=True)
        subprocess.run(["git", "add", "addons"], cwd=self.root, check=True)
        source = subprocess.check_output(["git", "write-tree"], cwd=self.root, text=True).strip()
        nested.write_text("return 'local'")
        for local, value in ((False, "pinned"), (True, "local")):
            root = stage_assistant_ui(self.root / value, source, local)
            self.assertFalse((root / "main.lua").exists())
            self.assertEqual((root / "koassistant_ui/export/chooser.lua").read_text(), f"return '{value}'")
            self.assertEqual((root / "koassistant_ui/action_menu.lua").read_bytes(),
                             (ui / "action_menu.lua").read_bytes())

    def test_isolated_launch_for_each_group(self):
        for profile in run_acceptance.PROFILES:
            self.cache = self.root / profile
            with patch.dict(os.environ, KINDLEHF_UI_CACHE=str(self.cache)):
                for group in run_acceptance.GROUPS:
                    for side in ("base", "candidate"):
                        home = self.prepare(side, profile=profile, assistant_standalone=group == "history-standalone")
                        self.assertEqual({p.name for p in home.iterdir()},
                                         {"squashfs-root", "from-distribution", "overlay", "koreader.AppImage"})
                        subprocess.run(["sh", "-ec", """
                            test -L squashfs-root/link
                            test "$(cat squashfs-root/link)" = pristine
                            test "$(cat from-distribution/patches/test.lua)" = verified
                            echo changed > squashfs-root/link
                            echo changed > from-distribution/patches/test.lua
                            mkdir profile
                        """], cwd=home, check=True)
        self.assertEqual(len(self.counter.read_text().splitlines()), 2 * len(run_acceptance.PROFILES))

    def test_library_has_the_same_entries_before_and_after_caching(self):
        def contents(workspace):
            return {str(p.relative_to(workspace)): (p.stat().st_mode, sha256(p) if p.is_file() else None)
                    for p in workspace.rglob("*")}

        with patch.dict(os.environ, KINDLEHF_UI_CACHE=""):
            expected = contents(self.prepare())
        first = self.prepare()
        self.assertEqual(contents(first), expected)
        (first / "overlay/koreader/patches/test.lua").unlink()
        (first / "koreader.AppImage").unlink()
        self.assertEqual(contents(self.prepare()), expected)
        self.assertEqual(len(self.counter.read_text().splitlines()), 2)

    def test_live_copies_share_no_inodes(self):
        with ThreadPoolExecutor(max_workers=3) as pool:
            homes = list(pool.map(self.prepare, ["same"] * 3))
        self.assertEqual(self.counter.read_text(), "extract\n")
        for name in ("squashfs-root/runtime", "from-distribution/patches/test.lua"):
            self.assertEqual(len({(p / name).stat().st_ino for p in homes}), 3)

    def test_failed_groups_share_only_a_temporary_cache(self):
        catalog = self.root / "catalog.json"
        catalog.write_text(json.dumps({"mainBase": "a", "mainZipSha256": sha256(self.archive)}))
        args = SimpleNamespace(candidate="b", base_zip=self.archive, candidate_zip=self.archive,
                               appimage=self.image, output=self.root, profile="compact", group=["notes", "ui"])
        (self.root / "tools/ui_test.py").write_text("""
import os
from pathlib import Path
cache = Path(os.environ["KINDLEHF_UI_CACHE"])
assert cache.is_dir()
with Path(os.environ["COUNT_EXTRACTS"]).open("a") as out:
    print(cache, file=out)
raise SystemExit(int(os.environ["KINDLE_ACCEPT_SIDE"] == "candidate"))
""")
        with (patch.dict(os.environ, KINDLEHF_UI_CACHE=""), patch.object(ui_test, "git", return_value=b"b"),
              patch.object(run_acceptance, "CATALOG", catalog), patch.object(run_acceptance, "HERE", self.root / "tools"),
              redirect_stderr(StringIO()), redirect_stdout(StringIO()),
              self.assertRaisesRegex(ValueError, "failed acceptance groups: notes, ui")):
            run_acceptance.run(args)
        launches = self.counter.read_text().splitlines()
        self.assertEqual(len(launches), 4)
        self.assertEqual(len(set(launches)), 1)
        self.assertFalse(Path(launches[0]).exists())

    def test_changed_inputs_and_jobs_do_not_reuse_entries(self):
        self.prepare()
        self.package(extra=True)
        self.prepare()
        self.image.write_text(self.image.read_text() + "# rebuilt\n")
        self.pin = sha256(self.image)
        self.prepare()
        with patch.dict(os.environ, GITHUB_RUN_ATTEMPT="another-attempt"):
            self.prepare()
        self.assertEqual(len(self.counter.read_text().splitlines()), 4)

    def test_failed_checks_do_not_publish(self):
        self.package("wrong")
        with self.assertRaisesRegex(ValueError, "differs between"):
            self.prepare()
        self.package()
        with self.assertRaisesRegex(ValueError, "core versions differ"):
            self.prepare(version="v2")
        self.assertFalse(list(self.cache.glob("*/stage.tar")))
        self.prepare()

    def test_warm_cache_cannot_mask_bad_inputs(self):
        self.prepare()
        with self.assertRaisesRegex(ValueError, "core versions differ"):
            self.prepare(version="v2")
        self.image.write_bytes(b"corrupt")
        with self.assertRaisesRegex(ValueError, "AppImage failed"):
            self.prepare()
        self.archive.write_bytes(b"corrupt")
        with self.assertRaisesRegex(ValueError, "Distribution failed"):
            self.prepare()

    def test_corrupt_snapshot_rejected(self):
        self.prepare()
        snapshot, = self.cache.glob("*/stage.tar")
        self.assertEqual(snapshot.stat().st_mode & 0o222, 0)
        snapshot.chmod(0o600)
        snapshot.write_bytes(b"corrupt")
        with self.assertRaisesRegex(ValueError, "Invalid UI stage"):
            self.prepare()

    def test_excluded_modes_never_read_or_write_cache(self):
        self.cache.symlink_to(self.root, target_is_directory=True)
        for changes in (dict(worktree=True), dict(menu_design="stock", distribution_zip=None),
                        dict(upgrade_from="previous"), dict(distribution_zip=None)):
            self.prepare(**changes)
        with self.assertRaisesRegex(ValueError, "symlink"):
            self.prepare()


if __name__ == "__main__":
    unittest.main()
