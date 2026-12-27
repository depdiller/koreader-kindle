"""Verify that new UI compositions can extend the released state inventory."""

import json
from unittest.mock import Mock

import check_acceptance as windows
import check_ui_surface_scope as ui_scope
import dependencies
import regression_evidence as evidence
from validate_ui_registry import validate_coverage


def snapshot(registry, assurance):
    files = {path.relative_to(dependencies.ROOT).as_posix(): json.dumps(data).encode()
             for path, data in ((evidence.REGISTRY, registry), (ui_scope.ASSURANCE, assurance))}
    return Mock(inventory=list(files), side_effect=files.__getitem__)


class RegistryChecks:
    def check_registry(self, registry, assurance, manifest, *, released=None):
        registered = validate_coverage(registry, self.catalog, assurance, manifest, released=released)
        self.assertSetEqual(set(registered), set(assurance["requiredStates"]))
        self.assertFalse(any(state["gaps"] for state in registered.values()))
        return registered

    def test_new_action_consumer_extends_released_coverage(self):
        registry = evidence.read_json(evidence.REGISTRY)
        assurance = evidence.read_json(ui_scope.ASSURANCE)
        manifest = evidence.read_json(windows.MANIFEST)
        released = snapshot(registry, assurance)
        selection = next(item for item in registry["surfaces"] if item["id"] == "reader.selection")
        consumer = "fixture.bookmarks"
        key = consumer + "/actions"
        proof = {"route": "acceptance-reading", "checks": ["semantic", "png"],
                 "assertion": "Bookmark actions respond to a tap", "artifacts": ["probe-fixture-bookmark-actions.png"]}
        registry["surfaces"].append({**selection, "id": consumer,
                                     "states": [{"id": "actions", "evidence": [proof], "gaps": []}]})
        layout = next(group for group in registry["sharedImpact"] if group["id"] == "action-layout-and-rows")
        layout["consumers"].append(consumer)
        manifest["reading"][key] = ["fixture-bookmark-actions"]
        assurance["requiredStates"][key] = ["semantic", "png"]

        registered = self.check_registry(registry, assurance, manifest, released=released)
        self.assertIn(key, registered)
        shared = evidence.impact(self.catalog, registry, ["addons/patches/2-action-layout.lua"])
        self.assertEqual(shared["method"], "scoped")
        self.assertIn(consumer, shared["surfaces"])
        for profile in windows.run_acceptance.PROFILES:
            labels = windows.required_labels(manifest, "reading", profile)
            self.assertEqual(labels["fixture-bookmark-actions"], key)

        # A coordinated edit of all three files must not silently erase released coverage.
        released = snapshot(registry, assurance)
        proof["checks"].remove("png")
        assurance["requiredStates"][key].remove("png")
        with self.assertRaisesRegex(ValueError, key + ".*png"):
            validate_coverage(registry, self.catalog, assurance, manifest, released=released)
        registry["surfaces"].pop()
        layout["consumers"].remove(consumer)
        del manifest["reading"][key], assurance["requiredStates"][key]
        with self.assertRaisesRegex(ValueError, "Removed released UI states.*" + key):
            validate_coverage(registry, self.catalog, assurance, manifest, released=released)

    def test_release_before_ui_registration_needs_no_registry_files(self):
        released = Mock(inventory=[])
        validate_coverage(evidence.read_json(evidence.REGISTRY), self.catalog, evidence.read_json(ui_scope.ASSURANCE),
                          evidence.read_json(windows.MANIFEST), released=released)
        released.assert_not_called()
