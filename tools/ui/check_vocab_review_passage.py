#!/usr/bin/env python3
"""Compare Vocabulary Review persistence and passage identity on exact KindleHF ZIPs."""

import argparse
from contextlib import closing
import io
import hashlib
import json
from pathlib import Path, PurePosixPath
import platform
import re
import sqlite3
import subprocess
import sys
from typing import TYPE_CHECKING, Any, NamedTuple, NotRequired, TypedDict, cast
from unittest.mock import patch
import zipfile

if TYPE_CHECKING:
    from PIL import Image

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import ui_test
from ui.check_pencil_repair import describe


CONTRACTS = {"write-and-grade": "vocab.storage-and-review", "source-identity": "vocab.passage"}
SIDES = ("base", "candidate")
PROFILES = ("compact", "paperwhite12", "paperwhite12-landscape")
FIXTURES = ("tools/ui_test.py", "tools/ui/highlight.lua", "tools/ui/vocab-review-passage.lua",
            "tools/ui/check_vocab_review_passage.py")
ORACLE = "vocabulary-sqlite-review-passage-v2"
SCENARIO = "vocab-review-passage.json"


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ValueError(message)


def fixture_digest() -> str:
    value = hashlib.sha256()
    for path in FIXTURES:
        value.update(hashlib.sha256((ui_test.build.ROOT / path).read_bytes()).digest())
    return value.hexdigest()


def record_input(path: Path) -> dict[str, str]:
    return {"path": path.as_posix(), "sha256": ui_test.dependencies.sha256(path)}


def exercise(directory: Path, case: str, profile: str, source: str, archive: Path, appimage: Path) -> None:
    directory = directory.resolve()
    directory.mkdir(parents=True)
    inputs = directory / "books"
    recorded: dict[str, dict[str, str]] = {}
    if case == "source-identity":
        inputs.mkdir()
        epub = inputs / "selection.epub"
        ui_test.write_selection_epub(epub)
        original = io.BytesIO(epub.read_bytes())
        with zipfile.ZipFile(original) as before, zipfile.ZipFile(epub, "w") as stable:
            for name in before.namelist():
                stable.writestr(zipfile.ZipInfo(name, (2025, 1, 1, 0, 0, 0)), before.read(name))
        ui_test.write_selection_pdf(inputs / "selection.pdf")
        for format in SELECTIONS:
            relative = f"books/selection.{format}"
            recorded[relative] = record_input(directory / relative)
    args = ui_test.argument_parser().parse_args([
        "--ref", source, "--distribution-zip", str(archive), "--appimage", str(appimage),
        "--profile", profile, "--cycles", "1", "--output", str(directory), "--vocabulary", "manual-legacy",
    ])
    launch = subprocess.run
    fixture = fixture_digest()

    def audit(command: list[str], *args: Any, **kwargs: Any) -> subprocess.CompletedProcess:
        if not isinstance(command, list) or command[0] != "./reader.lua":
            return launch(command, *args, **kwargs)
        if case == "write-and-grade":
            book = Path(command[1])
            recorded["test-book.txt"] = record_input(book)
        kwargs["env"] = dict(
            kwargs["env"], KINDLE_VOCABULARY_SCENARIO=str(ui_test.ASSETS / "vocab-review-passage.lua"),
            KINDLE_VOCAB_FORMAL_CASE=case, KINDLE_VOCAB_EPUB=str(inputs / "selection.epub"),
            KINDLE_VOCAB_PDF=str(inputs / "selection.pdf"),
        )
        return launch(command, *args, **kwargs)

    core = json.loads(ui_test.git("show", f"{source}:{ui_test.dependencies.LOCK.as_posix()}"))["kindlehf"]
    digest = ui_test.APPIMAGE_SHA256[core["version"]][platform.machine()]
    distribution = ui_test.checked_distribution(archive)
    with patch.object(subprocess, "run", audit):
        ui_test.exercise(args, directory, core, source, digest, distribution)
    require(fixture_digest() == fixture, "Vocabulary fixtures changed during the run")
    (directory / "runner.json").write_text(json.dumps({
        "source": source, "profile": profile, "case": case,
        "distribution_sha256": distribution, "fixture_sha256": fixture,
        "recorded_directory": directory.as_posix(), "recorded_inputs": recorded,
    }) + "\n")


