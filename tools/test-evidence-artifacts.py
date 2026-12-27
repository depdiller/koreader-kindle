import json
import tempfile
import unittest
from pathlib import Path

from evidence_artifacts import PROFILES, REPLAY, STATE, UI, resolve
from join_ui_evidence import GROUPS, join
from ui import check_assistant_flows as flows
from ui.check_row_layout import QUICK, REVIEW, require_shared_input


class AssistantOwnership(unittest.TestCase):
    def test_require_one_full_check_per_language(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            marker = "ASSISTANT_COMPOSER_OWNERSHIP_OK\n"
            for language in ("en", "ru"):
                (root / language).mkdir()
                (root / language / "run.log").write_text(marker)
            flows.check_composer_ownership(root)
            for language in ("en", "ru"):
                path = root / language / "run.log"
                for count in (0, 2):
                    path.write_text(marker * count + "KINDLE_UI_TEST_OK\n")
                    with self.assertRaisesRegex(ValueError, language + ": expected"):
                        flows.check_composer_ownership(root)
                path.write_text(marker)


class Reruns(unittest.TestCase):
    def setUp(self):
        self.groups = ["selection-parity", "ui-state-evidence"]
        self.jobs = {
            1: [dict(name=f"checks / {job} ({profile})", conclusion="success")
                for job in (UI, STATE) for profile in PROFILES],
            2: [dict(name="checks / Interface (compact)", conclusion="success")],
            3: [],  # rerun of the verifier alone
        }
        self.files = [dict(name=f"{group}-{profile}-1", expired=False, id=i)
                      for i, (group, profile) in enumerate(
                          ((g, p) for g in self.groups for p in PROFILES), 1)]
        self.files.append(dict(name="selection-parity-compact-2", expired=False, id=7))

    def resolve(self):
        def fetch(path, key):
            return self.files if key == "artifacts" else self.jobs[int(path.split("/")[-2])]
        return resolve("run", 3, self.groups, fetch)

    def test_partial(self):
        self.assertEqual(self.resolve(), {"selection-parity": "7,2,3", "ui-state-evidence": "4,5,6"})

    def test_replay_follows_interface_on_mixed_attempts(self):
        self.groups.append(REPLAY)
        self.files.extend(dict(name=f"{REPLAY}-{p}-1", expired=False, id=i)
                          for i, p in enumerate(PROFILES, 8))
        self.files.append(dict(name=f"{REPLAY}-compact-2", expired=False, id=11))
        self.jobs[3].append(dict(name=f"{STATE} (paperwhite12)", conclusion="success"))
        self.files.append(dict(name="ui-state-evidence-paperwhite12-3", expired=False, id=12))
        selected = self.resolve()
        self.assertEqual(selected[REPLAY], "11,9,10")
        self.assertEqual(selected["ui-state-evidence"], "4,12,6")
        self.files.pop(-2)
        with self.assertRaisesRegex(ValueError, "compact-2"):
            self.resolve()

    def test_budget_requires_both_paperwhite_jobs_only(self):
        group = "window-budget-evidence"
        self.groups.append(group)
        self.files.extend(dict(name=f"{group}-{p}-1", expired=False, id=i)
                          for i, p in enumerate(("paperwhite12", "paperwhite12-landscape"), 8))
        self.assertEqual(self.resolve()[group], "8,9")
        self.files.pop()
        with self.assertRaisesRegex(ValueError, "paperwhite12-landscape"):
            self.resolve()

    def test_no_fallback(self):
        self.files[-1]["expired"] = True
        with self.assertRaises(ValueError):
            self.resolve()
        self.files.pop()
        with self.assertRaises(ValueError):
            self.resolve()

    def test_failed_or_ambiguous(self):
        self.files.append(self.files[-1])
        with self.assertRaises(ValueError):
            self.resolve()
        self.files.pop()
        self.jobs[2][0]["conclusion"] = "failure"
        with self.assertRaises(ValueError):
            self.resolve()


class ReplayLayout(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.parts, self.state = Path(temp.name) / "parts", Path(temp.name) / "state"
        for number, p in enumerate(PROFILES, 1):
            part = self.parts / f"{REPLAY}-{p}-{number}"
            for group in GROUPS:
                (part / "acceptance" / p / group).mkdir(parents=True)
            review = part / "rows" / p / "review"
            review.mkdir(parents=True)
            (review / "row.json").write_text(p)
            (self.state / "acceptance" / p / "capture").mkdir(parents=True)
            (self.state / "rows" / p / "quick").mkdir(parents=True)

    def test_merge_keeps_original_relative_paths(self):
        join(self.parts, self.state)
        for profile in PROFILES:
            self.assertEqual({d.name for d in (self.state / "acceptance" / profile).iterdir()},
                             {"capture", *GROUPS})
            rows = self.state / "rows" / profile
            self.assertTrue((rows / "quick").is_dir())
            self.assertEqual((rows / "review/row.json").read_text(), profile)

    def test_no_overwrite_or_partial_join(self):
        target = self.state / "rows" / PROFILES[-1] / "review"
        target.mkdir()
        with self.assertRaisesRegex(ValueError, "overlapping"):
            join(self.parts, self.state)
        self.assertFalse((self.state / "rows/compact/review").exists())

    def test_reject_swapped_or_missing_profile(self):
        rows = self.parts / f"{REPLAY}-compact-1/rows"
        (rows / "compact").rename(rows / "paperwhite12")
        with self.assertRaisesRegex(ValueError, "unexpected"):
            join(self.parts, self.state)

    def test_reject_missing_group(self):
        (self.parts / f"{REPLAY}-compact-1/acceptance/compact/history").rmdir()
        with self.assertRaisesRegex(ValueError, "missing"):
            join(self.parts, self.state)


class SharedInput(unittest.TestCase):
    def test_book_picker_and_chat_are_not_interchangeable(self):
        core, images = next(iter(flows.APPIMAGE_SHA256.items()))
        arch, digest = next(iter(images.items()))
        w, h, dpi = flows.PROFILES["compact"]
        stamp = dict(profile="compact", width=w, height=h, dpi=dpi,
                     core=core, arch=arch, appimage_sha256=digest, source="a" * 40,
                     distribution_sha256="b" * 64, assistant_chat="en",
                     assistant_stream=False, legacy_russian_ui=False)
        with tempfile.TemporaryDirectory() as work:
            folder = Path(work)
            (folder / "run.log").write_text("Applying patch: x.lua\nApplying patch: y.lua\n"
                                           "Applying patch: 299-ui-test.lua\nKINDLE_UI_TEST_OK\n")
            for actual, other in ((1, 3), (3, 1)):
                (folder / "profile.json").write_text(json.dumps(dict(stamp, cycles=actual)))
                flows.metadata(folder, "compact", "en", cycles=actual)
                with self.assertRaisesRegex(ValueError, "exact-run metadata"):
                    flows.metadata(folder, "compact", "en", cycles=other)

    def test_exact_chat_and_definition_required(self):
        for case, flags, wrong in (
            (QUICK, dict(assistant_chat="en", assistant_stream=False),
             [dict(assistant_chat="ru"), dict(assistant_stream=True)]),
            (REVIEW, dict(vocabulary="definition"), [dict(vocabulary="capture")]),
        ):
            stamp = dict(cycles=3, legacy_russian_ui=False, **flags)
            require_shared_input(case, stamp)
            for change in [dict(cycles=1), dict(legacy_russian_ui=True), *wrong]:
                with self.subTest(case=case, change=change), self.assertRaises(ValueError):
                    require_shared_input(case, {**stamp, **change})


if __name__ == "__main__":
    unittest.main()
