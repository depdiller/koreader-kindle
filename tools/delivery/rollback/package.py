"""Build the USB-only extension from exact, independently released packages."""
from dataclasses import dataclass
from hashlib import sha256
from io import BytesIO
import json
from pathlib import Path
import re
import stat
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo

ROOT = Path(__file__).resolve().parents[3]
KUAL = ROOT / "addons/kual"
SOURCE = ROOT / "addons/rollback"
FOLDER = "extensions/kindlehf-rollback"
MANIFEST = "KOReader-UPDATE.sha256"
# Allow only this reviewed pair. Both use journal v1 and Vocabulary 20261214.
RELEASES = {
    "39": "0cc8813bf1cfedea59f961af204fa57364d445858fb0faae8e7a1bafbca0a338",
    "40": "a0c9691c643878dd5c0f4616c0ff78ea93bef1b8260349bb086b749808e945a8",
}


def digest(data):
    return sha256(data).hexdigest()


def pack(files, scripts=()):
    output = BytesIO()
    with ZipFile(output, "w") as archive:
        for name, data in sorted(files.items()):
            item = ZipInfo(name)
            item.create_system = 3
            mode = 0o755 if name in scripts else 0o644
            item.external_attr = (stat.S_IFREG | mode) << 16
            archive.writestr(item, data, compress_type=ZIP_DEFLATED)
    return output.getvalue()


@dataclass
class Release:
    number: str
    state: bytes
    manifest: bytes
    hashes: dict
    archive: ZipFile

    @classmethod
    def load(cls, number, blob):
        if digest(blob) != RELEASES[number]:
            raise ValueError(f"Expected the official KindleHF 2025.10-{number} ZIP")
        archive = ZipFile(BytesIO(blob))
        entries = archive.infolist()
        if len({item.filename.lower() for item in entries}) != len(entries):
            raise ValueError("Duplicate ZIP path")
        manifest = archive.read(MANIFEST)
        hashes = {}
        for line in manifest.decode("ascii").splitlines():
            checksum, path = line.split("  ")
            if (not re.fullmatch(r"(koreader|extensions/koreader)/[a-zA-Z0-9._@+/-]+", path)
                    or set(path.split("/")) & {"", ".", ".."} or path in hashes
                    or not stat.S_ISREG(archive.getinfo(path).external_attr >> 16)
                    or digest(archive.read(path)) != checksum):
                raise ValueError(f"Invalid managed file {path}")
            hashes[path] = checksum
        required = {p for p in archive.namelist() if p.startswith(("koreader/", "extensions/koreader/"))
                    and p != "koreader/update_once.marker"}
        if required != hashes.keys():
            raise ValueError("Incomplete installation manifest")
        header = f"{RELEASES[number]}  koreader-kindlehf-v2025.10-{number}.zip\n".encode()
        return cls(number, header + manifest, manifest, hashes, archive)


DB = "koreader/plugins/vocabbuilder.koplugin/db.lua"
SYNC_FILES = {
    DB, "koreader/plugins/vocabbuilder.koplugin/main.lua",
    "koreader/frontend/apps/cloudstorage/syncservice.lua",
    "koreader/frontend/apps/cloudstorage/dropboxapi.lua",
    "koreader/patches/26-vocab-notes.lua",
    "koreader/patches/kindlehf/vocabulary/card.lua",
    "koreader/patches/kindlehf/vocabulary/sqlite.lua",
}


