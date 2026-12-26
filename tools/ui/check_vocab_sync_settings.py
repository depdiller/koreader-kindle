#!/usr/bin/env python3
"""Check the real Vocabulary sync panels and persist observations from the ZIP."""

import argparse
from contextlib import closing
import hashlib
import json
from pathlib import Path
import platform
import sqlite3
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test
from ui.check_pencil_repair import describe


FIXTURES = ("tools/ui_test.py", "tools/ui/vocab-sync-settings.lua", "tools/ui/check_vocab_sync_settings.py")


CONTRACT = "ui.vocab-sync-settings"
CASE = "choose-and-retry"
ORACLE = "vocabulary-sync-settings-sdl-v1"
SIDES = ("base", "candidate")
STAGES = {
    "selector": "Cloud sync settings",
    "archive": "Cloud storage",
    "confirm-first": "first",
    "failed": "Something went wrong when syncing",
    "configured": "http://sync-fixture.invalid/first/",
    "success": "Successfully synchronized.",
    "confirm-second": "second",
    "configured-after-edit": "http://sync-fixture.invalid/second/",
}
DATABASES = ("before", "after-failure", "uploaded", "committed", "after-success", "after-delete")
DATABASE_NAME = "/first/vocabulary_builder-v2.sqlite3"
LEGACY_NAME = "/first/vocabulary_builder.sqlite3"
REQUESTS = [["PROPFIND", "/", 207], ["PROPFIND", "/first/", 207], ["GET", DATABASE_NAME, 503],
            ["GET", DATABASE_NAME, 404], ["GET", LEGACY_NAME, 404], ["PUT", DATABASE_NAME, 204], ["PROPFIND", "/", 207],
            ["PROPFIND", "/second/", 207]]


def require(condition, description):
    if not condition:
        raise ValueError(description)


def fixture_digest():
    digest = hashlib.sha256()
    for path in FIXTURES:
        digest.update(hashlib.sha256((ui_test.build.ROOT / path).read_bytes()).digest())
    return digest.hexdigest()


def exercise(output, profile, source, archive, image):
    output = output.resolve()
    output.mkdir(parents=True)
    fixture = fixture_digest()
    args = ui_test.argument_parser().parse_args([
        "--ref", source, "--distribution-zip", str(archive), "--appimage", str(image),
        "--profile", profile, "--cycles", "1", "--output", str(output),
    ])
    def install_probe(driver):
        driver.write_bytes((ui_test.ASSETS / "vocab-sync-settings.lua").read_bytes())

    core = json.loads(ui_test.git("show", f"{source}:{ui_test.dependencies.LOCK.as_posix()}"))["kindlehf"]
    image_digest = ui_test.APPIMAGE_SHA256[core["version"]][platform.machine()]
    zip_digest = ui_test.checked_distribution(archive)
    ui_test.exercise(args, output, core, source, image_digest, zip_digest, install_probe=install_probe)
    if fixture_digest() != fixture:
        raise ValueError("Vocabulary sync fixture changed during SDL replay")
    (output / "runner.json").write_text(json.dumps({"source": source, "profile": profile,
            "distribution_sha256": zip_digest, "fixture_sha256": fixture}) + "\n")


