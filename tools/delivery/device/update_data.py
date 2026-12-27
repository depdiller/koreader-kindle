"""Data and archive builders shared by the KUAL update scenarios."""

from hashlib import sha256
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


def expect(outcome, code, message):
    assert (outcome[0] == 0) == (code == 0) and message in outcome[1], outcome
