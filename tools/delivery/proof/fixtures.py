"""Bind regression receipts to their entry points and split harness sources."""

from functools import cached_property, lru_cache
import hashlib

from dependencies import ROOT


BUILD_MODULES = (
    "tools/delivery/archive/overlay.py",
    "tools/delivery/archive/distribution.py",
)
UPDATE_MODULES = (
    "tools/delivery/device/update_fixture.py",
    "tools/delivery/device/update_data.py",
    "tools/delivery/device/recovery.py",
    "tools/delivery/device/upgrade.py",
)
LAUNCH_MODULES = (
    "tools/delivery/device/launcher.py",
    "tools/delivery/device/simulator.py",
)


class CommittedHarness:
    """Read both the inventory and the bytes from the same immutable Git tree."""

    def __init__(self, commit, git):
        self.commit = commit
        self.git = git
        self.read = lru_cache(maxsize=512)(self._read)

    def _read(self, path):
        return self.git("show", f"{self.commit}:{path}")

    def __call__(self, path):
        return self.read(path)

    @cached_property
    def inventory(self):
        names = self.git("ls-tree", "-rz", "--name-only", self.commit, "--", "tools")
        return names.decode().split("\0")


def working_inventory(root):
    for pattern in ("delivery/**/*.py", "ui/observations/**/*.py", "ui/**/*.lua",
                    "test-*.lua", "test-*/**/*.lua"):
        for path in (root / "tools").glob(pattern):
            yield path.relative_to(root).as_posix()


def fixture_sources(files, root=ROOT, read_harness=None):
    """Keep declared order and duplicates. Append each additional source once."""
    entries = tuple((root / file).relative_to(root).as_posix() for file in files)
    lua = tuple(name[:-4] + "/" for name in entries if name.endswith(".lua"))
    # Acceptance dispatches UI probes indirectly. The distribution check runs
    # the host test suite, including its stand-alone Lua entry points.
    if "tools/ui/acceptance.lua" in entries:
        lua += ("tools/ui/",)
    if "tools/check.sh" in entries:
        lua += ("tools/test-", "tools/ui/window-stack/retention.lua")
    packages = ("tools/delivery/",)
    if (any(name.startswith(("tools/ui/", "tools/ui_test.py")) for name in entries)
            or "tools/test-action-layout-compat.lua" in entries or "tools/check.sh" in entries):
        packages += ("tools/ui/observations/",)

    inventory = (read_harness.inventory if isinstance(read_harness, CommittedHarness)
                 else working_inventory(root))
    extra = {path for path in inventory
             if (path.endswith(".lua") and path.startswith(lua))
             or (path.endswith(".py") and path.startswith(packages))}
    return entries + tuple(sorted(extra.difference(entries)))


def fixture_sha256(files, root=ROOT, read_harness=None):
    """Keep the original digest for flat fixtures and bind split sources by path too."""
    files = tuple(files)
    digest = hashlib.sha256()
    for index, name in enumerate(fixture_sources(files, root, read_harness)):
        data = read_harness(name) if read_harness is not None else (root / name).read_bytes()
        if index >= len(files):
            data = name.encode() + b"\0" + data
        digest.update(hashlib.sha256(data).digest())
    return digest.hexdigest()
