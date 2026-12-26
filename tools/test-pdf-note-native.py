#!/usr/bin/env python3
"""Exercise the exact installed ARM MuPDF from the checked ZIP under QEMU user mode."""

import argparse
import hashlib
import json
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
from zipfile import ZipFile

from dependencies import sha256
from native_pdf_evidence import CASES, FIXTURE, PROBE, annotations, check_log, inspect


def unpack_runtime(archive, target):
    with ZipFile(archive) as bundle:
        entries = bundle.infolist()
        if len(entries) != len({entry.filename for entry in entries}):
            raise ValueError("Duplicate members in checked ZIP")
        manifest = dict(line.split("  ", 1)[::-1]
                        for line in bundle.read("KOReader-UPDATE.sha256").decode("ascii").splitlines())
        for entry in entries:
            if not entry.filename.startswith("koreader/") or entry.is_dir():
                continue
            path = target / entry.filename
            mode = entry.external_attr >> 16
            if not path.resolve().is_relative_to(target) or not stat.S_ISREG(mode):
                raise ValueError(f"Unexpected runtime entry: {entry.filename}")
            if entry.filename == "koreader/update_once.marker":
                continue  # The KUAL trigger is intentionally outside the installed-file manifest.
            contents = bundle.read(entry)
            if manifest.get(entry.filename) != hashlib.sha256(contents).hexdigest():
                raise ValueError(f"Update checksum mismatch for {entry.filename}")
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(contents)
            path.chmod(mode & 0o777)
    return target / "koreader"


def verify_case(runtime, output, qemu, sysroot, expected, mode, phase, action, lifetime):
    key = f"{mode}-{phase}-{action}-{lifetime}"
    path = output / f"{key}.pdf"
    shutil.copyfile(FIXTURE, path)
    options = ["-joff"] if mode == "interpreter" else []
    command = [qemu, "-cpu", "cortex-a9", "-L", str(sysroot),
               "-E", f"LD_LIBRARY_PATH={runtime / 'libs'}:{sysroot / 'lib'}",
               "-E", "LD_BIND_NOW=1", "./luajit", *options, str(PROBE), str(path), phase, action, lifetime]
    run = subprocess.run(command, cwd=runtime, text=True, capture_output=True, timeout=30)
    log = output / f"{key}.log"
    header = f"KINDLEHF_NATIVE_PDF_CASE\t{key}\t{run.returncode}\n"
    log.write_text(header + run.stdout + run.stderr, encoding="utf-8")
    if run.returncode:
        # A failed job may stop before the per-case logs are uploaded.
        raise RuntimeError(f"{key}: {qemu} exited with status {run.returncode}\n{run.stdout}{run.stderr}")
    check_log(key, header + run.stdout)
    return {"case": key, "pdf_sha256": sha256(path), "log_sha256": sha256(log),
            "annotations": annotations(path, expected, action)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--sysroot", type=Path, required=True)
    parser.add_argument("--qemu", default="qemu-arm")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    digest = sha256(args.archive)
    checksum = args.archive.with_name("SHA256SUMS")
    if f"{digest}  {args.archive.name}" not in checksum.read_text(encoding="ascii").splitlines():
        raise ValueError(f"Distribution failed the SHA-256 check in {checksum}")
    args.output.mkdir(parents=True, exist_ok=False)
    output = args.output.resolve()
    expected = inspect(FIXTURE)
    with tempfile.TemporaryDirectory(prefix="kindlehf-arm-pdf-") as directory:
        runtime = unpack_runtime(args.archive, Path(directory))
        observed = [verify_case(runtime, output, args.qemu, args.sysroot.resolve(), expected, *case) for case in CASES]
        report = {"distribution_sha256": digest, "fixture_sha256": sha256(FIXTURE),
                  "wrapper_sha256": sha256(runtime / "libs/libwrap-mupdf.so"),
                  "lua_sha256": sha256(runtime / "luajit"), "cases": observed}
    (output / "native-pdf.json").write_text(json.dumps(report, indent=2) + "\n")
    print(f"ARM PDF rollback verified in {len(observed)} cases for {digest}")


if __name__ == "__main__":
    main()
