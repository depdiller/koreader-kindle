#!/usr/bin/env python3
"""Replay integrated KOAssistant flows and document lifetime on two exact KindleHF packages."""

import argparse
import json
import os
from pathlib import Path
import subprocess
import sys
from typing import cast

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from delivery.proof.fixtures import fixture_sha256
from ui.check_assistant_integration import HARNESS, PROFILE_NAMES, RUNNER, SIDES, Input, describe
from ui_test import APPIMAGE_SHA256 as APPIMAGE_SHA256, PROFILES as PROFILES, checked_distribution, git
from ui.observations.chat_books import (
    DOCUMENT_LABELS, SINGLE_TEXT, ebook_bytes, ebook_fixtures, inspect_document,
)
from ui.observations.chat_stream import (
    CHAT_FRAMES, Metadata as Metadata, STREAM_FRAMES, inspect_chat, inspect_stream, metadata,
)


CHAT = "chat-and-stream"
DOCUMENT = "document-lifetime"
CONTRACT = "assistant.flows"
CASES = (CHAT, DOCUMENT)
ORACLE = "integrated-assistant-flows-v4"
SINGLE_CARD_BASE = "32335ffe8b81827dc6cb5f74f382a474c0b8328d"
SCENARIOS = ("en", "ru", "stream")
DOCUMENT_SCENARIO = "tools/ui/assistant-document-lifetime.lua"
CASE_NORMALIZATIONS = {
    CHAT: ["more:revision-specific-close-mode"],
    DOCUMENT: ["book-text:pagination-whitespace"],
}
ALLOWED_DELTAS: dict[str, list[str]] = {case: [] for case in CASES}
FIXTURES = (RUNNER, "tools/ui/highlight.lua", "tools/ui/assistant-chat.lua", "tools/ui/assistant-stream.lua",
            "tools/ui/assistant-source.lua", "tools/ui/assistant-history-bulk.lua", "tools/ui/quote-scroll.lua",
            "tools/ui/koassistant-four-actions.lua", DOCUMENT_SCENARIO, "tools/ui/window-stack/retention.lua",
            "tools/ui/check_assistant_integration.py", "tools/ui/check_assistant_flows.py")


def evidence_files(directory: Path, case: str, side: str) -> tuple[Path, list[Path]]:
    folder = directory / side
    if case == DOCUMENT:
        names = ("profile.json", "assistant-document.json", "dictionary-xray.png",
                 *(f"{name}.txt" for name in DOCUMENT_LABELS))
        return folder / "run.log", ([folder / name for name in names]
                                     + [directory / "fixture" / name for name in ("single.txt", "flows.epub")])
    chat_names = ("profile.json", "assistant-chat-events.jsonl", "assistant-chat-history.md", "more-refresh.tsv",
                  *CHAT_FRAMES)
    stream_names = ("run.log", "profile.json", "assistant-stream-events.jsonl", "stream-manual-refresh.tsv",
                    *STREAM_FRAMES)
    return folder / "en/run.log", ([folder / "en" / name for name in chat_names]
                                  + [folder / "ru" / name for name in (*chat_names, "run.log")]
                                  + [folder / "stream" / name for name in stream_names])


def check_composer_ownership(folder: Path) -> None:
    for language in SCENARIOS[:2]:
        log = (folder / language / "run.log").read_text(encoding="utf-8").splitlines()
        if log.count("ASSISTANT_COMPOSER_OWNERSHIP_OK") != 1:
            raise ValueError(f"{folder}/{language}: expected exactly one late answer check")


def measure(directory: Path, case: str, profile: str) -> dict[str, object]:
    if case == DOCUMENT:
        fixture = directory / "fixture"
        if ((fixture / "single.txt").read_bytes() != (SINGLE_TEXT + "\n").encode()
                or (fixture / "flows.epub").read_bytes() != ebook_bytes()):
            raise ValueError(f"{fixture}: document fixture bytes differ")
    revisions: dict[str, dict[str, str]] = {}
    frames: dict[str, dict[str, dict[str, str]]] = {}
    observations: dict[str, dict[str, object]] = {}
    for side in SIDES:
        folder = directory / side
        data = metadata(folder if case == DOCUMENT else folder / "en", profile, "en", cycles=3)
        revision = {"source": data["source"], "distribution_sha256": data["distribution_sha256"]}
        if case == DOCUMENT:
            log = (folder / "run.log").read_text(encoding="utf-8").splitlines()
            if log.count("ASSISTANT_DOCUMENT_LIFETIME_OK") != 1:
                raise ValueError(f"{folder}: document close did not finish")
            reports = {DOCUMENT: inspect_document(folder, profile)}
        else:
            for scenario in SCENARIOS[1:]:
                other = metadata(folder / scenario, profile, scenario, cycles=3)
                if any(other[key] != data[key] for key in (*revision, "appimage_sha256")):
                    raise ValueError(f"{folder}: locales or transports used different packages")
            if side == "candidate":
                check_composer_ownership(folder)
            reports = {lang: inspect_chat(folder / lang, profile, lang) for lang in SCENARIOS[:2]}
            reports["stream"] = inspect_stream(folder / "stream", profile)
        revisions[side] = revision
        frames[side] = {key: cast(dict[str, str], report.pop("frames")) for key, report in reports.items()}
        observations[side] = reports
    close_modes: dict[str, dict[str, str]] = {}
    if case == CHAT:
        # 32335ff uses ButtonDialog's default close. Since 8d22a5e showActionsMenu
        # requests a non-flashing repaint. Check each mode before comparing regions.
        for side in SIDES:
            expected = "flashui" if revisions[side]["source"] == SINGLE_CARD_BASE else "ui"
            close_modes[side] = {}
            for language in SCENARIOS[:2]:
                trace = cast(list[list[str]], observations[side][language]["refresh"])
                closing = [row for row in trace if row[0] == "close"]
                if len(closing) != 1 or closing[0][1] != expected:
                    raise ValueError(f"{directory}: {side}/{language} expected one More close in {expected}: {closing}")
                close_modes[side][language] = closing[0][1]
                closing[0][1] = "verified-close"
    if observations["base"] != observations["candidate"]:
        raise ValueError(f"{directory}: {case} observations changed across the exact packages")
    for route, base_frames in frames["base"].items():
        candidate_frames = frames["candidate"][route]
        for name, digest in base_frames.items():
            if digest != candidate_frames[name]:
                raise ValueError(f"{directory}: {route}/{name} changed across the exact packages")
    return {"oracle": ORACLE, "revisions": revisions, "frames": frames, "observed": observations["base"],
            "more_close_modes": close_modes}


