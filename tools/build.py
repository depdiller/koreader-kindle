#!/usr/bin/env python3
"""Stage a KindleHF installation or just this project's overlay."""

import argparse
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile

import dependencies

from delivery.archive.distribution import package_distribution, stage_distribution, write_update_manifest
from delivery.archive.overlay import (
    DISTRIBUTION, IGNORED, LEGACY_OPTIONAL_PLUGINS, LEGACY_RUNTIME, LOCAL_PLUGIN_FILES,
    MUPDF_WRAPPER, PATCHED_RUNTIME_FILES, PDF_NOTE_RUNTIME, RUNTIME_OVERRIDES,
    VOCAB_BUILDER_FILES, copy_entries, copy_plugin, stage_overlay, stage_pdf_note_runtime,
)


__all__ = [
    "ROOT", "LEGACY_RUNTIME", "DISTRIBUTION", "PDF_NOTE_RUNTIME", "MUPDF_WRAPPER", "LEGACY_OPTIONAL_PLUGINS",
    "VOCAB_BUILDER_FILES", "RUNTIME_OVERRIDES", "PATCHED_RUNTIME_FILES", "IGNORED", "LOCAL_PLUGIN_FILES",
    "copy_plugin", "copy_entries", "extract_ref", "apply_patch", "stage_pdf_note_runtime",
    "write_update_manifest", "package_distribution", "main",
]


ROOT = Path(__file__).resolve().parents[1]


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


def arguments():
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
    return args, output, parser


def resolve_packages(sources, commit, worktree):
    runtime = LEGACY_RUNTIME
    core_commit = None
    plugin = Path("addons/plugins/koassistant.koplugin")
    optional_plugins = [Path("runtime/plugins") / name for name in LEGACY_OPTIONAL_PLUGINS]
    if worktree or (sources / dependencies.LOCK).is_file():
        packages = dependencies.read_lock(sources)
        dependencies.verify(sources, packages, commit)
        runtime = Path(packages["kindlehf"]["path"])
        core_commit = packages["kindlehf"]["commit"]
        plugin = Path(packages["koassistant"]["path"])
        optional_plugins = [Path(packages[name]["path"])
                            for name in ("projecttitle", "simpleui") if name in packages]
    return runtime, core_commit, plugin, optional_plugins


def main():
    args, output, parser = arguments()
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

        try:
            runtime, core_commit, plugin, optional_plugins = resolve_packages(sources, commit, args.worktree)
        except (OSError, ValueError, KeyError) as error:
            parser.error(str(error))

        stage = temp / "output"
        stage_overlay(sources, stage, runtime, core_commit, args.addons_only, apply_patch)
        if args.with_koassistant or args.distribution:
            copy_plugin(sources / plugin, stage / "koreader/plugins" / plugin.name)

        if args.distribution:
            stage_distribution(sources, stage, optional_plugins, apply_patch)

        if args.package:
            release = temp / "release"
            package_distribution(stage, release, args.package)
            release.rename(output)
        else:
            stage.rename(output)

    print(f"Staged {label} at {output}")


if __name__ == "__main__":
    main()
