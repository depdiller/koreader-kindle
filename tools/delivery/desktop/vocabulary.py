"""Seed StarDict data, legacy history and version-specific Vocabulary probes."""

import struct

from .workspace import git


HISTORICAL = "32335ffe8b81827dc6cb5f74f382a474c0b8328d"
VOCABULARY_PROBES = "c91add1874456875a6acd9b3b4e2595e84b1b757"


def historical_vocabulary_probe(scenario):
    content = git("show", f"{VOCABULARY_PROBES}:tools/ui/vocabulary.lua")
    if scenario != "words-boundary":
        return content
    # Match the live X-Ray weak-reference check. A compiled LuaJIT trace
    # can retain a widget after the event loop has released its last owner.
    check = (b'                collectgarbage("collect")\n' * 2
             + b'                if not windows[key] then')
    if content.count(check) != 1:
        raise ValueError("Expected one X-Ray lifetime check in the historical Vocabulary probe")
    return content.replace(check, b'                require("jit").flush()\n' + check)


def definitions_for(scenario):
    fixtures = (
        ("fixture", "Test dictionary", "m", [
            (b"Choice", b"An option."),
            (b"person", b"A human being."),
            (b"Reader", b"A person who reads."),
            (b"reader", b"A program for reading text."),
        ]),
        ("alternative", "Another dictionary", "m", [(b"Choice", b"A decision.")]),
        ("expressions", "Expression dictionary", "h", [
            (b"by and large", b"<b>Mostly</b> &amp; generally.<br/>On the whole."),
        ]),
    )
    if scenario == "capture":
        long_article = (
            b"<p>A long reference article with several paragraphs.</p>"
            + b"<p>Journeys follow rivers, roads, and coastlines. Boats travel with the tide.</p>" * 45
            + b"<p>End of the reference article.</p>"
        )
        fixtures += (
            ("capture-links", "Travel dictionary", "h", [
                (b"glossary", long_article),
                (b"go", b'<p>To move from one place to <a href="bword://glossary">another</a>.</p>'),
                (b"went", b'<p>Past tense of <a href="bword://go">go</a>.</p>'),
            ]),
            ("capture-selection", "Usage dictionary", "m", [
                (b"advance", b"To move forward."),
                (b"march", b"To advance on foot."),
                (b"run", b"Operate a business. Move quickly on foot."),
                (b"travel", b"To make a trip or journey."),
            ]),
        )
    return fixtures


def write_dictionaries(home, fixtures):
    dictionary = home / "data/dict"
    dictionary.mkdir(parents=True)
    for stem, title, article_type, definitions in fixtures:
        index = bytearray()
        data = bytearray()
        for word, body in definitions:
            index += word + b"\0" + struct.pack(">II", len(data), len(body))
            data += body
        (dictionary / f"{stem}.ifo").write_text(
            "StarDict's dict ifo file\nversion=2.4.2\n"
            f"bookname={title}\nwordcount={len(definitions)}\n"
            f"idxfilesize={len(index)}\nsametypesequence={article_type}\n"
        )
        (dictionary / f"{stem}.idx").write_bytes(index)
        (dictionary / f"{stem}.dict").write_bytes(data)


def install_vocabulary(env, scenario, workspace, home, source, assets):
    historical = source == HISTORICAL
    probes = VOCABULARY_PROBES + ":tools/ui/"
    write_dictionaries(home, definitions_for(scenario))
    if scenario in ("manual-legacy", "words-boundary"):
        settings = home / "settings.reader.lua"
        config = settings.read_text()
        settings.write_text(config.replace("return {", "return { vocabulary_builder = {enabled = true},", 1))
        (home / "settings/lookup_history.lua").write_text(
            'LookupHistoryEntry{lookup_history={{word="Historical", book_title="Old book", time=1}}}\n'
        )
    env["KINDLE_VOCABULARY_MODE"] = scenario
    fixture_name = "vocabulary-capture.lua" if scenario == "capture" else "vocabulary.lua"
    fixture_path = assets / fixture_name
    if historical and scenario == "words-boundary":
        # Single-card builds predate the frame refresh contract.
        env["KINDLE_DESIGN_BASELINE"] = "1"
    if historical and scenario in ("words-boundary", "bootstrap"):
        fixture_path = workspace / fixture_name
        fixture_path.write_bytes(historical_vocabulary_probe(scenario))
        (workspace / "action-geometry.lua").write_bytes(git("show", probes + "action-geometry.lua"))
    env["KINDLE_VOCABULARY_SCENARIO"] = str(fixture_path)
