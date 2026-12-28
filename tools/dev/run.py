"""Local command dispatcher. All writable test directories belong to this invocation."""

import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from dev import desktop, suites, syntax


ROOT = Path(__file__).resolve().parents[2]
INPUTS = ("Makefile", "addons", "runtime", "tools", ".github", ".gitmodules", ".gitattributes", "upstream/koreader")


def help_text():
    return f"""make fast                 Worktree syntax, boundaries and core tests (default, offline)
make test                 All local core contracts
make test MODULE=...      Module contracts plus common tests
make ui SCENARIO=... PROFILE=...   Worktree UI, one cycle, temporary output
make check                Full tools/check.sh on clean HEAD
make rollback             Update, Start, rollback and Vocabulary sync for releases 36-41, optional OUTPUT=new.zip

MODULE     {', '.join(suites.MODULES)}
SCENARIO   {', '.join(desktop.SCENARIOS)}
PROFILE    {', '.join(desktop.PROFILES)}
Defaults   highlight, paperwhite12. See docs/local-development.md for APPIMAGE and UI_RUNNER."""


def git(*args):
    return subprocess.check_output(["git", "--no-optional-locks", *args], text=True, cwd=ROOT).rstrip("\n")


def clean_head(read):
    commit = read("rev-parse", "--verify", "HEAD")
    dirty = read("status", "--porcelain=v1", "--untracked-files=all", "--ignore-submodules=none", "--", *INPUTS)
    if dirty:
        details = "\n".join(dirty.splitlines()[:12])
        raise ValueError(f"make check requires clean inputs at HEAD. Use make fast for local edits.\n{details}")
    return commit


def check_commit(read, run):
    before = clean_head(read)
    print(f"Full checks at {before}", flush=True)
    run(["bash", "tools/check.sh"])
    if clean_head(read) != before:
        raise ValueError("HEAD changed while tools/check.sh was running")


def run(command, *, cwd=None, input=None):
    # Stop child processes before removing their scratch directory on cancellation.
    stdin = subprocess.PIPE if input is not None else None
    with subprocess.Popen(command, cwd=cwd, start_new_session=True, stdin=stdin) as process:
        try:
            process.communicate(input)
        except KeyboardInterrupt:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGTERM)
                try:
                    process.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    os.killpg(process.pid, signal.SIGKILL)
            raise
        if process.returncode:
            raise subprocess.CalledProcessError(process.returncode, command)


def execute(target, scratch, env):
    if target == "fast":
        syntax.check_syntax(ROOT, scratch, run)
        run(["bash", "tools/check.sh", "--core"])
        run([sys.executable, "-B", "tools/validate_ui_registry.py"])
        suites.run_tests(run, suites.DELIVERY_TESTS)
    elif target == "test":
        cases = suites.tests_for(env.get("MODULE", ""), suites.contracts(ROOT / "tools"))
        suites.run_tests(run, cases)
    elif target == "rollback":
        run([sys.executable, "-B", "tools/test-rollback.py"])
        os.environ.setdefault("KINDLEHF_ROLLBACK_CACHE", str(Path(scratch) / "cache"))
        release = Path(scratch) / "release"
        run([sys.executable, "-B", "tools/build.py", "--worktree", "--distribution",
             "--package", "kindle.zip", "--output", str(release)])
        archive = str(release / "kindle.zip")
        run([sys.executable, "-B", "tools/test-rollback-install.py", archive])
        output = ["--output", env["OUTPUT"]] if env.get("OUTPUT") else []
        run([sys.executable, "-B", "tools/check-rollback.py", "--distribution-zip", archive, *output])
    elif target == "check":
        check_commit(git, run)
    elif target == "ui":
        desktop.launch(ROOT, scratch, env, run, git)
    else:
        raise ValueError("Expected fast, test, check, rollback, ui or help")


def interrupted(signum, frame):
    raise KeyboardInterrupt


def main(target):
    if target == "help":
        print(help_text())
        return
    os.chdir(ROOT)
    os.environ.update(GIT_OPTIONAL_LOCKS="0", GIT_NO_LAZY_FETCH="1", PYTHONDONTWRITEBYTECODE="1")
    signal.signal(signal.SIGTERM, interrupted)
    signal.signal(signal.SIGHUP, interrupted)
    started = time.monotonic()
    try:
        with tempfile.TemporaryDirectory(prefix="kindlehf-dev-") as directory:
            os.environ["TMPDIR"] = directory
            execute(target, Path(directory), os.environ)
    except KeyboardInterrupt:
        sys.exit("Interrupted")
    except (OSError, ValueError, SyntaxError, subprocess.CalledProcessError) as error:
        sys.exit(f"make {target} failed: {error}")
    print(f"make {target} passed in {time.monotonic() - started:.2f}s. Temporary files removed.")


if __name__ == "__main__":
    main(sys.argv[1])
