"""SQLite seeds and independent expected Vocabulary read results."""

from collections import Counter
from contextlib import closing
import sqlite3
from typing import NamedTuple
import unicodedata



SHARED = ("empty", "large")
TERMS = ("alpha", "hidden", "future", "STRASSE", "Straße", "alpha' OR TRUE --")
QUERIES = {"all": "", "normalized": "STRASSE", "russian": "МОСКВА", "literal": "%_"}
SOURCE = '["/book","hash",1,"quote","title","author"]'
TITLES = {1: ("Visible", 1), 2: ("Hidden", 0), 3: ("Legacy", None)}


class Card(NamedTuple):
    word: str
    title_id: int | None
    create_time: int
    review_time: int | None
    due_time: int
    review_count: int | None = None
    streak_count: int | None = None
    note: str | None = "definition"
    source: str | None = SOURCE
    prev_context: str | None = None
    next_context: str | None = None
    highlight: str | None = None
    id: str | None = None
    definition_kind: str | None = None
    definition_word: str | None = None

    @property
    def key(self):
        # On the common subset there is exactly one complete card per word.
        return self.id or self.word

    @property
    def title(self):
        return TITLES.get(self.title_id, (None, None))


SPECIAL = (
    Card("alpha", None, 100, None, 100),
    Card("hidden", 2, 100, 25, 30, 2, 1),
    Card("future", 1, 200, 99, 101, 2, 1),
    Card("Straße", 1, 100, 50, 100, 3, 2, "note", SOURCE, "before", "after", "highlight"),
    Card("Москва", 1, 100, 50, 100, 3, 2),
    Card("literal %_ value", 1, 150, 88, 99, 1, 0),
)
# Deliberately reverse insertion order, tie both timestamps and use non-word keys.
DUPLICATES = (
    Card("Straße", 1, 100, 50, 100, note="Z" * 201, id="z", definition_kind="ai", definition_word="road"),
    Card("Straße", 1, 100, 50, 100, note="путь" * 60, id="a", definition_kind="dictionary", definition_word="Straße"),
    Card("alpha", 3, 110, None, 101, id="single"),
    Card("alpha", 2, 105, None, 90, id="filtered"),
)
INCOMPLETE = (
    Card("alpha", 1, 120, None, 95, id="blank", note=" \u00a0 "),
    Card("alpha", 1, 130, None, 95, id="broken", source="invalid"),
    Card("alpha", 1, 140, None, 95, id="missing", source=None),
    Card("alpha", 1, 150, None, 95, id="position", source='["/book","hash",0,"quote","",""]'),
)


def seed(database, scenario, by_id):
    records = list(SPECIAL) if scenario != "empty" else []
    if scenario == "large":
        records.extend(Card(f"seed-{i:04}", [None, 1, 2, 3][i % 4], i % 177, None, 80 + i % 40)
                       for i in range(1024))
    if scenario == "duplicates":
        records = [*DUPLICATES, *INCOMPLETE]
    modern = by_id and scenario != "legacy"
    with closing(sqlite3.connect(database)) as db, db:
        db.execute("CREATE TABLE title (id INTEGER PRIMARY KEY, name TEXT, filter INTEGER)")
        db.executemany("INSERT INTO title VALUES (?, ?, ?)", [(key, *row) for key, row in TITLES.items()])
        columns = ["word TEXT NOT NULL" if modern else "word TEXT PRIMARY KEY", "title_id INTEGER",
                   "create_time INTEGER", "review_time INTEGER", "due_time INTEGER",
                   "review_count INTEGER", "streak_count INTEGER"]
        if scenario != "legacy":
            columns.extend(f"{field} TEXT" for field in ("note", "source", "prev_context", "next_context", "highlight"))
        if modern:
            columns.extend(("id TEXT PRIMARY KEY", "definition_kind TEXT", "definition_word TEXT"))
        db.execute(f"CREATE TABLE vocabulary ({', '.join(columns)})")
        db.executemany(f"INSERT INTO vocabulary VALUES ({','.join('?' for _ in columns)})",
                       [record._replace(id=record.key)[:len(columns)] for record in records])
    if scenario == "duplicates":
        return DUPLICATES
    if scenario == "legacy" and by_id:
        return ()  # Migration retains rows, but they lack both a source and a definition.
    return records


def limit_utf8proc(text):
    return unicodedata.normalize("NFKC", text).casefold()


def expected_records(records, terms, missing_note):
    def tsv(*fields):
        return "\t".join(r"\N" if field is None else str(field) for field in fields)

    visible = [r for r in records if r.title[1] != 0]
    counts = Counter(r.word for r in visible)
    ordered = sorted(visible, key=lambda r: (-r.create_time, r.word, r.key))
    lines = []
    for label, term in QUERIES.items():
        matches = [r for r in ordered if limit_utf8proc(term) in limit_utf8proc(r.word)]
        lines.append(tsv("list", label, len(matches)))
        for r in matches:
            excerpt = r.note[:200] if counts[r.word] > 1 else ""
            lines.append(tsv("word", r.word, r.due_time, r.title[0] or "", r.key, excerpt))
    due = sorted((r for r in visible if r.due_time <= 100), key=lambda r: (r.due_time, r.word, r.key))
    lines.append(tsv("due", len(due), " ".join(r.key for r in due)))
    lines.append(tsv("summary", len(records), len(due), min((r.due_time for r in visible if r.due_time > 100), default=None)))
    by_key = {r.key: r for r in due}
    for term in terms:
        r = by_key.get(term)
        if missing_note:
            lines.append(tsv("card", term, "missing-note-column"))
        elif r:
            lines.append(tsv("card", term, r.word, r.create_time, r.review_time, r.due_time,
                             r.review_count or 0, r.streak_count or 0, r.note, r.source, r.prev_context,
                             r.next_context, r.highlight, r.title[0], r.definition_kind, r.definition_word))
        else:
            lines.append(tsv("card", term, "false"))
    lines.extend(["failure\topen\tclosed", tsv("opened", len(QUERIES) + 2 + len(terms))])
    return ("\n".join(lines) + "\n").encode()
