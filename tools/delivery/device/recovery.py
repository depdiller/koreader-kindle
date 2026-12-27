"""Stale staging, damaged backups, interruption and process ownership."""

from hashlib import sha256
import os
import signal

from .update_data import PACKAGE, LEGACY_PACKAGE, FIRST, SECOND, BASE, write, archive, wait_for, expect


def obsolete(work, fixture):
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


def interruptions(work, fixture, payload):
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


def ota_and_lock(work, fixture):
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
