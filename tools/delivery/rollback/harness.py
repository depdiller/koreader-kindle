"""Drive the packaged KUAL actions in isolated storage with the existing fault harness."""
from io import BytesIO
import json
from pathlib import Path
import shutil
import signal
import sqlite3
import sys
import time
import xml.etree.ElementTree as ET
from zipfile import ZipFile

from delivery.device.update_fixture import Fixture
from delivery.device.update_data import MANUAL_STATE, SCRIPT, STAGING, USER_FILES, write, expect
from .package import FOLDER, digest
from .usb import Volume, install, unpack


def vocabulary(path, version=20261214):
    path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(path)
    conn.executescript(f"""
        PRAGMA user_version={version};
        CREATE TABLE vocabulary(id TEXT PRIMARY KEY, word, title_id, create_time, review_time,
             due_time, review_count, prev_context, next_context, streak_count, highlight, note,
             source, definition_kind, definition_word);
        CREATE TABLE title(id INTEGER PRIMARY KEY, name TEXT UNIQUE, filter);
        INSERT INTO title VALUES (1,'Book',1);
        INSERT INTO vocabulary(id,word,title_id,create_time,due_time,review_count,streak_count)
            VALUES ('keep','reader',1,123,456,0,0);
    """)
    conn.close()


class Device(Fixture):
    def seed(self, established):
        for name in USER_FILES:
            if "vocabulary_builder.sqlite3" not in name:
                write(self.storage / name, f"personal {name}".encode())
        self.db = self.storage / "koreader/settings/vocabulary_builder.sqlite3"
        vocabulary(self.db)
        self.cache = Path(str(self.db) + ".sync")
        shutil.copyfile(self.db, self.cache)
        conn = sqlite3.connect(self.cache)
        conn.executescript("""
            CREATE TABLE kindlehf_sync_target(target TEXT PRIMARY KEY NOT NULL);
            INSERT INTO kindlehf_sync_target VALUES (lower(hex(zeroblob(32))));
            CREATE TABLE kindlehf_sync_v2_guard(version INTEGER PRIMARY KEY, lineage TEXT NOT NULL);
            INSERT INTO kindlehf_sync_v2_guard VALUES(1,'00112233445566778899aabbccddeeff');
        """)
        conn.close()
        write(self.storage / "documents/Пример книги.sdr/metadata.lua", b"bookmark")
        self.personal = {p.relative_to(self.storage): p.read_bytes()
                         for p in self.storage.rglob("*") if p.is_file()}

    def __init__(self, base: Path, kit, current, usb=False):
        super().__init__(base, False, payload={SCRIPT: current.archive.read(SCRIPT)})
        self.stock = self.driver
        self.ticket = self.base / "ticket"
        self.usb = self.storage / MANUAL_STATE
        for path in current.hashes:
            write(self.storage / path, current.archive.read(path))
        (self.usb if usb else self.state).write_bytes(current.state)
        self.root = self.storage / FOLDER
        self.tool("sync", "exit 0")
        if kit is None:
            return  # Standard Update must supply the entire extension.
        with ZipFile(BytesIO(kit)) as extension:
            assert all(p.startswith(FOLDER + "/") for p in extension.namelist())
            script = FOLDER + "/bin/rollback-v5.sh"
            assert (extension.getinfo(script).external_attr >> 16) & 0o111
        label, writes = install(Volume(self.storage), kit, digest(kit), apply=True)
        assert label.startswith(current.number) and writes == len(unpack(kit, digest(kit)))
        assert install(Volume(self.storage), kit, digest(kit)) == (label, 0)
        self.attach(self.root)

    def attach(self, root):
        self.root = root
        xml = ET.parse(self.root / "config.xml")
        menu = json.loads((self.root / xml.findtext("menus/menu")).read_text())
        submenu, = menu["items"]
        assert submenu["name"] == "KOReader" and submenu["priority"] == 0
        assert submenu["if"] == '"/mnt/us/extensions/koreader/menu.json" "rollback-v5" -gg!'
        self.entry, = submenu["items"]
        assert self.entry["priority"] == 8
        assert self.entry["name"] == "Roll Back KOReader…" and self.entry["params"] == "open"
        assert self.entry["action"] == "./bin/rollback-v5.sh" and self.entry["exitmenu"]
        self.driver = root / self.entry["action"]
        program = self.driver.read_text()
        # Run the same Lua probe against host SQLite. ARM builds in CI use the
        # exact two binaries from the pinned ZIP via QEMU.
        if (self.storage / "koreader/luajit").exists() and shutil.which("qemu-arm"):
            (self.storage / "koreader/luajit").chmod(0o755)
            program = program.replace('./luajit "$bin/', 'qemu-arm -cpu cortex-a9 -L /usr/arm-linux-gnueabihf ./luajit "$bin/')
        else:
            library = "libsqlite3.dylib" if sys.platform == "darwin" else "libsqlite3.so.0"
            program = program.replace('./luajit "$bin/', 'luajit "$bin/').replace("./libs/libsqlite3.so.0", library)
        self.driver.write_text(program.replace("storage=/mnt/us", f"storage='{self.storage}'")
                               .replace("lock=/tmp/koreader-project.lock", f"lock='{self.lock}'")
                               .replace("ticket=/tmp/kindlehf-rollback-confirm", f"ticket='{self.ticket}'"))
        self.tool("curl", "echo unexpected network > \"$TEST_ROOT/network\"; exit 6")

    def start(self, fault="", action="update_koreader", *args):
        if self.driver == self.stock:
            return super().start(fault, action, *args)
        self.driver.chmod(0o755)
        if action == "open":
            action = self.entry["params"]
        return super().start(fault, action, *args, entry=[self.entry["action"]], cwd=self.root)

    def click(self, action, message, error=False, fault=""):
        process = self.start(fault, *action.split())
        try:
            stdout, _ = process.communicate(timeout=480)
        finally:
            if process.poll() is None:
                self.kill(process)
        expect((process.returncode, stdout), int(error), message)
        assert not (self.base / "network").exists()
        assert not (self.storage / STAGING).exists() and not self.pending.exists()

    @staticmethod
    def kill(process):
        import os
        os.killpg(process.pid, signal.SIGKILL)
        process.communicate(timeout=20)

    def cut_power(self, fault, action):
        (self.base / "paused").unlink(missing_ok=True)
        process = self.start(fault, *action.split())
        try:
            end = time.monotonic() + 180
            while not (self.base / "paused").exists():
                if process.poll() is not None:
                    raise AssertionError((action, process.communicate()[0]))
                assert time.monotonic() < end, f"did not reach {fault}"
                time.sleep(0.02)
        finally:
            if process.poll() is None:
                self.kill(process)

    def verify(self, current, other, *, stale_usb=None):
        for name, checksum in current.hashes.items():
            assert digest((self.storage / name).read_bytes()) == checksum, name
        assert not any((self.storage / p).exists() for p in other.hashes.keys() - current.hashes.keys())
        if stale_usb is None:
            assert (self.usb if self.usb.exists() else self.state).read_bytes() == current.state
        else:
            assert self.usb.read_bytes() == stale_usb.state
            assert self.state.read_bytes() == current.state
        for name, data in self.personal.items():
            assert (self.storage / name).read_bytes() == data, name