TIMESTAMP = 1_700_000_000
WRITES = (
    "before-add", "failed-add", "added", "assistant-full", "assistant", "before-grade", "after-gestures",
    "failed-grade", "stale-grade", "remembered", "review-closed", "deleted", "translator", "reader-closed",
)
TEXT = "The definition scrolls without grading. " + "A longer explanation for Review. " * 75
NORMALIZATION = ["replace absolute path in serialized SQLite source after verifying the file fingerprint",
                 "map unique random card IDs consistently across SQLite snapshots and Review by fixture role"]
SELECTIONS = {"epub": ("Anchorage", 1), "pdf": ("Midway", 3)}
PNG_SUFFIXES = ("unhighlighted", "card-first", "card-next", "review-first", "review-next")


class Card(TypedDict):
    word: str
    definition_kind: str | None
    definition_word: str | None
    title: str
    note: str | None
    source: list[Any] | None
    create_time: int
    due_time: int
    review_time: int
    review_count: int
    streak_count: int
    prev_context: str | None
    next_context: str | None
    highlight: str | None


class View(TypedDict):
    id: NotRequired[str]
    queue: NotRequired[list[str]]
    index: int
    word: str
    note: str
    revealed: bool
    total: int
    correct: int


def load_json(path: Path) -> Any:
    return json.loads(path.read_bytes())


def fixture_fingerprint(data: bytes) -> str:
    # KOReader samples the first KiB, then every next power of four KiB.
    digest = hashlib.md5(usedforsecurity=False)
    for offset in (0, *(1024 << (2 * i) for i in range(11))):
        sample = data[offset:offset + 1024]
        if not sample:
            break
        digest.update(sample)
    return digest.hexdigest()


class SourceInput(NamedTuple):
    original: PurePosixPath
    sha256: str
    fingerprint: str


def original_path(value: str) -> PurePosixPath:
    path = PurePosixPath(value)
    require(path.is_absolute() and path.anchor == "/" and path != path.parent
            and path.as_posix() == value and ".." not in path.parts,
            f"Invalid recorded absolute path: {value!r}")
    return path


def source_inputs(folder: Path, case: str, directory: str, recorded: dict[str, Any]) -> dict[str, SourceInput]:
    original = original_path(directory)
    expected = {"test-book.txt"} if case == "write-and-grade" else {f"books/selection.{fmt}" for fmt in SELECTIONS}
    require(set(recorded) == expected, f"{folder}: missing or unexpected source input")
    sources: dict[str, SourceInput] = {}
    for relative in sorted(expected):
        record = recorded[relative]
        path = original_path(record["path"])
        if case == "write-and-grade":
            # The runner starts this case on a book in its disposable workspace.
            require(path.name == relative and path.parent.name.startswith("koreader-ui-"),
                    f"{folder}: wrong startup book path")
        else:
            require(path == original / relative, f"{folder}: source path is outside the recorded fixture location")
        data = (folder / relative).read_bytes()
        sha256 = hashlib.sha256(data).hexdigest()
        require(sha256 == record["sha256"], f"{folder / relative}: source contents changed")
        sources[path.name] = SourceInput(path, sha256, fixture_fingerprint(data))
    return sources


