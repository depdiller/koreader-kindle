"""Observe KUAL's two model branches without executing any packaged code."""
import hashlib
import json
from pathlib import Path
from zipfile import ZipFile

ROOT = "extensions/koreader/"
ACTION = "./bin/koreader-ext.sh"
# Reviewed 8d22a5e registration, locked action dispatcher and flag consumer.
# Pin whole scripts so a new branch cannot bypass the reviewed dispatch.
TARGETS = {
    ROOT + "config.xml": (0o100644, "6fa8406ed4441990d9dc8f67c6ab2ede63cbfcdc3f1c82ed05146fd5d50beb87"),
    ROOT + ACTION[2:]: (0o100755, "b966f793de70bfd888b29cd3d5f92ea204e6037687f5ab9e427bffe9492db3b3"),
    "koreader/koreader.sh": (0o100755, "224ce66e54795f76dbd1205e336f89da8314192029d9833ecd18046d720104e5"),
}
COMMANDS = [
    ("Start KOReader", 2, "start_koreader --kual", "status Start KOReader"),
    ("Start without Kindle framework", 4, "start_koreader --kual --framework_stop",
     "status Stop the Kindle framework and start KOReader"),
    ("Update KOReader…", 7, "update_koreader", "status Checking for KOReader updates"),
]


def unique(pairs):
    if len(dict(pairs)) != len(pairs):
        raise ValueError("duplicate KUAL menu field")
    return dict(pairs)


def verify(archive: Path) -> dict:
    menu = ROOT + "menu.json"
    hashes = {}
    with ZipFile(archive) as package:
        names = package.namelist()
        for path, (mode, expected) in {**TARGETS, menu: (0o100644, None)}.items():
            if names.count(path) != 1 or package.getinfo(path).external_attr >> 16 != mode:
                raise ValueError(f"missing, duplicate or wrong permissions: {path}")
            data = package.read(path)
            if path == menu:
                document = json.loads(data.decode("utf-8"), object_pairs_hook=unique)
            else:
                hashes[path] = hashlib.sha256(data).hexdigest()
                if hashes[path] != expected:
                    raise ValueError(f"unreviewed KUAL dispatch: {path}")

    root, = document["items"]
    items = root["items"]
    if (set(document) != {"items"} or set(root) != {"items", "name", "priority"}
            or root["name"] != "KOReader" or type(root["priority"]) is not int
            or root["priority"] != 0 or len(items) != 4):
        raise ValueError("unexpected KUAL menu structure")

    models = {}
    for model, condition in (("other", '"KindleVoyage" -m!'), ("KindleVoyage", '"KindleVoyage" -m')):
        visible = [item for item in items if "if" not in item or item["if"] == condition]
        if len(visible) != len(COMMANDS):
            raise ValueError(f"{model}: expected exactly three actions")
        for item, (label, priority, params, status) in zip(visible, COMMANDS):
            expected = dict(name=label, priority=priority, action=ACTION, params=params,
                            status=False, internal=status)
            if priority == 2:
                expected["if"] = condition
            if priority == 7 or (priority == 2 and model == "KindleVoyage"):
                expected["exitmenu"] = False
            if item != expected or any(type(item[k]) is not type(v) for k, v in expected.items()):
                raise ValueError(f"{model}: incorrect KUAL action {label}")
        models[model] = visible
    return {"menu": root["name"], "models": models, "targets": hashes}
