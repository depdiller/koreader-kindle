"""Run the v1 Start command in temporary storage, with only the hardware probe simulated."""
from io import BytesIO
import json
from pathlib import Path
import shutil
import sys
from zipfile import ZipFile

from delivery.archive.distribution import install_updater
from delivery.device.update_data import LAUNCHER, MANIFEST, MENU, SCRIPT, lines, write
from delivery.device.update_fixture import Fixture
from .package import FOLDER, KUAL, ROOT, SOURCE, digest, legacy_menu, menu, pack

BUNDLE = "koreader/kindlehf-rollback/"
PATCH = "koreader/patches/1-rollback-menu.lua"
# From the released v3 USB ZIP. Deriving these from the new kit would hide a
# packaging regression that prevents upgrading devices with an existing cache.
SHARED = {
    "config.xml": "59697e9a2f3e63386fcc5b62c995afe17f078d644bc2a12245c940f787a2c13b",
    "bin/schema.lua": "e4bdd01fd8670c666133b390226769590442599445b05c0f2549361e6f290161",
    "bin/v3-36.zip": "ec9e13b780453d7179650b7d5f1f9e40343256a628947992bc397616da128bfc",
    "bin/v3-37.zip": "8a636a9224ad9e3f0ec16f41c4612d6e3823b0fd50bd0b65e37b4bd032b5c200",
    "bin/v3-38.zip": "7d3d9239b32823ed5ad33e95e4bd0027c8c1b254b8c9ba7d4db2798f0caf3256",
    "bin/v3-39.zip": "d0671f9fdff36d2242e774cadac5880e0be8125f522039148e6456aa7b839f99",
    "bin/v3-40.zip": "ae0d3a1be2f160942d1bd5dddc7f3743924350129c57944fd057212ab590430e",
}
# Shared by v4 (KindleHF 2025.10-44) and v5. A changed module needs a new filename.
V4_SHARED = {
    "bin/catalog-v4.lua": "96b8b2f88f64933e2d34ca0cda08280c1fd430f2f80c6b6f9035532d97a1c87f",
    "bin/dialog-v4.lua": "6c69385b9b57705df0d7dc8aeaad90791ae03cdacd2ae8fef4101cd70e391ca7",
    "bin/picker-v4.lua": "45ddb86e7144dc4a9d01a4d9f84cde2c64ef08cc995913506530d27e2898b38b",
}
LAUNCH = b"""#!/bin/sh
cd "$TEST_ROOT/storage/koreader" || exit 1
unset KO_HOME
case "$FAULT" in
    profile) export KO_HOME="$TEST_ROOT/other" ;;
    same) export KO_HOME="$PWD" ;;
    unlocked) unset KOREADER_PROJECT_LOCKED ;;
    no-fd) exec 9>&- ;;
esac
exec luajit "$TEST_ROOT/reader.lua"
"""
READER = """
local home = os.getenv("PWD")
package.loaded["libs/libkoreader-lfs"] = {
    attributes = function(path)
        assert(path == "/proc/usid")
        if os.getenv("FAULT") ~= "sdl" then return {} end
    end,
    currentdir = function() return home end,
}
package.loaded.datastorage = { getFullDataDir = function() return os.getenv("KO_HOME") or home end }
package.loaded.logger = { warn = print }
dofile("patches/1-rollback-menu.lua")
print("Reader started")
"""


def previous_menu(version):
    if version == "v4":
        return legacy_menu()
    if version == "v3":
        entry, = json.loads(legacy_menu())["items"]
        entry.update(name="Откатить KOReader…", action="./bin/rollback.sh")
    else:
        actions = (("Check installation / recover", "status"), ("1. Prepare 39 + Sync", "choose 39"),
                   ("2. Confirm 39 + Sync", "confirm 39"), ("1. Prepare return to 40", "choose 40"),
                   ("2. Confirm return to 40", "confirm 40"), ("Cancel selection", "cancel"))
        entry = {"name": "KOReader Rollback", "items": [
            {"name": title, "priority": index, "params": params, "action": "./bin/switch.sh",
             "exitmenu": False, "status": False, "internal": "status KOReader Rollback"}
            for index, (title, params) in enumerate(actions, 1)
        ]}
    return json.dumps({"items": [entry]}, ensure_ascii=False, indent=2).encode()