def sqlite_snapshot(path: Path, sources: dict[str, SourceInput], ids: dict[str, str]) -> dict[str, Card]:
    with closing(sqlite3.connect(path.resolve(strict=True).as_uri() + "?mode=ro&immutable=1", uri=True)) as db:
        db.row_factory = sqlite3.Row
        require(db.execute("PRAGMA quick_check").fetchall()[0][0] == "ok", f"Corrupt snapshot: {path}")
        cards: dict[str, Card] = {}
        for record in db.execute("""
            SELECT vocabulary.id, word, definition_kind, definition_word, title.name AS title, note, source, create_time, due_time, review_time,
                   review_count, streak_count, prev_context, next_context, highlight
            FROM vocabulary LEFT JOIN title ON title_id = title.id
            ORDER BY word
        """):
            row = dict(record)
            word = row["word"]
            role = row["definition_kind"] or word
            key = row.pop("id")
            require(isinstance(key, str) and re.fullmatch("[0-9a-f]{32}", key) is not None
                    and role not in cards and ids.setdefault(role, key) == key
                    and len(set(ids.values())) == len(ids), f"{path}: duplicate, changed or invalid ID for {role}")
            if row["source"] is not None:
                source = json.loads(row["source"])
                require(isinstance(source, list) and len(source) in (6, 7),
                        f"{path}: invalid serialized source for {word}")
                book = original_path(source[0])
                fixture = sources.get(book.name)
                require(fixture is not None and book == fixture.original and source[1] == fixture.fingerprint,
                        f"{path}: invalid source identity for {word}")
                source[0] = book.name
                row["source"] = source
            cards[role] = cast(Card, row)
        return cards


def check_queue(view: View, ids: dict[str, str], roles: list[str]) -> None:
    require(view["queue"] == [ids[role] for role in roles] and 1 <= view["index"] <= len(roles)
            and view["id"] == view["queue"][view["index"] - 1], "Review queue or displayed ID differs from SQLite")
    view["queue"] = roles
    view["id"] = roles[view["index"] - 1]


def review_state(index: int, role: str, note: str, revealed: bool, total: int, correct: int) -> View:
    return {"queue": ["dictionary", "ai"], "id": role, "index": index, "word": "Reader", "note": note,
            "revealed": revealed, "total": total, "correct": correct}


def grading(folder: Path, log: str, sources: dict[str, SourceInput]) -> dict[str, Any]:
    trace = load_json(folder / SCENARIO)
    require(log.count("fixture blocked add") == log.count("fixture blocked grade") == 1,
            f"{folder}: SQLite did not reject both writes")
    ids: dict[str, str] = {}
    dbs = {label: sqlite_snapshot(folder / (label + ".sqlite3"), sources, ids) for label in WRITES}
    for stage in ("revealed", "failed", "stale", "remembered"):
        check_queue(trace[stage], ids, ["dictionary", "ai"])
    require(dbs["before-add"] == dbs["failed-add"] == {}, "Failed Add created a durable card")
    first = dbs["added"]["dictionary"]
    source = first["source"]
    require(set(dbs["added"]) == {"dictionary"} and first["word"] == first["definition_word"] == "Reader"
            and first["note"] == "A person who reads."
            and first["title"] == "Vocabulary Test Book - Test Author"
            and schedule(first) == (TIMESTAMP, TIMESTAMP, TIMESTAMP + 300, 0, 0)
            and source is not None and source[0] == "test-book.txt" and source[3] == "Reader"
            and source[2] == source[6][0] and source[6][0] != source[6][1],
            f"{folder}: Add lost its definition, source or initial interval")

    ai = dbs["assistant"]["ai"]
    full = dict(first, definition_kind="ai", definition_word="AI fixture",
                note="An offline answer for the Vocabulary fixture.")
    require(dbs["assistant-full"] == {"dictionary": first, "ai": full}
            and dbs["assistant"] == {"dictionary": first, "ai": ai}
            and ai == dict(full, note="Offline selected AI definition"),
            f"{folder}: AI Add or Replace changed the wrong card, source or scheduling")
    original, second = dbs["before-grade"]["dictionary"], dbs["before-grade"]["ai"]
    require(original == dict(first, due_time=1, note=TEXT)
            and second == dict(ai, due_time=2, review_count=2, streak_count=2),
            f"{folder}: unexpected Review seed")
    require(dbs["before-grade"] == dbs["after-gestures"] == dbs["failed-grade"],
            f"{folder}: gesture or failed grade changed SQLite")
    revised = dict(original, note="Revised answer")
    require(dbs["stale-grade"] == {"dictionary": revised, "ai": second},
            f"{folder}: stale grade overwrote the current card")
    remembered = dict(revised, review_count=1, streak_count=1, review_time=TIMESTAMP, due_time=TIMESTAMP + 1800)
    require(dbs["remembered"] == {"dictionary": remembered, "ai": second},
            f"{folder}: Remembered lost definition/source or wrote the wrong schedule")
    again = dict(second, review_count=1, streak_count=0, review_time=TIMESTAMP, due_time=TIMESTAMP + 300)
    require(dbs["review-closed"] == {"dictionary": remembered, "ai": again}
            and dbs["deleted"] == {"ai": again}, f"{folder}: Review close or Delete lost data")
    translated = dbs["translator"]["translate"]
    require(translated == dict(first, definition_kind="translate", definition_word=None, note="Fixture")
            and dbs["translator"] == dbs["reader-closed"] == {"translate": translated, "ai": again},
            f"{folder}: Translator lost the source or Readers did not close cleanly")

    before = review_state(1, "dictionary", TEXT, True, 0, 0)
    complete: View = {"index": 3, "word": "", "note": "", "revealed": False, "total": 2, "correct": 1}
    require(trace == {
        "dictionary": "Reader", "assistant": "Reader", "translator": "Reader",
        "revealed": before, "scrolled": True, "failed": before,
        "stale": review_state(1, "dictionary", "Revised answer", False, 0, 0),
        "remembered": review_state(2, "ai", "Offline selected AI definition", False, 1, 1),
        "again": complete,
    }, f"{folder}: UI advanced ahead of durable SQLite or failed to restore the stale card")
    return {"view": trace, "sqlite": dbs, "book": sources["test-book.txt"].sha256}


