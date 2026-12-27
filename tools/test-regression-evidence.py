#!/usr/bin/env python3
"""Exercise the failure paths of the regression evidence verifier."""

import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest import mock

from jsonschema import Draft202012Validator

import dependencies
import regression_evidence as evidence
import stage_regression_replay as replay

from delivery.proof import platform
from delivery.tests.archives import ArchiveChecks
from delivery.tests.evidence_case import EvidenceCase
from delivery.tests.modules import ModuleChecks
from delivery.tests.surfaces import SurfaceChecks
from delivery.tests.vocabulary import VocabularyChecks


class EvidenceTest(ArchiveChecks, ModuleChecks, SurfaceChecks, VocabularyChecks, EvidenceCase):
    def test_oracle_dispatch_covers_catalog_and_rejects_unknown(self):
        for key in evidence.catalog_keys(self.catalog, []):
            self.assertTrue(callable(evidence.oracle_for(key)), key)
        self.assertNotEqual(evidence.oracle_for(("release.package", "first-book-open", "compact")),
                            evidence.oracle_for(("release.package", "distribution", "host")))
        with self.assertRaisesRegex(ValueError, "No verified oracle"):
            evidence.oracle_for(("unknown", "unknown", "host"))

    def test_paired_runs_reject_swapped_source_revisions(self):
        comparison = self.root / "paired.json"
        check = mock.Mock(key=("platform.reader", "input-and-wake", "compact"), comparison=comparison,
                          archive_paths={"base": "old.zip", "candidate": "new.zip"}, row=self.row,
                          evidence={"base": {"commit": "old"}, "candidate": {"commit": "new"}})
        runs = {"base": {"source": "old"}, "candidate": {"source": "new"}}
        with mock.patch.object(platform, "checker_for") as select:
            select.return_value.build_row.return_value = self.row
            comparison.write_text(json.dumps({"runs": runs}))
            platform.verify(check)
            runs["base"], runs["candidate"] = runs["candidate"], runs["base"]
            comparison.write_text(json.dumps({"runs": runs}))
            with self.assertRaisesRegex(ValueError, "independently measured"):
                platform.verify(check)

    def test_evidence_schema_does_not_replace_a_semantic_oracle(self):
        Draft202012Validator.check_schema(self.schema)
        report = self.report(self.row)
        Draft202012Validator(self.schema).validate(report)
        with self.assertRaisesRegex(ValueError, "Unexpected Vocabulary module oracle"):
            self.verify_rows(report)

    def test_required_profile_cannot_be_omitted(self):
        with self.assertRaisesRegex(ValueError, "Missing.*failed-bootstrap.*host"):
            self.verify_rows(self.report())

    def test_duplicate_row_and_unregistered_scope_are_rejected(self):
        with self.assertRaisesRegex(ValueError, "Duplicate evidence row"):
            self.verify_rows(self.report(self.row, self.row))
        with self.assertRaisesRegex(ValueError, "Unknown contracts"):
            self.report(self.row, scope=["unregistered"])

    def test_wrong_hash_and_changed_artifact_are_rejected(self):
        report = self.report(self.row)
        report["impact"]["expected_keys_sha256"] = "0" * 64
        with self.assertRaisesRegex(ValueError, "keys digest differs"):
            self.verify_rows(report)
        (self.root / "host.log").write_text("different fixture\n")
        with self.assertRaisesRegex(ValueError, "Wrong SHA-256"):
            self.verify_rows(self.report(self.row))

    def test_digest_reuse_is_local_and_rejects_replaced_files(self):
        path = self.root / "host.log"
        descriptor = self.descriptor(path)
        with mock.patch.object(dependencies, "sha256", wraps=dependencies.sha256) as digest:
            self.artifacts.digest(path)
            self.artifacts.check(descriptor)
            digest.assert_called_once_with(path)
            evidence.Artifacts(self.root).check(descriptor)
            self.assertEqual(digest.call_count, 2)
        original = path.stat()
        replacement = self.root / "replaced"
        replacement.write_bytes(b"x" * original.st_size)
        os.utime(replacement, ns=(original.st_atime_ns, original.st_mtime_ns))
        replacement.replace(path)
        with self.assertRaisesRegex(ValueError, "changed"):
            self.artifacts.check(descriptor)

    def test_replay_copies_are_independent_and_check_every_reference(self):
        report_path = self.root / "report.json"
        report = self.report(self.row)
        for directory in ("checked-package", "checked-baseline"):
            archive = self.root / directory / "kindle.zip"
            archive.parent.mkdir()
            archive.write_bytes(b"sample")
            archive.with_name("SHA256SUMS").write_text("checksum")
        descriptor = self.descriptor(archive)
        self.row["candidate"]["observables"].append(descriptor)
        with mock.patch.object(replay, "require_combined_rows"):
            for phase in ("pr", "release"):
                report["phase"] = phase
                report_path.write_text(json.dumps(report))
                replay.stage(report_path, self.root, self.root / phase)
                self.assertEqual((self.root / phase / descriptor["path"]).read_bytes(), b"sample")
            (self.root / "pr" / descriptor["path"]).write_bytes(b"broken")
            self.assertEqual((self.root / "release" / descriptor["path"]).read_bytes(), b"sample")
            self.row["candidate"]["observables"].append({**descriptor, "sha256": "0" * 64})
            report_path.write_text(json.dumps(report))
            with self.assertRaisesRegex(ValueError, "Wrong SHA-256"):
                replay.stage(report_path, self.root, self.root / "invalid")
            self.assertFalse((self.root / "invalid").exists())

    def test_root_escape_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "Invalid evidence path"):
            self.artifacts.check({"path": "../host.log", "sha256": "0" * 64})
        link = self.root / "outside.log"
        with tempfile.TemporaryDirectory(dir=self.root.parent) as other:
            file = Path(other) / "outside.log"
            file.write_text("external fixture\n")
            link.symlink_to(file)
            with self.assertRaisesRegex(ValueError, "outside the root"):
                self.artifacts.check({"path": "outside.log", "sha256": dependencies.sha256(file)})

    def test_grouped_reports_keep_relative_artifacts_under_the_evidence_root(self):
        group = self.root / "report"
        group.mkdir()
        grouped_log = group / "host.log"
        grouped_log.write_text("test fixture\n")
        report = group / "run.json"
        report.write_text(json.dumps(self.report(self.row)))
        row, = evidence.grouped_rows([report], self.root)
        for descriptor in (row["comparison"], row["candidate"]["log"], *row["candidate"]["observables"]):
            self.assertEqual(self.artifacts.check(descriptor), grouped_log.resolve())
        self.row["comparison"]["path"] = "../host.log"
        report.write_text(json.dumps(self.report(self.row)))
        with self.assertRaisesRegex(ValueError, "Invalid evidence path"):
            list(evidence.grouped_rows([report], self.root))

    def test_release_requires_all_cases_and_simulated_profiles(self):
        report = self.report(self.row)
        report["phase"] = "release"
        with self.assertRaisesRegex(ValueError, "requires the full"):
            self.verify_rows(report)
        report["rows"][0]["profile"] = "device"
        errors = list(Draft202012Validator(self.schema).iter_errors(report))
        self.assertTrue(any("device" in error.message for error in errors))
        report["rows"][0]["mode"] = "known-defect"
        errors = list(Draft202012Validator(self.schema).iter_errors(report))
        self.assertTrue(any(error.validator == "not" for error in errors))

    def test_scope_keeps_dependents_and_expands_unknown_changes(self):
        method, contracts = evidence.impact_for(self.catalog, ["addons/patches/20-vocab-selection.lua"])
        self.assertEqual(method, "scoped")
        self.assertIn("vocab.storage-and-review", contracts)
        self.assertIn("lookup.results", contracts)
        for path in ("addons/modules/kindlehf/new.lua", "tools/unknown-script.py"):
            method, contracts = evidence.impact_for(self.catalog, [path])
            self.assertEqual(method, "full")
            self.assertEqual(set(contracts), {row["id"] for row in self.catalog["contracts"]})


if __name__ == "__main__":
    unittest.main()
