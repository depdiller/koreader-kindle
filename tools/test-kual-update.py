#!/usr/bin/env python3
"""Exercise the KUAL entry points against real ZIPs and injected process failures."""

from functools import partial
from hashlib import sha256
import json
import os
from pathlib import Path
import shutil
import signal
import stat
import subprocess
import sys
import tempfile
import time
from zipfile import ZipFile


VERSION = "2025.10-4"
PACKAGE = f"koreader-kindlehf-v{VERSION}.zip"
LEGACY_PACKAGE = "koreader-kindlehf-v2025.10-3.zip"
MENU = "extensions/koreader/menu.json"
SCRIPT = "extensions/koreader/bin/koreader-ext.sh"
LAUNCHER = "koreader/koreader.sh"
STATE = ".koreader-project-installed-v1"
MANUAL_STATE = "KOReader-INSTALL.state"
STAGING = ".koreader-project-staging-v1"
PENDING = ".koreader-project-pending-v1"
MANIFEST = "KOReader-UPDATE.sha256"
FIRST = "koreader/first.lua"
SECOND = "koreader/second.lua"
ADDED = "koreader/third.lua"
RETIRED = "koreader/retired.lua"
USER_FILES = (
    "documents/Novel.epub",
    "documents/Novel.sdr/metadata.epub.lua",
    "koreader/settings.reader.lua",
    "koreader/history.lua",
    "koreader/settings/statistics.sqlite3",
    "koreader/settings/vocabulary_builder.sqlite3",
    "koreader/settings/vocabulary_builder.sqlite3-wal",
    "koreader/docsettings/mnt/us/documents/Novel.epub.lua",
    "koreader/hashdocsettings/a1/sample.sdr/metadata.epub.lua",
    "koreader/statistics/old.lua",
    "koreader/data/dict/custom.dict",
    "koreader/koassistant_chats/chat.md",
    "koreader/koassistant_notebooks/book.md",
    "koreader/plugins/koassistant.koplugin/apikeys.lua",
    "koreader/patches/2-local.lua",
    "koreader/icons/local.png",
)
LAUNCH_STUB = b"""#!/bin/sh
printf "%s\n" "$@" > "$TEST_ROOT/args"
if [ "$FAULT" = start ]; then
    sleep 30 &
    echo "$!" > "$TEST_ROOT/child"
    : > "$TEST_ROOT/paused"
    while [ ! -e "$TEST_ROOT/continue" ]; do sleep 0.02; done
fi
"""
BASE = {FIRST: b"old first", SECOND: b"old second", RETIRED: b"old retired"}


def lines(files):
    return "".join(f"{sha256(data).hexdigest()}  {path}\n" for path, data in files.items())


def write(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)


def archive(path, files, manifest=True):
    with ZipFile(path, "w") as bundle:
        for name, data in files.items():
            bundle.writestr(name, data)
        if manifest:
            bundle.writestr(MANIFEST, lines(files))


def wait_for(path):
    until = time.monotonic() + 10
    while not path.exists():
        assert time.monotonic() < until, f"not reached: {path}"
        time.sleep(0.01)