def schedule(row: Card) -> tuple[int, int, int, int, int]:
    return row["create_time"], row["review_time"], row["due_time"], row["review_count"], row["streak_count"]


def pixels(path: Path) -> "Image.Image":
    from PIL import Image

    with Image.open(path) as image:
        require(image.format == "PNG", f"{path}: missing PNG")
        return image.convert("L")


def image_observations(folder: Path, format: str) -> dict[str, Any]:
    from PIL import ImageChops

    images = {suffix: pixels(folder / f"{format}-{suffix}.png") for suffix in PNG_SUFFIXES}
    first, following, plain = (images[name] for name in ("card-first", "card-next", "unhighlighted"))
    require(first.size == plain.size and first.tobytes() == images["review-first"].tobytes()
            and following.tobytes() == images["review-next"].tobytes()
            and first.tobytes() != following.tobytes(),
            f"{folder}: card and Review rendered different passages or next page repeated")
    diff = ImageChops.difference(first, plain)
    bbox = diff.getbbox()
    if bbox is None:
        raise ValueError(f"{folder}: {format.upper()} source highlight is missing from the rendered page")
    x0, y0, x1, y1 = bbox
    require(0 < x1 - x0 < first.width // 2 and 0 < y1 - y0 < first.height // 8,
            f"{folder}: {format.upper()} highlight is not confined to the selected line")
    shade = ImageChops.subtract(plain, first).crop(bbox)
    require(sum(shade.histogram()[12:]) > 12 and sum(ImageChops.subtract(first, plain).histogram()[12:]) == 0,
            f"{folder}: {format.upper()} unhighlighted control did not expose a darkened source range")
    return {"width": first.width, "height": first.height, "highlight": list(bbox)}


