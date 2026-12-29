import json
from unittest import mock

import check_main_parity as parity
import check_ui_surface_scope as ui_scope
import regression_evidence as evidence
from delivery.tests.registry import RegistryChecks
from stage_regression_replay import require_combined_rows


class SurfaceChecks(RegistryChecks):
    def test_kual_receipt_identifies_both_menus_in_the_final_report(self):
        import check_acceptance as windows

        original = {"menu": "KOReader", "rollback": None}
        current = {**original, "rollback": windows.ROLLBACK}
        menus = {"base": original, "candidate": current}
        registered = {windows.KUAL: {"evidence": [{"route": "acceptance-kual", "checks": ["input"]}]}}
        capture = ({"appimage_sha256": "renderer"}, {}, {})
        # Isolate report assembly from the unrelated reader and display scenarios.
        with (mock.patch.object(windows, "read_json", return_value={}),
              mock.patch.object(windows.run_acceptance, "GROUPS", ()),
              mock.patch.object(windows.check_main_parity, "capture", return_value=capture),
              mock.patch.object(windows.check_kual_commands, "verify", side_effect=[original, current])):
            extra, _, details = windows.verify(self.root, "compact", menus, {}, menus, registered, "renderer")
        report = json.loads(json.dumps(details))
        self.assertEqual(report["kual"], menus)
        self.assertEqual(extra[windows.KUAL]["receipts"]["acceptance-kual"], windows.fingerprint(report["kual"]))

    def test_equal_but_incomplete_windows_cannot_close_state_coverage(self):
        import check_acceptance as windows

        manifest = evidence.read_json(windows.MANIFEST)
        registry = evidence.read_json(evidence.REGISTRY)
        assurance = evidence.read_json(ui_scope.ASSURANCE)
        registered = self.check_registry(registry, assurance, manifest)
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

    def test_assistant_packages_keep_the_consumers_of_their_public_entry_points(self):
        registry = evidence.read_json(evidence.REGISTRY)
        plugin = "addons/plugins/koassistant.koplugin/"
        # Every public module retains its scope after code moves below its package.
        packages = {
            "app": "main",
            "viewer": "koassistant_chatgptviewer",
            "dialogs": "koassistant_dialogs",
            "actions": "action_service",
            "catalog": ("prompts/actions prompts/templates prompts/system_prompts koassistant_model_lists "
                        "koassistant_settings_schema model_constraints"),
            "storage": ("koassistant_chat_history_dialog koassistant_chat_history_manager koassistant_action_cache "
                        "koassistant_backup_manager koassistant_message_history"),
            "notes": ("koassistant_artifact_browser koassistant_export koassistant_notebook "
                      "koassistant_notebook_manager koassistant_pinned_manager"),
            "transport": ("stream_handler koassistant_api/anthropic_request koassistant_api/defaults "
                          "koassistant_api/gemini koassistant_api/openai_compatible koassistant_api/response_parser "
                          "koassistant_debug_utils koassistant_gpt_query koassistant_update_checker message_builder"),
            "reading": ("koassistant_book_picker koassistant_context_extractor "
                        "koassistant_xray_browser koassistant_xray_parser"),
            "editors": ("domain_loader koassistant_ui/behavior_manager koassistant_ui/domain_manager "
                        "koassistant_ui/prompts_manager koassistant_ui/settings_manager"),
        }
        for package, entries in packages.items():
            child = evidence.impact(self.catalog, registry, [plugin + f"koassistant/{package}/a/new.lua"])
            self.assertEqual(child["method"], "scoped")
            self.assertLess(len(child["surfaces"]), len(registry["surfaces"]))
            for entry in entries.split():
                with self.subTest(package=package, entry=entry):
                    public = evidence.impact(self.catalog, registry, [plugin + entry + ".lua"])
                    self.assertLessEqual(set(public["surfaces"]), set(child["surfaces"]))
                    self.assertLessEqual(set(public["contracts"]), set(child["contracts"]))

    def test_ui_consumers_expand_the_same_contract_scope(self):
        registry = evidence.read_json(evidence.REGISTRY)
        affected = evidence.impact(self.catalog, registry, ["addons/patches/27-vocab-anki.lua"])
        self.assertEqual(affected["method"], "scoped")
        self.assertLessEqual({"ui.rendered-geometry", "vocab.passage", "windows.stack"},
                             set(affected["contracts"]))
        shared = evidence.impact(self.catalog, registry, ["addons/patches/2-action-layout.lua"])
        self.assertIn("ui.rendered-geometry", shared["contracts"])
        layout = next(group for group in registry["sharedImpact"] if group["id"] == "action-layout-and-rows")
        self.assertEqual(shared["method"], "scoped")
        self.assertLessEqual(set(layout["consumers"]), set(shared["surfaces"]))
        unknown = evidence.impact(self.catalog, registry, ["addons/patches/299-new-window.lua"])
        self.assertEqual(unknown["method"], "full")
        self.assertSetEqual(set(unknown["surfaces"]), {surface["id"] for surface in registry["surfaces"]})
