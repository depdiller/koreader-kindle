"""Observe KUAL's two model branches without executing any packaged code."""
import hashlib
from pathlib import Path
from zipfile import ZipFile

from delivery.device.launcher import ACTION, MENU, package_menu

ROOT = "extensions/koreader/"
# Reviewed 8d22a5e registration, locked action dispatcher and flag consumer.
# Pin whole scripts so a new branch cannot bypass the reviewed dispatch.
TARGETS = {
    ROOT + "config.xml": (0o100644, "6fa8406ed4441990d9dc8f67c6ab2ede63cbfcdc3f1c82ed05146fd5d50beb87"),
    ROOT + ACTION[2:]: (0o100755, "b966f793de70bfd888b29cd3d5f92ea204e6037687f5ab9e427bffe9492db3b3"),
    "koreader/koreader.sh": (0o100755, "224ce66e54795f76dbd1205e336f89da8314192029d9833ecd18046d720104e5"),
}


def verify(archive: Path, *, require_rollback=False) -> dict:
    hashes = {}
    with ZipFile(archive) as package:
        names = package.namelist()
        for path, (mode, expected) in {**TARGETS, MENU: (0o100644, None)}.items():
            if names.count(path) != 1 or package.getinfo(path).external_attr >> 16 != mode:
                raise ValueError(f"missing, duplicate or wrong permissions: {path}")
            if path != MENU:
                hashes[path] = hashlib.sha256(package.read(path)).hexdigest()
                if hashes[path] != expected:
                    raise ValueError(f"unreviewed KUAL dispatch: {path}")
        (stock, voyage, no_framework, update), rollback = package_menu(package, require_rollback=require_rollback)

    models = {"other": [stock, no_framework, update], "KindleVoyage": [voyage, no_framework, update]}
    return {"menu": "KOReader", "models": models, "targets": hashes, "rollback": rollback}
