#!/usr/bin/env python3
"""Compare native KOReader controls with and without the KindleHF overlay."""

import argparse
import json
from pathlib import Path


def snapshot(directory, suffix=""):
    prefix = "native-controls" + suffix
    names = {"PNG": ".png", "paint geometry": ".tsv", "input": "-input.tsv"}
    return {key: (directory / (prefix + extension)).read_bytes() for key, extension in names.items()}


def differences(base, candidate):
    return {key for key, content in base.items() if candidate[key] != content}


def check(stock, project):
    native = json.loads((stock / "profile.json").read_text())
    overlay = json.loads((project / "profile.json").read_text())
    if native["menu_design"] != "stock" or overlay["menu_design"] != "project":
        raise ValueError("Expected stock and project snapshots, in that order")
    for key in ("profile", "width", "height", "dpi", "arch", "core", "appimage_sha256", "legacy_russian_ui"):
        if native[key] != overlay[key]:
            raise ValueError(f"Native controls were captured with different {key}")

    clean = snapshot(stock)
    if diffs := differences(clean, snapshot(project)):
        raise ValueError(f"Native controls changed with the overlay: {', '.join(sorted(diffs))}")

    shifted = snapshot(stock, "-shift")
    if differences(clean, shifted) != {"PNG", "paint geometry"}:
        raise ValueError("The text-shift probe must change the PNG and paint geometry only")
    expected = clean["paint geometry"].decode().splitlines()
    for index, row in enumerate(expected):
        fields = row.split("\t")
        if fields[:2] == ["paint", "start"]:
            fields[2] = str(int(fields[2]) + 2)
            expected[index] = "\t".join(fields)
            break
    else:
        raise ValueError("The text-shift probe has no start-aligned label")
    if shifted["paint geometry"].decode().splitlines() != expected:
        raise ValueError("The text-shift probe changed the wrong geometry")
    print(f"Native controls match on {native['profile']}; the text-shift probe changed paint and pixels only")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stock", type=Path)
    parser.add_argument("project", type=Path)
    args = parser.parse_args()
    try:
        check(args.stock, args.project)
    except (OSError, ValueError, KeyError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
