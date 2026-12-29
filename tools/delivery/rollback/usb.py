"""Install a verified kit, publishing KUAL's menu only after reading back the payload."""
from io import BytesIO
import os
from pathlib import Path
from tempfile import NamedTemporaryFile
from zipfile import ZipFile

from .package import DB, FOLDER, RELEASES, digest


PREVIOUS_SHA256 = {
    "ab1be5a0caf63e6da71c23dfcb86c18c7df1b54e4eba677ba91dc86ecf881a27": "v2",
    "094afde38c384d7c434f83f2fcfb0cb63a244d0f924c963ec550c60d8991bf55": "v3",
    "fe9b6caef44f74021a3f76404a99faebb0865d60f61f83cae405571222e2180b": "v4",
}
V3_PROFILES = ("bin/v3-36.zip", "bin/v3-37.zip", "bin/v3-38.zip", "bin/v3-39.zip", "bin/v3-40.zip")
V4_MODULES = ("bin/catalog-v4.lua", "bin/picker-v4.lua", "bin/dialog-v4.lua")
PREVIOUS_FILES = {
    "v2": ("bin/schema.lua", "bin/switch.sh", "bin/to-39.zip", "bin/to-40.zip",
           "bin/to-stock.zip", "menu.json", "config.xml"),
    "v3": ("bin/schema.lua", "bin/rollback.sh", "bin/catalog.lua", "bin/picker.lua", "bin/dialog.lua",
           *V3_PROFILES, "menu.json", "config.xml"),
    "v4": ("bin/schema.lua", "bin/rollback-v4.sh", *V4_MODULES, *V3_PROFILES, "menu.json", "config.xml"),
}
FILES = ("bin/schema.lua", "bin/rollback-v5.sh", *V4_MODULES,
         "bin/v3-39.zip", "bin/v3-40.zip", "menu.json", "config.xml")
# Only read program files. The on-device command verifies every managed file
# before switching, including the rest of the selected profile.
# The DB, FFI and updater bytes are identical across stock 36-39.
# The card patch distinguishes those builds and their + Sync counterparts.
PROBES = (DB, "koreader/ffi/util.lua", "extensions/koreader/bin/koreader-ext.sh",
          "koreader/patches/27-vocab-anki.lua")


def contents(archive, names):
    if sorted(archive.namelist()) != sorted(f"{FOLDER}/{name}" for name in names):
        raise ValueError("Unexpected kit contents")
    return {name: archive.read(f"{FOLDER}/{name}") for name in names}


def unpack(blob, expected):
    if digest(blob) != expected:
        raise ValueError("USB kit SHA-256 mismatch")
    with ZipFile(BytesIO(blob)) as archive:
        optional = (f"bin/v3-{n}.zip" for n in sorted(RELEASES.keys() - {"39", "40"}))
        extra = [name for name in optional if f"{FOLDER}/{name}" in archive.namelist()]
        return contents(archive, (*FILES[:-2], *extra, *FILES[-2:]))


def previous_kit(blob):
    version = PREVIOUS_SHA256.get(digest(blob))
    if version is None:
        raise ValueError("Expected the verified v2, v3 or v4 ZIP for --previous")
    with ZipFile(BytesIO(blob)) as archive:
        return version, contents(archive, PREVIOUS_FILES[version])


def identify(storage, files):
    observed = {p: digest(storage.read(p) or b"") for p in PROBES}
    profiles = [("40", "40", "target.state"), ("39 + Sync", "39", "target.state"),
                ("39 (stock)", "40", "stock.state")]
    for name in files:
        if name.endswith(".zip") and name not in FILES:
            number = name.removeprefix("bin/v3-").removesuffix(".zip")
            profiles.append((number + " + Sync", number, "target.state"))
    for label, route, state in profiles:
        with ZipFile(BytesIO(files[f"bin/v3-{route}.zip"])) as archive:
            lines = archive.read(state).decode().splitlines()[1:]
            hashes = {p: h for h, p in (line.split("  ") for line in lines)}
        if all(hashes.get(path) == observed[path] for path in PROBES):
            return label
    raise ValueError("Expected KindleHF with a supported release and its KUAL launcher")


