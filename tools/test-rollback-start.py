#!/usr/bin/env python3
"""Exercise two KUAL Starts from the candidate ZIP in an offline Docker container."""
import argparse
import json
import os
from pathlib import Path
import socket
from tempfile import TemporaryDirectory
from zipfile import ZipFile

from delivery.device.launcher import LOCK, MENU, READER, STORAGE, executable, install_archive, verify_menu, verify_trace
from delivery.device.simulator import Fixture
from delivery.device.update_data import MANIFEST, STATE, lines, write
from delivery.rollback.first_start import BUNDLE, PATCH
from delivery.rollback.package import FOLDER, RELEASES


# The packaged launcher still executes ./reader.lua. Use native LuaJIT and
# the ZIP's early patch loader, with just the rollback patch in the fixture.
STARTUP = r"""#!/bin/sh
set -eu
[ "$KOREADER_PROJECT_LOCKED" = 1 ]
[ "$(pwd -P)" = /mnt/us/koreader ]
lock=/tmp/koreader-project.lock
[ /proc/$$/fd/9 -ef "$lock" ]
# A separate open must conflict, but the inherited descriptor must succeed.
if flock -n -E 42 "$lock" true; then exit 1; else [ "$?" = 42 ]; fi
flock -n 9
printf 'reader\t%s\t%s\t%s\t%s\n' "$$" "$PPID" "$STOP_FRAMEWORK" "$@" >> "$TEST_TRACE"
exec /usr/bin/luajit - <<'LUA'
package.path = "./frontend/?.lua;" .. package.path
local home = assert(os.getenv("PWD"))
local function dataDir() return os.getenv("KO_HOME") or home end
package.loaded.datastorage = { getDataDir = dataDir, getFullDataDir = dataDir }
package.loaded.logger = { info = print, warn = function(...) error(table.concat({...}, " ")) end }
package.loaded["libs/libkoreader-lfs"] = {
    currentdir = function() return home end,
    attributes = function(path)
        if path == "/proc/usid" then return {} end
        if path == home .. "/patches" then return "directory" end
        local file = io.open(path)
        if file then file:close(); return "file" end
    end,
    dir = function(path)
        assert(path == home .. "/patches")
        local files = assert(io.popen("ls -1 patches"))
        return function()
            local name = files:read("*l")
            if not name then files:close() end
            return name
        end
    end,
}
local userpatch = require("userpatch")
userpatch.applyPatches(userpatch.early)
assert(userpatch.execution_status["1-rollback-menu.lua"])
LUA
"""

TRACE_HASH = r"""#!/bin/sh
printf 'hash\t%s\t%s\t%s\n' "$$" "$PPID" "$1" >> "$TEST_TRACE"
exec /usr/bin/sha256sum "$@"
"""


def install_candidate(archive):
    checksum = install_archive(archive, None)
    paths = (PATCH, BUNDLE + "kit.zip", BUNDLE + "kit.sha256", BUNDLE + "install.sh",
             "koreader/frontend/userpatch.lua", "koreader/frontend/sort.lua", "koreader/ffi/lru.lua")
    with ZipFile(archive) as release:
        assert not any(name.startswith(FOLDER + "/") for name in release.namelist())
        payload = {name: release.read(name) for name in paths}
        manifest = release.read(MANIFEST)
        assert all(line in manifest.splitlines() for line in lines(payload).encode().splitlines())
        for name, body in payload.items():
            write(STORAGE / name, body)
    # A test release name supplies the v1 header normally written by Update.
    record = f"{checksum}  koreader-kindlehf-v2025.10-41.zip\n".encode() + manifest
    (STORAGE / STATE).write_bytes(record)
    assert not (STORAGE / FOLDER).exists()
    return checksum, record


def installed_menu():
    root = STORAGE / FOLDER
    required = {"menu.json", "config.xml", "bin/schema.lua", "bin/rollback-v5.sh",
                "bin/catalog-v4.lua", "bin/dialog-v4.lua", "bin/picker-v4.lua",
                *(f"bin/v3-{number}.zip" for number in RELEASES)}
    fallback, = json.loads((root / "menu.json").read_text())["items"]
    assert fallback["name"] == "KOReader" and fallback["if"] == f'"{STORAGE / MENU}" "rollback-v5" -gg!'
    action, = fallback["items"]
    assert action["action"] == "./bin/rollback-v5.sh" and action["params"] == "open", action
    assert action["exitmenu"] is True and os.access(root / action["action"], os.X_OK), action
    native, = json.loads((STORAGE / MENU).read_text())["items"]
    update, rollback = native["items"][-2:]
    assert update["params"] == "update_koreader" and update["priority"] < rollback["priority"]
    assert rollback["if"] == f'"{root / "menu.json"}" "rollback-v5" -gg'
    assert rollback == {**action, "action": "../kindlehf-rollback/bin/rollback-v5.sh", "if": rollback["if"]}
    assert (STORAGE / MENU).parent.joinpath(rollback["action"]).samefile(root / action["action"])
    actual = {p.relative_to(root).as_posix() for p in root.rglob("*") if p.is_file()}
    assert actual == required, actual ^ required
    snapshot = {}
    with ZipFile(STORAGE / BUNDLE / "kit.zip") as kit:
        for name in required:
            path = root / name
            assert not path.is_symlink() and path.read_bytes() == kit.read(FOLDER + "/" + name), name
            stat = path.stat()
            snapshot[name] = (stat.st_ino, stat.st_mtime_ns, stat.st_mode)
    return snapshot


def start(fixture, item, record):
    fixture.reset()
    try:
        fixture.wait(fixture.start(item, "", "book with spaces.epub"), 0)
    except AssertionError:
        log = READER.with_name("crash.log")
        if log.exists():
            print(log.read_text())
        raise
    events = fixture.events()
    verify_trace(events, halted=False)
    hashes = [row[3] for row in events if row[0] == "hash"]
    assert "kindlehf-rollback/install.sh" in hashes, hashes
    assert str(STORAGE / FOLDER / "menu.json") in hashes, hashes
    fixture.clean()
    fixture.verify_previous_profile()
    assert (STORAGE / STATE).read_bytes() == record
    assert not list(STORAGE.glob(".kindlehf-rollback-*.part"))
    assert not list(Path("/tmp").glob("kindlehf-rollback.*"))
    return installed_menu(), hashes


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    args = parser.parse_args()
    if not Path("/.dockerenv").is_file() or any(
        name != "lo" and int((Path("/sys/class/net") / name / "flags").read_text(), 16) & 1
        for _, name in socket.if_nameindex()
    ):
        parser.error("use a disposable Docker container with --network none")
    if any(Path(p).exists() for p in (STORAGE, LOCK, "/etc/upstart", "/var/local/system", "/dev/fb0")):
        parser.error("expected empty device paths")
    checksum, record = install_candidate(args.archive)
    item, *_ = verify_menu(json.loads((STORAGE / MENU).read_text()))
    with TemporaryDirectory() as work:
        fixture = Fixture(Path(work))
        fixture.seed_previous_profile()
        executable(READER, STARTUP)
        executable(fixture.bin / "sha256sum", TRACE_HASH)
        first, hashes = start(fixture, item, record)
        assert "kindlehf-rollback/kit.zip" in hashes, hashes
        second, hashes = start(fixture, item, record)
        assert "kindlehf-rollback/kit.zip" not in hashes, hashes
        assert first == second, "Repeat Start rewrote installed files"
        print(f"ZIP {checksum}: KUAL Start inherited fd 9, installed {len(first)} v5 files and reused them")


if __name__ == "__main__":
    main()
