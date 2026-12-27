"""Exercise Vocabulary proof generation and replay on complete and damaged inputs."""

import json

from PIL import Image, PngImagePlugin

import dependencies
from delivery.proof import repairs
from delivery.proof.row import Check
from ui import check_vocabulary_repairs as probe


class VocabularyChecks:
    def pair(self, scenario):
        case = probe.CASES[scenario]
        width, height, dpi = probe.PROFILES["compact"]
        for side in ("base", "candidate"):
            folder = self.root / scenario / side
            folder.mkdir(parents=True)
            failed = side == "base"
            profile = dict(profile="compact", vocabulary=scenario, width=width, height=height, dpi=dpi,
                           core="v2025.10", arch="x86_64", source=("a" if failed else "b") * 40,
                           distribution_sha256=("a" if failed else "b") * 64,
                           appimage_sha256=probe.APPIMAGE_SHA256["v2025.10"]["x86_64"])
            (folder / "profile.json").write_text(json.dumps(profile))
            (folder / "run.log").write_text(
                "WORD_FOOTER_INJECTED_FAILURE\n" + (case["assertion"] if failed else "KINDLE_UI_TEST_OK"))
            if scenario == "bootstrap":
                text = "stage\tfooter_calls\trestored\tvisible\n"
                text += "failure\t1\tfalse\ttrue\n" if failed else "failure\t1\ttrue\ttrue\nretry\t2\ttrue\ttrue\n"
            else:
                text = "gesture\tzone\tx\ty\tresult\ntap\ttext\t50\t100\t"
                text += "selected\n" if failed else (
                    "card\nhold\tcheckbox\t49\t100\tselected\nhold\ttext\t50\t100\tunselected\n"
                    "tap\tcheckbox\t49\t100\tselected\ntap\tcheckbox\t49\t100\tselected\n")
            (folder / case["metrics"]).write_text(text)
            if not failed:
                for index, name in enumerate(case["images"]):
                    image = Image.new("L", (width, height), 255)
                    image.putpixel((index, index), 0)
                    image.save(folder / name)
        return self.root / scenario / "base", self.root / scenario / "candidate"

    def test_vocabulary_requires_decodable_frames(self):
        before, after = self.pair("bootstrap")
        first, second = [after / name for name in probe.CASES["bootstrap"]["images"]]
        for path in (first, second):
            path.write_bytes(path.read_bytes()[:33] + path.name.encode())
        with self.assertRaisesRegex(ValueError, "invalid screenshot"):
            probe.compare(before, after, "bootstrap")

    def test_vocabulary_ignores_png_metadata_when_checking_distinct_states(self):
        before, after = self.pair("words-boundary")
        first, second, _ = [after / name for name in probe.CASES["words-boundary"]["images"]]
        metadata = PngImagePlugin.PngInfo()
        metadata.add_text("state", "changed label, same frame")
        with Image.open(first) as image:
            image.save(second, pnginfo=metadata)
        with self.assertRaisesRegex(ValueError, "same screenshot"):
            probe.compare(before, after, "words-boundary")

    def test_vocabulary_replay_rejects_mislabelled_logs_on_each_side(self):
        for scenario in ("bootstrap", "words-boundary"):
            before, after = self.pair(scenario)
            comparison = before.parent / "comparison.json"
            row = probe.build_row(before, after, scenario, comparison, self.root, dependencies.ROOT)
            key = row["contract"], row["case"], row["profile"]
            commits = {"base": {"commit": "a" * 40}, "candidate": {"commit": "b" * 40}}
            check = Check(key, row, comparison, self.artifacts, commits, None,
                          lambda path: (dependencies.ROOT / path).read_bytes(), (), None, None)
            repairs.vocabulary(check)
            for side in commits:
                with self.subTest(scenario=scenario, side=side):
                    run = row[side]
                    run["log"], run["observables"][0] = run["observables"][0], run["log"]
                    with self.assertRaisesRegex(ValueError, "Missing measured Vocabulary"):
                        repairs.vocabulary(check)
                    run["log"], run["observables"][0] = run["observables"][0], run["log"]
