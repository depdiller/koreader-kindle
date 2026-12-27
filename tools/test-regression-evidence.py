#!/usr/bin/env python3
"""Exercise the failure paths of the regression evidence verifier."""

import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest import mock
from zipfile import ZipFile

from jsonschema import Draft202012Validator

import build
import check_main_parity as parity
import check_ui_surface_scope as ui_scope
import dependencies
import regression_evidence as evidence
import stage_regression_replay as replay
from stage_regression_replay import require_combined_rows
from ui_test import checked_distribution, stage_from_distribution


class EvidenceTest(unittest.TestCase):
    def test_equal_but_incomplete_windows_cannot_close_state_coverage(self):
        import check_acceptance as windows

        manifest = evidence.read_json(windows.MANIFEST)
        registered = ui_scope.states_of(evidence.read_json(evidence.REGISTRY))
        windows.routes(registered, manifest)
        self.assertEqual(len(registered), 74)
        self.assertFalse(any(state["gaps"] for state in registered.values()))
        for group in manifest:
            for profile in windows.run_acceptance.PROFILES:
                expected = windows.required_labels(manifest, group, profile)
                data = {label: [state] for label, state in expected.items()}
                windows.require_observations(manifest, group, profile, data)
                label = next(iter(data))
                del data[label]
                with self.assertRaisesRegex(ValueError, "missing"):
                    windows.require_observations(manifest, group, profile, data)
                data[label] = ["wrong/owner"]
                with self.assertRaisesRegex(ValueError, "misattributed"):
                    windows.require_observations(manifest, group, profile, data)
        del manifest["reading"]
        with self.assertRaisesRegex(ValueError, "groups"):
            windows.routes(registered, manifest)

    def test_windows_reject_wrong_zip_renderer_and_pixel_drift(self):
        import run_acceptance as windows
        import struct

        ui = windows.ui_test
        core = next(iter(ui.APPIMAGE_SHA256))
        arch = next(iter(ui.APPIMAGE_SHA256[core]))
        renderer = ui.APPIMAGE_SHA256[core][arch]
        w, h, dpi = ui.PROFILES["compact"]
        refs = {"base": "a" * 40, "candidate": "b" * 40}
        digests = {side: ref[0] * 64 for side, ref in refs.items()}
        for side, ref in refs.items():
            dest = self.root / side
            dest.mkdir()
            stamp = dict(source=ref, distribution_sha256=digests[side], width=w, height=h, dpi=dpi,
                         core=core, arch=arch, profile="compact", appimage_sha256=renderer, cycles=1)
            (dest / "profile.json").write_text(json.dumps(stamp))
            (dest / "observations.tsv").write_text(f"book/menu\tlabel\tchecked\t{w}\t{h}\n")
            (dest / "run.log").write_text("KINDLE_UI_TEST_OK\n")
            (dest / "probe-label.png").write_bytes(b"\x89PNG\r\n\x1a\n" + bytes(8) + struct.pack(">II", w, h))
        windows.compare(self.root, "compact", refs, digests)
        with self.assertRaisesRegex(ValueError, "distribution"):
            windows.compare(self.root, "compact", refs, {**digests, "base": digests["candidate"]})
        dest = self.root / "candidate"
        image = dest / "probe-label.png"
        image.write_bytes(image.read_bytes() + b"drift")
        with self.assertRaisesRegex(ValueError, "differ"):
            windows.compare(self.root, "compact", refs, digests)
        (dest / "profile.json").write_text(json.dumps({**stamp, "appimage_sha256": "0" * 64}))
        with self.assertRaisesRegex(ValueError, "renderer"):
            windows.compare(self.root, "compact", refs, digests)

    def test_repair_rejects_symmetric_failure_and_swapped_orientation(self):
        import run_acceptance as windows
        import struct

        w, h, dpi = windows.ui_test.PROFILES["compact"]
        for side in ("base", "candidate"):
            dest = self.root / side
            dest.mkdir()
            (dest / "repair-late-first-reply.png").write_bytes(
                b"\x89PNG\r\n\x1a\n" + bytes(8) + struct.pack(">II", w, h))
            (dest / "repair-late-first-reply.txt").write_text("Old document\n")
            for kind in ("markdown", "plain"):
                prefix = dest / f"repair-closed-scroll-{kind}"
                prefix.with_suffix(".png").write_bytes((dest / "repair-late-first-reply.png").read_bytes())
                prefix.with_suffix(".txt").write_text("queued=true calls=1\n" if side == "base"
                                                     else "queued=false calls=0\n")
        with self.assertRaisesRegex(ValueError, "unexpected result"):
            windows.repairs(self.root, "assistant", "compact")
        (dest / "repair-late-first-reply.txt").write_text("Current document\n")
        windows.repairs(self.root, "assistant", "compact")
        for image in self.root.glob("*/repair-*.png"):
            image.write_bytes(image.read_bytes()[:16] + struct.pack(">II", h, w))
        with self.assertRaisesRegex(ValueError, "unexpected result"):
            windows.repairs(self.root, "assistant", "compact")

    def test_capture_rejects_symmetric_truncation(self):
        frames = dict.fromkeys(parity.REQUIRED_FRAMES)
        self.assertEqual(len(frames), 55)
        tables = {"capture-geometry.tsv": [1] * 16, "card-headers.tsv": [1] * 16,
                  "capture-refresh.tsv": [1] * 22}
        parity.require_complete(frames, tables)
        for name in tables:
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, name):
                parity.require_complete(frames, {**tables, name: tables[name][:-1]})
        frames.pop("rollback-INSERT.png")
        with self.assertRaisesRegex(ValueError, "rollback-INSERT"):
            parity.require_complete(frames, tables)

    def test_combined_replay_requires_even_wholly_absent_contracts(self):
        keys = evidence.catalog_keys(self.catalog, [])
        rows = [dict(contract=c, case=k, profile=p) for c, k, p in keys]
        local = [r for r in rows if r["contract"] != "ui.surface-coverage"]
        require_combined_rows(self.catalog, dict(phase="release", rows=rows))
        require_combined_rows(self.catalog, dict(phase="pr", rows=rows))
        with self.assertRaisesRegex(ValueError, "ui.surface-coverage"):
            require_combined_rows(self.catalog, dict(phase="pr", rows=local))
        require_combined_rows(self.catalog, dict(phase="local", rows=local))
        with self.assertRaisesRegex(ValueError, "ui.surface-coverage"):
            require_combined_rows(self.catalog, dict(phase="release", rows=local))
        with self.assertRaisesRegex(ValueError, "notes.editor"):
            require_combined_rows(self.catalog, dict(phase="local", rows=[
                r for r in local if r["contract"] != "notes.editor"]))

    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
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
        digests["main"] = base
        digests["base"] = "d" * 64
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

    def test_main_pin_rejects_replaced_archive_even_with_new_checksum(self):
        archive = self.root / "kindle.zip"
        archive.write_bytes(b"replacement")
        digest = dependencies.sha256(archive)
        (self.root / "SHA256SUMS").write_text(f"{digest}  kindle.zip\n")
        with self.assertRaisesRegex(ValueError, "requires --main-zip"):
            evidence.checked_main(self.catalog, None)
        with self.assertRaisesRegex(ValueError, "Wrong main reference ZIP"):
            evidence.checked_main(self.catalog, archive)
        with self.assertRaisesRegex(ValueError, "commit or tree"):
            evidence.checked_main({**self.catalog, "mainBase": self.catalog["reviewedBase"]}, archive)

    def test_main_contracts_cannot_reuse_historical_results(self):
        digests = {"base": "a" * 64, "candidate": "b" * 64, "main": self.catalog["mainZipSha256"]}
        keys = evidence.catalog_keys(self.catalog, [])
        self.assertEqual(sum(mode == "parity" for mode, _ in keys.values()), 137)
        for (name, case, profile), (mode, _) in keys.items():
            with self.subTest(contract=name, case=case, profile=profile):
                expected = "main" if mode == "parity" else "base"
                self.assertEqual(evidence.distribution_for(name, "base", digests, case), digests[expected])
                self.assertEqual(evidence.distribution_for(name, "candidate", digests, case), digests["candidate"])
        refs = {side: self.catalog["reviewedBase"] for side in ("base", "candidate")}
        registry = evidence.read_json(evidence.REGISTRY)
        assurance = evidence.read_json(ui_scope.ASSURANCE)
        row = {"contract": "selection.menus", "case": "actions-and-order", "profile": "compact",
               "base": {"distribution_sha256": digests["main"]},
               "candidate": {"distribution_sha256": digests["candidate"]}, "comparison": {"sha256": "c" * 64}}
        state = "reader.selection/book-action-row"
        for side in ("main", "base"):
            row["base"]["distribution_sha256"] = digests[side]
            data = ui_scope.measure(self.catalog, registry, assurance, refs, digests, [row], full=True)
            self.assertEqual(bool(data["profiles"]["compact"][state]["receipts"]), side == "main")

    def test_budget_rejects_wrong_source_even_with_pinned_digest(self):
        from ui import check_window_budget as budget

        digests = {"base": "a" * 64, "candidate": "b" * 64}
        refs = {side: {"source": self.catalog["reviewedBase"], "distribution_sha256": digest}
                for side, digest in digests.items()}
        refs["base"]["distribution_sha256"] = self.catalog["mainZipSha256"]
        result = {"revisions": refs}
        comparison = self.root / "comparison.json"
        comparison.write_text(json.dumps(result))
        row = {**self.row, "contract": budget.CONTRACT, "case": budget.CASE, "mode": "parity",
               "oracle_version": budget.ORACLE, "comparison": self.descriptor(comparison)}
        for side in refs:
            row[side] = {**self.row["candidate"], "distribution_sha256": refs[side]["distribution_sha256"]}
        profiles = evidence.catalog_keys(self.catalog, [budget.CONTRACT])
        report = self.report(*[{**row, "profile": profile} for _, _, profile in profiles], scope=[budget.CONTRACT])
        original = report["base"]
        log = self.root / "host.log"
        with mock.patch.object(evidence, "checked_main", return_value={"commit": self.catalog["mainBase"]}), \
                mock.patch.object(evidence, "verify_fixture"), mock.patch.object(budget, "measure", return_value=result), \
                mock.patch.object(budget, "evidence_files", return_value=(log, [log])):
            with self.assertRaisesRegex(ValueError, "Wrong base revision or ZIP"):
                evidence.verify_rows(report, self.catalog, self.artifacts, digests, {"base": log}, log)
            row["base"]["distribution_sha256"] = digests["base"]
            with self.assertRaisesRegex(ValueError, "Wrong base distribution SHA-256"):
                evidence.verify_rows(report, self.catalog, self.artifacts, digests, {"base": log}, log)
        self.assertIs(report["base"], original)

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

    def test_allowed_content_changes_do_not_authorize_removal_or_mode_change(self):
        before = {"file": ["a" * 64, 0o755]}
        for after in ({}, {"file": ["b" * 64, 0o644]}):
            with self.assertRaisesRegex(ValueError, "removal|mode change"):
                evidence.verify_inventory_delta(before, after, {"file"}, "distribution")
        with self.assertRaisesRegex(ValueError, "executable"):
            evidence.verify_inventory_delta({}, before, {"file"}, "distribution")

    def test_only_the_addons_native_library_can_gain_execute_bits(self):
        path = "koreader/libs/libwrap-mupdf.so"
        for mode in (0o755, 0o775):
            evidence.verify_inventory_delta({}, {path: ["a" * 64, mode]}, {path}, "addons-only")
        for mode in (0o644, 0o4755, 0o777):
            with self.assertRaisesRegex(ValueError, "library mode"):
                evidence.verify_inventory_delta({}, {path: ["a" * 64, mode]}, {path}, "addons-only")
        with self.assertRaisesRegex(ValueError, "executable"):
            evidence.verify_inventory_delta({}, {path: ["a" * 64, 0o755]}, {path}, "full")

    def test_zip_inventory_detects_a_new_nested_path_and_mode_change(self):
        zips = {}
        for name in ("base", "candidate"):
            stage = self.root / name
            stage.mkdir()
            (stage / "koreader").mkdir()
            main = stage / "koreader/reader.lua"
            main.write_text("reader")
            if name == "candidate":
                main.write_text("updated reader")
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
        paths = [self.root / zips[side]["path"] for side in ("base", "candidate")]
        with mock.patch.object(dependencies, "sha256", wraps=dependencies.sha256) as digest:
            result = evidence.compare_package_inventory(
                *paths, {**rules, "full": [], "addons-only": []}, "distribution", self.root / "items", self.root)
            self.assertEqual(result["distribution_sha256"], digests)
            for path in paths:
                self.assertEqual(digest.call_args_list.count(mock.call(path)), 1)
        evidence.verify_inventory(report, self.artifacts, digests, rules)
        expected.remove("koreader/reader.lua")
        with self.assertRaisesRegex(ValueError, "allowed paths differ"):
            evidence.verify_inventory(report, self.artifacts, digests, rules)
        with self.assertRaisesRegex(ValueError, "different candidate distribution"):
            evidence.verify_inventory(report, self.artifacts, dict(digests, candidate="0" * 64), rules)


if __name__ == "__main__":
    unittest.main()
