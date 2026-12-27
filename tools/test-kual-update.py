#!/usr/bin/env python3
"""Exercise the KUAL entry points against real ZIPs and injected process failures."""

from functools import partial
from hashlib import sha256
import json
from pathlib import Path
import stat
import sys
import tempfile
from zipfile import ZipFile

from delivery.device import recovery, upgrade
from delivery.device.update_fixture import Fixture
from delivery.device.update_data import MENU, SCRIPT, LAUNCHER, MANIFEST, FIRST, SECOND, ADDED, RETIRED, LAUNCH_STUB, write, expect


def check_launches(work, fixture, payload, start, start_voyage, start_without_framework):
    success = fixture(work / "success")
    success.serve()
    expect(success.run(), 0, "installed. Start KOReader")
    assert not (success.storage / RETIRED).exists()
    assert not (success.storage / "koreader/update_once.marker").exists()
    for item, expected_args in (
        (start, ["--kual"]),
        (start_voyage, ["--kual"]),
        (start_without_framework, ["--kual", "--framework_stop"]),
    ):
        action, *args = item["params"].split()
        assert action == "start_koreader"
        expect(success.run("", action, *args), 0, "")
        assert (success.base / "args").read_text().splitlines() == expected_args
    expect(success.run("", "start_koreader", "--kual", "--asap"), 0, "")
    assert (success.base / "args").read_text() == "--kual\n--asap\n"
    write(success.storage / FIRST, b"manually changed after update")
    expect(success.run(), 1, f"Local file differs from the release: {FIRST}")
    assert (success.storage / FIRST).read_bytes() == b"manually changed after update"
    (success.storage / FIRST).unlink()
    expect(success.run(), 0, "installed. Start KOReader")
    assert (success.storage / FIRST).read_bytes() == payload[FIRST]
    success.clean()


def verify(work, distribution):
    with ZipFile(distribution) as bundle:
        payload = {
            FIRST: b"new first", SECOND: b"new second", ADDED: b"new third",
            LAUNCHER: LAUNCH_STUB, SCRIPT: bundle.read(SCRIPT), MENU: bundle.read(MENU),
        }
        fixture = partial(Fixture, payload=payload)
        full = fixture(work / "distribution", established=False)
        # Existing KOReader supplies the trust bundle on-device.
        write(full.storage / "koreader/data/ca-bundle.crt", bundle.read("koreader/data/ca-bundle.crt"))
        assert all(stat.S_ISREG(entry.external_attr >> 16) for entry in bundle.infolist())
        manifest = bundle.read(MANIFEST).decode()
        menu = json.loads(bundle.read(MENU))["items"][0]["items"]
        assert len(menu) == 4, "KUAL must offer both launch modes and the updater"
        start, start_voyage, start_without_framework, update = menu
        assert start["name"] == start_voyage["name"] == "Start KOReader"
        assert start_without_framework["name"] == "Start without Kindle framework"
        assert "if" not in start_without_framework
        assert start["priority"] == start_voyage["priority"]
        assert start["priority"] < start_without_framework["priority"] < update["priority"]
        assert update["params"] == "update_koreader"
        assert start_without_framework.get("exitmenu", True) is True
        assert start["if"] == '"KindleVoyage" -m!'
        assert start_voyage["if"] == '"KindleVoyage" -m' and start_voyage["exitmenu"] is False
        assert all(item["action"] == "./bin/koreader-ext.sh" for item in menu)
        assert update["name"] == "Update KOReader…" and update["exitmenu"] is False
        assert b"ko_update_check" not in bundle.read(LAUNCHER)
    full.serve(reference=distribution)
    expect(full.run(), 0, "installed. Start KOReader")
    for line in manifest.splitlines():
        digest, name = line.split()
        assert sha256((full.storage / name).read_bytes()).hexdigest() == digest, name
    expect(full.run(), 0, "already installed")
    full.clean()

    check_launches(work, fixture, payload, start, start_voyage, start_without_framework)
    upgrade.failures(work, fixture, payload)
    upgrade.keep_newer(work, fixture)
    upgrade.usb_adoption(work, fixture)
    upgrade.usb_rollback(work, fixture)
    upgrade.legacy_manifest(work, fixture, payload)
    recovery.obsolete(work, fixture)
    recovery.interruptions(work, fixture, payload)
    recovery.ota_and_lock(work, fixture)

    print("KUAL release, start lock, preserved files, and interrupted recovery verified")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="kual-update-") as directory:
        verify(Path(directory), Path(sys.argv[1]).resolve())
