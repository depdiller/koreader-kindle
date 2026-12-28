"""Choose worktree contracts by domain, including new KOAssistant test files."""

from pathlib import Path
import subprocess
import sys


MODULES = {
    "assistant": ("assistant", "koa"),
    "delivery": ("delivery",),
    "lookup": ("lookup",),
    "notes": ("notes",),
    "platform": ("platform",),
    "reading": ("reading",),
    "storage": ("storage",),
    "ui": ("ui", "action", "window"),
    "vocab": ("vocab", "presentation", "review", "words"),
    "common": (),
}
DELIVERY_TESTS = ("test-display.py", "test-module-boundaries.py", "test-dev-loop.py",
                  "test-linked-worktree.py", "test-rollback-distribution.py")


def owner(filename):
    stem = Path(filename).stem.removeprefix("test-").removeprefix("kh1-")
    prefix = stem.split("-")[0]
    for module, prefixes in MODULES.items():
        if prefix in prefixes:
            return module
    # Until assigned, a new cross-domain contract runs with every module.
    return "common"


def contracts(tools):
    discover = ("test-*-contract.lua", "test-kh1-*.lua")
    cases = {path.name for pattern in discover for path in tools.glob(pattern)}
    cases.update(("test-core-contract.lua", "test-action-rows.lua", "test-action-anchors.lua"))
    return sorted(cases)


def tests_for(module, cases):
    if module and module not in MODULES:
        raise ValueError(f"Unknown MODULE={module}. Choose from {', '.join(MODULES)}")
    selected = [case for case in cases if not module or owner(case) in (module, "common")]
    if module and module != "delivery" and not any(owner(case) == module for case in selected):
        raise ValueError(f"No contracts found for MODULE={module}")
    return selected + (list(DELIVERY_TESTS) if module in ("", "delivery") else [])


def run_tests(run, cases):
    failures = []
    for case in cases:
        runner = ["luajit"] if case.endswith(".lua") else [sys.executable, "-B"]
        print(f"  tools/{case}", flush=True)
        try:
            run([*runner, f"tools/{case}"])
        except subprocess.CalledProcessError:
            failures.append(case)
    if failures:
        raise ValueError(f"{len(failures)} failed test scripts: {', '.join(failures)}")