def build_row(directory: Path, case: str, profile: str, root: Path) -> dict[str, object]:
    comparison = directory / f"{case}.json"
    comparison.write_text(json.dumps(measure(directory, case, profile), ensure_ascii=False, indent=2) + "\n",
                          encoding="utf-8")
    fixture = fixture_sha256(FIXTURES, HARNESS)

    def run(side: str) -> dict[str, object]:
        log, files = evidence_files(directory, case, side)
        data = metadata(log.parent, profile, "en", cycles=3)
        return {"status": "pass", "command_or_steps": f"tools/ui/check_assistant_flows.py --run --case {case}",
                "log": describe(log, root), "observables": [describe(path, root) for path in files],
                "distribution_sha256": data["distribution_sha256"], "appimage_sha256": data["appimage_sha256"],
                "koreader_version": data["core"],
                "environment": f"Linux {data['arch']}, SDL {data['width']}x{data['height']} at {data['dpi']} DPI"}

    return {"contract": CONTRACT, "case": case, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": fixture}, "base": run("base"), "candidate": run("candidate"),
            "comparison": describe(comparison, root), "oracle_version": ORACLE,
            "normalization": CASE_NORMALIZATIONS[case], "allowed_deltas": ALLOWED_DELTAS[case]}


def run_exact(directory: Path, case: str, profile: str, appimage: Path, timeout: int,
              inputs: tuple[Input, Input]) -> None:
    env = {key: value for key, value in os.environ.items() if not key.startswith("KINDLE_ASSISTANT_")}
    env["KINDLE_ASSISTANT_FLOW_EVIDENCE"] = "1"
    if case == DOCUMENT:
        single, epub = ebook_fixtures(directory / "fixture")
        env.update(KINDLE_ASSISTANT_DOCUMENT_SCENARIO=str(HARNESS / DOCUMENT_SCENARIO),
                   KINDLE_ASSISTANT_SINGLE_BOOK=str(single), KINDLE_ASSISTANT_FLOW_BOOK=str(epub))
    for side, supplied in zip(SIDES, inputs):
        archive = supplied.archive.resolve(strict=True)
        digest = checked_distribution(archive)
        commit = git("rev-parse", "--verify", "--end-of-options", supplied.ref + "^{commit}").decode().strip()
        for scenario in SCENARIOS if case == CHAT else ("en",):
            output = directory / side / scenario if case == CHAT else directory / side
            flags = ["--assistant-stream"] if scenario == "stream" else ["--assistant-chat", scenario, "--chat-only"]
            subprocess.run([sys.executable, str(HARNESS / RUNNER), "--ref", commit,
                            "--distribution-zip", str(archive), "--appimage", str(appimage),
                            "--profile", profile, "--timeout", str(timeout), "--output", str(output), *flags],
                           env=env, stdout=sys.stderr, check=True)
            data = metadata(output, profile, scenario, cycles=3)
            if data["source"] != commit or data["distribution_sha256"] != digest:
                raise ValueError(f"{output}: runner used a different revision or ZIP")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--case", choices=CASES, required=True)
    parser.add_argument("--profile", choices=PROFILE_NAMES, required=True)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--run", action="store_true")
    parser.add_argument("--base-ref")
    parser.add_argument("--candidate-ref")
    parser.add_argument("--base-zip", type=Path)
    parser.add_argument("--candidate-zip", type=Path)
    parser.add_argument("--appimage", type=Path)
    parser.add_argument("--timeout", type=int, default=120)
    args = parser.parse_args()
    exact_args = (args.base_ref, args.base_zip, args.candidate_ref, args.candidate_zip, args.appimage)
    if (args.run and not all(exact_args)) or (not args.run and any(exact_args)):
        parser.error("--run requires both ZIPs, both refs and the pinned AppImage")
    if args.timeout < 1:
        parser.error("--timeout must be positive")
    try:
        root = args.evidence_root.resolve(strict=True)
        directory = args.directory.resolve()
        directory.relative_to(root)
        if args.run:
            directory.mkdir(parents=True, exist_ok=True)
            run_exact(directory, args.case, args.profile, args.appimage.resolve(strict=True), args.timeout,
                      (Input(args.base_ref, args.base_zip), Input(args.candidate_ref, args.candidate_zip)))
        print(json.dumps(build_row(directory, args.case, args.profile, root), indent=2, ensure_ascii=False))
    except (OSError, KeyError, ValueError, subprocess.SubprocessError) as error:
        parser.exit(1, f"Integrated KOAssistant flows failed: {error}\n")


if __name__ == "__main__":
    main()
