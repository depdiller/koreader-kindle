"""Install a verified kit, publishing KUAL's menu only after reading back the payload."""
from io import BytesIO
import os
from pathlib import Path
from zipfile import ZipFile

from .package import DB, FOLDER, digest


FILES = ("bin/schema.lua", "bin/switch.sh", "bin/to-39.zip", "bin/to-40.zip", "bin/to-stock.zip",
         "menu.json", "config.xml")
# Only read program files. The on-device command verifies every managed file
# before switching, including the rest of the selected profile.
PROBES = (DB, "koreader/ffi/util.lua", "extensions/koreader/bin/koreader-ext.sh")


def unpack(blob, expected):
    if digest(blob) != expected:
        raise ValueError("USB kit SHA-256 mismatch")
    with ZipFile(BytesIO(blob)) as archive:
        if sorted(archive.namelist()) != sorted(f"{FOLDER}/{name}" for name in FILES):
            raise ValueError("Unexpected kit contents")
        return {name: archive.read(f"{FOLDER}/{name}") for name in FILES}


def identify(storage, files):
    observed = {p: digest(storage.read(p) or b"") for p in PROBES}
    for label, route, side in (("40", "39", "before"), ("39 + Sync", "39", "after"),
                                ("39 (stock)", "stock", "before")):
        with ZipFile(BytesIO(files[f"bin/to-{route}.zip"])) as archive:
            hashes = {p: h for h, p in (line.split("  ") for line in archive.read(side).decode().splitlines())}
        if all(hashes.get(path) == observed[path] for path in PROBES):
            return label
    raise ValueError("Expected KindleHF 39, 39 + Sync or 40 and its KUAL launcher")


def install(storage, blob, expected, apply=False):
    files = unpack(blob, expected)
    label = identify(storage, files)
    missing = []
    for name, data in files.items():
        path = f"{FOLDER}/{name}"
        found = storage.read(path)
        if found is None:
            missing.append(path)
        elif found != data:
            raise ValueError(f"Existing file differs, left untouched: {path}")
    if missing and f"{FOLDER}/config.xml" not in missing:
        raise ValueError("Incomplete active extension. Inspect before repairing")
    if apply and missing:
        storage.mkdir(FOLDER)
        storage.mkdir(FOLDER + "/bin")
        for path in missing:
            data = files[path[len(FOLDER) + 1:]]
            storage.create(path, data)
            if storage.read(path) != data:
                raise IOError(f"Failed USB read-back: {path}")
    return label, len(missing)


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

    def create(self, name, data):
        path = self.path(name)
        with path.open("xb") as file:
            file.write(data)
            file.flush()
            os.fsync(file.fileno())
        if name.endswith(".sh") and not os.access(path, os.X_OK):
            path.chmod(0o755)
