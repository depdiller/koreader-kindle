#!/usr/bin/env python3
"""Exercise developer commands without invoking a real package build or a container."""

from contextlib import redirect_stdout
import io
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import Mock, patch

from dev import desktop, run as loop, suites, syntax


class DevLoop(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)

    def test_fast_uses_the_same_core_entry_point_without_a_package(self):
        with patch.object(loop, "run") as run, patch.object(syntax, "check_syntax") as check:
            with redirect_stdout(io.StringIO()):
                loop.execute("fast", self.root, {})
            check.assert_called_once_with(loop.ROOT, self.root, run)
            commands = [call.args[0] for call in run.call_args_list]
            self.assertIn(["bash", "tools/check.sh", "--core"], commands)
            self.assertTrue(any("tools/validate_ui_registry.py" in command for command in commands))
            self.assertNotIn(["bash", "tools/check.sh"], commands)
            self.assertFalse(any("tools/build.py" in command for command in commands))

    def test_all_modules_cover_every_core_contract_once(self):
        tools = loop.ROOT / "tools"
        cases = suites.contracts(tools)
        all_tests = suites.tests_for("", cases)
        self.assertEqual(len(set(all_tests)), len(all_tests))
        for pattern in ("test-*-contract.lua", "test-kh1-*.lua"):
            self.assertLessEqual({path.name for path in tools.glob(pattern)}, set(all_tests))
        selected = set()
        for module in suites.MODULES:
            tests = suites.tests_for(module, cases)
            self.assertIn("test-core-contract.lua", tests)
            selected.update(tests)
        self.assertEqual(selected, set(all_tests))

    def test_assistant_picks_up_new_worktree_contracts(self):
        koa = "test-koa-new-feature-contract.lua"
        for name in (koa, "test-kh1-assistant.lua", "test-assistant-contract.lua", "test-lookup-contract.lua"):
            (self.root / name).touch()
        cases = suites.contracts(self.root)
        self.assertEqual(set(suites.tests_for("assistant", cases)),
                         {koa, "test-kh1-assistant.lua", "test-assistant-contract.lua", "test-core-contract.lua"})
        self.assertNotIn(koa, suites.tests_for("lookup", cases))
        with self.assertRaisesRegex(ValueError, "Unknown MODULE"):
            suites.tests_for("typo", cases)

    def test_one_failure_does_not_hide_later_contracts(self):
        cases = ["test-koa-first-contract.lua", "test-koa-another-contract.lua"]
        run = Mock(side_effect=[subprocess.CalledProcessError(1, ["luajit"]), None])
        with redirect_stdout(io.StringIO()), self.assertRaisesRegex(ValueError, cases[0]):
            suites.run_tests(run, cases)
        self.assertEqual([call.args[0] for call in run.call_args_list],
                         [["luajit", "tools/" + name] for name in cases])

    def test_parses_lua_without_running_it(self):
        lua = self.root / "source with spaces.lua"
        lua.write_text('error("must never run")')

        def run(command, **kwargs):
            subprocess.run(command, **kwargs, check=True, capture_output=True)

        self.assertEqual(syntax.parse([lua], run), (1, 1))
        invalid = self.root / "bad.lua"
        invalid.write_text("local = broken")
        for sources in ([invalid], [invalid, lua], [lua, invalid]):
            with self.assertRaises(subprocess.CalledProcessError):
                syntax.parse(sources, run)

    def test_dirty_inputs_stop_before_full_check(self):
        for dirty in (" M addons/a.lua", "M  tools/check.sh", "?? addons/untracked.lua", "UU runtime/a.lua"):
            read, run = Mock(side_effect=["a" * 40, dirty]), Mock()
            with self.assertRaisesRegex(ValueError, "clean inputs"):
                loop.check_commit(read, run)
            run.assert_not_called()
            args = read.call_args.args
            self.assertIn("--untracked-files=all", args)
            self.assertTrue({"Makefile", "tools", "addons", "runtime"} <= set(args))

    def test_full_check_binds_head_and_rechecks_afterwards(self):
        for after in ("a", "b"):
            read, run = Mock(side_effect=["a", "", after, ""]), Mock()
            with redirect_stdout(io.StringIO()):
                if after == "b":
                    with self.assertRaisesRegex(ValueError, "HEAD changed"):
                        loop.check_commit(read, run)
                else:
                    loop.check_commit(read, run)
            run.assert_called_once_with(["bash", "tools/check.sh"])

    def test_ui_rejects_unknown_scenarios_and_profiles(self):
        for scenario, profile in (("--ref", "compact"), ("highlight", "--worktree")):
            with self.assertRaises(ValueError):
                desktop.select(scenario, profile)

    def test_linked_checkout_uses_its_own_index_in_an_offline_container(self):
        image = self.root / "local.AppImage"
        image.touch()
        env = {"UI_RUNNER": "docker", "APPIMAGE": str(image), "SCENARIO": "assistant", "PROFILE": "compact"}
        git = Mock(return_value="/shared/worktrees/kindle9\n/shared")
        run = Mock()
        with redirect_stdout(io.StringIO()):
            desktop.launch(loop.ROOT, self.root, env, run, git)
        command, = run.call_args.args
        self.assertIn("GIT_DIR=/git/worktrees/kindle9", command)
        self.assertIn("/shared:/git:ro", command)
        self.assertIn(f"{loop.ROOT}:/repo:ro", command)
        self.assertIn("--worktree", command)
        self.assertIn("--assistant-chat", command)
        self.assertNotIn("--ref", command)
        self.assertIn("--rm", command)
        self.assertIn("--pull=never", command)
        self.assertEqual(command[command.index("--network") + 1], "none")
        self.assertEqual(command[command.index("--profile") + 1], "compact")

    def test_interrupt_removes_only_the_current_container(self):
        image = self.root / "reader.AppImage"
        image.touch()
        env = {"APPIMAGE": str(image), "UI_RUNNER": "docker"}
        identifier = "a" * 64

        def interrupt(command):
            path = Path(command[command.index("--cidfile") + 1])
            self.assertEqual(path.parent, self.root)
            path.write_text(identifier + "\n")
            raise KeyboardInterrupt

        with redirect_stdout(io.StringIO()), patch.object(subprocess, "run") as cleanup:
            with self.assertRaises(KeyboardInterrupt):
                desktop.launch(loop.ROOT, self.root, env, interrupt, Mock(return_value="/repo/.git\n/repo/.git"))
            cleanup.assert_called_once_with(["docker", "rm", "-f", identifier], check=False)

    def test_ui_cleans_results_even_on_failure_or_cancel(self):
        image = self.root / "app image"
        image.touch()
        env = {"APPIMAGE": str(image), "UI_RUNNER": "native", "PROFILE": "compact", "SCENARIO": "notes"}
        for error in (None, subprocess.CalledProcessError(1, ["ui_test.py"]), KeyboardInterrupt()):
            outputs = []

            def simulate(command):
                path = Path(command[command.index("--output") + 1])
                self.assertEqual(path.parent, Path(os.environ["TMPDIR"]))
                self.assertIn("--notes", command)
                self.assertIn("--worktree", command)
                self.assertNotIn("--distribution-zip", command)
                path.mkdir()
                (path / "log").write_text("started")
                outputs.append(path)
                if error:
                    raise error

            with patch.dict(os.environ, env), patch.object(loop, "run", simulate), redirect_stdout(io.StringIO()), \
                    patch.object(loop, "git", return_value="/repo/.git\n/repo/.git"), patch.object(loop.signal, "signal"):
                if error:
                    with self.assertRaises(SystemExit):
                        loop.main("ui")
                else:
                    loop.main("ui")
            self.assertEqual(len(outputs), 1)
            self.assertFalse(outputs[0].parent.exists())
            self.assertTrue(image.exists())


if __name__ == "__main__":
    unittest.main()
