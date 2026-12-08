#!/usr/bin/env python3
"""Verify the ZIP's launchers in a disposable Linux container with --network none."""

import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import shlex
import shutil
import signal
import socket
import subprocess
import tempfile
import time
from zipfile import ZipFile


STORAGE = Path("/mnt/us")
LOCK = Path("/tmp/koreader-project.lock")
READER = STORAGE / "koreader/reader.lua"
PENDING = STORAGE / "koreader/ota/koreader.updated.tar"
LAUNCHER = "koreader/koreader.sh"
OTA = "koreader/frontend/ui/otamanager.lua"
MENU = "extensions/koreader/menu.json"
HELPER = "extensions/koreader/bin/koreader-ext.sh"
ARCHIVE_FILES = (
    LAUNCHER, OTA, MENU, HELPER, "koreader/libkohelper.sh",
    "extensions/koreader/bin/libkohelper.sh", "koreader/data/ca-bundle.crt",
)
SERVICES = "stored webreader kfxreader kfxview todo tmd rcm archive scanner otav3 otaupd".split()
FIREWALL_ARGS = ["INPUT", "-i", "wlan0", "-p", "udp", "--dport", "8134", "-j", "ACCEPT"]
USER_FILES = ("documents/Book.epub", "documents/Book.sdr/metadata.epub.lua", "koreader/settings.reader.lua")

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

BOUNDARY = r"""#!/bin/sh
name=${0##*/}
printf '%s\t%s\t%s' "$name" "$$" "$PPID" >> "$TEST_TRACE"
for arg do
    printf '\t%s' "$(printf '%s' "$arg" | tr '\n\t' '  ')" >> "$TEST_TRACE"
done
printf '\n' >> "$TEST_TRACE"
case "$name:$*" in
    'stop:lab126_gui') kill -TERM "$PPID" ;;
    'pidof:'*)
        if [ -f "$TEST_ACTIVE" ] && kill -0 "$(cat "$TEST_ACTIVE")" 2>/dev/null; then
            cat "$TEST_ACTIVE"
            exit 0
        fi
        exit 1 ;;
    'nice:') printf '0\n' ;;
    curl:*|wget:*|gnutar:*) exit 92 ;;
esac
"""

READER_STUB = r"""#!/bin/sh
printf 'reader\t%s\t%s\t%s' "$$" "$PPID" "$STOP_FRAMEWORK" >> "$TEST_TRACE"
for arg do printf '\t%s' "$arg" >> "$TEST_TRACE"; done
printf '\n' >> "$TEST_TRACE"
if [ "$TEST_READER" = restart ] && [ ! -e "$TEST_RESUMED" ]; then
    printf '%s' 'unapplied official OTA fixture' > ota/koreader.updated.tar
    touch "$TEST_RESUMED"
    exit 85
fi
if [ "$TEST_READER" = paused ]; then
    echo "$$" > "$TEST_ACTIVE"
    while [ ! -e "$TEST_RESUMED" ]; do sleep 0.02; done
    rm "$TEST_ACTIVE"
fi
[ "$TEST_READER" != fail ] || exit 17
"""


def executable(path, contents):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(contents)
    path.chmod(0o755)


def install_archive(archive, checksum_file):
    with archive.open("rb") as source:
        digest = hashlib.file_digest(source, "sha256").hexdigest()
    if checksum_file:
        listed = {
            name.removeprefix("*"): value
            for value, name in (line.split() for line in checksum_file.read_text().splitlines())
        }
        assert listed.get(archive.name) == digest, f"ZIP checksum mismatch for {archive}"
    with ZipFile(archive) as bundle:
        hashes = {
            name: value
            for value, name in (
                line.split() for line in bundle.read("KOReader-UPDATE.sha256").decode().splitlines()
            )
        }
        for name in ARCHIVE_FILES:
            data = bundle.read(name)
            assert hashes[name] == hashlib.sha256(data).hexdigest(), name
            path = STORAGE / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(data)
            path.chmod(bundle.getinfo(name).external_attr >> 16 & 0o777)
    return digest