def passages(folder: Path, sources: dict[str, SourceInput]) -> dict[str, Any]:
    trace = load_json(folder / SCENARIO)
    records: dict[str, Any] = {}
    require(set(trace) == set(SELECTIONS), f"{folder}: EPUB and PDF observations required")
    ids: dict[str, str] = {}
    for format, (word, page) in SELECTIONS.items():
        seen = trace[format]
        db = sqlite_snapshot(folder / f"{format}-saved.sqlite3", sources, ids)
        for view in (seen["initial"], seen["card_return"]["review"], seen["review_return"]["review"]):
            check_queue(view, ids, [word])
        card = db[word]
        source = card["source"]
        if source is None:
            raise ValueError(f"{folder}: {format.upper()} card has no source")
        excerpt = "Midway continues" if format == "pdf" else word
        quote = f"Before 【{excerpt}】 after"
        expected = [excerpt, *source[6]]
        original = seen["origin"]
        review = {"id": word, "queue": [word], "index": 1, "word": word, "note": f"Saved definition for {word}",
                  "revealed": True, "total": 0, "correct": 0}
        returned = {"position": original, "selection": expected, "review": review}
        require(source[0] == f"selection.{format}" and source[3] == excerpt
                and card["note"] == review["note"] and card["due_time"] == 0
                and seen == {
                    "origin": original, "initial": review, "selection": expected,
                    "card_range": expected, "review_range": expected, "card_pages": [page, page + 1],
                    "review_pages": [page, page + 1], "card_return": returned, "review_return": returned,
                    "replaced_open": "This passage is no longer available.",
                    "replaced_quote": quote, "missing_quote": quote, "legacy_quote": quote,
                }, f"{folder}: {format.upper()} source, page, or return identity differs")
        if format == "epub":
            require(original["page"] == page and original["xpointer"] and original["history"] == 0
                    and all(isinstance(endpoint, str) for endpoint in expected[1:])
                    and source[2] == expected[1] and expected[1] != expected[2],
                    f"{folder}: invalid EPUB range")
        else:
            require(original == {"page": page, "xpointer": "", "history": 0} and source[2] == page
                    and all(len(endpoint) == 3 and endpoint[0] == page for endpoint in expected[1:])
                    and expected[1][1] < expected[2][1], f"{folder}: invalid PDF range")
        records[format] = {
            "view": seen, "sqlite": db, "images": image_observations(folder, format),
            "book": sources[f"selection.{format}"].sha256,
        }
    return records


def measure(directory: Path, profile: str, archives: dict[str, Path], case: str) -> dict[str, Any]:
    fixture = fixture_digest()
    width, height, dpi = ui_test.PROFILES[profile]
    runs = {}
    environment = None
    for side in SIDES:
        folder = directory / side
        stamp = load_json(folder / "runner.json")
        recorded_directory = stamp.pop("recorded_directory")
        recorded_inputs = stamp.pop("recorded_inputs")
        metadata = load_json(folder / "profile.json")
        distribution = ui_test.checked_distribution(archives[side])
        identity = {key: metadata[key] for key in ("core", "arch", "appimage_sha256")}
        require(stamp == {"source": metadata["source"], "profile": profile, "case": case,
                           "distribution_sha256": distribution, "fixture_sha256": fixture}
                and re.fullmatch(r"[a-f0-9]{40}", metadata["source"]) is not None
                and (metadata["width"], metadata["height"], metadata["dpi"]) == (width, height, dpi)
                and metadata["profile"] == profile and metadata["distribution_sha256"] == distribution
                and metadata["menu"] == "four-actions" and metadata["cycles"] == 1
                and metadata["vocabulary"] == "manual-legacy" and metadata["legacy_russian_ui"] is False
                and identity["appimage_sha256"] == ui_test.APPIMAGE_SHA256[identity["core"]][identity["arch"]]
                and environment in (None, identity), f"{folder}: wrong fixture, ZIP, profile or AppImage")
        environment = identity
        log = (folder / "run.log").read_text(errors="replace")
        require(all(log.splitlines().count(marker) == 1 for marker in ("VOCAB_REVIEW_PASSAGE_OK", "KINDLE_UI_TEST_OK"))
                and "Patching failed:" not in log, f"{folder}: incomplete Vocabulary scenario")
        sources = source_inputs(folder, case, recorded_directory, recorded_inputs)
        results = grading(folder, log, sources) if case == "write-and-grade" else passages(folder, sources)
        runs[side] = {"source": metadata["source"], "distribution_sha256": distribution, "results": results}
    require(runs["base"]["results"] == runs["candidate"]["results"],
            f"{case}/{profile}: underlying Vocabulary observations differ between the ZIPs")
    return {"oracle": ORACLE, "case": case, "profile": profile, "fixture_sha256": fixture,
            "environment": environment, "runs": runs}


