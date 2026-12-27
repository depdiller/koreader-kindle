"""Parse project sources and patched runtime files without installing or packaging."""

import json
import os
from pathlib import Path
import shutil

from delivery.archive.distribution import install_updater
from delivery.archive.overlay import RUNTIME_OVERRIDES
import dependencies


def patches(root):
    runtime = root / dependencies.read_lock(root)["kindlehf"]["path"]
    yield runtime, root / "runtime/overrides/reader.patch"
    overrides = root / "addons/overrides"
    for filename in RUNTIME_OVERRIDES:
        path = overrides / filename
        if path.is_file() or filename == "vocabbuilder.patch":
            yield runtime, path
    yield runtime, root / "addons/kual/project-launch.patch"
    yield root / "runtime/plugins", overrides / "simpleui-clock.patch"


def stage_patches(root, scratch, run):
    # Reuse each target on overlapping patches, in the same order as build.py.
    for source, patch in patches(root):
        targets = [line[6:] for line in patch.read_text().splitlines() if line.startswith("+++ b/")]
        if not targets:
            raise ValueError(f"No patch targets in {patch}")
        for name in targets:
            if Path(name).is_absolute() or ".." in Path(name).parts:
                raise ValueError(f"Unexpected patch target {name!r} in {patch}")
            target = scratch / name
            if not target.exists():
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(source / name, target)
        run(["patch", "-s", "-f", "-F", "0", "-p1", "-i", str(patch)], cwd=scratch)
    install_updater(root / "addons/kual/koreader-ext.sh", scratch / "koreader-ext.sh")


def parse(files, run):
    lua = []
    count = 0
    for path in files:
        if path.suffix == ".lua":
            lua.append(os.fsencode(path))
        elif path.suffix == ".py":
            compile(path.read_bytes(), str(path), "exec", dont_inherit=True)
        elif path.suffix == ".sh":
            shell = "bash" if b"bash" in path.read_bytes().split(b"\n", 1)[0] else "sh"
            run([shell, "-n", str(path)])
        elif path.suffix == ".json":
            try:
                json.loads(path.read_bytes())
            except ValueError as error:
                raise ValueError(f"{path}: {error}") from error
        else:
            continue
        count += 1
    if lua:
        run(["luajit", str(dependencies.ROOT / "tools/test-lua-sources.lua")], input=b"\0".join(lua))
    return count, len(lua)


def check_syntax(root, scratch, run):
    stage_patches(root, scratch, run)
    folders = [root / directory for directory in ("addons", "tools", ".github/actions", ".github/workflows")]
    files = (path for folder in [*folders, scratch] for path in folder.rglob("*") if path.is_file())
    count, lua = parse(files, run)
    print(f"Parsed {count} files including {lua} Lua sources", flush=True)