class Fixture:
    def __init__(self, base, established=True, *, payload):
        self.payload = payload
        self.base = base
        self.storage = base / "storage"
        self.tools = base / "bin"
        self.assets = base / "assets"
        self.lock = base / "lock"
        self.tools.mkdir(parents=True)
        self.assets.mkdir()
        self.pending = self.storage / PENDING
        self.state = self.storage / STATE
        self.original_state = (f"{'0' * 64}  {LEGACY_PACKAGE}\n" + lines(BASE)).encode()
        self.driver = base / "driver.sh"
        source = payload[SCRIPT].decode("utf-8")
        assert source.count("storage=/mnt/us") == source.count("lock=/tmp/koreader-project.lock") == 1
        self.driver.write_text(source
                               .replace("storage=/mnt/us", f"storage='{self.storage}'")
                               .replace("lock=/tmp/koreader-project.lock", f"lock='{self.lock}'"))
        self.tool("curl", r'''
[ "$FAULT" != offline ] || exit 6
while [ "$#" -gt 2 ]; do shift; done
url=${2%%\?*}
cp "$TEST_ASSETS/${url##*/}" "$1"
''')
        self.tool("df", """
if [ "$FAULT" = no-space ]; then
    printf '%s\n' 'Filesystem 1024-blocks Used Available Capacity Mounted on' 'fixture 1 1 0 100% /'
else
    exec "$REAL_DF" "$@"
fi
""")
        self.tool("pidof", '[ "$FAULT" = running ]')
        self.tool("eips", "exit 0")
        self.tool("mv", r'''
"$REAL_MV" "$@" || exit $?
case "$FAULT:$*" in
    write:*payload/koreader/second.lua*|state:*payload/.koreader-project-installed-v1*)
        exit 1 ;;
    apply:*payload/koreader/first.lua*|restore:*pending-v1/restore*|\
        publish-journal:*staging-v1*pending-v1*|commit:*pending-v1*staging-v1*)
        if [ ! -e "$TEST_ROOT/paused" ]; then
            : > "$TEST_ROOT/paused"
            while [ ! -e "$TEST_ROOT/continue" ]; do sleep 0.02; done
        fi
        ;;
esac
''')
        if not shutil.which("sha256sum"):
            self.tool("sha256sum", 'exec shasum -a 256 "$@"')
        if not shutil.which("flock"):
            # macOS development substitute. CI and the Kindle use Linux flock.
            self.tool("flock", f'''exec "{sys.executable}" -c '
import fcntl, sys
try:
    opcode = fcntl.LOCK_UN if sys.argv[1] == "-u" else fcntl.LOCK_EX | fcntl.LOCK_NB
    fcntl.flock(int(sys.argv[2]), opcode)
except BlockingIOError:
    sys.exit(1)
' "$@"''')
        for name in USER_FILES:
            write(self.storage / name, f"personal {name}".encode())
        write(self.storage / "koreader/data/ca-bundle.crt", b"certificate placeholder")
        if established:
            for name, data in (BASE | {LAUNCHER: LAUNCH_STUB}).items():
                write(self.storage / name, data)
            (self.storage / LAUNCHER).chmod(0o755)
            # Launch stub already matches the candidate. BASE models files
            # that the previous release owns, including a retired file.
            self.state.write_bytes(self.original_state)

    def tool(self, name, body):
        path = self.tools / name
        path.write_text("#!/bin/sh\n" + body + "\n")
        path.chmod(0o755)

    def serve(self, files=None, reference=None, package=PACKAGE):
        target = self.assets / package
        if reference is None:
            archive(target, self.payload if files is None else files)
        else:
            shutil.copyfile(reference, target)
        (self.assets / "SHA256SUMS").write_text(lines({package: target.read_bytes()}))

    def start(self, fault="", action="update_koreader", *args):
        env = dict(os.environ, PATH=f"{self.tools}:{os.environ['PATH']}",
                   TEST_ASSETS=str(self.assets), TEST_ROOT=str(self.base), FAULT=fault,
                   REAL_MV=shutil.which("mv"), REAL_DF=shutil.which("df"))
        return subprocess.Popen(["/bin/sh", self.driver, action, *args], env=env,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                text=True, start_new_session=True)

    def run(self, fault="", action="update_koreader", *args):
        process = self.start(fault, action, *args)
        stdout, _ = process.communicate(timeout=90)
        return process.returncode, stdout

    def stop_after_write(self, fault, sig, group=True):
        (self.base / "paused").unlink(missing_ok=True)
        (self.base / "continue").unlink(missing_ok=True)
        process = self.start(fault, "start_koreader" if fault == "restore" else "update_koreader")
        try:
            wait_for(self.base / "paused")
            if group:
                os.killpg(process.pid, sig)
            else:
                os.kill(process.pid, sig)
                (self.base / "continue").touch()
            process.communicate(timeout=20)
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.communicate()

    def clean(self):
        assert not self.pending.exists()
        assert not (self.storage / STAGING).exists()
        for name in USER_FILES:
            assert (self.storage / name).read_bytes() == f"personal {name}".encode(), name

    def old(self):
        self.clean()
        for name, data in BASE.items():
            assert (self.storage / name).read_bytes() == data, name
        assert not (self.storage / ADDED).exists()
        assert self.state.read_bytes() == self.original_state


