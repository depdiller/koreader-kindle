#!/usr/bin/env python3
"""Run the hook audit before the bundled patches, reusing exact ZIP installation."""

from pathlib import Path
import shutil
from unittest.mock import patch

import ui_test


def main():
    copy = shutil.copyfile

    def install_fixture(source, destination, **kwargs):
        destination = Path(destination)
        if source == ui_test.ASSETS / "highlight.lua" and destination.name == "299-ui-test.lua":
            bootstrap = destination.with_name("2--hook-audit.lua")
            if bootstrap.exists():
                raise ValueError(f"Hook audit would overwrite {bootstrap.name}")
            copy(ui_test.ASSETS / "patch-hooks-bootstrap.lua", bootstrap)
            for name in ("2--local-check.lua", "298-local-check.lua"):
                neighbor = destination.with_name(name)
                with neighbor.open("x", encoding="utf-8") as script:
                    script.write(f'_G.KINDLE_PATCH_AUDIT.record("local", "patch", "{name}")\n')
            source = ui_test.ASSETS / "patch-hooks.lua"
        return copy(source, destination, **kwargs)

    with patch.object(shutil, "copyfile", install_fixture):
        ui_test.main()


if __name__ == "__main__":
    main()
