import json
from unittest import mock
from zipfile import ZipFile

import build
import check_ui_surface_scope as ui_scope
import dependencies
import regression_evidence as evidence
from ui_test import checked_distribution, stage_from_distribution


class ArchiveChecks:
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
