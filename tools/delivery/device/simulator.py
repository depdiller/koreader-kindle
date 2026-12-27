"""Device boundaries for the disposable, network-isolated Linux test."""

import fcntl
import os
from pathlib import Path
import shlex
import signal
import subprocess

from .launcher import STORAGE, LOCK, READER, PENDING, USER_FILES, executable


BOUNDARY = r"""#!/bin/sh
name=${0##*/}
printf '%s\t%s\t%s' "$name" "$$" "$PPID" >> "$TEST_TRACE"
for arg do
    printf '\t%s' "$(printf '%s' "$arg" | tr '\n\t' '  ')" >> "$TEST_TRACE"
done
printf '\n' >> "$TEST_TRACE"
case "$name:$*" in
    'stop:lab126_gui') kill -TERM "$PPID" ;;
    'pidof:'*)
        if [ -f "$TEST_ACTIVE" ] && kill -0 "$(cat "$TEST_ACTIVE")" 2>/dev/null; then
            cat "$TEST_ACTIVE"
            exit 0
        fi
        exit 1 ;;
    'nice:') printf '0\n' ;;
    curl:*|wget:*|gnutar:*) exit 92 ;;
esac
"""

READER_STUB = r"""#!/bin/sh
printf 'reader\t%s\t%s\t%s' "$$" "$PPID" "$STOP_FRAMEWORK" >> "$TEST_TRACE"
for arg do printf '\t%s' "$arg" >> "$TEST_TRACE"; done
printf '\n' >> "$TEST_TRACE"
if [ "$TEST_READER" = restart ] && [ ! -e "$TEST_RESUMED" ]; then
    printf '%s' 'unapplied official OTA fixture' > ota/koreader.updated.tar
    touch "$TEST_RESUMED"
    exit 85
fi
if [ "$TEST_READER" = paused ]; then
    echo "$$" > "$TEST_ACTIVE"
    while [ ! -e "$TEST_RESUMED" ]; do sleep 0.02; done
    rm "$TEST_ACTIVE"
fi
[ "$TEST_READER" != fail ] || exit 17
"""


class Fixture:
    def __init__(self, base):
        self.base = base
        self.trace = base / "trace"
        self.active = base / "active"
        self.resume = base / "resume"
        self.bin = base / "bin"
        for name in ("curl", "wget", "pidof", "iptables", "stop", "start", "lipc-set-prop",
                     "killall", "nice", "renice", "usleep", "eips"):
            executable(self.bin / name, BOUNDARY)
        executable(READER, READER_STUB)
        executable(STORAGE / "koreader/fbink", BOUNDARY)
        # A stock OTA tar invocation would use a copy of this boundary command.
        executable(STORAGE / "koreader/tar", BOUNDARY)
        Path("/etc/upstart").mkdir()
        Path("/etc/upstart/functions").write_text("f_log() { :; }\n")
        Path("/etc/upstart/volumd.conf").touch()
        Path("/etc/prettyversion.txt").write_text("Kindle 5.18.6\n")
        Path("/dev/fb0").write_bytes(b"fixture framebuffer")
        Path("/var/local/system").mkdir(parents=True)
        PENDING.parent.mkdir(exist_ok=True)

    def env(self, mode):
        return {
            "PATH": f"{self.bin}:/usr/bin:/bin",
            "TEST_ACTIVE": str(self.active),
            "TEST_TRACE": str(self.trace),
            "TEST_RESUMED": str(self.resume),
            "TEST_READER": mode,
        }

    def start(self, item, mode="", *args):
        command = [item["action"], *shlex.split(item["params"]), *args]
        return self.spawn(command, mode)

    def spawn(self, command, mode):
        return subprocess.Popen(
            command, cwd=STORAGE / "extensions/koreader", env=self.env(mode),
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, start_new_session=True,
        )

    def wait(self, process, expected, message=None):
        try:
            output, _ = process.communicate(timeout=10)
        finally:
            if process.poll() is None:
                os.killpg(process.pid, signal.SIGKILL)
                process.communicate()
        assert process.returncode == expected, (expected, process.returncode, output, self.events())
        assert message is None or message in output, output
        return output

    def events(self):
        if not self.trace.exists():
            return []
        return [line.split("\t") for line in self.trace.read_text().splitlines()]

    def reset(self):
        self.trace.unlink(missing_ok=True)
        self.resume.unlink(missing_ok=True)

    def clean(self):
        assert not self.active.exists()
        with LOCK.open("r+") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        for clone in ("koreader.sh", "fbink", "koreader-fb.dump", "gnutar"):
            assert not (Path("/var/tmp") / clone).exists(), clone

    def seed_previous_profile(self):
        for name in USER_FILES:
            path = STORAGE / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(name.encode())

    def verify_previous_profile(self):
        for name in USER_FILES:
            assert (STORAGE / name).read_bytes() == name.encode(), name
