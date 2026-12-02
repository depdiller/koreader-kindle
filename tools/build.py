#!/usr/bin/env python3
"""Stage a KindleHF installation or just this project's overlay."""

import argparse
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile


ROOT = Path(__file__).resolve().parents[1]
RUNTIME = Path("runtime/kindlehf-v2025.10")
VOCAB_BUILDER = Path("koreader/plugins/vocabbuilder.koplugin/main.lua")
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--ref", default="HEAD", help="Git ref to build (default HEAD)")
    source.add_argument("--worktree", action="store_true", help="include local source edits")
    parser.add_argument("--output", type=Path, required=True, help="new staging directory")
    parser.add_argument("--addons-only", action="store_true", help="stage only customized files")
    parser.add_argument("--with-koassistant", action="store_true", help="include the separate KOAssistant plugin")
    args = parser.parse_args()
    output = args.output.resolve()
    if args.output.is_symlink() or output.exists():
        parser.error(f"output already exists: {args.output}")
    output.parent.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix=".kindle-build-", dir=output.parent) as temp:
        temp = Path(temp)
        sources = ROOT
        if args.worktree:
            label = str(ROOT)
        else:
            sources = temp / "input"
            label = extract_ref(args.ref, sources)

        stage = temp / "output"
        addons = sources / "addons"
        if args.addons_only:
            vocab = stage / VOCAB_BUILDER
            vocab.parent.mkdir(parents=True)
            shutil.copy2(sources / RUNTIME / VOCAB_BUILDER, vocab)
        else:
            shutil.copytree(sources / RUNTIME, stage)
            reader_patch = sources / "runtime/overrides/reader.patch"
            if not reader_patch.is_file():
                reader_patch = sources / "runtime/recovered/reader.patch"
            apply_patch(reader_patch, stage)
        apply_patch(addons / "overrides/vocabbuilder.patch", stage)
        copy_entries(addons / "patches", stage / "koreader/patches")
        copy_entries(addons / "icons", stage / "koreader/icons")
        if args.with_koassistant:
            plugin = "koassistant.koplugin"
            copy_plugin(addons / "plugins" / plugin, stage / "koreader/plugins" / plugin)

        stage.rename(output)

    print(f"Staged {label} at {output}")


if __name__ == "__main__":
    main()
