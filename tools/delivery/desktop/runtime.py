"""Match patched desktop files to pinned runtime and native binaries."""

import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import zipfile

import build
import dependencies

from .workspace import git, install_profile_overlay, stage_optional_plugin


def verify_runtime(args, source, core, application, staged, previous):
    runtime_files = {}
    for path in build.PATCHED_RUNTIME_FILES:
        relative = path.relative_to("koreader")
        if not staged or not any((overlay / relative).is_file() for overlay in (previous, staged) if overlay):
            continue
        original = Path(core["path"]) / path
        expected = ((build.ROOT / original).read_bytes() if args.worktree
                    else git("show", f"{source}:{original.as_posix()}"))
        if previous:
            earlier = git("show", f"{args.upgrade_from}:{original.as_posix()}")
            if earlier != expected:
                raise ValueError(f"Baseline and candidate runtime bases differ for {relative}")
        desktop = application / relative
        if desktop.read_bytes() != expected:
            raise ValueError(f"Desktop {relative} differs from the patch's KindleHF base")
        runtime_files[relative] = expected
    return runtime_files


def native_wrappers_for(args, source, core, library, staged, previous, architecture):
    native_wrappers = {}
    for overlay, ref in ((previous, args.upgrade_from), (staged, source)):
        if not overlay or not (overlay / build.MUPDF_WRAPPER).is_file():
            continue
        def source_bytes(relative):
            if args.worktree and overlay == staged:
                return (build.ROOT / relative).read_bytes()
            return git("show", f"{ref}:{relative.as_posix()}")

        folder = build.PDF_NOTE_RUNTIME
        native_lock = json.loads(source_bytes(folder / "lock.json"))
        pin = native_lock["targets"].get(architecture)
        if not pin or native_lock["koreader_commit"] != core["commit"]:
            raise ValueError("No matching desktop build of the PDF note wrapper")
        if dependencies.sha256(library) != pin["stock_sha256"]:
            raise ValueError("AppImage MuPDF differs from the PDF note native build lock")
        data = source_bytes(folder / architecture / library.name)
        if hashlib.sha256(data).hexdigest() != pin["binary_sha256"]:
            raise ValueError("Desktop MuPDF differs from the PDF note native build lock")
        native_wrappers[overlay] = data
    return native_wrappers


def prepare_runtime(args, source, core, application, staged, previous, metadata, output):
    runtime_files = verify_runtime(args, source, core, application, staged, previous)
    library = application / build.MUPDF_WRAPPER
    native_wrappers = native_wrappers_for(args, source, core, library, staged, previous, metadata["arch"])
    if staged in native_wrappers:
        metadata["pdf_note_wrapper_sha256"] = hashlib.sha256(native_wrappers[staged]).hexdigest()
        (output / "profile.json").write_text(json.dumps(metadata, indent=2) + "\n")

    original_library = library.read_bytes() if native_wrappers else None

    def install_runtime(overlay):
        if original_library is not None:
            library.write_bytes(native_wrappers.get(overlay, original_library))
        for relative, expected in runtime_files.items():
            target = overlay / relative
            (application / relative).write_bytes(target.read_bytes() if target.is_file() else expected)

    return install_runtime


def install_plugins(args, source, plugins, log):
    pins = (dependencies.read_lock(build.ROOT) if args.worktree
            else json.loads(git("show", f"{source}:{dependencies.LOCK.as_posix()}")))
    optional_plugins = ("simpleui", "projecttitle") if "projecttitle" in pins else ("simpleui",)
    for name in optional_plugins:
        relative = Path(pins[name]["path"])
        if args.distribution_zip:
            with zipfile.ZipFile(args.distribution_zip) as archive:
                stage_optional_plugin(archive, relative.name, plugins)
        elif args.worktree:
            shutil.copytree(build.ROOT / relative, plugins / relative.name)
        else:
            archive = subprocess.check_output(["git", "archive", source, relative.as_posix()], cwd=build.ROOT)
            subprocess.run(["tar", "-xf", "-", "-C", str(plugins),
                            "--strip-components", str(len(relative.parts) - 1)],
                           input=archive, check=True)
    if args.library_layout == "legacy-manual":
        if "projecttitle" in pins:
            raise ValueError("legacy-manual requires a ref after the removal of Project: Title")
        relative = Path("runtime/plugins/projecttitle.koplugin")
        archive = git("archive", "d5eb81b^", relative.as_posix())
        subprocess.run(["tar", "-xf", "-", "-C", str(plugins),
                        "--strip-components", str(len(relative.parts) - 1)],
                       input=archive, check=True)
    if not args.distribution_zip:
        relative = Path("addons/overrides/simpleui-clock.patch")
        patch = ((build.ROOT / relative).read_bytes() if args.worktree
                 else git("show", f"{source}:{relative.as_posix()}"))
        subprocess.run(["patch", "-p1", "--batch"], input=patch, cwd=plugins,
                       stdout=log, stderr=subprocess.STDOUT, check=True)
    return pins


def prepare_home(workspace, staged, previous, standalone_plugin, install_runtime):
    home = workspace / "profile"
    home.mkdir()
    if staged:
        initial = previous or staged
        install_runtime(initial)
        install_profile_overlay(home, initial)
    else:
        (home / "patches").mkdir()
    if previous:
        (home / "patches/local-configuration.txt").write_text("local user file\n")
    plugins = home / "plugins"
    if standalone_plugin:
        shutil.copytree(standalone_plugin, plugins / standalone_plugin.name)
    return home
