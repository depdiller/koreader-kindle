#!/usr/bin/env python3
"""Check source size and ownership before either a local run or CI packaging."""

from collections import Counter
import json
from pathlib import Path
import re
import sys

from delivery.proof.contracts import PLUGIN, owner_source


ROOT = Path(__file__).resolve().parents[1]
RUNTIME = ("addons/modules/", "addons/patches/")
REGISTRY = "tools/regression/ui-surfaces.json"
SOURCES = {".lua", ".py", ".sh", ".c", ".h", ".patch", ".yml", ".yaml"}
# The plugin is loaded as a separate Lua package. Standard require searches
# dots as subdirectories but caches by the original, unnormalised name.
IMPORT = re.compile(r"""\brequire\s*\(?\s*["'](koassistant[./][a-zA-Z0-9_./-]+)["']""")
DUPLICATE = re.compile(r"""\brequire\s*\(?\s*["']koassistant_(?:ui|api)/""")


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


def plugin_errors(root, name, text, registered):
    if owner_source(name) not in registered:
        yield f"{name} needs an owner in {REGISTRY}"
    if DUPLICATE.search(text):
        yield f"{name} duplicates a plugin module, use dotted names for UI and providers"
    for module in set(IMPORT.findall(text)):
        if "/" in module or ".." in module:
            yield f"{name} imports {module}, use a single dotted module name"
        elif not (root / PLUGIN / (module.replace(".", "/") + ".lua")).is_file():
            yield f"{name} imports missing {module}"


def inspect_sources(root):
    registry = json.loads((root / REGISTRY).read_text())
    registered = {name for row in registry["surfaces"] + registry["sharedImpact"] for name in row["sources"]}
    errors = []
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
            if name.startswith(PLUGIN) and path.suffix == ".lua":
                errors.extend(plugin_errors(root, name, text, registered))
            if size > limit:
                errors.append(f"{name} has {size} lines, limit {limit}")
    return count, errors


if __name__ == "__main__":
    count, problems = inspect_sources(ROOT)
    if problems:
        sys.exit("\n".join(problems))
    print(f"Module size, shared UI imports and ownership checked across {count} sources")