def measure(folder, archive, profile):
    from PIL import Image
    metadata = json.loads((folder / "profile.json").read_bytes())
    stamp = json.loads((folder / "runner.json").read_bytes())
    zip_digest = ui_test.checked_distribution(archive)
    width, height, dpi = ui_test.PROFILES[profile]
    require(stamp == {"source": metadata["source"], "profile": profile, "distribution_sha256": zip_digest,
                      "fixture_sha256": fixture_digest()}, "Sync runner and archive differ")
    require((metadata["width"], metadata["height"], metadata["dpi"]) == (width, height, dpi)
            and metadata["profile"] == profile and metadata["distribution_sha256"] == zip_digest
            and metadata["appimage_sha256"] == ui_test.APPIMAGE_SHA256[metadata["core"]][metadata["arch"]],
            "Wrong Sync renderer, profile or archive")
    log = (folder / "run.log").read_text()
    require(log.count("KINDLE_UI_TEST_OK") == 1 and "Download failure: 503" in log
            and "Download failure: 404" in log, "Missing completed offline WebDAV replay")

    state = json.loads((folder / "sync-ui.json").read_bytes())
    require(state["requests"] == REQUESTS and state["returned"] is True, "Wrong WebDAV sequence or retained reader")
    require([entry["name"] for entry in state["stages"]] == list(STAGES), "Missing Sync UI state")
    pixels = {}
    for entry in state["stages"]:
        key = entry["name"]
        x, y, w, h = entry["box"]
        require(STAGES[key] in entry["text"] and min(x, y) >= 0 and x + w <= width and y + h <= height
                and min(w, h) >= int(dpi * 6 / 25.4), f"{key}: clipped Sync status or action")
        with Image.open(folder / f"{key}.png") as image:
            region = image.convert("L").crop((x, y, x + w, y + h))
            require(image.size == (width, height) and region.getextrema()[0] < 128, f"{key}: missing painted content")
            pixels[key] = hashlib.sha256(image.convert("RGB").tobytes()).hexdigest()
    require(len(set(pixels.values())) == len(STAGES), "Sync did not repaint a distinct state")
    cards = {}
    for name in DATABASES:
        db = (folder / f"{name}.sqlite3").resolve(strict=True)
        with closing(sqlite3.connect(db.as_uri() + "?mode=ro&immutable=1", uri=True)) as conn:
            require(conn.execute("PRAGMA quick_check").fetchall() == [("ok",)], f"{name}: invalid SQLite content")
            source, = conn.execute("SELECT source FROM vocabulary").fetchone()
            require(json.loads(source) == ["/books/fixture.epub", "fixture-id", 1, "harbour", "Sync fixture", ""],
                    f"{name}: the saved Vocabulary source changed")
            cards[name] = [list(row) for row in conn.execute("""
                SELECT word, title.name, note, create_time, due_time, review_time
                FROM vocabulary LEFT JOIN title ON title_id = title.id
            """)]
        require(cards[name] == [["harbour", "Sync fixture", "A safe place for ships.", 1700000000, 1700000300,
                                 1700000000]], f"{name}: the saved Vocabulary entry changed")
    environment = {key: metadata[key] for key in ("core", "arch", "appimage_sha256", "width", "height", "dpi")}
    return {**stamp, "environment": environment, "state": state, "pixels": pixels, "cards": cards}


def build_row(directory, profile, root, archives, case=CASE, write=False):
    require(case == CASE, "Unknown Vocabulary sync UI case")
    measured = {side: measure(directory / side, archives[side], profile) for side in SIDES}
    for key in ("environment", "state", "pixels", "cards"):
        require(measured["base"][key] == measured["candidate"][key], f"Vocabulary Sync differs in {key}")
    comparison = directory / (CASE + ".json")
    data = {"oracle": ORACLE, "runs": measured}
    if write:
        comparison.write_text(json.dumps(data, ensure_ascii=False, indent=2) + "\n")
    require(json.loads(comparison.read_bytes()) == data, "Stale Vocabulary sync UI comparison")
    runs = {}
    for side in SIDES:
        folder = directory / side
        observation = measured[side]
        environment = observation["environment"]
        names = ["profile.json", "runner.json", "sync-ui.json", *(f"{name}.png" for name in STAGES),
                 *(f"{name}.sqlite3" for name in DATABASES)]
        runs[side] = {"status": "pass", "command_or_steps": "tools/ui/check_vocab_sync_settings.py run",
                      "log": describe(folder / "run.log", root),
                      "observables": [describe(folder / name, root) for name in names],
                      "environment": f"Linux {environment['arch']} SDL {profile}",
                      "koreader_version": environment["core"],
                      "appimage_sha256": environment["appimage_sha256"],
                      "distribution_sha256": observation["distribution_sha256"]}
    return {"contract": CONTRACT, "case": CASE, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": fixture_digest()}, **runs, "comparison": describe(comparison, root),
            "oracle_version": ORACLE, "normalization": [], "allowed_deltas": []}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="command", required=True)
    run = modes.add_parser("run")
    compare = modes.add_parser("compare")
    for command in (run, compare):
        command.add_argument("--profile", required=True, choices=ui_test.PROFILES)
    run.add_argument("--ref", required=True)
    run.add_argument("--archive", required=True, type=Path)
    run.add_argument("--appimage", required=True, type=Path)
    run.add_argument("--output", required=True, type=Path)
    compare.add_argument("directory", type=Path)
    compare.add_argument("--evidence-root", required=True, type=Path)
    for side in SIDES:
        compare.add_argument(f"--{side}-zip", required=True, type=Path)
    args = parser.parse_args()
    try:
        if args.command == "run":
            source = ui_test.git("rev-parse", "--verify", "--end-of-options", args.ref + "^{commit}").decode().strip()
            exercise(args.output, args.profile, source, args.archive, args.appimage)
        else:
            archives = {side: getattr(args, side + "_zip") for side in SIDES}
            print(json.dumps(build_row(args.directory, args.profile, args.evidence_root.resolve(strict=True),
                                       archives, write=True), ensure_ascii=False, indent=2))
    except (OSError, ValueError, KeyError, sqlite3.Error, subprocess.SubprocessError) as error:
        parser.exit(1, f"Vocabulary sync UI replay failed: {error}\n")


if __name__ == "__main__":
    main()
