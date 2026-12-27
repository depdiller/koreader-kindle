#!/usr/bin/env python3
"""Replay packaging and measure override order and file contents after each layer."""

import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import stat
import subprocess
import sys
import tempfile
from unittest.mock import patch
from zipfile import ZipFile

import build
from regression_evidence import file_inventory, git

HISTORICAL = "04b59cd78596f1b111e98ad3d68939b9c46a0dd7"
READER = "runtime/overrides/reader.patch"
RECOVERED = "runtime/recovered/reader.patch"
SUBPROCESS = "addons/overrides/ffi-subprocess.patch"
SIDECAR = "addons/overrides/sidecar-copy.patch"
FFI = "koreader/ffi/util.lua"
OVERRIDES = (
    "vocabbuilder.patch", "ffi-subprocess.patch", "sidecar-copy.patch", "reader-menu-widgets.patch",
    "dictionary-edit-button.patch", "quote-background.patch", "pdf-note-transaction.patch", "cover-screenshot.patch",
)
VARIANTS = {
    "full": (),
    "addons-only": ("--addons-only", "--with-koassistant"),
    "distribution": ("--distribution", "--package", "kindle.zip"),
}


def fingerprint(file):
    if file.is_file():
        return [build.dependencies.sha256(file), stat.S_IMODE(file.stat().st_mode)]
    return None


def source_bytes(ref, name):
    return git("show", f"{ref}:{name}")


def expected_patches(ref, variant):
    sources = set(git("ls-tree", "-r", "--name-only", ref, "runtime", "addons").decode().splitlines())
    reader = RECOVERED if ref == HISTORICAL else READER
    order = [] if variant == "addons-only" else [reader]
    order.extend(name for item in OVERRIDES if (name := f"addons/overrides/{item}") in sources)
    if variant == "distribution":
        order.extend(name for name in ("addons/kual/project-launch.patch", "addons/overrides/simpleui-clock.patch")
                     if name in sources)
    return order


def manifest(zip_path, inventory):
    with ZipFile(zip_path) as bundle:
        lines = bundle.read("KOReader-UPDATE.sha256").decode("ascii").splitlines()
    paths = (name for name in inventory if name.startswith(("koreader/", "extensions/koreader/"))
             and name != "koreader/update_once.marker")
    expected = [f"{inventory[name][0]}  {name}" for name in sorted(paths, key=PurePosixPath)]
    if lines != expected:
        raise ValueError(f"{zip_path}: manifest entries differ from the actual archive inventory")


def measure_build(ref, variant, output):
    trace = []
    apply = build.apply_patch

    def apply_with_measurement(patch_file, destination):
        _, input_dir, *source = patch_file.relative_to(output.parent).parts
        if input_dir != "input":
            raise ValueError(f"{patch_file}: override is outside the extracted revision")
        label = Path(*source).as_posix()
        prefix = "optional-plugins/" if destination.name == "optional-plugins" else ""
        names = sorted({line.removeprefix("+++ b/").split("\t", 1)[0]
                        for line in patch_file.read_text().splitlines() if line.startswith("+++ b/")})
        if not names:
            raise ValueError(f"{label}: no named patch targets")
        targets = {prefix + name: destination / name for name in names}
        before = {name: fingerprint(file) for name, file in targets.items()}
        apply(patch_file, destination)
        after = {name: fingerprint(file) for name, file in targets.items()}
        if before == after or any(value is None for value in after.values()):
            raise ValueError(f"{label}: override did not produce its target")
        trace.append({"source": label, "sha256": build.dependencies.sha256(patch_file),
                      "before": before, "after": after})

    with patch.object(build, "apply_patch", apply_with_measurement), patch.object(
            sys, "argv", ["tools/build.py", "--ref", ref, *VARIANTS[variant], "--output", str(output)]):
        build.main()
    if [step["source"] for step in trace] != expected_patches(ref, variant):
        raise ValueError(f"{ref} ({variant}): runtime override order changed")
    for step in trace:
        if step["sha256"] != hashlib.sha256(source_bytes(ref, step["source"])).hexdigest():
            raise ValueError(f"{ref}: patch bytes differ from Git: {step['source']}")

    archive = output / "kindle.zip" if variant == "distribution" else None
    inventory = file_inventory(archive or output)
    final = {}
    for step in trace:
        for name, value in step["before"].items():
            if name in final and value != final[name]:
                raise ValueError(f"{ref} ({variant}): composed target did not receive the previous version: {name}")
        final.update(step["after"])
    for name, (digest, mode) in final.items():
        package_mode = 0o755 if mode & stat.S_IXUSR else 0o644
        expected = [digest, package_mode if archive else mode]
        if inventory[name] != expected:
            raise ValueError(f"{ref} ({variant}): changed target differs in the staged payload: {name}")
    report = {"trace": trace, "files": len(inventory)}
    if archive:
        manifest(archive, inventory)
        report["distribution_sha256"] = build.dependencies.sha256(archive)
    if ref != HISTORICAL:
        layers = [step for step in trace if FFI in step["before"]]
        if [step["source"] for step in layers] != [SUBPROCESS, SIDECAR]:
            raise ValueError(f"{ref} ({variant}): missing or reordered ffi/util.lua layers")
        version = json.loads(source_bytes(ref, "runtime/dependencies.json"))["kindlehf"]["path"]
        upstream = source_bytes(ref, f"{version}/{FFI}")
        if hashlib.sha256(upstream).hexdigest() != layers[0]["before"][FFI][0]:
            raise ValueError(f"{ref} ({variant}): first ffi override did not read the pinned runtime")
        ffi_digest, ffi_mode = inventory[FFI]
        report["ffi"] = [ffi_digest, bool(ffi_mode & stat.S_IXUSR)]
    return report


def run(builds, base, candidate, root):
    measurements = {}
    for side, ref in (("base", base), ("candidate", candidate)):
        reports = {variant: measure_build(ref, variant, builds / f"{side}-{variant}") for variant in VARIANTS}
        if len({tuple(report["ffi"]) for report in reports.values()}) != 1:
            raise ValueError(f"{ref}: composed ffi/util.lua differs across installation variants")
        measurements[side] = {"revision": ref, "builds": reports}
    historical = measure_build(HISTORICAL, "full", builds / "historical-full")
    if not any(step["source"] == RECOVERED and "koreader/reader.lua" in step["after"] for step in historical["trace"]):
        raise ValueError("Historical reader.patch fallback was not applied to reader.lua")
    for side, result in measurements.items():
        result["historical"] = {"revision": HISTORICAL, **historical}
        (root / f"{side}-composition.json").write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", required=True)
    parser.add_argument("--candidate", required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="kindle-build-composition-") as work:
        run(Path(work).resolve(), args.base, args.candidate, args.output)


if __name__ == "__main__":
    main()
