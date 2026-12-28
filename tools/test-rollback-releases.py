#!/usr/bin/env python3
"""Verify all cached release profiles on the same simulated Kindle."""
from pathlib import Path
import os
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory, mkdtemp
from delivery.device.update_data import expect, MANUAL_STATE, STATE
from delivery.rollback.harness import Device
from delivery.rollback.catalog_cases import history_cycle, verify_feed
from delivery.rollback.package import Release, assemble, compatible, digest, ROOT


def interrupt_without_extension(device, old, new):
    # Cut power after a real replacement, then interrupt the first stock repair.
    changed = next(path for path in sorted(old.hashes.keys() & new.hashes.keys())
                   if old.hashes[path] != new.hashes[path])
    wrapper = device.tools / "mv"
    wrapper.write_text(wrapper.read_text().replace("payload/koreader/first.lua", "payload/" + changed))
    device.click("choose 39", "Confirm 39")
    device.cut_power("apply", "confirm 39")
    assert device.pending.exists()
    assert digest((device.storage / changed).read_bytes()) == old.hashes[changed]
    shutil.rmtree(device.root)
    device.driver = device.stock
    # Keep the real Start worker and recovery. Stop only the final handoff to
    # the Kindle UI, which cannot run on the host.
    launch = 'KOREADER_PROJECT_LOCKED=1 "$storage/koreader/koreader.sh" "$@"'
    stock = device.stock.read_text()
    assert stock.count(launch) == 1
    device.stock.write_text(stock.replace(launch, 'echo "Ready for reader"'))
    device.cut_power("restore", "start_koreader")
    assert device.pending.exists()
    outcome = device.run("", "start_koreader")
    expect(outcome, 0, "Recovering")
    expect(outcome, 0, "Ready for reader")
    assert not device.pending.exists()
    device.verify(new, old)
    print("Stock Start recovered the interrupted release without the rollback extension")


def sync(device, phase):
    scratch = Path(mkdtemp(prefix=phase, dir=device.base))
    subprocess.run(["luajit", ROOT / "tools/test-rollback-sync.lua", device.storage / "koreader",
                    scratch, device.db, device.base / "remote.sqlite3", phase], check=True)
    for path in (device.db, device.cache):
        device.personal[path.relative_to(device.storage)] = path.read_bytes()


def sync_suites(device, stock, label="39"):
    peer = device.base / ("stock-" + label)
    stock.archive.extractall(peer)
    for name, flags in (("normal", []), ("faults", ["--transport-faults", "candidate-switch"])):
        scratch = device.base / (name + label)
        scratch.mkdir()
        subprocess.run(["luajit", ROOT / "tools/test-vocab-sync.lua", device.storage / "koreader",
                        scratch, *flags], check=True, env=dict(os.environ, KINDLEHF_VOCAB_V2_PEER=str(peer / "koreader")))
    print(f"WebDAV, Dropbox, stale clients, conflict and failure cases passed on {label} + Sync")


def roundtrip(root, stock, new, kit):
    old = compatible(stock, new)
    assert old.state != stock.state and old.state != new.state
    device = Device(root, kit, new, usb=True)
    device.click("status", "Verified KOReader 2025.10-40")
    sync(device, "seed")
    snapshots = {}
    for start, target in ((new, old), (old, new)):
        snapshots[start.number] = dict(device.personal)
        number = target.number
        print(f"Checking {start.number} -> {number}", flush=True)
        device.click("choose " + number, "Confirm " + number)
        device.verify(start, target)
        device.click("confirm " + number, "Installed v2025.10-" + number)
        device.verify(target, start)
        assert device.state.read_bytes() == target.state and not device.usb.exists()
        label = "39 + Sync" if target == old else "40"
        device.click("status", f"Verified KOReader 2025.10-{label}")
        if target == old:
            sync_suites(device, stock)
        sync(device, "rollback" if target == old else "return")
        device.verify(target, start)
    copies = list((device.storage / ".kindlehf-rollback-backups").iterdir())
    assert len(copies) == 2
    for copy in copies:
        from_usb = copy.name.startswith("from-40-")
        record = MANUAL_STATE if from_usb else STATE
        assert (copy / record).read_bytes() == (new if from_usb else old).state
        assert not (copy / (STATE if from_usb else MANUAL_STATE)).exists()
        for path, data in snapshots["40" if from_usb else "39"].items():
            directories = ("koreader/settings", "koreader/docsettings", "koreader/hashdocsettings", "koreader/history")
            if str(path).startswith(directories) or ".sdr/" in str(path):
                assert (copy / path).read_bytes() == data
    interrupt_without_extension(device, old, new)
    print("USB rollback 40 -> 39 + Sync -> 40, all files, installation records and user data verified", digest(kit))


if __name__ == "__main__":
    older, newer = [Release.load(n, Path(p).read_bytes()) for n, p in zip(("39", "40"), sys.argv[1:3])]
    verify_feed()
    history = [Release.load(str(36+i), Path(p).read_bytes()) for i, p in enumerate(sys.argv[4:])]
    candidate = assemble(older, newer, history)
    if len(sys.argv) >= 4:
        assert Path(sys.argv[3]).read_bytes() == candidate
    with TemporaryDirectory(prefix="kindlehf-pair-") as tmp:
        if history:
            history_cycle(Path(tmp) / "catalog", older, newer, history, candidate, sync, sync_suites)
        roundtrip(Path(tmp) / "pair", older, newer, candidate)