def verify_menu(document):
    menu = document["items"][0]
    assert menu["name"] == "KOReader"
    stock, voyage, no_framework, update = menu["items"]
    assert stock["name"] == voyage["name"] == "Start KOReader"
    assert stock["if"] == '"KindleVoyage" -m!' and voyage["if"] == '"KindleVoyage" -m'
    assert stock["params"] == voyage["params"] == "start_koreader --kual"
    assert stock.get("exitmenu", True) is True and voyage["exitmenu"] is False
    assert no_framework["name"] == "Start without Kindle framework"
    assert no_framework["params"] == "start_koreader --kual --framework_stop"
    assert update["name"] == "Update KOReader…" and update["params"] == "update_koreader"
    assert {item["action"] for item in menu["items"]} == {"./bin/koreader-ext.sh"}
    return stock, voyage, no_framework, update


class Fixture:
    def __init__(self, base):
        self.base = base
        self.trace = base / "trace"
        self.active = base / "active"
        self.resume = base / "resume"
        self.bin = base / "bin"
        for name in ("curl", "wget", "pidof", "iptables", "stop", "start", "lipc-set-prop",
                     "killall", "nice", "renice", "usleep", "eips"):
            executable(self.bin / name, BOUNDARY)
        executable(READER, READER_STUB)
        executable(STORAGE / "koreader/fbink", BOUNDARY)
        # A stock OTA tar invocation would use a copy of this boundary command.
        executable(STORAGE / "koreader/tar", BOUNDARY)
        Path("/etc/upstart").mkdir()
        Path("/etc/upstart/functions").write_text("f_log() { :; }\n")
        Path("/etc/upstart/volumd.conf").touch()
        Path("/etc/prettyversion.txt").write_text("Kindle 5.18.6\n")
        Path("/dev/fb0").write_bytes(b"fixture framebuffer")
        Path("/var/local/system").mkdir(parents=True)
        PENDING.parent.mkdir(exist_ok=True)

    def env(self, mode):
        return {
            "PATH": f"{self.bin}:/usr/bin:/bin",
            "TEST_ACTIVE": str(self.active),
            "TEST_TRACE": str(self.trace),
            "TEST_RESUMED": str(self.resume),
            "TEST_READER": mode,
        }

    def start(self, item, mode="", *args):
        command = [item["action"], *shlex.split(item["params"]), *args]
        return self.spawn(command, mode)

    def spawn(self, command, mode):
        return subprocess.Popen(
            command, cwd=STORAGE / "extensions/koreader", env=self.env(mode),
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, start_new_session=True,
        )

    def wait(self, process, expected, message=None):
        try:
            output, _ = process.communicate(timeout=10)
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.communicate()
        assert process.returncode == expected, (expected, process.returncode, output, self.events())
        assert message is None or message in output, output
        return output

    def events(self):
        if not self.trace.exists():
            return []
        return [line.split("\t") for line in self.trace.read_text().splitlines()]

    def reset(self):
        self.trace.unlink(missing_ok=True)
        self.resume.unlink(missing_ok=True)

    def clean(self):
        assert not self.active.exists()
        with LOCK.open("r+") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        for clone in ("koreader.sh", "fbink", "koreader-fb.dump", "gnutar"):
            assert not (Path("/var/tmp") / clone).exists(), clone

    def seed_previous_profile(self):
        for name in USER_FILES:
            path = STORAGE / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(name.encode())

    def verify_previous_profile(self):
        for name in USER_FILES:
            assert (STORAGE / name).read_bytes() == name.encode(), name


FRAMEWORK_COMMANDS = {"iptables", "lipc-set-prop", "killall", "start", "stop", "reader", "gnutar", "curl", "wget"}


