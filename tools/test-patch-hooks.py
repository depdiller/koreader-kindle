#!/usr/bin/env python3
"""Run the hook audit before the bundled patches, reusing exact ZIP installation."""

import shutil

import ui_test


def install_audit(destination):
    bootstrap = destination.with_name("2--hook-audit.lua")
    if bootstrap.exists():
        raise ValueError(f"Hook audit would overwrite {bootstrap.name}")
    shutil.copyfile(ui_test.ASSETS / "patch-hooks-bootstrap.lua", bootstrap)
    for name in ("2--local-check.lua", "298-local-check.lua"):
        neighbor = destination.with_name(name)
        with neighbor.open("x", encoding="utf-8") as script:
            script.write(f'_G.KINDLE_PATCH_AUDIT.record("local", "patch", "{name}")\n')
    shutil.copyfile(ui_test.ASSETS / "patch-hooks.lua", destination)


if __name__ == "__main__":
    ui_test.main(install_probe=install_audit)