def distribution(archive, temporary):
    paths = (PATCH, SCRIPT, MENU, BUNDLE + "kit.zip", BUNDLE + "kit.sha256", BUNDLE + "install.sh")
    if archive:
        with ZipFile(archive) as release:
            payload = {name: release.read(name) for name in paths}
            manifest = release.read(MANIFEST).decode().splitlines()
            assert all(line in manifest for line in lines(payload).splitlines())
            assert payload[PATCH] == (ROOT / "addons/patches" / Path(PATCH).name).read_bytes()
            assert payload[BUNDLE + "install.sh"] == (SOURCE / "install.sh").read_bytes()
            with ZipFile(BytesIO(payload[BUNDLE + "kit.zip"])) as kit:
                for name, expected in (SHARED | V4_SHARED).items():
                    if digest(kit.read(FOLDER + "/" + name)) != expected:
                        raise AssertionError(f"Changed shared rollback file: {name}")
            return payload
    updater = temporary / "update"
    install_updater(KUAL / "koreader-ext.sh", updater)
    files = {"config.xml": (SOURCE / "config.xml").read_bytes(), "menu.json": menu(),
             "bin/schema.lua": (SOURCE / "schema.lua").read_bytes(),
             "bin/rollback-v5.sh": b'#!/bin/sh\ntouch "$TEST_ROOT/action"\n'}
    for module in ("catalog", "dialog", "picker"):
        files[f"bin/{module}-v4.lua"] = (SOURCE / f"{module}.lua").read_bytes()
    for version in range(36, 41):
        files[f"bin/v3-{version}.zip"] = str(version).encode()
    kit = pack({FOLDER + "/" + name: body for name, body in files.items()})
    return {SCRIPT: updater.read_bytes(), MENU: (KUAL / "menu.json").read_bytes(),
            PATCH: (ROOT / "addons/patches" / Path(PATCH).name).read_bytes(),
            BUNDLE + "kit.zip": kit, BUNDLE + "kit.sha256": (digest(kit) + "\n").encode(),
            BUNDLE + "install.sh": (SOURCE / "install.sh").read_bytes()}


class FirstStart(Fixture):
    def __init__(self, base, candidate):
        super().__init__(base, payload=candidate.copy())
        self.root = self.storage / FOLDER
        self.kit = self.storage / BUNDLE
        self.events = self.base / "events"
        self.events.touch()
        self.payload[LAUNCHER] = LAUNCH
        (base / "reader.lua").write_text(READER)
        for key in (PATCH, BUNDLE + "install.sh"):
            text = self.payload[key].decode().replace("/mnt/us", str(self.storage))
            text = text.replace("/tmp/koreader-project.lock", str(self.lock))
            text = text.replace("/tmp/kindlehf-rollback.", str(base / "scratch."))
            if sys.platform == "darwin":  # no procfs on macOS, check fd inheritance via flock
                text = text.replace('[ /proc/$$/fd/9 -ef "$lock" ] && ', "")
            self.payload[key] = text.encode()
        with ZipFile(BytesIO(candidate[BUNDLE + "kit.zip"])) as archive:
            self.files = {name.removeprefix(FOLDER + "/"): archive.read(name) for name in archive.namelist()}
        self.tool("sync", "exit 0")

    def instrument(self):
        self.tool("sync", r"""
if [ "$FAULT" = staged ]; then
    for part in "$TEST_ROOT"/storage/.kindlehf-rollback-*.part; do
        if [ -f "$part" ]; then echo modified > "$part"; fi
    done
fi
""")
        self.tool("curl", 'touch "$TEST_ROOT/network"; exit 1')
        self.tool("mv", r"""
for last do :; done
echo "mv $last" >> "$TEST_ROOT/events"
case "$FAULT:$last" in
    cut:*/menu.json) kill -KILL "$PPID"; exit 1 ;;
    replace:*/menu.json) exit 1 ;;
esac
"$REAL_MV" "$@" || exit 1
case "$FAULT:$last" in
    corrupt:*/bin/dialog-v4.lua) echo damaged > "$last" ;;
    edit:*/bin/dialog-v4.lua) echo user > "$TEST_ROOT/storage/extensions/kindlehf-rollback/menu.json" ;;
esac
""")
        self.tool("cat", r"""
case "$FAULT:$1" in
    full:*/bin/rollback-v5.sh) echo partial; exit 1 ;;
esac
exec /bin/cat "$@"
""")
        sha = shutil.which("sha256sum") or "shasum -a 256"
        self.tool("sha256sum", f'echo "hash $*" >> "$TEST_ROOT/events"; exec {sha} "$@"')
        self.tool("unzip", f'echo unzip >> "$TEST_ROOT/events"; exec {shutil.which("unzip")} "$@"')

    def legacy(self, version):
        shared = {"config.xml", "bin/schema.lua"} if version == "v2" else set(SHARED)
        if version == "v4":
            shared.update(V4_SHARED)
        for name in shared:
            write(self.root / name, self.files[name])
        write(self.root / "menu.json", previous_menu(version))
        program = {"v2": "switch.sh", "v3": "rollback.sh", "v4": "rollback-v4.sh"}[version]
        write(self.root / "bin" / program, b"legacy")
        write(self.root / "notes.txt", b"private")

    def install(self):
        for name, data in self.payload.items():
            write(self.storage / name, data)
        self.state.write_bytes(self.original_state.splitlines(keepends=True)[0] + lines(self.payload).encode())
        self.instrument()