def compatible(stock, newer):
    """Keep the complete 40 writer and its dependencies on the 39 UI."""
    if (stock.number, newer.number) != ("39", "40") or stock.hashes[DB] == newer.hashes[DB]:
        raise ValueError("Unreviewed release pair")
    files, executable = {}, []
    for path in sorted(stock.hashes.keys() | newer.hashes.keys()):
        keep = path in SYNC_FILES or path.startswith("koreader/patches/kindlehf/vocabulary/storage/")
        source = newer if keep else stock
        if path not in source.hashes:
            if keep:
                raise ValueError(f"Missing sync module: {path}")
            continue
        files[path] = source.archive.read(path)
        if (source.archive.getinfo(path).external_attr >> 16) & 0o111:
            executable.append(path)
    hashes = {path: digest(data) for path, data in files.items()}
    manifest = "".join(f"{h}  {p}\n" for p, h in hashes.items()).encode("ascii")
    # KUAL orders 2025.10.0-40 equal to 2025.10-40. Its distinct name and
    # actual ZIP hash allow the official 40 to replace this private profile,
    # while an older, unsafe writer offered by GitHub is still rejected.
    files[MANIFEST] = manifest
    blob = pack(files, executable)
    header = f"{digest(blob)}  koreader-kindlehf-v2025.10.0-40.zip\n".encode()
    return Release("39", header + manifest, manifest, hashes, ZipFile(BytesIO(blob)))


def transition(current, target):
    """Emit reversible file operations, including removals and expected old hashes."""
    files = {"before": current.manifest, "after": target.manifest,
             "source.state": current.state, "target.state": target.state}
    paths = sorted(current.hashes.keys() | target.hashes.keys())
    if len(set(p.lower() for p in paths)) != len(paths):
        raise ValueError("Ambiguous paths on Kindle storage")
    operations = []
    executable = []
    for path in paths:
        left, right = current.hashes.get(path, "-"), target.hashes.get(path, "-")
        if left == right:
            continue
        if not path.startswith("koreader/"):
            raise ValueError("The pair must preserve the recovery launcher")
        operations.append(f"{left} {right} {path}\n")
        if right != "-":
            files["payload/" + path] = target.archive.read(path)
            if (target.archive.getinfo(path).external_attr >> 16) & 0o111:
                executable.append("payload/" + path)
    files["plan"] = "".join(operations).encode("ascii")
    return pack(files, executable)


def menu():
    actions = [("Check installation / recover", "status"),
               ("1. Prepare 39 + Sync", "choose 39"),
               ("2. Confirm 39 + Sync", "confirm 39"),
               ("1. Prepare return to 40", "choose 40"),
               ("2. Confirm return to 40", "confirm 40"),
               ("Cancel selection", "cancel")]
    items = [{"name": label, "priority": priority, "params": args,
              "action": "./bin/switch.sh", "exitmenu": False, "status": False,
              "internal": "status KOReader Rollback"} for priority, (label, args) in enumerate(actions, 1)]
    return json.dumps({"items": [{"name": "KOReader Rollback", "items": items}]}, indent=2).encode()


def assemble(stock, newer):
    older = compatible(stock, newer)
    files = {"config.xml": (SOURCE / "config.xml").read_bytes(), "menu.json": menu(),
             "bin/schema.lua": (SOURCE / "schema.lua").read_bytes()}
    helper = newer.hashes.get("extensions/koreader/bin/libkohelper.sh", "-")
    script = ["#!/bin/sh", "# Includes KOReader KUAL updater modules (AGPL-3.0).",
              "umask 077", f"helper_hash={helper}",
              f"state39={digest(older.state)}", f"state40={digest(newer.state)}",
              f"stock39={digest(stock.state)}", f"old_db={stock.hashes[DB]}"]
    for key, current, target in (("40", older, newer), ("39", newer, older), ("stock", stock, newer)):
        data = transition(current, target)
        files[f"bin/to-{key}.zip"] = data
        script.append(f"hash{key}={digest(data)}")
    script.append(f'probe_hash={digest(files["bin/schema.lua"])}')
    for folder, modules in ((KUAL, ("status", "payload", "installed", "transaction")),
                            (SOURCE, ("backup", "switch", "main"))):
        script.extend((folder / f"{module}.sh").read_text() for module in modules)
    files["bin/switch.sh"] = ("\n".join(script) + "\n").encode()
    return pack({f"{FOLDER}/{name}": data for name, data in files.items()}, {f"{FOLDER}/bin/switch.sh"})