def plan(files, old, found, restore):
    """Only a complete, verified previous installation may authorize a menu swap."""
    menu, config = found["menu.json"], found["config.xml"]
    if old:
        for name, data in old.items():
            if name != "menu.json" and found[name] != data:
                raise ValueError(f"Unverified previous installation: {name}")
            if name in files and name != "menu.json" and files[name] != data:
                raise ValueError(f"Changed shared file: {name}")
    elif restore:
        raise ValueError("Restoring the previous menu requires --previous")

    missing = []
    for name, data in files.items():
        if name == "menu.json":
            continue
        if found[name] is None:
            missing.append(name)
        elif found[name] != data:
            raise ValueError(f"Existing file differs, left untouched: {name}")

    if menu not in (None, files["menu.json"], old.get("menu.json")):
        raise ValueError("Unknown menu.json, left untouched. Upgrading v2, v3 or v4 requires --previous")
    # calibre MTP cannot rename. A missing active menu is recoverable only
    # after *both* payloads have been completely verified.
    upgrading = bool(old) and menu == old["menu.json"]
    if config is not None and not upgrading and (missing or (menu is None and not old)):
        raise ValueError("Incomplete active extension. Inspect before repairing")

    target = (old if restore else files)["menu.json"]
    writes = [] if restore else [name for name in missing if name != "config.xml"]
    if menu != target:
        writes.append("menu.json")
    if config is None:
        writes.append("config.xml")
    return writes, target


def install(storage, blob, expected, apply=False, previous=None, restore=False):
    files = unpack(blob, expected)
    old = previous_kit(previous)[1] if previous is not None else {}
    label = identify(storage, files)
    found = {name: storage.read(f"{FOLDER}/{name}") for name in files | old}
    writes, target = plan(files, old, found, restore)
    if apply and writes:
        storage.mkdir(FOLDER)
        storage.mkdir(FOLDER + "/bin")
        for name in writes:
            path = f"{FOLDER}/{name}"
            data = target if name == "menu.json" else files[name]
            if name == "menu.json" and old:
                for key, content in (files | old).items():
                    if key != name and storage.read(f"{FOLDER}/{key}") != content:
                        raise OSError(f"Payload changed before publication: {key}")
            if name == "menu.json" and found[name] is not None:
                storage.replace_menu(path, found[name], data)
            else:
                storage.create(path, data)
            if storage.read(path) != data:
                raise OSError(f"Failed USB read-back: {path}")
    return label, len(writes)


class Volume:
    def __init__(self, path):
        self.root = Path(path).resolve(strict=True)

    def path(self, name):
        path = self.root / name
        if not path.is_relative_to(self.root) or path.resolve() != path:
            raise ValueError("Unexpected USB path")
        return path

    def read(self, name):
        path = self.path(name)
        return path.read_bytes() if path.exists() else None

    def mkdir(self, name):
        self.path(name).mkdir(exist_ok=True)

    @staticmethod
    def write(file, data):
        file.write(data)
        file.flush()
        os.fsync(file.fileno())

    def create(self, name, data):
        path = self.path(name)
        with path.open("xb") as file:
            self.write(file, data)
        if name.endswith(".sh") and not os.access(path, os.X_OK):
            path.chmod(0o755)

    def replace_menu(self, name, source, data):
        path = self.path(name)
        with NamedTemporaryFile(dir=path.parent, prefix=".menu-", delete=False) as file:
            staged = Path(file.name)
            try:
                self.write(file, data)
                if staged.read_bytes() != data or self.read(name) != source:
                    raise OSError("Menu changed before publication")
                staged.replace(path)
            finally:
                staged.unlink(missing_ok=True)
