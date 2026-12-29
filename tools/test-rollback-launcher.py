#!/usr/bin/env python3
"""Exercise the actual KUAL wrapper in a disposable, offline Linux container."""
import json
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
from zipfile import ZipFile

from delivery.device.launcher import install_archive, STORAGE, executable, SERVICES
from delivery.device.simulator import Fixture
from delivery.rollback.package import FOLDER, Release


# Run catalog.lua with the real release data. At the display boundary record
# the isolation and arguments instead of opening the SDL-tested window.
DISPATCH = r'''#!/bin/sh
set -eu
case "$1" in
    */catalog-v4.lua) exec /usr/bin/luajit "$@" ;;
    */picker-v4.lua)
        [ "$KOREADER_PROJECT_LOCKED" = 1 ]
        [ "$KO_HOME" = /mnt/us/.koreader-project-staging-v1/home ]
        [ "$3" = /mnt/us/.koreader-project-staging-v1/choice ]
        [ "$(cat "$2")" = "$(printf '39\n38\n37\n36\n')" ]
        printf 'isolated-picker\t%s\t%s\n' "$$" "$PPID" >> "$TEST_TRACE"
        if [ "$TEST_READER" = fail ]; then exit 1; fi ;;
    *) exit 12 ;;
esac
'''


def exercise(fixture, extension, entry, case):
    fixture.reset()
    process = subprocess.Popen([entry["action"], entry["params"]], cwd=extension, env=fixture.env(case),
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, start_new_session=True)
    fixture.wait(process, int(case == "fail"))
    events = [[name, *args] for name, _, _, *args in fixture.events()]
    assert events.count(["isolated-picker"]) == 1, events
    assert not any(e[0] in ("iptables", "reader", "wget", "gnutar") for e in events)
    for job in SERVICES:
        assert events.count(["stop", job]) == 1 and events.count(["start", job]) == 1, job
    for service in ("volumd", "awesome"):
        assert ["killall", "-STOP", service] in events and ["killall", "-CONT", service] in events
    fixture.clean()
    fixture.verify_previous_profile()
    for name in (".kindlehf-rollback-backups", ".koreader-project-staging-v1", ".koreader-project-pending-v1"):
        assert not (STORAGE / name).exists(), name


def main(archive, kit):
    # Docker Desktop may expose inactive tunnel interfaces under --network none.
    active = {name for _, name in socket.if_nameindex()
              if int((Path("/sys/class/net") / name / "flags").read_text(), 16) & 1}
    if not Path("/.dockerenv").is_file() or active != {"lo"}:
        raise SystemExit("use a disposable Docker container with --network none")
    if any(Path(p).exists() for p in (STORAGE, "/etc/upstart", "/var/local/system", "/dev/fb0")):
        raise SystemExit("expected empty device paths")
    stock = Release.load("39", archive.read_bytes())
    install_archive(archive, None)
    record = STORAGE / "KOReader-INSTALL.state"
    record.write_bytes(stock.state)
    module = "koreader/common/dkjson.lua"
    (STORAGE / module).parent.mkdir(exist_ok=True)
    (STORAGE / module).write_bytes(stock.archive.read(module))
    with ZipFile(kit) as extension_zip:
        extension_zip.extractall(STORAGE)
    extension = STORAGE / FOLDER
    submenu, = json.loads((extension / "menu.json").read_text())["items"]
    entry, = submenu["items"]
    (extension / entry["action"]).chmod(0o755)
    with tempfile.TemporaryDirectory() as work:
        fixture = Fixture(Path(work))
        fixture.seed_previous_profile()
        executable(STORAGE / "koreader/luajit", DISPATCH)
        passcode = Path("/var/local/system/userpasswdenabled")
        passcode.write_text("unchanged")
        log = STORAGE / "koreader/crash.log"
        log.write_bytes(b"X" * 800000)
        for case in ("cancel", "fail"):
            exercise(fixture, extension, entry, case)
            assert passcode.read_text() == "unchanged" and log.read_bytes() == b"X" * 800000
            assert record.read_bytes() == stock.state
            print(f"Rollback launcher {case}: isolated home, service restoration and cleanup verified")


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))
