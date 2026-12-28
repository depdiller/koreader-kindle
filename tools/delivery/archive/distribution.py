"""Assemble the update payload and reproducible release ZIP."""

import shutil
import stat
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

import dependencies

from ..rollback.bundled import stage_rollback
from .overlay import DISTRIBUTION, copy_plugin


def install_updater(source, destination):
    # The worker copies itself to tmpfs before replacing its own installation.
    # Inline its modules to ship one self-contained script, as in older releases.
    script = source.read_bytes()
    marker = b'. "${0%/*}/'
    if marker not in script and not source.with_name("status.sh").exists():
        shutil.copy2(source, destination)  # Historical, already self-contained.
        return
    for module in ("status", "payload", "installed", "transaction"):
        directive = marker + module.encode() + b'.sh" || exit 1\n'
        if script.count(directive) != 1:
            raise ValueError(f"Expected one KUAL include for {module}")
        script = script.replace(directive, source.with_name(module + ".sh").read_bytes())
    if marker in script:
        raise ValueError("Unresolved KUAL include")
    destination.write_bytes(script)
    shutil.copystat(source, destination)


def write_update_manifest(stage):
    paths = sorted(
        path for directory in ("koreader", "extensions/koreader")
        for path in (stage / directory).rglob("*")
        if path.is_file() and path != stage / "koreader/update_once.marker"
    )
    manifest = "".join(
        f"{dependencies.sha256(path)}  {path.relative_to(stage).as_posix()}\n"
        for path in paths
    )
    (stage / "KOReader-UPDATE.sha256").write_text(manifest, encoding="ascii")


def package_distribution(stage, release, filename):
    release.mkdir()
    with ZipFile(release / filename, "w") as archive:
        for path in sorted(stage.rglob("*"), key=lambda item: item.relative_to(stage).as_posix()):
            if path.is_dir():
                continue
            entry = ZipInfo(path.relative_to(stage).as_posix())
            entry.create_system = 3  # Store Unix permission bits on every host.
            executable = path.stat().st_mode & stat.S_IXUSR
            entry.external_attr = (stat.S_IFREG | (0o755 if executable else 0o644)) << 16
            archive.writestr(entry, path.read_bytes(), compress_type=ZIP_DEFLATED)
    checksum = dependencies.sha256(release / filename)
    (release / "SHA256SUMS").write_bytes(f"{checksum}  {filename}\n".encode("utf-8"))


def stage_distribution(sources, stage, optional_plugins, apply_patch):
    addons = sources / "addons"
    updater = addons / "kual/koreader-ext.sh"
    if updater.is_file():
        install_updater(updater, stage / "extensions/koreader/bin/koreader-ext.sh")
    menu = addons / "kual/menu.json"
    if menu.is_file():
        shutil.copy2(menu, stage / "extensions/koreader/menu.json")
        apply_patch(addons / "kual/project-launch.patch", stage)
        if (addons / "rollback/install.sh").is_file():
            stage_rollback(addons, stage / "koreader/kindlehf-rollback")
        write_update_manifest(stage)
    optional = stage / "optional-plugins"
    for optional_plugin in optional_plugins:
        copy_plugin(sources / optional_plugin, optional / optional_plugin.name)
    simpleui_override = addons / "overrides/simpleui-clock.patch"
    if simpleui_override.is_file():
        apply_patch(simpleui_override, optional)
    legacy_license = sources / DISTRIBUTION / "ProjectTitle-LICENSE"
    if legacy_license.is_file():
        shutil.copy2(legacy_license, optional)
    shutil.copy2(sources / DISTRIBUTION / "README-KINDLE.md", stage)
