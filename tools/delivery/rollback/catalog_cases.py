"""Replay the KUAL button up to the native picker and back to the journal."""
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
from .package import ROOT, RELEASES, compatible, digest
from .harness import Device
from .usb import Volume, identify, unpack


def index_row(n, checksum=None):
    return {"draft": False, "prerelease": False, "tag_name": "kindlehf-2025.10-" + n,
            "assets": [{"name": "SHA256SUMS", "state": "uploaded"},
                       {"name": f"koreader-kindlehf-v2025.10-{n}.zip",
                        "state": "uploaded", "digest": "sha256:" + (checksum or RELEASES[n])}]}


def verify_feed():
    with TemporaryDirectory() as tmp:
        base = Path(tmp)
        (base / "index").write_text("".join(f"{n} ab cd {sha}\n" for n, sha in RELEASES.items()))
        normal = [index_row(n) for n in RELEASES]
        normal[0]["published_at"] = "2026-12-14T10:14:29Z"
        normal[1]["published_at"] = "not a date"
        normal[2]["published_at"] = "2026-13-01T10:14:29Z"
        future = [index_row(str(n), "f"*64) for n in (41, 42, 43)]
        cases = [
            ("40", "offline", [39, 38, 37, 36]),
            ("39", normal, [38, 37, 36]),
            ("36", normal, []),
            ("40", [*normal[:2], dict(normal[2], draft=True), dict(normal[3], prerelease=True)], [37, 36]),
            ("40", [index_row("39", "f"*64), normal[1], normal[1], dict(normal[0], assets=[])], []),
            ("42", normal + future, [41, 40, 39, 38, 37, 36]),
            ("42", [dict(future[0], tag_name="kindlehf-2025.10-41;command"), False, {}], []),
        ]
        for n, rows, expected in cases:
            (base / "releases.json").write_text("[" if rows == "offline" else json.dumps(rows))
            subprocess.run(["luajit", ROOT / "addons/rollback/catalog.lua", base, n],
                           cwd=ROOT / "runtime/kindlehf-v2025.10/koreader", check=True)
            actual = (base / "choices").read_text().splitlines()
            assert actual == [n, *map(str, expected)], (actual, expected)
            dates = (base / "choices.dates").read_text().splitlines()
            assert dates == (["36 14 Dec 2026"] if rows != "offline" and 36 in expected else []), dates
        print("Dynamic release list, offline, withdrawals, bad assets and later releases verified", flush=True)


def bridge(device):
    # The unmodified production launcher is read from the actual installed ZIP.
    # Intercept the last handoff to the Kindle WM only. The SDL suite runs
    # picker.lua with real widgets and emits the same response file.
    script = device.driver.read_text()
    entry = '/bin/sh "$stage/launcher.sh" --kual'
    assert script.count(entry) == 1
    device.driver.write_text(script.replace(entry, 'bridge --kual'))
    device.tool("bridge", r'''
set -eu
[ "$1" = --kual ] && [ -f "$2" ] && [ -d "$KO_HOME" ] && [ "$KOREADER_PROJECT_LOCKED" = 1 ]
wrapper=$KO_HOME/../launcher.sh
/bin/sh -n "$wrapper"
grep -Fq './luajit "$@" >>"$KO_HOME/picker.log"' "$wrapper"
! grep -Eq '^ +(\./reader.lua|iptables )' "$wrapper"
cp "$3" "$TEST_ROOT/shown"
if [ -f "$TEST_ROOT/answer" ]; then cp "$TEST_ROOT/answer" "$4"; fi
echo 'Picker opened'
''')
    device.tool("curl", r'''
while [ "$#" -gt 2 ]; do shift; done
case "$2" in
    https://api.github.com/repos/depdiller/koreader-kindle/releases\?*)
        [ -f "$TEST_ROOT/feed" ] || exit 6
        cp "$TEST_ROOT/feed" "$1" ;;
    *) echo unexpected > "$TEST_ROOT/network"; exit 6 ;;
esac
''')


def select(device, current, options, choice=None, invalid=False):
    answer = device.base / "answer"
    if choice is not None:
        answer.write_text(choice + "\n")
    else:
        answer.unlink(missing_ok=True)
    (device.base / "shown").unlink(missing_ok=True)
    message = "Release not available" if invalid else ("Installed v2025.10-" + choice if choice else "Picker opened")
    device.click("open", message, error=invalid)
    actual = (device.base / "shown").read_text().splitlines()
    assert actual == [current, *options], actual


def history_cycle(root, stock, new, history, kit, sync, suites):
    profiles = {s.number: compatible(s, new) for s in history}
    d = Device(root, kit, stock, usb=True)
    bridge(d)
    files = unpack(kit, digest(kit))
    media = Volume(d.storage)
    assert identify(media, files) == "39 (stock)"
    for earlier in history:
        # The old, unpatched DB is supported as a source only on stock 39.
        try:
            identify(earlier.archive, files)
        except ValueError:
            continue
        raise AssertionError(f"Incorrect stock profile: {earlier.number}")
    options = sorted(profiles, reverse=True)
    select(d, "39", options)
    d.verify(stock, new)
    assert not (d.storage / ".kindlehf-rollback-backups").exists()
    (d.base / "feed").write_text(json.dumps([index_row(n) for n in RELEASES]))
    select(d, "39", options, "40", invalid=True)
    d.verify(stock, new)
    for i, n in enumerate(options):
        print(f"Checking picker {39-i} -> {n} + Sync", flush=True)
        select(d, str(39-i), options[i:], n)
        d.verify(profiles[n], new)
        assert identify(media, files) == n + " + Sync"
        d.click("status", f"Verified KOReader 2025.10-{n} + Sync")
        suites(d, stock, n)
    select(d, options[-1], [])
    d.click("choose 40", "Confirm 40")
    d.click("confirm 40", "Installed v2025.10-40")
    d.verify(new, stock)
    # Share one sync lineage across every transition, including the oldest UI.
    originals = {name: name.read_bytes() for name in (d.db, d.cache)}
    for n in options:
        sync(d, "seed")
        select(d, "40", ["39", *options], n)
        d.verify(profiles[n], new)
        sync(d, "rollback")
        d.click("choose 40", "Confirm 40")
        d.click("confirm 40", "Installed v2025.10-40")
        sync(d, "return")
        d.verify(new, profiles[n])
        # Each seed starts with the same database contents and review fields.
        if n != options[-1]:
            for name in (d.db, d.cache):
                name.write_bytes(originals[name])
