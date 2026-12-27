#!/usr/bin/env python3
"""Replay full ZIP and add-on copies against a temporary Kindle volume."""

import argparse
import hashlib
import json
from pathlib import Path
import shutil
import tempfile
from zipfile import ZipFile

from delivery.device.manual_install import verify_runbook
from regression_evidence import file_inventory
from ui_test import checked_distribution


USER_PATHS = (
    "documents/Novel.epub",
    "documents/Novel.sdr/metadata.epub.lua",
    "koreader/settings.reader.lua",
    "koreader/history.lua",
    "koreader/settings/statistics.sqlite3",
    "koreader/settings/vocabulary_builder.sqlite3",
    "koreader/settings/vocabulary_builder.sqlite3-wal",
    "koreader/settings/vocabulary_builder.sqlite3-shm",
    "koreader/plugins/koassistant.koplugin/apikeys.lua",
    "koreader/plugins/koassistant.koplugin/configuration.lua",
    "koreader/plugins/koassistant.koplugin/custom_actions.lua",
    "koreader/data/dict/custom.dict",
    "koreader/koassistant_chats/chat.md",
    "koreader/patches/299-local.lua",
    "extensions/local/menu.json",
)
MANIFEST = "KOReader-UPDATE.sha256"
MARKER = "koreader/update_once.marker"
STATE = "KOReader-INSTALL.state"


def inventory_digest(inventory):
    return hashlib.sha256(json.dumps(inventory, sort_keys=True).encode()).hexdigest()


def unpack(archive, destination):
    digest = checked_distribution(archive)
    inventory = file_inventory(archive)
    installed = {name: data for name, data in inventory.items()
                 if name.startswith(("koreader/", "extensions/koreader/"))}
    with ZipFile(archive) as source:
        manifest = source.read(MANIFEST)
        entries = [line.split("  ", 1) for line in manifest.decode("ascii").splitlines()]
        expected = {name: data[0] for name, data in installed.items() if name != MARKER}
        measured = {name: digest for digest, name in entries}
        if len(measured) != len(entries) or expected != measured:
            raise ValueError(f"{archive}: install manifest differs from the payload")
        for name, (_, mode) in installed.items():
            target = destination / name
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(source.read(name))
            target.chmod(mode)
    return digest, installed, manifest


def seed_user_files(volume):
    for name in USER_PATHS:
        path = volume / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(f"Local fixture for {name}\n", encoding="utf-8")
    return file_inventory(volume)


def verify(volume, expected):
    actual = file_inventory(volume)
    if actual != expected:
        differing = sorted(path for path in actual.keys() | expected.keys()
                           if actual.get(path) != expected.get(path))
        raise ValueError(f"Local Kindle volume differs: {differing}")
    return inventory_digest(actual)


def manual_copy(volume, stage, obsolete):
    shutil.copytree(stage, volume, dirs_exist_ok=True)
    for name in obsolete:
        (volume / name).unlink()


def install_release(volume, stage, obsolete, archive, version, *, check_partial=False):
    manual_copy(volume, stage, obsolete)
    observations = verify_runbook(volume, archive, check_partial=check_partial)
    # Publish the matching USB state only after the installed files have passed.
    digest, manifest, label = version
    record = f"{digest}  koreader-kindlehf-v{label}.zip\n".encode() + manifest
    path = volume / STATE
    path.write_bytes(record)
    state = {STATE: [hashlib.sha256(record).hexdigest(), path.stat().st_mode & 0o7777]}
    return state, observations


def replay(root, base_zip, candidate_zip, base_addons, candidate_addons):
    stages = {"base": root / "base", "candidate": root / "candidate"}
    base_sha, base, base_manifest = unpack(base_zip, stages["base"])
    candidate_sha, candidate, candidate_manifest = unpack(candidate_zip, stages["candidate"])
    addons = {"base": file_inventory(base_addons), "candidate": file_inventory(candidate_addons)}
    if any(set(overlay) - expected.keys()
           for overlay, expected in ((addons["base"], base), (addons["candidate"], candidate))):
        raise ValueError("An add-on stage contains a file absent from the corresponding full ZIP payload")
    if any(overlay[name][0] != expected[name][0] for overlay, expected in
           ((addons["base"], base), (addons["candidate"], candidate)) for name in overlay):
        raise ValueError("An add-on stage contains different bytes than the full ZIP")

    volume = root / "full-volume"
    local = seed_user_files(volume)
    if local.keys() & (base.keys() | candidate.keys()):
        raise ValueError("Fixture user files collide with packaged paths")
    base_version = (base_sha, base_manifest, "2025.10-7")
    candidate_version = (candidate_sha, candidate_manifest, "2025.10-8")
    state, initial = install_release(volume, stages["base"], (), base_zip, base_version)
    full_initial = verify(volume, local | base | state)
    state, completeness = install_release(volume, stages["candidate"], base.keys() - candidate.keys(),
                                          candidate_zip, candidate_version, check_partial=True)
    full_updated = verify(volume, local | candidate | state)
    state, restored = install_release(volume, stages["base"], candidate.keys() - base.keys(),
                                      base_zip, base_version)
    full_rollback = verify(volume, local | base | state)
    if full_initial != full_rollback or initial != restored:
        raise ValueError("Full ZIP rollback differs from initial installation")

    volume = root / "addons-volume"
    local = seed_user_files(volume)
    manual_copy(volume, stages["base"], ())
    initial_addons = verify(volume, local | base)
    addon_removed = addons["base"].keys() - addons["candidate"].keys() - candidate.keys()
    manual_copy(volume, candidate_addons, addon_removed)
    updated_tree = (base | addons["candidate"])
    for name in addon_removed:
        del updated_tree[name]
    updated_addons = verify(volume, local | updated_tree)
    addon_extra = addons["candidate"].keys() - base.keys()
    manual_copy(volume, base_addons, addon_extra)
    # A newly overlaid path can have existed in the original full package.
    # Restore its base bytes even if the historical add-on layer omitted it.
    for name in (addons["candidate"].keys() & base.keys()) - addons["base"].keys():
        shutil.copy2(stages["base"] / name, volume / name)
    # The full package records normalized ZIP modes. Restore those after replaying a directory copy.
    for name in addons["base"]:
        (volume / name).chmod(base[name][1])
    rolled_back_addons = verify(volume, local | base)
    if initial_addons != rolled_back_addons:
        raise ValueError("Add-on rollback differs from initial installation")
    return {
        "base_zip_sha256": base_sha, "candidate_zip_sha256": candidate_sha,
        "user_paths": sorted(local),
        "completeness": {"candidate": completeness, "rollback": restored},
        "full": {"initial": full_initial, "updated": full_updated, "rollback": full_rollback,
                 "removed_on_rollback": sorted(candidate.keys() - base.keys())},
        "addons-only": {"initial": initial_addons, "updated": updated_addons, "rollback": rolled_back_addons,
                        "removed_on_rollback": sorted(addon_extra)},
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for side in ("base", "candidate"):
        parser.add_argument(f"--{side}-zip", required=True, type=Path)
        parser.add_argument(f"--{side}-addons", required=True, type=Path)
    args = parser.parse_args()
    try:
        with tempfile.TemporaryDirectory(prefix="kindlehf-manual-install-") as directory:
            result = replay(Path(directory), args.base_zip, args.candidate_zip, args.base_addons, args.candidate_addons)
        print(json.dumps(result, indent=2))
    except (OSError, ValueError) as error:
        parser.exit(1, f"Manual copy replay failed: {error}\n")


if __name__ == "__main__":
    main()
