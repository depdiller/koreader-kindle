"""Compare and independently verify exact file names, digests and modes."""

import json
import re
import stat
import zipfile

from compare_install import sha256 as sha256_stream
import dependencies

from .contracts import INVENTORY_VARIANTS
from .inputs import INSTALL_DELTA, file_stamp, read_json, safe_relative


def file_inventory(path):
    """Record the exact file names, byte digests and permission bits."""
    inventory = {}
    if path.is_dir():
        for entry in path.rglob("*"):
            if entry.is_symlink():
                raise ValueError(f"Symlink in inventory: {entry}")
            if entry.is_file():
                relative = entry.relative_to(path).as_posix()
                inventory[relative] = [dependencies.sha256(entry), stat.S_IMODE(entry.stat().st_mode)]
    else:
        with zipfile.ZipFile(path) as archive:
            for entry in archive.infolist():
                if entry.is_dir():
                    continue
                name = safe_relative(entry.filename).as_posix()
                mode = entry.external_attr >> 16
                if name in inventory or not stat.S_ISREG(mode):
                    raise ValueError(f"Duplicate or non-regular entry in {path}: {name}")
                with archive.open(entry) as stream:
                    digest = sha256_stream(stream)
                inventory[name] = [digest, stat.S_IMODE(mode)]
    if not inventory:
        raise ValueError(f"Empty file inventory: {path}")
    return inventory


def read_file_inventory(path):
    inventory = read_json(path)
    if not isinstance(inventory, dict) or not inventory:
        raise ValueError(f"Empty or invalid file inventory: {path}")
    for name, metadata in inventory.items():
        safe_relative(name)
        if (not isinstance(metadata, list) or len(metadata) != 2 or not isinstance(metadata[0], str)
                or re.fullmatch(r"[a-f0-9]{64}", metadata[0]) is None
                or type(metadata[1]) is not int or not 0 <= metadata[1] <= 0o7777):
            raise ValueError(f"Invalid digest or mode in {path} for {name}")
    return inventory


def verify_inventory_delta(before, after, allowed, label):
    actual = {name for name in before.keys() | after.keys() if before.get(name) != after.get(name)}
    for name in allowed:
        safe_relative(name)
        if name in before and name not in after:
            raise ValueError(f"Unexpected removal from {label}: {name}")
        if name in before and before[name][1] != after[name][1]:
            raise ValueError(f"Unexpected mode change in {label}: {name}")
        if name not in before and name in after and label == "addons-only" and name == "koreader/libs/libwrap-mupdf.so":
            if after[name][1] not in (0o755, 0o775):
                raise ValueError(f"Unexpected library mode in {label}: {name}")
        elif name not in before and name in after and after[name][1] & 0o7111:
            raise ValueError(f"Unexpected executable or special mode in {label}: {name}")
    if actual != allowed:
        raise ValueError(f"Wrong inventory delta for {label}. "
                         f"Unexpected: {sorted(actual - allowed)}. Absent: {sorted(allowed - actual)}")


def write_inventory_evidence(base, candidate, before, after, variant, entries, destination, root):
    def describe(path):
        return {"path": path.resolve(strict=True).relative_to(root).as_posix(),
                "sha256": dependencies.sha256(path)}

    def write_json(path, value):
        path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n", encoding="utf-8")
        return path

    root = root.resolve(strict=True)
    destination = destination.resolve()
    destination.relative_to(root)
    destination.mkdir(parents=True, exist_ok=True)
    if variant != "distribution":
        base = write_json(destination / f"{variant}-base.json", before)
        candidate = write_json(destination / f"{variant}-candidate.json", after)
    inputs = {"base": describe(base), "candidate": describe(candidate)}
    comparison = write_json(destination / f"{variant}-comparison.json", inputs)
    write_json(destination / f"{variant}-item.json",
               {"variant": variant, "allowed_paths": sorted(entries), "comparison": describe(comparison)})
    return {side: descriptor["sha256"] for side, descriptor in inputs.items()}


def compare_package_inventory(base, candidate, rules, variant, destination=None, evidence_root=None):
    if set(rules) != INVENTORY_VARIANTS:
        raise ValueError("Inventory rules must list all three packaging variants")
    entries = rules[variant]
    if not isinstance(entries, list) or not all(isinstance(name, str) for name in entries):
        raise ValueError(f"Invalid inventory rules for {variant}")
    if len(set(entries)) != len(entries):
        raise ValueError(f"Duplicate paths in {variant} inventory rules")
    if any(path.is_file() != (variant == "distribution") for path in (base, candidate)):
        raise ValueError("Compare ZIPs for distribution or staged directories for full/addons-only")
    archives = {"base": base, "candidate": candidate} if variant == "distribution" else {}
    stamps = {path: file_stamp(path) for path in archives.values()}
    before, after = file_inventory(base), file_inventory(candidate)
    verify_inventory_delta(before, after, set(entries), variant)
    if destination:
        digests = write_inventory_evidence(base, candidate, before, after, variant, entries, destination, evidence_root)
    else:
        digests = {side: dependencies.sha256(path) for side, path in archives.items()}
    report = {"variant": variant, "files_before": len(before), "files_after": len(after),
              "changes": {name: {"base": before.get(name), "candidate": after.get(name)}
                          for name in sorted(entries)}}
    if archives:
        if any(file_stamp(path) != stamp for path, stamp in stamps.items()):
            raise ValueError("Distribution changed during inventory")
        report["distribution_sha256"] = digests
    return report


def verify_inventory(evidence, artifacts, zip_digests, rules=None):
    if rules is None:
        rules = read_json(INSTALL_DELTA)
    seen = set()
    for item in evidence.get("inventory_delta", []):
        variant = item["variant"]
        if variant in seen:
            raise ValueError(f"Duplicate inventory variant: {variant}")
        seen.add(variant)
        report = read_json(artifacts.check(item["comparison"]))
        if set(report) != {"base", "candidate"}:
            raise ValueError(f"Invalid inventory comparison for {variant}")
        for side in report:
            descriptor = report[side]
            if set(descriptor) != {"path", "sha256"}:
                raise ValueError(f"Invalid {side} inventory descriptor for {variant}")
            if variant == "distribution" and zip_digests and descriptor["sha256"] != zip_digests[side]:
                raise ValueError(f"Inventory references a different {side} distribution")
        before, after = (read_file_inventory(artifacts.check(report[side])) if variant != "distribution"
                         else file_inventory(artifacts.check(report[side])) for side in ("base", "candidate"))
        allowed = set(rules[variant])
        if allowed != set(item["allowed_paths"]):
            raise ValueError(f"Inventory allowed paths differ from the checked-in rules for {variant}")
        verify_inventory_delta(before, after, allowed, variant)
    if evidence["phase"] == "release" and seen != INVENTORY_VARIANTS:
        raise ValueError(f"Release requires inventory for all variants: {', '.join(sorted(INVENTORY_VARIANTS - seen))}")
