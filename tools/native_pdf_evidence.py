"""Shared observations for the ARM PDF writer and offline archive replay."""

import hashlib
from itertools import product
from pathlib import Path
from zipfile import ZipFile

from dependencies import sha256


TOOLS = Path(__file__).resolve().parent
FIXTURE = TOOLS / "ui/fixtures/pdf-note-transaction.pdf"
PROBE = TOOLS / "test-pdf-note-native.lua"
CASES = tuple(product(("interpreter", "jit"), ("before", "after"), ("cancel", "retry"), ("held", "closed")))


def evidence_files(directory):
    return [directory / "native-pdf.json",
            *(directory / ("-".join(case) + suffix) for case in CASES for suffix in (".pdf", ".log"))]


def inspect(path):
    from pypdf import PdfReader

    reader = PdfReader(path, strict=True)
    if len(reader.pages) != 4:
        raise ValueError(f"{path}: wrong page count")

    def field(annot, name):
        value = annot.get(name)
        return [name in annot, type(value).__name__, str(value)]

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


def check_log(key, log):
    lines = log.splitlines()
    markers = [line.split("\t")[:3] for line in lines if line.startswith("KINDLEHF_NATIVE_PDF_OK")]
    mode = "true" if key.startswith("jit-") else "false"
    if (not lines or lines[0] != f"KINDLEHF_NATIVE_PDF_CASE\t{key}\t0"
            or markers != [["KINDLEHF_NATIVE_PDF_OK", "arm", mode]]):
        raise ValueError(f"{key}: packaged LuaJIT did not complete the expected case and mode")


def annotations(path, expected, action):
    key = path.stem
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
    return items


def verify(directory, archive, digest, report, *, replay):
    with ZipFile(archive) as bundle:
        identity = {
            "distribution_sha256": digest, "fixture_sha256": sha256(FIXTURE),
            "wrapper_sha256": hashlib.sha256(bundle.read("koreader/libs/libwrap-mupdf.so")).hexdigest(),
            "lua_sha256": hashlib.sha256(bundle.read("koreader/luajit")).hexdigest(),
        }
    if set(report) != {*identity, "cases"} or any(report[k] != v for k, v in identity.items()):
        raise ValueError("ARM PDF report does not match the candidate ZIP, runtime or fixture")
    # The producer has already inspected the PDFs. The standalone verifier parses them again.
    expected = inspect(FIXTURE) if replay else None
    for case, recorded in zip(CASES, report["cases"], strict=True):
        key = "-".join(case)
        pdf, log = directory / f"{key}.pdf", directory / f"{key}.log"
        check_log(key, log.read_text(encoding="utf-8"))
        items = annotations(pdf, expected, case[2]) if replay else recorded["annotations"]
        if recorded != {"case": key, "pdf_sha256": sha256(pdf), "log_sha256": sha256(log), "annotations": items}:
            raise ValueError(f"{key}: ARM PDF evidence differs from the measured case")
    return {"cases": len(CASES), "report_sha256": sha256(directory / "native-pdf.json")}