def expect(outcome, code, message):
    assert (outcome[0] == 0) == (code == 0) and message in outcome[1], outcome


def verify_font_diagnostic(work, fixture, payload):
    font_path = "koreader/fonts/noto/NotoSansCJKsc-Regular.otf"
    font_conflict = fixture(work / "font-conflict")
    font_conflict.serve(payload | {font_path: b"release font"})
    write(font_conflict.storage / font_path, b"local font")
    write(font_conflict.storage / "extensions/koreader/bin/libkohelper.sh", b'''has_fbink() { return 0; }
eips_print_bottom_centered() {
    printf '%s' "$1" > "$TEST_ROOT/screen"
    printf '%s' "$2" > "$TEST_ROOT/screen-offset"
}
''')
    outcome = font_conflict.run()
    expect(outcome, 1, f"Local file differs from the release: {font_path}")
    screen = (font_conflict.base / "screen").read_text().splitlines()
    assert "Local file differs" in " ".join(screen), screen
    assert font_path in "".join(line.strip() for line in screen), screen
    assert len(screen) == 6 and all(0 < len(line) <= 32 for line in screen), screen
    assert (font_conflict.base / "screen-offset").read_text() == "5"
    assert (font_conflict.storage / font_path).read_bytes() == b"local font"
    font_conflict.old()

    # With no FBInk, eips draws the same six lines at explicit row offsets.
    (font_conflict.storage / "extensions/koreader/bin/libkohelper.sh").unlink()
    font_conflict.tool("eips", '''
printf '%s|%s\n' "$2" "$3" >> "$TEST_ROOT/eips-screen"
''')
    expect(font_conflict.run(), 1, f"Local file differs from the release: {font_path}")
    final_rows = (font_conflict.base / "eips-screen").read_text().splitlines()[-6:]
    for row, text in enumerate(screen):
        assert final_rows[row] == f"{row}|{text:<32}", final_rows
    font_conflict.old()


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

    for fault, message in (("offline", "Download failed"), ("write", "Restoring replaced files"),
                           ("state", "Restoring replaced files"), ("running", "Exit KOReader"),
                           ("no-space", "Insufficient space")):
        case = fixture(work / fault)
        case.serve()
        expect(case.run(fault), 1, message)
        case.old()

    bad_sum = fixture(work / "bad-sum")
    bad_sum.serve()
    (bad_sum.assets / "SHA256SUMS").write_text(f"{'0' * 64}  {PACKAGE}\n")
    expect(bad_sum.run(), 1, "ZIP checksum did not match")
    bad_sum.old()

    for i, protected in enumerate((*USER_FILES[:-2], "koreader/.sdr", "koreader/ota/project-release")):
        case = fixture(work / f"protected-{i}")
        case.serve(payload | {protected: b"blocked"})
        expect(case.run(), 1, "package rejected")
        case.old()

    verify_font_diagnostic(work, fixture, payload)

    for name in ("koreader/patches/2-local.lua", "koreader/icons/local.png"):
        case = fixture(work / Path(name).name)
        case.serve(payload | {name: b"new project bytes"})
        expect(case.run(), 1, f"Local file differs from the release: {name}")
        case.old()

    casing = fixture(work / "case-only-rename")
    # Remove the old spelling from the release (leave its installed entry).
    renamed = payload | {"koreader/FIRST.lua": BASE[FIRST]}
    del renamed[FIRST]
    casing.serve(renamed)
    expect(casing.run(), 1, "A managed path changed letter case")
    casing.old()

    historical = fixture(work / "historical")
    (historical.assets / "SHA256SUMS").write_text(
        f"041f017cdd32b07fe276dad92f0b5ada9bfde72247ff6573c23fd19ee06d9d38  {LEGACY_PACKAGE}\n")
    expect(historical.run(), 1, "no project release with Wi-Fi update support")
    historical.old()

    stale = fixture(work / "stale")
    stale.serve()
    stale.state.write_bytes(stale.original_state.replace(b"2025.10-3", b"2025.10-10"))
    newer_state = stale.state.read_bytes()
    expect(stale.run(), 0, "Keeping installed KOReader 2025.10-10")
    assert stale.state.read_bytes() == newer_state
    assert (stale.storage / FIRST).read_bytes() == BASE[FIRST]
    stale.clean()

    for established in (False, True):
        # The newer USB record wins even if the device has an older Wi-Fi state.
        manual = fixture(work / f"manual-{established}", established=established)
        usb_files = BASE | {FIRST: b"first from USB"}
        for name, data in usb_files.items():
            write(manual.storage / name, data)
        usb_release = f"{'1' * 64}  koreader-kindlehf-v2025.10-6.zip\n"
        write(manual.storage / MANUAL_STATE, usb_release.encode() + lines(usb_files).encode())
        manual.serve()
        expect(manual.run(), 0, "Keeping installed KOReader 2025.10-6")
        assert (manual.storage / FIRST).read_bytes() == usb_files[FIRST]
        manual.serve(package="koreader-kindlehf-v2025.10-7.zip")
        expect(manual.run(), 0, "KOReader 2025.10-7 installed")
        expect(manual.run(), 0, "KOReader 2025.10-7 is already installed")
        assert not (manual.storage / RETIRED).exists()
        manual.clean()

    usb_rollback = fixture(work / "usb-rollback")
    usb_files = BASE | {FIRST: b"first from rolled back USB release"}
    usb_release = f"{'1' * 64}  koreader-kindlehf-v2025.10-8.zip\n"
    usb_record = usb_release.encode() + lines(usb_files).encode()
    usb_rollback.state.write_bytes(usb_rollback.original_state.replace(b"2025.10-3", b"2025.10-9"))
    write(usb_rollback.storage / MANUAL_STATE, usb_record)
    for name, data in usb_files.items():
        write(usb_rollback.storage / name, data)
    usb_rollback.serve(package="koreader-kindlehf-v2025.10-7.zip")
    expect(usb_rollback.run(), 0, "Keeping installed KOReader 2025.10-8")
    assert (usb_rollback.storage / FIRST).read_bytes() == usb_files[FIRST]
    usb_rollback.serve(package="koreader-kindlehf-v2025.10-10.zip")
    expect(usb_rollback.run(), 0, "KOReader 2025.10-10 installed")
    expect(usb_rollback.run(), 0, "KOReader 2025.10-10 is already installed")
    assert not (usb_rollback.storage / RETIRED).exists()
    usb_rollback.clean()

    stale_usb = fixture(work / "stale-usb-after-wifi")
    stale_usb.state.write_bytes(stale_usb.original_state.replace(b"2025.10-3", b"2025.10-9"))
    write(stale_usb.storage / MANUAL_STATE, usb_record)
    stale_usb.serve(package="koreader-kindlehf-v2025.10-8.zip")
    expect(stale_usb.run(), 0, "Keeping installed KOReader 2025.10-9")
    assert (stale_usb.storage / FIRST).read_bytes() == BASE[FIRST]

    # One matching file is insufficient to adopt the older USB release.
    write(stale_usb.storage / FIRST, usb_files[FIRST])
    write(stale_usb.storage / SECOND, b"local modification")
    stale_usb.serve(package="koreader-kindlehf-v2025.10-10.zip")
    expect(stale_usb.run(), 1, f"Local file differs from the release: {FIRST}")
    assert (stale_usb.storage / FIRST).read_bytes() == usb_files[FIRST]
    assert (stale_usb.storage / SECOND).read_bytes() == b"local modification"
    stale_usb.clean()

    # Older USB installs have no installed release record or copied manifest. Only
    # bytes in a verified released manifest can be adopted in that case.
    legacy_hash = "400394bcfffb2ed882fc28baf4b87d3f6956a79d497538b295d1bc52bc1a0efc"
    untracked = fixture(work / "manual-before-manifest", established=False)
    write(untracked.storage / FIRST, BASE[FIRST])
    known_zip = untracked.assets / "koreader-kindlehf-v2025.10-6.zip"
    archive(known_zip, {FIRST: BASE[FIRST]})
    untracked.driver.write_text(untracked.driver.read_text().replace(
        legacy_hash, sha256(known_zip.read_bytes()).hexdigest()))
    untracked.serve(package="koreader-kindlehf-v2025.10-7.zip")
    expect(untracked.run(), 0, "KOReader 2025.10-7 installed")
    assert (untracked.storage / FIRST).read_bytes() == payload[FIRST]
    untracked.clean()

    obsolete = fixture(work / "obsolete")
    previous_work = obsolete.storage / ".koreader-update.leftover"
    write(previous_work / "backup", b"interrupted old update")
    for action in ("start_koreader", "update_koreader"):
        expect(obsolete.run("", action), 1, "old updater left recovery files")
    assert (previous_work / "backup").read_bytes() == b"interrupted old update"
    obsolete.old()

    clean = fixture(work / "clean")
    write(clean.storage / PACKAGE, b"interrupted local ZIP copy")
    expect(clean.run("", "install_koreader"), 1, "Clean Install is disabled")
    clean.old()

    legacy = fixture(work / "legacy", established=False)
    for name, data in BASE.items():
        write(legacy.storage / name, data)
    legacy_zip = legacy.assets / LEGACY_PACKAGE
    archive(legacy_zip, BASE, manifest=False)
    legacy_digest = sha256(legacy_zip.read_bytes()).hexdigest()
    code = legacy.driver.read_text()
    legacy.driver.write_text("\n".join(f"legacy_sha={legacy_digest}" if line.startswith("legacy_sha=")
                                       else line for line in code.splitlines()) + "\n")
    legacy.serve()
    expect(legacy.run(), 0, "installed. Start KOReader")
    legacy.clean()

    interrupted = fixture(work / "interrupted")
    interrupted.serve()
    interrupted.stop_after_write("apply", signal.SIGKILL)
    assert interrupted.pending.exists()
    assert (interrupted.storage / FIRST).read_bytes() == payload[FIRST]
    interrupted.stop_after_write("restore", signal.SIGKILL)
    assert interrupted.pending.exists()
    expect(interrupted.run("offline"), 1, "Download failed")
    interrupted.old()

    incomplete = fixture(work / "damaged-backup")
    incomplete.serve()
    incomplete.stop_after_write("apply", signal.SIGKILL)
    write(incomplete.pending / "backup" / SECOND, b"damaged backup")
    expect(incomplete.run("", "start_koreader"), 1, "recovery files were preserved")
    assert incomplete.pending.exists()
    assert (incomplete.storage / FIRST).read_bytes() == payload[FIRST]

    targeted = fixture(work / "targeted")
    targeted.serve()
    targeted.stop_after_write("apply", signal.SIGTERM, group=False)
    targeted.old()

    journal = fixture(work / "journal-published")
    journal.serve()
    journal.stop_after_write("publish-journal", signal.SIGTERM, group=False)
    journal.old()

    committed = fixture(work / "committed")
    committed.serve()
    committed.stop_after_write("commit", signal.SIGTERM, group=False)
    committed.clean()
    expect(committed.run(), 0, "already installed")

    upstream = fixture(work / "upstream")
    upstream.serve()
    pending_ota = upstream.storage / "koreader/ota/koreader.updated.tar"
    write(pending_ota, b"user-managed OTA package")
    for action in ("start_koreader", "update_koreader"):
        expect(upstream.run("", action), 1, "official KOReader OTA archive is pending")
    assert pending_ota.read_bytes() == b"user-managed OTA package"
    upstream.old()

    running = fixture(work / "concurrent")
    running.serve()
    process = running.start("start", "start_koreader", "--kual")
    try:
        wait_for(running.base / "paused")
        expect(running.run(), 1, "running or an update is in progress")
        (running.base / "continue").touch()
        process.wait(timeout=10)
        # A detached child is still alive and holds an inherited FD.
        os.kill(int((running.base / "child").read_text()), 0)
        expect(running.run(), 0, "installed. Start KOReader")
    finally:
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        process.communicate()

    print("KUAL release, start lock, preserved files, and interrupted recovery verified")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="kual-update-") as directory:
        verify(Path(directory), Path(sys.argv[1]).resolve())
