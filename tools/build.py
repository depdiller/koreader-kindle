#!/usr/bin/env python3
"""Stage a KindleHF installation or just this project's overlay."""

import argparse
import json
from pathlib import Path
import shutil
import stat
import subprocess
import tarfile
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

import dependencies


ROOT = Path(__file__).resolve().parents[1]
LEGACY_RUNTIME = Path("runtime/kindlehf-v2025.10")
DISTRIBUTION = Path("runtime/distribution")
PDF_NOTE_RUNTIME = Path("addons/native/pdf-note")
MUPDF_WRAPPER = Path("libs/libwrap-mupdf.so")
LEGACY_OPTIONAL_PLUGINS = ("projecttitle.koplugin", "simpleui.koplugin")
VOCAB_BUILDER_FILES = (
    Path("koreader/plugins/vocabbuilder.koplugin/main.lua"),
    Path("koreader/plugins/vocabbuilder.koplugin/db.lua"),
    Path("koreader/frontend/apps/cloudstorage/cloudstorage.lua"),
    Path("koreader/frontend/apps/cloudstorage/dropbox.lua"),
    Path("koreader/frontend/apps/cloudstorage/webdav.lua"),
    Path("koreader/frontend/apps/cloudstorage/syncservice.lua"),
    Path("koreader/frontend/apps/cloudstorage/webdavapi.lua"),
    Path("koreader/frontend/apps/cloudstorage/dropboxapi.lua"),
    Path("koreader/frontend/ui/widget/button.lua"),
    Path("koreader/frontend/ui/widget/buttontable.lua"),
)
RUNTIME_OVERRIDES = {
    "vocabbuilder.patch": VOCAB_BUILDER_FILES,
    "ffi-subprocess.patch": (Path("koreader/ffi/util.lua"),),
    "sidecar-copy.patch": (
        Path("koreader/ffi/util.lua"),
        Path("koreader/frontend/docsettings.lua"),
        Path("koreader/frontend/util.lua"),
    ),
    # Kept to reproduce earlier design-audit revisions via --ref.
    "reader-menu-widgets.patch": (
        Path("koreader/frontend/ui/widget/dictquicklookup.lua"),
        Path("koreader/frontend/ui/widget/sortwidget.lua"),
    ),
    "dictionary-edit-button.patch": (
        Path("koreader/frontend/ui/widget/dictquicklookup.lua"),
        Path("koreader/frontend/apps/reader/modules/readerdictionary.lua"),
    ),
    "quote-background.patch": (
        Path("koreader/frontend/ui/widget/scrollhtmlwidget.lua"),
        Path("koreader/frontend/ui/widget/scrolltextwidget.lua"),
        Path("koreader/frontend/ui/widget/textviewer.lua"),
    ),
    "pdf-note-transaction.patch": (
        Path("koreader/frontend/document/pdfdocument.lua"),
        Path("koreader/frontend/apps/reader/modules/readerbookmark.lua"),
    ),
    "cover-screenshot.patch": (
        Path("koreader/frontend/apps/filemanager/filemanagerbookinfo.lua"),
        Path("koreader/frontend/document/document.lua"),
        Path("koreader/frontend/document/koptinterface.lua"),
        Path("koreader/frontend/document/pdfdocument.lua"),
        Path("koreader/frontend/ui/widget/screenshoter.lua"),
    ),
}
PATCHED_RUNTIME_FILES = tuple(dict.fromkeys(path for paths in RUNTIME_OVERRIDES.values() for path in paths))
IGNORED = shutil.ignore_patterns(
    ".git", ".claude", ".DS_Store", "__pycache__",
)

LOCAL_PLUGIN_FILES = {"apikeys.lua", "configuration.lua", "custom_actions.lua", "behaviors", "domains"}


def copy_plugin(source, destination):
    def ignore(path, names):
        ignored = IGNORED(path, names)
        if Path(path) == source:
            ignored.update(LOCAL_PLUGIN_FILES.intersection(names))
        return ignored

    shutil.copytree(source, destination, ignore=ignore)


