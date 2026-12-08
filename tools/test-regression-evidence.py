#!/usr/bin/env python3
"""Exercise the failure paths of the regression evidence verifier."""

import json
from pathlib import Path
import tempfile
import unittest
from unittest import mock
from zipfile import ZipFile

from jsonschema import Draft202012Validator

import build
import check_ui_surface_scope as ui_scope
import dependencies
import regression_evidence as evidence
from ui_test import checked_distribution, stage_from_distribution


class EvidenceTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.catalog = evidence.read_json(evidence.CATALOG)
        self.schema = evidence.read_json(evidence.SCHEMA)
        self.artifacts = evidence.Artifacts(self.root)
        log = self.root / "host.log"
        log.write_text("test fixture\n")
        descriptor = self.descriptor(log)
        self.scope = ["runtime.module-install"]
        self.row = {
            "contract": self.scope[0],
            "case": "failed-bootstrap",
            "profile": "host",
            "mode": "candidate-only",
            "base": None,
            "input": {"fixture_sha256": "a" * 64},
            "candidate": {
                "status": "pass",
                "log": descriptor,
                "observables": [descriptor],
                "environment": "test fixture",
                "koreader_version": "v2025.10",
                "command_or_steps": "exercise missing module",
            },
            "comparison": descriptor,
            "oracle_version": "1",
            "normalization": [],
            "allowed_deltas": [],
            "base_absence_reason": "Vocabulary query module is introduced by this change",
        }

    def descriptor(self, path):
        return {"sha256": dependencies.sha256(path), "path": path.relative_to(self.root).as_posix()}

    def report(self, *rows, scope=None):
        scope = scope or self.scope
        keys = evidence.catalog_keys(self.catalog, scope)
        revision = {"commit": "b" * 40, "tree": "c" * 40, "dependency_lock_sha256": "d" * 64}
        return {
            "base": revision,
            "candidate": revision,
            "harness_commit": "e" * 40,
            "catalog_sha256": "f" * 64,
            "impact": {"method": "scoped", "contracts": scope,
                       "expected_keys_sha256": evidence.key_digest(keys), "reason": "test fixture"},
            "rows": list(rows),
            "version": 3,
            "phase": "pr",
        }

    def verify_rows(self, report, digests=None):
        evidence.verify_rows(report, self.catalog, self.artifacts, digests or {})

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

    def test_ui_assurance_rejects_removing_a_state_or_required_observation(self):
        registry = evidence.read_json(evidence.REGISTRY)
        assurance = evidence.read_json(ui_scope.ASSURANCE)
        ui_scope.validate_assurance(self.catalog, registry, assurance)
        surface = next(item for item in registry["surfaces"] if item["id"] == "reader.selection")
        state = next(item for item in surface["states"] if item["id"] == "dropdown-placement-and-close")
        surface["states"].remove(state)
        with self.assertRaisesRegex(ValueError, "reader.selection/dropdown-placement-and-close"):
            ui_scope.validate_assurance(self.catalog, registry, assurance)
        surface["states"].append(state)
        for proof in state["evidence"]:
            proof["checks"] = [check for check in proof["checks"] if check != "geometry"]
        with self.assertRaisesRegex(ValueError, "required checks changed"):
            ui_scope.validate_assurance(self.catalog, registry, assurance)

    def test_ui_assurance_needs_a_matching_zip_and_rendered_profile(self):
        base, candidate = "a" * 64, "b" * 64
        digests = {"base": base, "candidate": candidate}
        refs = {side: self.catalog["reviewedBase"] for side in digests}
        surface = "native.button-controls"
        state = surface + "/other-protected-primitives"
        catalog = self.catalog
        registry = evidence.read_json(evidence.REGISTRY)
        assurance = evidence.read_json(ui_scope.ASSURANCE)
        row = {"contract": "ui.native-primitives", "case": "title-dialog-text", "profile": "compact",
               "base": {"distribution_sha256": base}, "candidate": {"distribution_sha256": candidate},
               "comparison": {"sha256": "c" * 64}}
        covered = ui_scope.measure(catalog, registry, assurance, refs, digests, [row])
        self.assertNotIn(state, ui_scope.blockers(covered)["compact"])
        self.assertIn(state, ui_scope.blockers(covered)["paperwhite12-landscape"])
        row["candidate"]["distribution_sha256"] = "0" * 64
        stale = ui_scope.measure(catalog, registry, assurance, refs, digests, [row])
        self.assertIn(state, ui_scope.blockers(stale)["compact"])

    def test_installation_assurance_checks_unchanged_surfaces(self):
        registry = evidence.read_json(evidence.REGISTRY)
        assurance = evidence.read_json(ui_scope.ASSURANCE)
        refs = {side: self.catalog["reviewedBase"] for side in ("base", "candidate")}
        digests = {"base": "a" * 64, "candidate": "b" * 64}
        input_paths = ["addons/plugins/koassistant.koplugin/koassistant_ui/prompts_manager.lua"]
        with mock.patch.object(ui_scope, "changed_paths", return_value=input_paths):
            scoped = ui_scope.measure(self.catalog, registry, assurance, refs, digests, [])
            release = ui_scope.measure(self.catalog, registry, assurance, refs, digests, [], full=True)
        self.assertEqual(scoped["method"], "scoped")
        self.assertLess(set(scoped["surfaces"]), set(release["surfaces"]))
        self.assertEqual(set(release["profiles"]["compact"]), set(assurance["requiredStates"]))

    def test_ui_consumers_expand_the_same_contract_scope(self):
        registry = evidence.read_json(evidence.REGISTRY)
        affected = evidence.impact(self.catalog, registry, ["addons/patches/27-vocab-anki.lua"])
        self.assertEqual(affected["method"], "scoped")
        self.assertLessEqual({"ui.rendered-geometry", "vocab.passage", "windows.stack"},
                             set(affected["contracts"]))
        shared = evidence.impact(self.catalog, registry, ["addons/patches/2-action-layout.lua"])
        self.assertIn("ui.rendered-geometry", shared["contracts"])
        self.assertGreaterEqual(len(shared["surfaces"]), 32)
        unknown = evidence.impact(self.catalog, registry, ["addons/patches/299-new-window.lua"])
        self.assertEqual(unknown["method"], "full")
        self.assertEqual(len(unknown["surfaces"]), len(registry["surfaces"]))

    def test_distribution_source_identity_and_checksum(self):
        stage = self.root / "source/koreader"
        file = stage / "patches/kindlehf/ui.lua"
        file.parent.mkdir(parents=True)
        file.write_text("return true\n")
        release = self.root / "candidate"
        build.package_distribution(stage.parent, release, "kindle.zip")
        package = release / "kindle.zip"
        digest = checked_distribution(package)
        with ZipFile(package) as archive:
            stage_from_distribution(archive, stage, self.root / "tested-project")
        self.assertEqual((self.root / "tested-project/patches/kindlehf/ui.lua").read_bytes(), file.read_bytes())
        with ZipFile(package, "a") as archive:
            archive.writestr("koreader/patches/888-extra.lua", "return 1")
        with self.assertRaisesRegex(ValueError, "SHA-256"):
            checked_distribution(package)
        self.assertNotEqual(dependencies.sha256(package), digest)
        with ZipFile(package) as archive, self.assertRaisesRegex(ValueError, "file list differs"):
            stage_from_distribution(archive, stage, self.root / "bad-project")

    def test_zip_inventory_detects_a_new_nested_path_and_mode_change(self):
        zips = {}
        for name in ("base", "candidate"):
            stage = self.root / name
            stage.mkdir()
            (stage / "koreader").mkdir()
            main = stage / "koreader/reader.lua"
            main.write_text("reader")
            if name == "candidate":
                main.chmod(0o755)
                modules = stage / "koreader/patches/kindlehf"
                modules.mkdir(parents=True)
                (modules / "queries.lua").write_text("return {}")
            release = self.root / (name + "-package")
            build.package_distribution(stage, release, "kindle.zip")
            zips[name] = self.descriptor(release / "kindle.zip")
        comparison = self.root / "comparison.json"
        comparison.write_text(json.dumps(zips))
        report = self.report(self.row)
        expected = ["koreader/patches/kindlehf/queries.lua", "koreader/reader.lua"]
        report["inventory_delta"] = [
            {"comparison": self.descriptor(comparison), "variant": "distribution", "allowed_paths": expected}
        ]
        digests = {name: archive["sha256"] for name, archive in zips.items()}
        rules = {"distribution": expected.copy()}
        evidence.verify_inventory(report, self.artifacts, digests, rules)
        expected.remove("koreader/reader.lua")
        with self.assertRaisesRegex(ValueError, "allowed paths differ"):
            evidence.verify_inventory(report, self.artifacts, digests, rules)
        with self.assertRaisesRegex(ValueError, "different candidate distribution"):
            evidence.verify_inventory(report, self.artifacts, dict(digests, candidate="0" * 64), rules)


if __name__ == "__main__":
    unittest.main()
