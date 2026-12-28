"""Run the isolated KUAL picker against a pinned KOReader SDL runtime."""
import argparse
import hashlib
import os
from pathlib import Path
import platform
import shutil
import struct
import subprocess
from tempfile import TemporaryDirectory

from delivery.desktop.options import APPIMAGE_SHA256, PROFILES


ROOT = Path(__file__).resolve().parents[1]
PICKER = ROOT / "addons/rollback/picker.lua"
DRIVER = ROOT / "tools/test-rollback-picker.lua"
PROFILES_TO_TEST = ("compact", "paperwhite12", "paperwhite12-landscape")


def exercise(runtime, profile, output, case, choices, expected=None, error=None):
    width, height, dpi = PROFILES[profile]
    stage = runtime.parent / profile / case
    stage.mkdir(parents=True)
    evidence = output / profile / case
    evidence.mkdir(parents=True, exist_ok=True)
    (stage / "choices").write_text(choices)
    picker = stage / "picker-v4.lua"
    shutil.copyfile(PICKER, picker)
    shutil.copyfile(PICKER.with_name("dialog.lua"), stage / "dialog-v4.lua")
    if case in {"choose", "sync", "official", "wide"}:
        dates = {"41": "28 Dec 2026", "40": "27 Dec 2026"}
        (stage / "choices.dates").write_text("".join(
            f"{n} {dates.get(n, '14 Dec 2026')}\n" for n in choices.splitlines()[1:]))
    target = stage / "choice"
    env = dict(HOME=str(stage), KO_HOME=str(stage / "scratch"), LC_ALL="C.UTF-8",
               SDL_VIDEODRIVER="dummy", SDL_RENDER_DRIVER="software", PATH=os.defpath,
               EMULATE_READER_W=str(width), EMULATE_READER_H=str(height),
               EMULATE_READER_DPI=str(dpi), EMULATE_BW_SCREEN="1", EMULATE_BB_TYPE="BB8")
    command = ["./luajit", DRIVER, picker, stage / "choices", target, case, evidence]
    result = subprocess.run(command, cwd=runtime, env=env, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=30)
    (evidence / "run.log").write_bytes(result.stdout)
    if bool(result.returncode) != bool(error) or (error and error.encode() not in result.stdout):
        raise AssertionError(f"{profile}/{case} exit {result.returncode}\n{result.stdout.decode(errors='replace')}")
    if (target.read_bytes() if target.exists() else None) != expected:
        raise AssertionError(f"{profile}/{case} unexpected or missing selection")
    if case not in {"invalid", "higher", "missing"} and b"PICKER_DEVICE_CLOSED" not in result.stdout:
        raise AssertionError(f"{profile}/{case} device teardown skipped")
    if case == "choose":
        frames = ["first", "middle", "last", "confirm", "back", "outside", "cancel"]
        images = {name: (evidence / (name + ".png")).read_bytes() for name in frames}
        for frame in images.values():
            if frame[:8] != b"\x89PNG\r\n\x1a\n" or struct.unpack(">II", frame[16:24]) != (width, height):
                raise AssertionError(f"{profile} wrong framebuffer size")
        if len(set(images.values())) != 4 or any(images[name] != images["last"] for name in frames[-3:]):
            raise AssertionError(f"{profile} page was not restored on dismissal")
        trace = (evidence / "display.tsv").read_text().splitlines()
        if not any(row.split("\t")[5:10] == ["full", "0", "0", str(width), str(height)]
                   for row in trace if row.startswith("update\t1\t")):
            raise AssertionError(f"{profile} missing initial full refresh")
        modes = [row.split("\t")[5] for row in trace if row.startswith("update\t")]
        if modes[0] != "full" or set(modes[1:]) != {"ui"}:
            raise AssertionError(f"{profile} unexpected picker refresh {modes}")
        probes = [line.split("\t") for line in trace if line.startswith("probe\t")]
        if [row[2] for row in probes] != frames + ["end"] or any(int(row[3]) for row in probes):
            raise AssertionError(f"{profile} incomplete refresh {probes}")
    print(f"rollback picker {profile} {case} OK")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--appimage", type=Path, required=True)
    parser.add_argument("--profile", choices=PROFILES_TO_TEST)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    with TemporaryDirectory() as work:
        root = Path(work)
        image = root / "app"
        shutil.copyfile(args.appimage, image)
        if hashlib.sha256(image.read_bytes()).hexdigest() != APPIMAGE_SHA256["v2025.10"][platform.machine()]:
            raise ValueError("unexpected KOReader AppImage")
        image.chmod(0o700)
        subprocess.run([image, "--appimage-extract"], cwd=root, stdout=subprocess.DEVNULL,
                       check=True, timeout=90)
        runtime = root / "squashfs-root"
        output = args.output.resolve() if args.output else root / "evidence"
        for profile in ([args.profile] if args.profile else PROFILES_TO_TEST):
            params = (runtime, profile, output)
            exercise(*params, "choose", "".join(f"{n}\n" for n in range(49, 35, -1)), b"36\n")
            exercise(*params, "sync", "39\n38\n37\n36\n", b"38\n")
            exercise(*params, "official", "42\n41\n40\n39\n38\n37\n36\n", b"40\n")
            exercise(*params, "wide", "99999999\n99999998\n", b"99999998\n")
            exercise(*params, "empty", "36\n")
            for case in ("cancel", "outside", "back", "quit"):
                exercise(*params, case, "40\n39\n")
            exercise(*params, "failure", "40\n39\n", error="injected loop error")
            exercise(*params, "shutdown", "40\n39\n", error="injected shutdown error")
            exercise(*params, "invalid", "40\n39\n39\n", error="invalid release")
            exercise(*params, "higher", "39\n40\n", error="invalid release order")
            exercise(*params, "missing", "", error="missing current release")


if __name__ == "__main__":
    main()
