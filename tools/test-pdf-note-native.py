#!/usr/bin/env python3
"""Exercise the exact installed ARM MuPDF from the checked ZIP under QEMU user mode."""

import argparse
import hashlib
from itertools import product
import json
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
from zipfile import ZipFile

from pypdf import PdfReader

from dependencies import sha256


TOOLS = Path(__file__).resolve().parent
FIXTURE = TOOLS / "ui/fixtures/pdf-note-transaction.pdf"
PROBE = TOOLS / "test-pdf-note-native.lua"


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


def inspect(path):
    reader = PdfReader(path, strict=True)
    if len(reader.pages) != 4:
        raise ValueError(f"{path}: wrong page count")

    def field(annot, name):
        value = annot.get(name)
        return name in annot, type(value).__name__, str(value)

    items = []
    for index, page in enumerate(reader.pages, 1):
        for reference in page.get("/Annots", []):
            annot = reference.get_object()
            items.append({
                "page": index, "identity": reference.idnum, "author": str(annot["/T"]),
                "subtype": str(annot["/Subtype"]), "quads": [float(x) for x in annot["/QuadPoints"]],
                "appearance_sha256": hashlib.sha256(annot["/AP"]["/N"].get_data()).hexdigest(),
                "rich_contents": field(annot, "/RC"), "contents": field(annot, "/Contents"),
            })
    if [item["page"] for item in items] != [1, 3, 4]:
        raise ValueError(f"{path}: wrong annotations")
    return items


def verify_case(runtime, output, qemu, sysroot, expected, mode, phase, action, lifetime):
    key = f"{mode}-{phase}-{action}-{lifetime}"
    path = output / f"{key}.pdf"
    shutil.copyfile(FIXTURE, path)
    options = ["-joff"] if mode == "interpreter" else []
    command = [qemu, "-cpu", "cortex-a9", "-L", str(sysroot),
               "-E", f"LD_LIBRARY_PATH={runtime / 'libs'}:{sysroot / 'lib'}",
               "-E", "LD_BIND_NOW=1", "./luajit", *options, str(PROBE), str(path), phase, action, lifetime]
    run = subprocess.run(command, cwd=runtime, text=True, capture_output=True, timeout=30)
    log = run.stdout + run.stderr
    (output / f"{key}.log").write_text(log)
    if run.returncode:
        # A failed job may stop before the per-case logs are uploaded.
        raise RuntimeError(f"{key}: {qemu} exited with status {run.returncode}\n{log}")
    expected_mode = "true" if mode == "jit" else "false"
    if f"KINDLEHF_NATIVE_PDF_OK\tarm\t{expected_mode}" not in run.stdout:
        raise ValueError(f"{key}: packaged LuaJIT did not complete the expected mode")
    items = inspect(path)
    if action == "cancel":
        if items != expected:
            raise ValueError(f"{key}: rollback changed a PDF field or appearance")
    else:
        changes = {"appearance_sha256", "contents", "rich_contents"}
        for before, after in zip(expected, items, strict=True):
            if (any(before[field] != after[field] for field in before.keys() - changes)
                    or after["contents"][-1] != "Новое • 测试" or after["rich_contents"][0]):
                raise ValueError(f"{key}: retry changed unrelated annotations or missed a note write")
    return {"case": key, "pdf_sha256": sha256(path), "annotations": items}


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
        cases = product(("interpreter", "jit"), ("before", "after"), ("cancel", "retry"), ("held", "closed"))
        observed = [verify_case(runtime, output, args.qemu, args.sysroot.resolve(), expected, *case) for case in cases]
        report = {"distribution_sha256": digest, "fixture_sha256": sha256(FIXTURE),
                  "wrapper_sha256": sha256(runtime / "libs/libwrap-mupdf.so"),
                  "lua_sha256": sha256(runtime / "luajit"), "cases": observed}
    (output / "native-pdf.json").write_text(json.dumps(report, indent=2) + "\n")
    print(f"ARM PDF rollback verified in {len(observed)} cases for {digest}")


if __name__ == "__main__":
    main()
