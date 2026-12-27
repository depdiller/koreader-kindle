"""Private, job-local snapshots of the pristine desktop runtime and checked ZIP overlay."""

import hashlib
import os
from pathlib import Path
import subprocess
import tempfile

from dependencies import sha256


def stage(root, workspace, source, distribution_digest, image, image_digest, prepare):
    """Restore the complete pre-launch directory shown by the library."""
    import fcntl  # UI runs on Linux, other tools also import ui_test.
    if not root.is_absolute() or root.is_symlink():
        raise ValueError("KINDLEHF_UI_CACHE must be an absolute directory, not a symlink")
    root.mkdir(mode=0o700, exist_ok=True)
    info = root.lstat()
    if info.st_uid != os.getuid() or info.st_mode & 0o077:
        raise ValueError("KINDLEHF_UI_CACHE must be a private absolute job directory")

    recipe = [sha256(Path(__file__).with_name(name))
              for name in ("build.py", "dependencies.py", "ui_stage.py", "ui_test.py")]
    for package in ("archive", "desktop"):
        for module in sorted((Path(__file__).parent / "delivery" / package).glob("*.py")):
            recipe.extend((module.name, sha256(module)))
    # Do not reuse an entry copied from a previous job or another cache root.
    scope = [str(root), str(info.st_ino), os.getenv("GITHUB_RUN_ID", ""), os.getenv("GITHUB_RUN_ATTEMPT", "")]
    inputs = [*scope, source, distribution_digest, image_digest, *recipe]
    key = hashlib.sha256("\n".join(inputs).encode()).hexdigest()
    entry = root / key
    archive = entry / "stage.tar"
    overlay = workspace / "from-distribution"

    # Concurrent consumers may start together. Publish only after all checks
    # and tar creation have succeeded. Never run KOReader in the cache.
    with (root / (key + ".lock")).open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        if not entry.exists():
            staged = prepare()
            if staged != overlay:
                raise ValueError("Expected a checked distribution overlay")
            with tempfile.TemporaryDirectory(dir=root) as scratch:
                pending = Path(scratch) / key
                pending.mkdir()
                snapshot = pending / archive.name
                # The file chooser opens the workspace. Omitting the source
                # overlay shifts every visible row below it by one position.
                subprocess.run(["tar", "-cf", snapshot, "squashfs-root", overlay.name,
                                "overlay", "koreader.AppImage"],
                               cwd=workspace, check=True, timeout=90)
                seal = pending / "SHA256SUMS"
                seal.write_text(f"{sha256(snapshot)}  {key}\n")
                snapshot.chmod(0o400)
                seal.chmod(0o400)
                pending.rename(entry)
            return staged

    if sha256(image) != image_digest:
        raise ValueError(f"AppImage failed the SHA-256 check (expected {image_digest})")
    seal = entry / "SHA256SUMS"
    if (entry.is_symlink() or archive.is_symlink() or seal.is_symlink()
            or seal.read_text() != f"{sha256(archive)}  {key}\n"):
        raise ValueError("Invalid UI stage snapshot")
    subprocess.run(["tar", "-xf", archive], cwd=workspace, check=True, timeout=90)
    return overlay
