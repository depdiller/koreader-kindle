"""Run the same row contract from a distribution ZIP at packaging and replay time."""

from pathlib import Path
import re
import subprocess
import sys
import tempfile
from zipfile import ZipFile


ROOT = Path(__file__).resolve().parents[2]
FIXTURE = "tools/test-action-layout-compat.lua"
ENTRY_POINTS = (
    "koreader/patches/2-action-layout.lua",
    "koreader/plugins/koassistant.koplugin/koassistant_ui/action_grid.lua",
)


def replay_allocations(archive):
    with tempfile.TemporaryDirectory(prefix="kindlehf-allocations-") as work, ZipFile(archive) as zip_file:
        # Keep the whole shared UI package together. Older releases have only
        # the two entry points. Never fall back to modules in the checkout.
        for name in zip_file.namelist():
            if name in ENTRY_POINTS or re.fullmatch(r"koreader/patches/kindlehf/ui/[a-zA-Z0-9_-]+\.lua", name):
                path = Path(work) / name.removeprefix("koreader/")
                path.parent.mkdir(parents=True, exist_ok=True)
                path.write_bytes(zip_file.read(name))
        raw = subprocess.check_output(["luajit", str(ROOT / FIXTURE), work], cwd=ROOT)
    rows = raw.decode().splitlines()
    if len(rows) != 140 or rows[-1] != "PASSED\t7\t120\t6\t6":
        raise ValueError("The allocation thresholds, packing and fallback cases did not all execute")
    return raw


if __name__ == "__main__":
    sys.stdout.buffer.write(replay_allocations(sys.argv[1]))