def copy_entries(source, destination):
    destination.mkdir(parents=True, exist_ok=True)
    for entry in source.iterdir():
        shutil.copy2(entry, destination / entry.name)


def extract_ref(ref, destination):
    commit = subprocess.check_output(
        ["git", "rev-parse", "--verify", "--end-of-options", ref + "^{commit}"],
        cwd=ROOT, text=True,
    ).strip()
    with subprocess.Popen(
        ["git", "archive", "--format=tar", commit, "addons", "runtime"],
        cwd=ROOT, stdout=subprocess.PIPE,
    ) as archive:
        with tarfile.open(fileobj=archive.stdout, mode="r|") as files:
            for entry in files:
                target = destination / entry.name
                if not target.resolve().is_relative_to(destination.resolve()):
                    raise ValueError(f"Unexpected path in archive: {entry.name}")
                if entry.isdir():
                    target.mkdir(parents=True, exist_ok=True)
                elif entry.isfile():
                    target.parent.mkdir(parents=True, exist_ok=True)
                    with files.extractfile(entry) as source, target.open("wb") as file:
                        shutil.copyfileobj(source, file)
                    target.chmod(entry.mode & 0o777)
                else:
                    raise ValueError(f"Unexpected entry type: {entry.name}")
        if archive.wait():
            raise subprocess.CalledProcessError(archive.returncode, archive.args)
    return commit


def apply_patch(patch_file, destination):
    subprocess.run(
        ["patch", "-f", "-F", "0", "-p1", "-i", str(patch_file)],
        cwd=destination, check=True,
    )


