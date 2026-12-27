"""Verify and extract a pristine AppImage and the matching overlay."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import zipfile

import build
import dependencies
import ui_stage


def git(*args):
    return subprocess.check_output(["git", *args], cwd=build.ROOT)


def stage_from_distribution(archive, reference, destination):
    """Use the archive's project overlay after checking it against the source."""
    entries = archive.namelist()
    if len(set(entries)) != len(entries):
        raise ValueError("Distribution contains duplicate ZIP entries")
    for path in reference.rglob("*"):
        if not path.is_file():
            continue
        relative = path.relative_to(reference)
        entry = (Path("koreader") / relative).as_posix()
        packaged = archive.read(entry)
        if packaged != path.read_bytes():
            raise ValueError(f"{entry} differs between the distribution and the source overlay")
        target = destination / relative
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(packaged)

    for directory in ("patches", "plugins/koassistant.koplugin"):
        prefix = f"koreader/{directory}/"
        expected = {path.relative_to(reference.parent).as_posix()
                    for path in (reference / directory).rglob("*") if path.is_file()}
        actual = {name for name in entries if name.startswith(prefix) and not name.endswith("/")}
        if actual != expected:
            raise ValueError(f"Distribution file list differs for {prefix}")


def stage_optional_plugin(archive, name, plugins):
    prefix = f"optional-plugins/{name}/"
    members = [member for member in archive.infolist()
               if member.filename.startswith(prefix) and not member.is_dir()]
    if not members:
        raise ValueError(f"Distribution is missing optional plugin {name}")
    root = plugins / name
    for member in members:
        relative = Path(member.filename[len(prefix):])
        target = root / relative
        if not target.resolve().is_relative_to(root.resolve()):
            raise ValueError(f"Unexpected optional plugin path: {member.filename}")
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(archive.read(member))


PROJECT_TREES = ("patches", "icons", "plugins/koassistant.koplugin")


def checked_distribution(path):
    digest = dependencies.sha256(path)
    checksum = path.with_name("SHA256SUMS")
    if f"{digest}  {path.name}" not in checksum.read_text(encoding="ascii").splitlines():
        raise ValueError(f"Distribution failed the SHA-256 check in {checksum}")
    return digest


def stage_project(directory, selection, distribution, log):
    staged = directory / "overlay"
    subprocess.run(
        [sys.executable, str(build.ROOT / "tools/build.py"), *selection, "--addons-only",
         "--with-koassistant", "--output", str(staged)],
        stdout=log, stderr=subprocess.STDOUT, check=True, timeout=180,
    )
    staged = staged / "koreader"
    if not distribution:
        return staged
    candidate = directory / "from-distribution"
    with zipfile.ZipFile(distribution) as archive:
        stage_from_distribution(archive, staged, candidate)
    return candidate


def install_profile_overlay(home, staged, previous=None):
    if previous:
        for directory in PROJECT_TREES:
            for path in (previous / directory).rglob("*"):
                if not path.is_file():
                    continue
                relative = path.relative_to(previous)
                if not (staged / relative).is_file() and (home / relative).is_file():
                    (home / relative).unlink()
    for directory in PROJECT_TREES:
        shutil.copytree(staged / directory, home / directory, dirs_exist_ok=True)


def prepare_workspace(workspace, args, source, version, digest, distribution_digest, log):
    application = workspace / "squashfs-root"

    def check_version():
        if (application / "git-rev").read_text().strip() != version:
            raise ValueError("Desktop and KindleHF core versions differ")

    def fresh():
        selection = ["--worktree"] if args.worktree else ["--ref", source]
        staged = None
        if args.menu_design != "stock":
            staged = stage_project(workspace, selection, args.distribution_zip, log)
        image = workspace / "koreader.AppImage"
        shutil.copyfile(args.appimage, image)
        image.chmod(0o700)
        if dependencies.sha256(image) != digest:
            raise ValueError(f"AppImage failed the SHA-256 check (expected {digest})")
        subprocess.run(
            [str(image), "--appimage-extract"], cwd=workspace, stdout=subprocess.DEVNULL,
            stderr=log, check=True, timeout=90,
        )
        check_version()
        return staged

    cache = os.environ.get("KINDLEHF_UI_CACHE")
    use_cache = (cache and distribution_digest and args.distribution_zip and not args.worktree
                 and not args.upgrade_from and args.menu_design != "stock")
    if not use_cache:
        return fresh()
    staged = ui_stage.stage(Path(cache), workspace, source, distribution_digest, args.appimage, digest, fresh)
    check_version()
    return staged
