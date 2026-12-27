#!/usr/bin/env python3
"""Verify Git mounts of the local acceptance command without Docker or a build."""

import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
# An inherited GIT_DIR or GIT_WORK_TREE must never redirect temporary worktree operations.
ENV = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}


def git(root, *args):
    return subprocess.check_output(["git", *args], cwd=root, env=ENV, text=True).strip()


def acceptance_command(root, scratch):
    for file in ("tools/local-acceptance.sh", "tools/regression/catalog.json"):
        (root / file).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ROOT / file, root / file)
    arch = platform.machine().replace("arm64", "aarch64")
    (scratch / f"koreader-appimage-{arch}-v2025.10.AppImage").touch()
    # Capture the exact argv after the shell has resolved this checkout's Git paths.
    command = subprocess.check_output([
        "bash", "-c", r'docker() { printf "%s\0" "$@"; }; source "$0"',
        "tools/local-acceptance.sh", "reading", "compact",
    ], cwd=root, env=dict(ENV, KINDLE_UI_CACHE=str(scratch), KINDLE_ACCEPT_ZIPS=str(scratch)))
    return command.decode().split("\0")[:-1]


class LinkedWorktree(unittest.TestCase):
    def test_primary_and_linked_checkouts_keep_their_own_head_and_index(self):
        with tempfile.TemporaryDirectory() as directory:
            scratch = Path(directory).resolve()
            primary, linked = scratch / "primary repo", scratch / "linked repo"
            # Share objects only. Both worktrees and all refs belong to this temporary clone.
            git(scratch, "clone", "--quiet", "--local", "--shared", "--no-checkout", str(ROOT), str(primary))
            older = git(primary, "rev-list", "--max-count=2", "HEAD").splitlines()[-1]
            git(primary, "worktree", "add", "--quiet", "--detach", "--no-checkout", str(linked), older)
            common = primary / ".git"
            for root in (primary, linked):
                with self.subTest(root=root.name):
                    argv = acceptance_command(root, scratch)
                    self.assertIn(f"{root}:/repo:ro", argv)
                    self.assertIn(f"{common}:/git:ro", argv)
                    self.assertIn(f"{scratch}:/zips:ro", argv)
                    self.assertIn("GIT_COMMON_DIR=/git", argv)
                    self.assertIn("GIT_WORK_TREE=/repo", argv)
                    self.assertIn("GIT_OPTIONAL_LOCKS=0", argv)
                    head = git(root, "rev-parse", "HEAD")
                    self.assertEqual(argv[argv.index("--candidate") + 1], head)
                    location = next(arg.split("=", 1)[1] for arg in argv if arg.startswith("GIT_DIR="))
                    mounted = common / Path(location).relative_to("/git")
                    self.assertEqual(mounted, Path(git(root, "rev-parse", "--absolute-git-dir")))
                    self.assertEqual(git(root, f"--git-dir={mounted}", "rev-parse", "HEAD"), head)


if __name__ == "__main__":
    unittest.main()
