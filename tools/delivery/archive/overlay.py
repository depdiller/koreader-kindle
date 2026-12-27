"""Runtime overrides, vendored code and the native PDF wrapper."""

import json
from pathlib import Path
import shutil

import dependencies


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


def stage_overlay(sources, stage, runtime, core_commit, addons_only, apply_patch):
    addons = sources / "addons"
    if not addons_only:
        shutil.copytree(sources / runtime, stage)
        reader_patch = sources / "runtime/overrides/reader.patch"
        if not reader_patch.is_file():
            reader_patch = sources / "runtime/recovered/reader.patch"
        apply_patch(reader_patch, stage)
    for name, paths in RUNTIME_OVERRIDES.items():
        override = addons / "overrides" / name
        if not override.is_file() and name != "vocabbuilder.patch":
            continue  # Historical refs predate these runtime patches.
        if addons_only:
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
