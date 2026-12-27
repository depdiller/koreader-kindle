"""Review session observations for KindleHF regression tests."""

from contextlib import closing
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import sqlite3
from typing import Any, NamedTuple, NotRequired, TypedDict, cast

from ui.observations.evidence import require


SCENARIO = "vocab-review-passage.json"
TIMESTAMP = 1_700_000_000
WRITES = (
    "before-add", "failed-add", "added", "assistant-full", "assistant", "before-grade", "after-gestures",
    "failed-grade", "stale-grade", "remembered", "review-closed", "deleted", "translator", "reader-closed",
)
TEXT = "The definition scrolls without grading. " + "A longer explanation for Review. " * 75
SELECTIONS = {"epub": ("Anchorage", 1), "pdf": ("Midway", 3)}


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
