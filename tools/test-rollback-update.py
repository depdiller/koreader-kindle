#!/usr/bin/env python3
"""Replay stock Wi-Fi Update, first launch, cancel, each rollback and Update again."""
from argparse import ArgumentParser
from io import BytesIO
import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from delivery.device.update_data import LAUNCHER, MANUAL_STATE, SCRIPT, expect, lines, write
from delivery.rollback.catalog_cases import bridge, index_row, select
from delivery.rollback.first_start import BUNDLE, PATCH, SHARED, FirstStart, previous_menu
from delivery.rollback.harness import Device
from delivery.rollback.package import FOLDER, RELEASES, ROOT, Release, compatible, digest

STOCK_41 = "903421c13ead99eb4297092e383985b1334d24e1"
SHA_41 = "8837492e8ac4732aa195197067030a0469aba02a53d1ef9b53e211ed7810512d"
CANDIDATE = "42"  # Simulated feed. The publisher assigns the real release number.


def extension(storage):
    root = storage / FOLDER
    return {path.relative_to(root).as_posix(): path.read_bytes()
            for path in root.rglob("*") if path.is_file()}


def start_reader(device):
    # Relocate the installed startup files into the hardware simulator so that
    # instrumenting /mnt/us never changes the signed-off distribution in place.
    names = (SCRIPT, PATCH, BUNDLE + "install.sh", BUNDLE + "kit.zip", BUNDLE + "kit.sha256")
    with TemporaryDirectory(dir=device.base) as tmp:
        start = FirstStart(Path(tmp), {n: (device.storage / n).read_bytes() for n in names})
        start.install()
        # Keep the actual Wi-Fi and stale USB records together. Only the paths
        # instrumented by the simulator have different hashes.
        record = device.state.read_bytes()
        for name in (LAUNCHER, PATCH, BUNDLE + "install.sh"):
            original = lines({name: (device.storage / name).read_bytes()}).encode()
            assert record.count(original) == 1
            record = record.replace(original, lines({name: start.payload[name]}).encode())
        start.state.write_bytes(record)
        manual = start.storage / MANUAL_STATE
        if device.usb.exists():
            shutil.copyfile(device.usb, manual)
        root = device.storage / FOLDER
        if root.exists():
            root.rename(start.root)
        outcome = start.run("", "start_koreader")
        expect(outcome, 0, "Reader started")
        assert "deferred" not in outcome[1], outcome
        assert not (start.base / "network").exists()
        assert start.state.read_bytes() == record
        assert manual.exists() == device.usb.exists()
        if manual.exists():
            assert manual.read_bytes() == device.usb.read_bytes()
        assert start.files.items() <= extension(start.storage).items()
        start.root.rename(root)


def exercise(root, paths):
    versions = {n: Release.load(n, p.read_bytes(), expected=SHA_41)
                for n, p in paths.items() if n != CANDIDATE}
    blob = paths[CANDIDATE].read_bytes()
    candidate = Release.load(CANDIDATE, blob, expected=digest(blob))
    feed = [index_row(n, version.state[:64].decode()) for n, version in
            (versions | {CANDIDATE: candidate}).items()]
    choices = sorted(versions, key=int, reverse=True)
    d = Device(root, None, versions["39"], usb=True)
    old = d.storage / FOLDER
    with ZipFile(BytesIO(candidate.archive.read(BUNDLE + "kit.zip"))) as kit:
        for name, checksum in SHARED.items():
            body = kit.read(FOLDER + "/" + name)
            assert digest(body) == checksum, name
            write(old / name, body)
    write(old / "menu.json", previous_menu("v3"))
    # Inactive v3 programs must survive and must never be invoked.
    for name in ("rollback.sh", "catalog.lua", "dialog.lua", "picker.lua"):
        write(old / "bin" / name, b"legacy " + name.encode())
    legacy = extension(d.storage)
    del legacy["menu.json"]
    (d.assets / "releases").write_text(json.dumps(feed))

    def offer(number):
        d.serve(reference=paths[number], package=f"koreader-kindlehf-v2025.10-{number}.zip")

    def update(source, stale_usb=None):
        d.driver = d.stock
        before = extension(d.storage)
        assert source.archive.read(SCRIPT) == versions["39"].archive.read(SCRIPT)
        offer(CANDIDATE)
        expect(d.run(), 0, f"2025.10-{CANDIDATE} installed.")
        d.verify(candidate, source, stale_usb=stale_usb)
        assert extension(d.storage) == before
        start_reader(d)
        d.verify(candidate, source, stale_usb=stale_usb)

    update(versions["39"], versions["39"])
    installed = extension(d.storage)
    assert legacy.items() <= installed.items()
    assert len(installed.keys() - legacy.keys()) == 5  # four v4 programs plus menu
    # Use a separate copy for host Lua/SQLite and the screen boundary.
    d.attach(shutil.copytree(old, root / "picker"))
    bridge(d)
    d.install_tools()
    picker = d.driver
    select(d, CANDIDATE, choices)
    d.verify(candidate, versions["39"], stale_usb=versions["39"])
    assert not (d.storage / ".kindlehf-rollback-backups").exists()
    for number in choices:
        d.driver = picker
        target = versions[number]
        if int(number) < 40:
            target = compatible(target, versions["40"])
        offer(str(max(40, int(number))))
        select(d, CANDIDATE, choices, number)
        d.verify(target, candidate)
        assert not d.usb.exists()
        assert extension(d.storage) == installed
        update(target)
        assert extension(d.storage) == installed
        print(f"Update -> {CANDIDATE} -> {number} -> Update: menu, manifest, user data OK", flush=True)


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("archives", type=Path, nargs=len(RELEASES))
    parser.add_argument("--stock-41", type=Path)
    args = parser.parse_args()
    with TemporaryDirectory(prefix="kindlehf-update-") as directory:
        base = Path(directory).resolve()
        if not args.stock_41:
            subprocess.run([sys.executable, "-B", ROOT / "tools/build.py", "--ref", STOCK_41,
                            "--distribution", "--package", "kindle.zip", "--output", base / "41"],
                           check=True, cwd=ROOT)
            args.stock_41 = base / "41/kindle.zip"
        exercise(base / "fixture", dict(zip(sorted(RELEASES), args.archives)) |
                 {"41": args.stock_41, CANDIDATE: args.candidate})
