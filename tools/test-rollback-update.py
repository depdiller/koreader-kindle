#!/usr/bin/env python3
"""Replay stock Wi-Fi Update, first launch, cancel, each rollback and Update again."""
from argparse import ArgumentParser
from dataclasses import replace
from io import BytesIO
import os
import json
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from delivery.device.update_data import LAUNCHER, MANUAL_STATE, MENU, SCRIPT, expect, lines, write
from delivery.rollback.catalog_cases import bridge, index_row, select
from delivery.rollback.first_start import BUNDLE, PATCH, SHARED, FirstStart, previous_menu
from delivery.rollback.harness import Device
from delivery.rollback.package import FOLDER, RELEASES, ROOT, Release, compatible, digest

ONLINE = {
    "41": ("903421c13ead99eb4297092e383985b1334d24e1",
           "8837492e8ac4732aa195197067030a0469aba02a53d1ef9b53e211ed7810512d"),
    "42": ("afde0bb2f09db30aa6afda289a287953ad5479bc",
           "281654d1f3d2e4fcdb0cbfb80995d5b07aed07ddbec017fdaf0735d2b61ce191"),
    "43": ("09f512d7fab47e07f5fc1a082f9856e857f03f00",
           "b334778dc53c67a303c1c858ff05e9d139220155a93f89b6fa54f344d5258ad6"),
    "44": ("4b513babbf8edde1a2f98ee28c81a7ab8dd4f459",
           "6b9d099fbbfb256a443dd64e73db7a8b31aabf81a950b44269f8387cf21c7709"),
}
CANDIDATE = "45"  # Simulated feed. The publisher assigns the real release number.


def retained_menu(target, current):
    # Independent oracle: the only difference from the expected reader profile
    # is the single managed entry point. The release identity must not change.
    old, new = (v.hashes[MENU].encode() + b"  " + MENU.encode() for v in (target, current))
    assert old != new and target.state.count(old) == 1
    return replace(target, state=target.state.replace(old, new), manifest=target.manifest.replace(old, new),
                   hashes=target.hashes | {MENU: current.hashes[MENU]})


def active_action(d):
    group, = json.loads((d.storage / MENU).read_bytes())["items"]
    update, rollback = group["items"][-2:]
    assert group["name"] == "KOReader" and update["name"] == "Update KOReader…"
    assert rollback["name"] == "Roll Back KOReader…" and rollback["priority"] == update["priority"] + 1
    assert rollback["if"] == '"/mnt/us/extensions/kindlehf-rollback/menu.json" "rollback-v5" -gg'
    assert b"rollback-v5" in (d.storage / FOLDER / "menu.json").read_bytes()
    assert (d.storage / MENU).parent.joinpath(rollback["action"]).resolve() == (
        d.storage / FOLDER / "bin/rollback-v5.sh")
    return rollback


def extension(storage):
    root = storage / FOLDER
    return {path.relative_to(root).as_posix(): path.read_bytes()
            for path in root.rglob("*") if path.is_file()}


def start_reader(device, *, legacy=False):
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
        # An older installer must leave the unfamiliar v5 menu intact.
        if not legacy:
            assert "deferred" not in outcome[1], outcome
        assert not (start.base / "network").exists()
        assert start.state.read_bytes() == record
        assert manual.exists() == device.usb.exists()
        if manual.exists():
            assert manual.read_bytes() == device.usb.read_bytes()
        if not legacy:
            assert start.files.items() <= extension(start.storage).items()
        start.root.rename(root)


def exercise(root, paths):
    versions = {n: Release.load(n, p.read_bytes(), expected=ONLINE[n][1] if n in ONLINE else None)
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

    # Reproduce an existing published v4 installation, including its real
    # installer. Its second Start must not revive the top-level shortcut.
    live = Device(root / "live", None, versions["44"])
    start_reader(live)
    assert extension(live.storage)["menu.json"] == previous_menu("v4")
    live.serve(reference=paths[CANDIDATE], package=f"koreader-kindlehf-v2025.10-{CANDIDATE}.zip")
    expect(live.run(), 0, f"2025.10-{CANDIDATE} installed.")
    start_reader(live)
    live.verify(candidate, versions["44"])
    active_action(live)
    print("Published 44 -> Update -> Start: v4 migrated to one nested action", flush=True)

    update(versions["39"], versions["39"])
    installed = extension(d.storage)
    assert legacy.items() <= installed.items()
    assert len(installed.keys() - legacy.keys()) == 5  # four programs plus menu
    # Use a separate copy for host Lua/SQLite and the screen boundary.
    d.attach(shutil.copytree(old, root / "picker/kindlehf-rollback"))
    d.entry = active_action(d)
    d.root = root / "picker/koreader"
    d.root.mkdir()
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
        target = retained_menu(target, candidate)
        offer(str(max(40, int(number))))
        select(d, CANDIDATE, choices, number)
        d.verify(target, candidate)
        if PATCH in target.hashes:
            start_reader(d, legacy=True)
        assert not d.usb.exists()
        assert active_action(d) == d.entry
        select(d, number, [n for n in choices if int(n) < int(number)])
        d.verify(target, candidate)
        assert extension(d.storage) == installed
        update(target)
        assert extension(d.storage) == installed
        print(f"Update -> {CANDIDATE} -> {number} -> Update: menu, manifest, user data OK", flush=True)


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("archives", type=Path, nargs=len(RELEASES))
    for number in ONLINE:
        parser.add_argument("--stock-" + number, type=Path)
    args = parser.parse_args()
    with TemporaryDirectory(prefix="kindlehf-update-") as directory:
        base = Path(directory).resolve()
        paths = dict(zip(sorted(RELEASES), args.archives))
        env = dict(os.environ)
        env.setdefault("KINDLEHF_ROLLBACK_CACHE", str(base / "cache"))
        for number, (ref, _) in ONLINE.items():
            path = getattr(args, "stock_" + number)
            if path is None:
                subprocess.run([sys.executable, "-B", ROOT / "tools/build.py", "--ref", ref,
                                "--distribution", "--package", "kindle.zip", "--output", base / number],
                               check=True, cwd=ROOT, env=env)
                path = base / number / "kindle.zip"
            paths[number] = path
        exercise(base / "fixture", paths | {CANDIDATE: args.candidate})
