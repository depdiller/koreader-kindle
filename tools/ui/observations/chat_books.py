"""Chat books observations for KindleHF regression tests."""

import hashlib
from io import BytesIO
import json
from pathlib import Path
import zipfile

from ui.check_assistant_integration import frame
from ui_test import PROFILES


DOCUMENT_LABELS = ("single", "all-flow", "visible-flow", "xray-flow")
SINGLE_TEXT = "OnePageOpening. The Reader waits at the harbour. OnePageEnding."
EPUB_MARKERS = ("HarbourOpening", "InvisibleFootnote", "LastHarbourChapter", "VeryLastHarbourWord")
EPUB_FIRST = "The Reader sees the boats in the quiet harbour."
EPUB_HIDDEN = "The Reader can skip this nonlinear page."
EPUB_LAST = "The Reader counts the lamps as the harbour goes dark."
DRAFT = "Сохранённый черновик. Draft text."
ENTRY = "界" * 15
MINUTE = "2024-01-01 10:00"


def ebook_bytes() -> bytes:
    content = BytesIO()
    container = ('<?xml version="1.0"?><container version="1.0"'
                 ' xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
                 '<rootfiles><rootfile full-path="package.opf"'
                 ' media-type="application/oebps-package+xml"/></rootfiles></container>')
    opf = ('<?xml version="1.0"?><package xmlns="http://www.idpf.org/2007/opf"'
           ' version="2.0" unique-identifier="bookid">'
           '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
           '<dc:identifier id="bookid">urn:kindlehf:harbour-flow-fixture</dc:identifier>'
           '<dc:title>Harbour flows</dc:title><dc:language>en</dc:language></metadata>'
           '<manifest><item id="toc" href="toc.ncx" media-type="application/x-dtbncx+xml"/>'
           '<item id="first" href="first.xhtml" media-type="application/xhtml+xml"/>'
           '<item id="hidden" href="hidden.xhtml" media-type="application/xhtml+xml"/>'
           '<item id="last" href="last.xhtml" media-type="application/xhtml+xml"/>'
           '</manifest><spine toc="toc"><itemref idref="first"/><itemref idref="hidden" linear="no"/>'
           '<itemref idref="last"/></spine></package>')
    toc = ('<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">'
           '<head/><docTitle><text>Harbour flows</text></docTitle><navMap>'
           '<navPoint id="first" playOrder="1"><navLabel><text>Harbour</text></navLabel>'
           '<content src="first.xhtml"/></navPoint>'
           '<navPoint id="last" playOrder="2"><navLabel><text>End of harbour</text></navLabel>'
           '<content src="last.xhtml"/></navPoint></navMap></ncx>')
    chapters = {
        "first": [EPUB_MARKERS[0], *(" ".join([EPUB_FIRST] * 4) for _ in range(32))],
        "hidden": [EPUB_MARKERS[1], EPUB_HIDDEN],
        "last": [EPUB_MARKERS[2], *(" ".join([EPUB_LAST] * 4) for _ in range(28)), EPUB_MARKERS[3]],
    }
    with zipfile.ZipFile(content, "w") as archive:
        def add(name: str, content: str) -> None:
            archive.writestr(zipfile.ZipInfo(name), content.encode())

        add("mimetype", "application/epub+zip")
        add("META-INF/container.xml", container)
        add("package.opf", opf)
        add("toc.ncx", toc)
        for tag, paragraphs in chapters.items():
            body = "".join(f"<p>{text}</p>" for text in paragraphs)
            add(f"{tag}.xhtml", '<html xmlns="http://www.w3.org/1999/xhtml">'
                               f"<head><title>{tag}</title></head><body>{body}</body></html>")
    return content.getvalue()


def ebook_fixtures(directory: Path) -> tuple[Path, Path]:
    directory.mkdir(parents=True, exist_ok=True)
    single, epub = directory / "single.txt", directory / "flows.epub"
    single.write_text(SINGLE_TEXT + "\n", encoding="utf-8")
    epub.write_bytes(ebook_bytes())
    return single, epub


def ordered_text(text: str, required: tuple[str, ...], directory: Path) -> None:
    start = 0
    for value in required:
        index = text.find(value, start)
        if index < 0:
            raise ValueError(f"{directory}: missing or unordered text {value!r}")
        start = index + len(value)


def inspect_document(directory: Path, profile: str) -> dict[str, object]:
    width, height, _ = PROFILES[profile]
    state = json.loads((directory / "assistant-document.json").read_bytes())
    observed: dict[str, object] = {}
    if set(state) != {*DOCUMENT_LABELS, "lookup", "closed"}:
        raise ValueError(f"{directory}: missing document observations")
    if (state["lookup"] != {"dictionary_source": True, "visible_detail": True, "actions_closed": True}
            or state["closed"] != {"replaced_by_book": True, "browser_detached": True, "dictionary_hidden": True,
                                   "details_hidden": True, "menu_hidden": True, "retained": 0}):
        raise ValueError(f"{directory}: lookup did not launch or closing Reader retained an owner")
    for label in DOCUMENT_LABELS:
        item = state[label]
        raw = (directory / f"{label}.txt").read_bytes()
        text = " ".join(raw.decode().split())
        hidden = label in ("visible-flow", "xray-flow")
        if (not item["before"] or item["before"] != item["after"] or item["hidden"] != hidden
                or item["bytes"] != len(raw) or item["page"] < 1 or item["page"] > item["pages"]):
            raise ValueError(f"{directory}: parsing {label} moved the reader or reported incomplete text")
        if label == "single":
            if item["pages"] != 1 or text != SINGLE_TEXT:
                raise ValueError(f"{directory}: one-page extraction lost content")
        else:
            first, hidden_marker, last, ending = EPUB_MARKERS
            hidden_flow = () if hidden else (hidden_marker, EPUB_HIDDEN)
            expected = " ".join((first, *([EPUB_FIRST] * 128), *hidden_flow,
                                 last, *([EPUB_LAST] * 112), ending))
            if item["pages"] < 3 or text != expected:
                raise ValueError(f"{directory}: {label} lost EPUB text or ignored its hidden flow")
        observed[label] = {"page": item["page"], "pages": item["pages"], "pointer": item["before"],
                           "hidden": hidden, "text_sha256": hashlib.sha256(text.encode()).hexdigest()}
    return {**observed, "lookup": state["lookup"], "closed": state["closed"],
            "frames": {"dictionary-xray.png": frame(directory / "dictionary-xray.png", width, height)}}