def evidence_files(folder: Path, case: str) -> list[Path]:
    files = [folder / "runner.json", folder / "profile.json", folder / SCENARIO]
    if case == "write-and-grade":
        files += [folder / "test-book.txt", *(folder / (label + ".sqlite3") for label in WRITES)]
    else:
        for format in SELECTIONS:
            files += [folder / "books" / f"selection.{format}", folder / f"{format}-saved.sqlite3"]
            files += [folder / f"{format}-{suffix}.png" for suffix in PNG_SUFFIXES]
    return files


def build_row(
    directory: Path, profile: str, root: Path, archives: dict[str, Path], case: str, *, write: bool = False,
) -> dict[str, Any]:
    data = measure(directory, profile, archives, case)
    comparison = directory / (case + ".json")
    if write:
        comparison.write_text(json.dumps(data, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
    require(load_json(comparison) == data, "Stale Vocabulary comparison")
    root = root.resolve(strict=True)
    env = data["environment"]

    def evidence(side: str) -> dict[str, Any]:
        folder = directory / side
        return {"status": "pass", "command_or_steps": f"tools/ui/check_vocab_review_passage.py {case} {profile}",
                "log": describe(folder / "run.log", root),
                "observables": [describe(p, root) for p in evidence_files(folder, case)],
                "distribution_sha256": data["runs"][side]["distribution_sha256"],
                "environment": f"Linux {env['arch']} SDL {profile}",
                "appimage_sha256": env["appimage_sha256"], "koreader_version": env["core"]}

    return {"contract": CONTRACTS[case], "case": case, "profile": profile, "mode": "parity",
            "input": {"fixture_sha256": data["fixture_sha256"]}, "base": evidence("base"),
            "candidate": evidence("candidate"), "comparison": describe(comparison, root),
            "oracle_version": ORACLE, "normalization": NORMALIZATION, "allowed_deltas": []}


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--case", choices=CONTRACTS, required=True)
    parser.add_argument("--profile", choices=PROFILES, required=True)
    parser.add_argument("--evidence-root", type=Path, required=True)
    parser.add_argument("--appimage", type=Path)
    output_mode = parser.add_mutually_exclusive_group()
    output_mode.add_argument("--run-only", action="store_true", help="run SDL and retain raw observations")
    output_mode.add_argument("--record", action="store_true", help="record comparison from existing observations")
    for side in SIDES:
        parser.add_argument("--" + side, required=True)
        parser.add_argument("--" + side + "-zip", required=True, type=Path)
    args = parser.parse_args()
    if args.run_only and not args.appimage:
        parser.error("--run-only requires --appimage")
    if args.record and args.appimage:
        parser.error("--record compares existing observations")
    archives = {side: getattr(args, side + "_zip") for side in SIDES}
    try:
        refs = {side: ui_test.git("rev-parse", "--verify", "--end-of-options",
                                getattr(args, side) + "^{commit}").decode().strip() for side in SIDES}
        if args.appimage:
            for side in SIDES:
                exercise(args.directory / side, args.case, args.profile, refs[side], archives[side], args.appimage)
        if args.run_only:
            return
        write = args.appimage is not None or args.record
        row = build_row(args.directory, args.profile, args.evidence_root, archives, args.case, write=write)
        measured = load_json(args.directory / (args.case + ".json"))
        require(all(measured["runs"][side]["source"] == refs[side] for side in SIDES), "Wrong source revision")
        row_path = args.directory / "row.json"
        if write:
            row_path.write_text(json.dumps(row, ensure_ascii=False, indent=2) + "\n")
        else:
            require(load_json(row_path) == row, "Stale Vocabulary evidence row")
    except (OSError, KeyError, ValueError, TypeError, sqlite3.Error, subprocess.SubprocessError) as error:
        parser.exit(1, f"Vocabulary evidence failed: {error}\n")


if __name__ == "__main__":
    main()
