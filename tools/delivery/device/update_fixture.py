"""Local storage and fault-injecting command stubs for the updater."""

import os
import shutil
import signal
import subprocess
import sys

from .update_data import PACKAGE, LEGACY_PACKAGE, SCRIPT, LAUNCHER, STATE, STAGING, PENDING, ADDED, USER_FILES, LAUNCH_STUB, BASE, lines, write, archive, wait_for


class Fixture:
    def __init__(self, base, established=True, *, payload):
        self.payload = payload
        self.base = base
        self.storage = base / "storage"
        self.tools = base / "bin"
        self.assets = base / "assets"
        self.lock = base / "lock"
        self.tools.mkdir(parents=True)
        self.assets.mkdir()
        self.pending = self.storage / PENDING
        self.state = self.storage / STATE
        self.original_state = (f"{'0' * 64}  {LEGACY_PACKAGE}\n" + lines(BASE)).encode()
        self.driver = base / "driver.sh"
        source = payload[SCRIPT].decode("utf-8")
        assert source.count("storage=/mnt/us") == source.count("lock=/tmp/koreader-project.lock") == 1
        self.driver.write_text(source
                               .replace("storage=/mnt/us", f"storage='{self.storage}'")
                               .replace("lock=/tmp/koreader-project.lock", f"lock='{self.lock}'"))
        self.install_tools()
        self.seed(established)

    def install_tools(self):
        self.tool("curl", r'''
[ "$FAULT" != offline ] || exit 6
while [ "$#" -gt 2 ]; do shift; done
url=${2%%\?*}
cp "$TEST_ASSETS/${url##*/}" "$1"
''')
        self.tool("df", """
if [ "$FAULT" = no-space ]; then
    printf '%s\n' 'Filesystem 1024-blocks Used Available Capacity Mounted on' 'fixture 1 1 0 100% /'
else
    exec "$REAL_DF" "$@"
fi
""")
        self.tool("pidof", '[ "$FAULT" = running ]')
        self.tool("eips", "exit 0")
        self.tool("mv", r'''
"$REAL_MV" "$@" || exit $?
case "$FAULT:$*" in
    write:*payload/koreader/second.lua*|state:*payload/.koreader-project-installed-v1*)
        exit 1 ;;
    apply:*payload/koreader/first.lua*|restore:*pending-v1/restore*|\
        publish-journal:*staging-v1*pending-v1*|commit:*pending-v1*staging-v1*)
        if [ ! -e "$TEST_ROOT/paused" ]; then
            : > "$TEST_ROOT/paused"
            while [ ! -e "$TEST_ROOT/continue" ]; do sleep 0.02; done
        fi
        ;;
esac
''')
        if not shutil.which("sha256sum"):
            self.tool("sha256sum", 'exec shasum -a 256 "$@"')
        if not shutil.which("flock"):
            # macOS development substitute. CI and the Kindle use Linux flock.
            self.tool("flock", f'''exec "{sys.executable}" -c '
import fcntl, sys
try:
    opcode = fcntl.LOCK_UN if sys.argv[1] == "-u" else fcntl.LOCK_EX | fcntl.LOCK_NB
    fcntl.flock(int(sys.argv[2]), opcode)
except BlockingIOError:
    sys.exit(1)
' "$@"''')

    def seed(self, established):
        for name in USER_FILES:
            write(self.storage / name, f"personal {name}".encode())
        write(self.storage / "koreader/data/ca-bundle.crt", b"certificate placeholder")
        if established:
            for name, data in (BASE | {LAUNCHER: LAUNCH_STUB}).items():
                write(self.storage / name, data)
            (self.storage / LAUNCHER).chmod(0o755)
            # Launch stub already matches the candidate. BASE models files
            # that the previous release owns, including a retired file.
            self.state.write_bytes(self.original_state)

    def tool(self, name, body):
        path = self.tools / name
        path.write_text("#!/bin/sh\n" + body + "\n")
        path.chmod(0o755)

    def serve(self, files=None, reference=None, package=PACKAGE):
        target = self.assets / package
        if reference is None:
            archive(target, self.payload if files is None else files)
        else:
            shutil.copyfile(reference, target)
        (self.assets / "SHA256SUMS").write_text(lines({package: target.read_bytes()}))

    def start(self, fault="", action="update_koreader", *args, entry=None, cwd=None):
        env = dict(os.environ, PATH=f"{self.tools}:{os.environ['PATH']}",
                   TEST_ASSETS=str(self.assets), TEST_ROOT=str(self.base), FAULT=fault,
                   REAL_MV=shutil.which("mv"), REAL_DF=shutil.which("df"))
        command = entry if entry else ["/bin/sh", self.driver]
        return subprocess.Popen([*command, action, *args], env=env, cwd=cwd,
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                text=True, start_new_session=True)

    def run(self, fault="", action="update_koreader", *args):
        process = self.start(fault, action, *args)
        stdout, _ = process.communicate(timeout=90)
        return process.returncode, stdout

    def stop_after_write(self, fault, sig, group=True):
        (self.base / "paused").unlink(missing_ok=True)
        (self.base / "continue").unlink(missing_ok=True)
        process = self.start(fault, "start_koreader" if fault == "restore" else "update_koreader")
        try:
            wait_for(self.base / "paused")
            if group:
                os.killpg(process.pid, sig)
            else:
                os.kill(process.pid, sig)
                (self.base / "continue").touch()
            process.communicate(timeout=20)
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.communicate()

    def clean(self):
        assert not self.pending.exists()
        assert not (self.storage / STAGING).exists()
        for name in USER_FILES:
            assert (self.storage / name).read_bytes() == f"personal {name}".encode(), name

    def old(self):
        self.clean()
        for name, data in BASE.items():
            assert (self.storage / name).read_bytes() == data, name
        assert not (self.storage / ADDED).exists()
        assert self.state.read_bytes() == self.original_state
