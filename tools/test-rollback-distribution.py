#!/usr/bin/env python3
"""Verify the rollback payload against an independently built USB kit."""
from argparse import ArgumentParser
from io import BytesIO
import os
from pathlib import Path
import shutil
import stat
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from zipfile import ZipFile

from delivery.archive.distribution import package_distribution, stage_distribution
from delivery.rollback.bundled import release_paths
from delivery.rollback.package import (
    DB, FOLDER, KUAL, MANIFEST, RELEASES, SOURCE, Release, assemble, digest, pack,
)


PREFIX = "koreader/kindlehf-rollback/"


def verify(distribution, kit, installer):
    files = {PREFIX + "kit.zip": kit, PREFIX + "kit.sha256": (digest(kit) + "\n").encode("ascii"),
             PREFIX + "install.sh": installer}
    with ZipFile(distribution) as archive:
        names = archive.namelist()
        if sorted(p for p in names if p.startswith(PREFIX)) != sorted(files):
            raise AssertionError("Unexpected rollback payload inventory")
        if any(p.startswith(FOLDER + "/") for p in names):
            raise AssertionError("The distribution must not publish the KUAL extension")
        for path, data in files.items():
            if archive.read(path) != data:
                raise AssertionError(f"Different content in {path}")
            if archive.getinfo(path).external_attr >> 16 != (stat.S_IFREG | 0o644):
                raise AssertionError(f"Unexpected mode in {path}")
        lines = archive.read(MANIFEST).decode("ascii").splitlines()
        expected = [f"{digest(data)}  {path}" for path, data in sorted(files.items())]
        if [line for line in lines if line.split("  ")[-1].startswith(PREFIX)] != expected:
            raise AssertionError("Rollback files missing or changed in the update manifest")


def example(number):
    files = {DB: number.encode(), "koreader/reader.lua": number.encode()}
    files[MANIFEST] = "".join(f"{digest(data)}  {path}\n" for path, data in sorted(files.items())).encode()
    return pack(files)


class Distribution(unittest.TestCase):
    def setUp(self):
        scratch = TemporaryDirectory(prefix="kindlehf-rollback-test-")
        self.addCleanup(scratch.cleanup)
        self.root = Path(scratch.name)
        self.cache = self.root / "cache"
        self.cache.mkdir()
        self.source = self.root / "addons/rollback"
        self.kual = self.root / "addons/kual"
        shutil.copytree(SOURCE, self.source)
        shutil.copytree(KUAL, self.kual)
        self.installer = self.source / "install.sh"
        self.installer.write_bytes(b"#!/bin/sh\n# selected revision\n")
        self.installer.chmod(0o755)
        readme = self.root / "runtime/distribution/README-KINDLE.md"
        readme.parent.mkdir(parents=True)
        readme.touch()
        blobs = {n: example(n) for n in RELEASES}
        for change in (patch.dict(RELEASES, {n: digest(data) for n, data in blobs.items()}),
                       patch.dict(os.environ, KINDLEHF_ROLLBACK_CACHE=str(self.cache),
                                  KINDLEHF_VOCAB_V2_PEER_ZIP="")):
            change.start()
            self.addCleanup(change.stop)
        for n, data in blobs.items():
            (self.cache / f"{RELEASES[n]}.zip").write_bytes(data)
        self.releases = {n: Release.load(n, data) for n, data in blobs.items()}

    def build(self, label):
        stage = self.root / ("stage-" + label)
        (stage / "koreader").mkdir(parents=True)
        (stage / "koreader/koreader.sh").write_bytes(b"unchanged")
        (stage / "extensions/koreader/bin").mkdir(parents=True)
        with patch("delivery.rollback.bundled.subprocess.run", side_effect=AssertionError("Unnecessary rebuild")):
            stage_distribution(self.root, stage, [], lambda *args: None)
        release = self.root / label
        package_distribution(stage, release, "kindle.zip")
        return release / "kindle.zip"

    def test_selected_sources_and_legacy_distribution(self):
        (self.source / "main.sh").write_text("# rollback from selected revision")
        (self.kual / "status.sh").write_text("# KUAL from selected revision")
        expected = assemble(self.releases["39"], self.releases["40"],
                            [self.releases[n] for n in ("36", "37", "38")],
                            source=self.source, kual=self.kual)
        with ZipFile(BytesIO(expected)) as kit:
            script = kit.read(FOLDER + "/bin/rollback-v4.sh")
            self.assertIn(b"# rollback from selected revision", script)
            self.assertIn(b"# KUAL from selected revision", script)
        current = self.build("current")
        verify(current, expected, self.installer.read_bytes())
        self.installer.unlink()
        with patch("delivery.archive.distribution.stage_rollback", side_effect=AssertionError("Historical ref")):
            legacy = self.build("legacy")
        with ZipFile(current) as new, ZipFile(legacy) as old:
            self.assertFalse(any(path.startswith(PREFIX) for path in old.namelist()))
            self.assertEqual(set(new.namelist()) - set(old.namelist()),
                             {PREFIX + path for path in ("install.sh", "kit.sha256", "kit.zip")})
            for path in old.namelist():
                if path != MANIFEST:
                    self.assertEqual(old.read(path), new.read(path), path)

    def test_reuse_verified_input_and_reject_corrupt_cache(self):
        path = self.cache / f"{RELEASES['40']}.zip"
        supplied = path.rename(self.root / "external.zip")
        with patch("delivery.rollback.bundled.subprocess.run", side_effect=AssertionError("Unnecessary rebuild")):
            self.assertEqual(release_paths(self.root, [supplied])["40"], supplied.resolve())
            path.write_bytes(b"truncated")
            with self.assertRaisesRegex(ValueError, "Damaged cached KindleHF 40"):
                self.build("corrupt")

    def test_bad_build_never_reaches_cache(self):
        def incorrect_build(command, **kwargs):
            output = command[-1]
            output.mkdir()
            (output / "kindle.zip").write_bytes(b"wrong release")

        (self.cache / f"{RELEASES['36']}.zip").unlink()
        before = set(self.cache.iterdir())
        with patch("delivery.rollback.bundled.subprocess.run", side_effect=incorrect_build):
            with self.assertRaisesRegex(ValueError, "official KindleHF 36"):
                release_paths(self.root)
        self.assertEqual(set(self.cache.iterdir()), before)


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("distribution", type=Path, nargs="?")
    parser.add_argument("kit", type=Path, nargs="?")
    args = parser.parse_args()
    if bool(args.distribution) != bool(args.kit):
        parser.error("Pass both the full ZIP and the verified USB kit")
    if args.distribution:
        kit = args.kit.read_bytes()
        verify(args.distribution, kit, (SOURCE / "install.sh").read_bytes())
        print(f"Distribution matches the USB kit {digest(kit)}")
    unittest.main(argv=[parser.prog])