def verify_framework_commands(commands, halted, expected_readers=1):
    actual = [command for command in commands if command[0] in FRAMEWORK_COMMANDS]
    reader = ["reader", "yes" if halted else "no", "book with spaces.epub"]
    if halted:
        prepare = [["stop", "lab126_gui"]]
        restore = [["start", "lab126_gui"]]
    else:
        prepare = [
            ["lipc-set-prop", "com.lab126.pillow", "disableEnablePillow", "disable"],
            ["killall", "-STOP", "awesome"],
            *[["stop", service] for service in SERVICES],
        ]
        restore = [
            *[["start", service] for service in SERVICES],
            ["killall", "-CONT", "awesome"],
            ["lipc-set-prop", "com.lab126.pillow", "disableEnablePillow", "enable"],
            ["lipc-set-prop", "com.lab126.appmgrd", "start", "app://com.lab126.booklet.home"],
        ]
    assert actual == [
        ["iptables", "-A", *FIREWALL_ARGS],
        *prepare, ["killall", "-STOP", "volumd"],
        *[reader] * expected_readers,
        ["killall", "-CONT", "volumd"], *restore, ["iptables", "-D", *FIREWALL_ARGS],
    ], actual
    if halted:
        assert commands.index(["stop", "lab126_gui"]) < commands.index(["usleep", "1250000"]) < commands.index(reader)



def verify_trace(events, halted, expected_readers=1):
    verify_framework_commands([[name, *args] for name, _, _, *args in events], halted, expected_readers)
    pids = [event for event in events if event[0] in FRAMEWORK_COMMANDS]
    launcher_pid, = {int(event[2]) for event in pids}
    reader_pids = [int(event[1]) for event in pids if event[0] == "reader"]
    assert launcher_pid > 1 and len(set(reader_pids)) == expected_readers
    assert launcher_pid not in reader_pids
    assert all(not Path(f"/proc/{pid}").exists() for pid in [launcher_pid, *reader_pids])


def expect_reader(fixture, process):
    until = time.monotonic() + 10
    while not fixture.active.exists() or not fixture.active.stat().st_size:
        assert process.poll() is None and time.monotonic() < until, fixture.events()
        time.sleep(0.01)
    reader_pid = int(fixture.active.read_text())
    launcher_pid = int(Path(f"/proc/{reader_pid}/stat").read_text().split(") ", 1)[1].split()[1])
    assert int(Path(f"/proc/{launcher_pid}/stat").read_text().split(") ", 1)[1].split()[1]) == process.pid
    assert "koreader.sh" in Path(f"/proc/{launcher_pid}/cmdline").read_text()


def verify_launches(fixture, menu):
    stock, voyage, no_framework, update = menu
    cases = {}
    for label, item, halted in (("normal", stock, False), ("without-framework", no_framework, True)):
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
        cases[label] = trace

        fixture.reset()
        # An active reader predating this project may not hold the project lock.
        fixture.active.write_text(str(os.getpid()))
        try:
            fixture.wait(fixture.start(item), 1, "Exit KOReader before continuing")
            commands = [event[0] for event in fixture.events()]
            assert commands == ["pidof"] + ["eips"] * 6, commands
        finally:
            fixture.active.unlink()
        cases[f"{label}-old-reader-refusal"] = fixture.events()
        fixture.clean()

        fixture.reset()
        passcode = Path("/var/local/system/userpasswdenabled")
        passcode.touch()
        fixture.wait(fixture.start(item, "fail", "book with spaces.epub"), 17)
        assert passcode.exists()
        passcode.unlink()
        trace = fixture.events()
        verify_trace(trace, halted)
        fixture.clean()
        cases[f"{label}-reader-failure"] = trace

        fixture.reset()
        PENDING.write_bytes(b"unapplied official OTA fixture")
        fixture.wait(fixture.start(item), 1, "An official KOReader OTA archive is pending")
        fixture.wait(fixture.start(update), 1, "An official KOReader OTA archive is pending")
        assert PENDING.read_bytes() == b"unapplied official OTA fixture"
        assert not any(event[0] in {"start", "stop", "reader", "gnutar", "curl", "wget"} for event in fixture.events())
        fixture.clean()
        cases[f"{label}-pending-ota-refusal"] = fixture.events()
        PENDING.unlink()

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
