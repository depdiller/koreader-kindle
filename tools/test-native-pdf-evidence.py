"""Check the ARM evidence contract without requiring QEMU or a PDF parser."""

import hashlib
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
from zipfile import ZipFile

import check_package_evidence as package
from dependencies import sha256
import native_pdf_evidence as native


class NativePDFEvidence(unittest.TestCase):
    def setUp(self):
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        self.root = Path(work.name).resolve()
        self.folder = self.root / "checked-package/arm-pdf"
        self.folder.mkdir(parents=True)
        for directory in (self.root / "main-reference", self.folder.parent):
            directory.mkdir(exist_ok=True)
            archive = directory / "kindle.zip"
            with ZipFile(archive, "w") as bundle:
                bundle.writestr("koreader/luajit", b"lua")
                bundle.writestr("koreader/libs/libwrap-mupdf.so", b"wrapper")
            (directory / "SHA256SUMS").write_text(f"{sha256(archive)}  kindle.zip\n")
            (directory / "repeat-kindle.zip").write_bytes(archive.read_bytes())
        self.report = {"distribution_sha256": sha256(archive), "fixture_sha256": sha256(native.FIXTURE),
                       "lua_sha256": hashlib.sha256(b"lua").hexdigest(),
                       "wrapper_sha256": hashlib.sha256(b"wrapper").hexdigest(), "cases": []}
        for case in native.CASES:
            key = "-".join(case)
            pdf, log = self.folder / f"{key}.pdf", self.folder / f"{key}.log"
            pdf.write_text(case[2])
            mode = "true" if case[0] == "jit" else "false"
            log.write_text(f"KINDLEHF_NATIVE_PDF_CASE\t{key}\t0\nKINDLEHF_NATIVE_PDF_OK\tarm\t{mode}\n")
            self.report["cases"].append({"case": key, "pdf_sha256": sha256(pdf), "log_sha256": sha256(log),
                                         "annotations": self.inspect(pdf)})

    @staticmethod
    def inspect(path):
        value = "original" if path == native.FIXTURE or path.read_text() == "cancel" else "Новое • 测试"
        return [{"contents": [True, "string", value], "rich_contents": [False, "NoneType", "None"]}]

    def measure(self, replay):
        (self.folder / "native-pdf.json").write_text(json.dumps(self.report))
        with patch.object(native, "inspect", side_effect=self.inspect):
            return package.measure(self.root, "distribution", replay=replay)

    def test_candidate_alone_carries_exact_matrix(self):
        initial = self.measure(False)
        self.assertEqual(self.measure(True), initial)
        self.assertEqual(initial["native_pdf"]["cases"], 16)
        files = set(self.folder.iterdir())
        self.assertEqual(len(files), 33)
        for side in package.SIDES:
            _, paths = package.files(self.root, "distribution", side)
            self.assertEqual(set(paths) & files, files if side == "candidate" else set())

    def test_missing_case(self):
        self.report["cases"].pop()
        with self.assertRaises(ValueError):
            self.measure(True)

    def test_foreign_zip(self):
        self.report["distribution_sha256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "candidate ZIP"):
            self.measure(True)

    def test_wrong_mode_even_with_updated_log_hash(self):
        row = self.report["cases"][0]
        log = self.folder / (row["case"] + ".log")
        log.write_text(log.read_text().replace("false", "true"))
        row["log_sha256"] = sha256(log)
        with self.assertRaisesRegex(ValueError, "mode"):
            self.measure(True)

    def test_reparse_rollback_even_with_updated_pdf_hash(self):
        row = self.report["cases"][0]
        pdf = self.folder / (row["case"] + ".pdf")
        pdf.write_text("retry")
        row.update(pdf_sha256=sha256(pdf), annotations=self.inspect(pdf))
        with self.assertRaisesRegex(ValueError, "rollback"):
            self.measure(True)


if __name__ == "__main__":
    unittest.main()
