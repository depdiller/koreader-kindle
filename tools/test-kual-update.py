#!/usr/bin/env python3
"""Exercise the KUAL command with a mock download and a real release ZIP."""

import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
from zipfile import ZipFile


UPDATER = Path(__file__).resolve().parents[1] / "addons/kual/koreader-ext.sh"
VERSION = "2025.10-3"
PACKAGE = f"koreader-kindlehf-v{VERSION}.zip"
USER_FILES = (
    "documents/Novel.epub",
    "documents/Novel.sdr/metadata.epub.lua",
    "koreader/settings.reader.lua",
    "koreader/history.lua",
    "koreader/settings/statistics.sqlite3",
    "koreader/settings/vocabulary_builder.sqlite3",
    "koreader/settings/vocabulary_builder.sqlite3-wal",
    "koreader/docsettings/mnt/us/documents/Novel.sdr/metadata.epub.lua",
    "koreader/hashdocsettings/a1/sample.sdr/metadata.epub.lua",
    "koreader/data/dict/custom.dict",
)


def instrument(script, root):
    script.write_text(script.read_text()
                      .replace("storage=/mnt/us", f"storage='{root}'")
                      .replace("lock=/tmp/koreader-kual-update.lock", f"lock='{root}/lock'"))


def fixture(root):
    root.mkdir()
    menu = root / "extensions/koreader"
    (menu / "bin").mkdir(parents=True)
    (menu / "bin/libkohelper.sh").write_text(
        "eips_print_bottom_centered() { printf '%s\\n' \"$1\"; }\n"
    )
    script = menu / "bin/koreader-ext.sh"
    shutil.copyfile(UPDATER, script)
    instrument(script, root)
    for name in (*USER_FILES, "koreader/koreader.sh"):
        target = root / name
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text(f"Existing {name}\n")
    return script


def command(cwd, script, source, failure=""):
    tools = cwd / "tools"
    tools.mkdir(exist_ok=True)
    (tools / "curl").write_text(r"""#!/bin/sh
while [ "$#" -gt 2 ]; do shift; done
case "$2" in
    */latest/download/SHA256SUMS) cp "$SOURCE_DIR/SHA256SUMS" "$1" ;;
    */download/kindlehf-2025.10-3/koreader-kindlehf-v2025.10-3.zip)
        if [ "$FAILURE" = download ]; then
            printf partial > "$1"
            exit 18
        fi
        cp "$SOURCE_DIR/koreader-kindlehf-v2025.10-3.zip" "$1" ;;
    *) exit 22 ;;
esac
""")
    (tools / "pidof").write_text("#!/bin/sh\nexit 1\n")
    (tools / "msg").write_text("#!/bin/sh\nprintf '%s\\n' \"$1\"\n")
    (tools / "eips").write_text("#!/bin/sh\nexit 0\n")
    (tools / "sync").write_text("#!/bin/sh\nexit 0\n")
    (tools / "mv").write_text(r"""#!/bin/sh
destination=$3
if [ "$FAILURE" = write ] && [ "$destination" = "$ROOT_DIR/koreader/koreader.sh" ] &&
    [ ! -e "$ROOT_DIR/write-failed" ]; then
    touch "$ROOT_DIR/write-failed"
    exit 1
fi
exec /bin/mv "$@"
""")
    if not shutil.which("sha256sum"):
        (tools / "sha256sum").write_text("#!/bin/sh\nexec shasum -a 256 \"$@\"\n")
    for tool in tools.iterdir():
        tool.chmod(0o755)
    root = script.parents[3]
    env = dict(os.environ, PATH=f"{tools}{os.pathsep}{os.environ['PATH']}",
               ROOT_DIR=str(root), SOURCE_DIR=str(source), FAILURE=failure, EIPS_NO_SLEEP="1")
    return subprocess.run(["sh", script, "update_koreader"], cwd=script.parents[1],
                          env=env, text=True, capture_output=True)


def checksums(source):
    digest = hashlib.sha256((source / PACKAGE).read_bytes()).hexdigest()
    (source / "SHA256SUMS").write_text(f"{digest}  {PACKAGE}\n")


def verify(work, reference):
    source = work / "assets"
    source.mkdir()
    shutil.copyfile(reference, source / PACKAGE)
    checksums(source)

    success = fixture(work / "success")
    outcome = command(work, success, source)
    assert outcome.returncode == 0, outcome
    assert "installed. Start KOReader" in outcome.stdout, outcome
    with ZipFile(reference) as archive:
        for entry in archive.infolist():
            name = entry.filename
            if (not entry.is_dir() and name.startswith(("koreader/", "extensions/koreader/"))
                    and name != "extensions/koreader/bin/koreader-ext.sh"):
                assert (success.parents[3] / name).read_bytes() == archive.read(entry), name
        release_script = archive.read("extensions/koreader/bin/koreader-ext.sh")
        if b"# KOReader project updater" in release_script:
            assert success.read_bytes() == release_script
        else:
            assert "# KOReader project updater" in success.read_text()
    instrument(success, success.parents[3])
    outcome = command(work, success, source, "download")
    assert outcome.returncode == 0 and "already installed" in outcome.stdout, outcome

    def rejected(name, message):
        script = fixture(work / name)
        outcome = command(work, script, source, name)
        assert outcome.returncode != 0 and message in outcome.stdout, outcome
        assert (work / name / "koreader/koreader.sh").read_text() == "Existing koreader/koreader.sh\n"
        assert not (work / name / "koreader/ota/project-release").exists()
        assert not (work / name / "extensions/koreader/menu.json").exists()

    rejected("download", "download failed")
    rejected("write", "Restoring replaced files")
    (source / "SHA256SUMS").write_text(f"{'0' * 64}  {PACKAGE}\n")
    rejected("checksum", "checksum did not match")

    for index, name in enumerate(USER_FILES):
        with ZipFile(source / PACKAGE, "w") as archive:
            archive.writestr("koreader/koreader.sh", "new launcher")
            archive.writestr(name, "unexpected")
        checksums(source)
        rejected(f"protected-{index}", "package rejected")

    for root in work.iterdir():
        if not (root / "koreader").is_dir():
            continue
        assert not list(root.glob(".koreader-update.*")), root
        for name in USER_FILES:
            assert (root / name).read_text() == f"Existing {name}\n", (root, name)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="kual-update-") as directory:
        verify(Path(directory), Path(sys.argv[1]).resolve())
    print("KUAL update, repeat, failed downloads, rollback, and preserved data verified")
