"""Install a checksummed launcher and check exact framework commands."""

import hashlib
from pathlib import Path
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