def stage_pdf_note_runtime(sources, runtime, stage, core_commit):
    native = sources / PDF_NOTE_RUNTIME
    patch = sources / "addons/overrides/pdf-note-transaction.patch"
    module = sources / "addons/modules/kindlehf/pdf/note-contents.lua"
    lock_path = native / "lock.json"
    notices = native / "MUPDF-NOTICES.txt"
    if not any(path.exists() for path in (patch, module, native)):
        return  # Historical refs ship the upstream wrapper.
    if not all(path.is_file() for path in (patch, module, lock_path)):
        raise ValueError("Incomplete PDF note runtime overlay")
    lock = json.loads(lock_path.read_text())
    if lock["koreader_commit"] != core_commit:
        raise ValueError("PDF note wrapper and KindleHF runtime use different upstream revisions")
    for filename in ("note-transaction.c", "note-transaction.h"):
        if dependencies.sha256(native / filename) != lock["source_sha256"][filename]:
            raise ValueError(f"{filename} differs from the PDF note native build lock")
    arm = lock["targets"]["kindlehf"]
    original = sources / runtime / "koreader" / MUPDF_WRAPPER
    replacement = native / "kindlehf" / MUPDF_WRAPPER.name
    if dependencies.sha256(original) != arm["stock_sha256"]:
        raise ValueError("Stock KindleHF MuPDF differs from the PDF note native build lock")
    if dependencies.sha256(replacement) != arm["binary_sha256"]:
        raise ValueError("Rebuilt KindleHF MuPDF differs from the PDF note native build lock")
    target = stage / "koreader" / MUPDF_WRAPPER
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(replacement, target)
    if "notices_sha256" in lock:
        if not notices.is_file() or dependencies.sha256(notices) != lock["notices_sha256"]:
            raise ValueError("MuPDF attribution differs from the native build lock")
        shutil.copy2(notices, stage / "koreader")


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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--ref", default="HEAD", help="Git ref to build (default HEAD)")
    source.add_argument("--worktree", action="store_true", help="include local source edits")
    parser.add_argument("--output", type=Path, required=True, help="new staging directory")
    parser.add_argument("--addons-only", action="store_true", help="stage only customized files")
    plugins = parser.add_mutually_exclusive_group()
    plugins.add_argument("--with-koassistant", action="store_true", help="include the KOAssistant plugin")
    plugins.add_argument("--distribution", action="store_true", help="stage the full release with KOAssistant and optional plugins")
    parser.add_argument("--package", metavar="FILENAME.zip",
                        help="write the full distribution ZIP and SHA256SUMS instead of an unpacked directory")
    args = parser.parse_args()
    if args.package and not args.distribution:
        parser.error("--package requires --distribution")
    if args.package and (not args.package.endswith(".zip")
                         or Path(args.package).name != args.package
                         or not all(char.isascii() and (char.isalnum() or char in "-_.") for char in args.package)):
        parser.error("--package requires a ZIP filename without a directory")
    if args.distribution and args.addons_only:
        parser.error("--distribution requires the full installation")
    output = args.output.resolve()
    if args.output.is_symlink() or output.exists():
        parser.error(f"output already exists: {args.output}")
    output.parent.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix=".kindle-build-", dir=output.parent) as temp:
        temp = Path(temp)
        sources = ROOT
        commit = None
        if args.worktree:
            label = str(ROOT)
        else:
            sources = temp / "input"
            commit = extract_ref(args.ref, sources)
            label = commit

        runtime = LEGACY_RUNTIME
        core_commit = None
        plugin = Path("addons/plugins/koassistant.koplugin")
        optional_plugins = [Path("runtime/plugins") / name for name in LEGACY_OPTIONAL_PLUGINS]
        if args.worktree or (sources / dependencies.LOCK).is_file():
            try:
                packages = dependencies.read_lock(sources)
                dependencies.verify(sources, packages, commit)
                runtime = Path(packages["kindlehf"]["path"])
                core_commit = packages["kindlehf"]["commit"]
                plugin = Path(packages["koassistant"]["path"])
                optional_plugins = [Path(packages[name]["path"])
                                    for name in ("projecttitle", "simpleui") if name in packages]
            except (OSError, ValueError, KeyError) as error:
                parser.error(str(error))

        stage = temp / "output"
        addons = sources / "addons"
        if not args.addons_only:
            shutil.copytree(sources / runtime, stage)
            reader_patch = sources / "runtime/overrides/reader.patch"
            if not reader_patch.is_file():
                reader_patch = sources / "runtime/recovered/reader.patch"
            apply_patch(reader_patch, stage)
        for name, paths in RUNTIME_OVERRIDES.items():
            override = addons / "overrides" / name
            if not override.is_file() and name != "vocabbuilder.patch":
                continue  # Historical refs predate these runtime patches.
            if args.addons_only:
                patch_lines = set(override.read_text().splitlines())
                for path in paths:
                    if f"+++ b/{path.as_posix()}" in patch_lines:
                        target = stage / path
                        if not target.is_file():
                            target.parent.mkdir(parents=True, exist_ok=True)
                            shutil.copy2(sources / runtime / path, target)
            apply_patch(override, stage)
        stage_pdf_note_runtime(sources, runtime, stage, core_commit)
        copy_entries(addons / "patches", stage / "koreader/patches")
        modules = addons / "modules" / "kindlehf"
        if modules.is_dir():
            shutil.copytree(modules, stage / "koreader/patches/kindlehf", ignore=IGNORED)
        copy_entries(addons / "icons", stage / "koreader/icons")
        if args.with_koassistant or args.distribution:
            copy_plugin(sources / plugin, stage / "koreader/plugins" / plugin.name)

        if args.distribution:
            updater = addons / "kual/koreader-ext.sh"
            if updater.is_file():
                shutil.copy2(updater, stage / "extensions/koreader/bin/koreader-ext.sh")
            menu = addons / "kual/menu.json"
            if menu.is_file():
                shutil.copy2(menu, stage / "extensions/koreader/menu.json")
                apply_patch(addons / "kual/project-launch.patch", stage)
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

        if args.package:
            release = temp / "release"
            package_distribution(stage, release, args.package)
            release.rename(output)
        else:
            stage.rename(output)

    print(f"Staged {label} at {output}")


if __name__ == "__main__":
    main()
