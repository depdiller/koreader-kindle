#!/usr/bin/env python3
"""Verify the ZIP's launchers in a disposable Linux container with --network none."""

import argparse
import json
import os
from pathlib import Path
import shutil
import socket
import subprocess
import tempfile

from delivery.device.launcher import (
    LAUNCHER, LOCK, MENU, OTA, PENDING, STORAGE, expect_reader, install_archive,
    verify_framework_commands as verify_framework_commands, verify_menu, verify_trace,
)
from delivery.device.simulator import Fixture


OTA_PROBE = r"""
local denied = function() error("Unexpected upstream OTA operation") end
for _, name in ipairs{"ui/bidi", "ui/widget/confirmbox", "device",
        "ui/widget/multiconfirmbox", "version", "logger", "util", "ffi/util"} do
    package.loaded[name] = setmetatable({}, {__index = function() return denied end})
end
package.loaded.datastorage = {getDataDir = function() return "/mnt/us/koreader" end}
package.loaded["libs/libkoreader-lfs"] = {attributes = function() return "file" end}
package.loaded["ui/network/manager"] = {runWhenOnline = denied}
package.preload["socket.http"] = denied
package.preload.ltn12 = denied
os.execute = denied
package.loaded.gettext = setmetatable({
    pgettext = function(_, text) return text end,
}, {__call = function(_, text) return text end})
package.loaded["ui/widget/infomessage"] = {new = function(_, props) return props end}
local noticed = {}
package.loaded["ui/uimanager"] = {show = function(_, widget)
    noticed[#noticed + 1] = widget.text
end}
local ota = assert(loadfile(arg[1]))()
ota.fetchAndProcessUpdate = denied
ota.checkUpdate = denied
ota.zsync = denied
local menu = ota:getOTAMenuTable()
assert(menu.text == "Update" and menu.hold_callback == nil and menu.sub_item_table == nil)
menu.callback()
assert(#noticed == 1 and noticed[1]:find("Exit KOReader", 1, true)
    and noticed[1]:find("Update KOReader in KUAL", 1, true))
print(noticed[1])
"""


def check_lock(fixture, item, update, halted):
    fixture.reset()
    live = fixture.start(item, "paused", "book with spaces.epub")
    try:
        expect_reader(fixture, live)
        fixture.wait(fixture.start(item), 1, "KOReader is running or an update is in progress")
        fixture.wait(fixture.start(update), 1, "KOReader is running or an update is in progress")
        fixture.wait(fixture.spawn([STORAGE / LAUNCHER], ""), 1, "KOReader is running or an update is in progress")
    finally:
        fixture.resume.touch()
        fixture.wait(live, 0)
    trace = fixture.events()
    verify_trace(trace, halted)
    fixture.clean()
    return trace


def refuse_active_reader(fixture, item):
    fixture.reset()
    # An active reader predating this project may not hold the project lock.
    fixture.active.write_text(str(os.getpid()))
    try:
        fixture.wait(fixture.start(item), 1, "Exit KOReader before continuing")
        commands = [event[0] for event in fixture.events()]
        assert commands == ["pidof"] + ["eips"] * 6, commands
    finally:
        fixture.active.unlink()
    fixture.clean()
    return fixture.events()


def reader_failure(fixture, item, halted):
    fixture.reset()
    passcode = Path("/var/local/system/userpasswdenabled")
    passcode.touch()
    fixture.wait(fixture.start(item, "fail", "book with spaces.epub"), 17)
    assert passcode.exists()
    passcode.unlink()
    trace = fixture.events()
    verify_trace(trace, halted)
    fixture.clean()
    return trace


def refuse_pending_ota(fixture, item, update):
    fixture.reset()
    PENDING.write_bytes(b"unapplied official OTA fixture")
    fixture.wait(fixture.start(item), 1, "An official KOReader OTA archive is pending")
    fixture.wait(fixture.start(update), 1, "An official KOReader OTA archive is pending")
    assert PENDING.read_bytes() == b"unapplied official OTA fixture"
    assert not any(event[0] in {"start", "stop", "reader", "gnutar", "curl", "wget"} for event in fixture.events())
    fixture.clean()
    PENDING.unlink()
    return fixture.events()


def verify_launches(fixture, menu):
    stock, voyage, no_framework, update = menu
    cases = {}
    for label, item, halted in (("normal", stock, False), ("without-framework", no_framework, True)):
        cases[label] = check_lock(fixture, item, update, halted)
        cases[f"{label}-old-reader-refusal"] = refuse_active_reader(fixture, item)
        cases[f"{label}-reader-failure"] = reader_failure(fixture, item, halted)
        cases[f"{label}-pending-ota-refusal"] = refuse_pending_ota(fixture, item, update)

    fixture.reset()
    fixture.wait(fixture.start(voyage, "restart", "book with spaces.epub"), 0)
    trace = fixture.events()
    verify_trace(trace, False, expected_readers=2)
    fixture.clean()
    assert PENDING.read_bytes() == b"unapplied official OTA fixture"
    assert not PENDING.with_name("koreader.installed.tar").exists()
    cases["voyage-reader-restart"] = trace
    return cases


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--sha256-file", type=Path, help="verify the ZIP against the release's SHA256SUMS")
    parser.add_argument("--luajit", default="luajit", help="host LuaJIT binary, e.g. from the matching AppImage")
    args = parser.parse_args()
    required_empty = (STORAGE, LOCK, Path("/etc/upstart"), Path("/dev/fb0"), Path("/var/local/system"))
    if not Path("/.dockerenv").is_file() or {name for _, name in socket.if_nameindex()} != {"lo"}:
        parser.error("run this test in a disposable Linux Docker container with --network none")
    if any(path.exists() for path in required_empty):
        parser.error("the container must have no existing Kindle device paths")
    lua = shutil.which(args.luajit)
    if not lua:
        parser.error("provide a Linux LuaJIT executable with --luajit")
    digest = install_archive(args.archive, args.sha256_file)
    menu = verify_menu(json.loads((STORAGE / MENU).read_text()))
    with tempfile.TemporaryDirectory(prefix="kindle-launch-") as work:
        fixture = Fixture(Path(work))
        cases = verify_launches(fixture, menu)
        PENDING.unlink()
        fixture.reset()
        fixture.seed_previous_profile()
        fixture.wait(fixture.spawn([STORAGE / LAUNCHER, "--framework_stop", "book with spaces.epub"], ""), 0)
        trace = fixture.events()
        verify_trace(trace, True)
        fixture.clean()
        fixture.verify_previous_profile()
        cases["manual-start-existing-profile"] = trace
        probe = fixture.base / "ota.lua"
        probe.write_text(OTA_PROBE)
        result = subprocess.run(
            [lua, str(probe), str(STORAGE / OTA)], env=fixture.env(""),
            capture_output=True, text=True, timeout=10,
        )
        assert result.returncode == 0, result.stderr
    print(json.dumps({"zipSha256": digest, "otaMenuNotice": result.stdout.strip(), "cases": cases}, indent=2))


if __name__ == "__main__":
    main()
