"""Build the KUAL extension from exact, independently released packages."""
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
# Exact published archives for the offline cache.
RELEASES = {
    "36": "b1655929a23e474fb3f917a8a55aea32c802f096f358f21c6a1e2b2e2219c9d3",
    "37": "77f2416e1372f277a5e60c8b217c795df762b879eec9da10047950d279845cb2",
    "38": "26740ebff0872ef1ce7835478a2b0f0d44a0eb89ed499571a17889a7fb07ed98",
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
    def load(cls, number, blob, *, expected=None):
        archive_hash = RELEASES.get(number, expected)
        if digest(blob) != archive_hash:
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
        header = f"{archive_hash}  koreader-kindlehf-v2025.10-{number}.zip\n".encode()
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
    """Keep the complete 40 writer and its dependencies on the selected UI."""
    if newer.number != "40" or stock.number not in RELEASES or stock.number == newer.number or stock.hashes[DB] == newer.hashes[DB]:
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
    return Release(stock.number, header + manifest, manifest, hashes, ZipFile(BytesIO(blob)))


def transition(sources, target, stock):
    """One payload per target, independent of how many other profiles can select it."""
    files = {"target.state": target.state}
    if target.number == "40":
        files["stock.state"] = stock.state
    paths = sorted(set().union(*(s.hashes for s in sources)))
    if len(set(p.lower() for p in paths)) != len(paths):
        raise ValueError("Ambiguous paths on Kindle storage")
    executable = []
    for path in paths:
        if all(s.hashes.get(path) == target.hashes.get(path) for s in sources):
            continue
        if not path.startswith("koreader/") or path == "koreader/koreader.sh":
            raise ValueError("The pair must preserve the recovery launcher")
        if path in target.hashes:
            files["payload/" + path] = target.archive.read(path)
            if (target.archive.getinfo(path).external_attr >> 16) & 0o111:
                executable.append("payload/" + path)
    return pack(files, executable)


def menu(source=SOURCE):
    return (source / "menu.json").read_bytes()


def legacy_menu():
    """Reproduce the exact published v4 kit when building historical revisions."""
    entry = {"name": "Roll Back KOReader…", "action": "./bin/rollback-v4.sh",
             "params": "open", "status": False, "exitmenu": True}
    return json.dumps({"items": [entry]}, ensure_ascii=False, indent=2).encode()


def assemble(stock, newer, history=(), *, source=SOURCE, kual=KUAL):
    profiles = [newer, compatible(stock, newer)] + [compatible(s, newer) for s in history]
    if len({s.number for s in profiles}) != len(profiles):
        raise ValueError("Duplicate rollback profile")
    integrated = (source / "menu.json").is_file()
    entry = "bin/rollback-v5.sh" if integrated else "bin/rollback-v4.sh"
    files = {"config.xml": (source / "config.xml").read_bytes(),
             "menu.json": menu(source) if integrated else legacy_menu()}
    script = ["#!/bin/sh", "# Includes KOReader KUAL updater modules (AGPL-3.0).", "umask 077"]
    for module in ("schema", "dialog", "picker", "catalog"):
        name = "bin/schema.lua" if module == "schema" else f"bin/{module}-v4.lua"
        files[name] = (source / f"{module}.lua").read_bytes()
        script.append(f"{module}_hash={digest(files[name])}")
    for key, path in (("helper", "extensions/koreader/bin/libkohelper.sh"),
                      ("launcher", "koreader/koreader.sh")):
        script.append(f"{key}_hash={newer.hashes.get(path, '-')}")
    if integrated:
        script.extend([f"original_menu={newer.hashes.get('extensions/koreader/menu.json', '-')}",
                       f"integrated_menu={digest((kual / 'menu.json').read_bytes())}"])
    script.extend(["write_index() {", "cat <<'PROFILES'",
                   f"stock {digest(stock.state)} - {RELEASES['39']}"])
    for target in profiles:
        data = transition([stock, *profiles], target, stock)
        files[f"bin/v3-{target.number}.zip"] = data
        script.append(f"{target.number} {digest(target.state)} {digest(data)} {RELEASES[target.number]}")
    script.extend(["PROFILES", "}", "protected_files() {", "cat <<'PROTECTED'"])
    # Future transitions must preserve the launcher and the data/sync contract.
    for path, checksum in sorted(newer.hashes.items()):
        if path in SYNC_FILES or path.startswith(("koreader/patches/kindlehf/vocabulary/storage/",
                                                "extensions/koreader/")) or path == "koreader/koreader.sh":
            script.append(f"{checksum}  {path}")
    script.extend(["PROTECTED", "}"])
    for folder, modules in ((kual, ("status", "payload", "installed", "transaction")),
                            (source, ("backup", "catalog", "remote", "switch", "main"))):
        script.extend((folder / f"{module}.sh").read_text() for module in modules)
    files[entry] = ("\n".join(script) + "\n").encode()
    return pack({f"{FOLDER}/{name}": data for name, data in files.items()}, {f"{FOLDER}/{entry}"})
