import unittest

from evidence_artifacts import PROFILES, STATE, UI, resolve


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


if __name__ == "__main__":
    unittest.main()
