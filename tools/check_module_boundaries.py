#!/usr/bin/env python3
"""Check source size and ownership before either a local run or CI packaging."""

from collections import Counter
import json
import os
from pathlib import Path
import re
import subprocess
import sys


ROOT = Path(__file__).resolve().parents[1]
PLUGIN = "addons/plugins/koassistant.koplugin/"
RUNTIME = ("addons/modules/", "addons/patches/")
LIMITS = "tools/regression/koassistant-limits.json"
REGISTRY = "tools/regression/ui-surfaces.json"
SOURCES = {".lua", ".py", ".sh", ".c", ".h", ".patch", ".yml", ".yaml"}
DUPLICATE = re.compile(r"""\brequire\s*\(?\s*["']koassistant_ui/action_(?:menu|grid)["']""")


def patch_sizes(text):
    """Charge only added lines, grouped by the upstream destination."""
    added = Counter()
    target = "(unknown)"
    header = False
    for line in text.splitlines():
        if line.startswith("--- "):
            header = True
        elif header and line.startswith("+++ "):
            target = line.split()[1]
            header = False
        elif line.startswith("+"):
            added[target] += 1
    return added


def compare_limits(limits, previous):
    return [f"{name} cannot increase its upstream limit from {previous.get(name, 240)} to {size}"
            for name, size in limits.items() if size > max(240, previous.get(name, 0))]


def previous_sizes(root, base, names):
    if not re.fullmatch(r"[a-f0-9]{40}", base):
        raise ValueError("Expected the full Git SHA of the comparison base")
    tracked = subprocess.check_output(
        ["git", "ls-tree", "-r", "--name-only", base, "--", PLUGIN], cwd=root, text=True,
    ).splitlines()
    return {name: len(subprocess.check_output(
        ["git", "show", f"{base}:{PLUGIN}{name}"], cwd=root,
    ).splitlines()) for name in names if PLUGIN + name in tracked}


def inspect_sources(root, base=None):
    registry = json.loads((root / REGISTRY).read_text())
    registered = {name for row in registry["surfaces"] + registry["sharedImpact"] for name in row["sources"]}
    limits = json.loads((root / LIMITS).read_text())
    if any(type(size) is not int or size <= 240 for size in limits.values()):
        raise ValueError(f"{LIMITS} must only list upstream files over 240 lines")
    errors = compare_limits(limits, previous_sizes(root, base, limits)) if base else []
    count = 0
    for directory in ("addons", "tools", ".github/actions", ".github/workflows"):
        for path in sorted((root / directory).rglob("*")):
            if path.suffix not in SOURCES or not path.is_file():
                continue
            count += 1
            name = path.relative_to(root).as_posix()
            text = path.read_text(encoding="utf-8")
            if path.suffix == ".patch":
                for target, added in patch_sizes(text).items():
                    if added > 200:
                        errors.append(f"{name} adds {added} lines to {target}, split out the adapter")
                continue
            limit = 240
            size = len(text.splitlines())
            if name.startswith(RUNTIME) and path.suffix == ".lua":
                limit = 200
                if name not in registered:
                    errors.append(f"{name} needs an owner in {REGISTRY}")
            if name.startswith(PLUGIN):
                limit = limits.pop(name.removeprefix(PLUGIN), limit)
                if limit > 240 and size <= 240:
                    errors.append(f"{name} no longer needs a vendor limit")
                elif size < limit and limit > 240:
                    errors.append(f"Lower the limit for {name} to {size} in {LIMITS}")
                if DUPLICATE.search(text):
                    errors.append(f"{name} duplicates a UI module, use require('koassistant_ui.action_menu') "
                                  "or require('koassistant_ui.action_grid')")
            if size > limit:
                errors.append(f"{name} has {size} lines, limit {limit}")
    errors.extend(f"Missing upstream file {name} in {LIMITS}" for name in limits)
    return count, errors


if __name__ == "__main__":
    count, problems = inspect_sources(ROOT, os.environ.get("KINDLEHF_MODULE_BASE"))
    if problems:
        sys.exit("\n".join(problems))
    print(f"Module size, shared UI imports and ownership checked across {count} sources")
