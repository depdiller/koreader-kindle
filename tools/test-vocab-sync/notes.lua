local context = ...
local DB = context.DB
local fs = context.fs
local install = context.install
local preload = context.preload
local withDatabase = context.withDatabase

preload("ui/event", {})
preload("ffi/utf8proc", { lowercase = string.lower })
package.loaded.util.fixUtf8 = function(text) return text end -- Fixture words are valid UTF-8.
local ReaderUI = { init = function() end }
preload("apps/reader/readerui", ReaderUI)
package.loaded.util.partialMD5 = function(path)
    if path == "/book.epub" then return "fixture-md5" end
    if path == "/other.epub" then return "other-md5" end
end
dofile(install .. "/patches/26-vocab-notes.lua")
local notes = assert(package.loaded.vocab_notes)
G_reader_settings = { readSetting = function() return { with_context = false } end }
local reader = {
    document = { file = "/book.epub", isXPointerInDocument = function(_, pos) return pos == "/fixture" end },
    rolling = true, doc_props = { title = "Fixture", authors = "_AUTHOR" },
}
ReaderUI.init(reader)
local selection = { text = "السياق", pos0 = "/fixture" }
local long_text = ("длинное определение\nالسياق\n"):rep(300)
local original = notes.capture("مفردة", long_text, reader, selection)
assert(notes.saveDefinition(original))
local read = assert(notes.getCard("مفردة"))
local position, source_matches = notes.resolveSource(read, reader)
assert(read.note == long_text and position == "/fixture" and source_matches())
fs.source_inode = 2
assert(not source_matches(), "An open preview should reject a replacement at the saved path")
fs.source_inode = 1
local stale_reader = { document = reader.document, rolling = true, _vocab_open_fingerprint = "other-md5" }
assert(not notes.resolveSource(read, stale_reader), "The current on-disk book must also match the open document")
assert(not notes.capture("مفردة", long_text, stale_reader, selection).source)
assert(not notes.resolveSource(read, { document = { file = "/moved.epub" }, rolling = true }))
withDatabase(DB.path, function(conn)
    conn:exec("UPDATE vocabulary SET due_time=1000, review_count=9, streak_count=4 WHERE source IS NOT NULL")
end)
local blank_source = notes.capture("مفردة", "revised", nil, nil)
local ok, reason = notes.saveDefinition(blank_source)
assert(ok == nil and reason == "missing_source", "New cards still require their own book source")
assert(notes.saveDefinition(original, read) == nil, "Replace without an ID created a card")
blank_source.id = read.id
assert(notes.saveDefinition(blank_source) == nil, "Update without a snapshot")
assert(notes.saveDefinition(blank_source, { id = "unrelated" }) == false)
assert(#notes.getCards(original.word) == 1)
assert(notes.saveDefinition(blank_source, read))
original.id = read.id
ok, reason = notes.saveDefinition(original, read)
assert(ok == false and reason == "changed_card")
read = assert(notes.getCardById(original.id))
assert(read.note == "revised" and read.source == original.source)
withDatabase(DB.path, function(conn)
    local due, reviews, streak = conn:rowexec("SELECT due_time, review_count, streak_count FROM vocabulary WHERE source IS NOT NULL")
    assert(tonumber(due) == 1000 and tonumber(reviews) == 9 and tonumber(streak) == 4,
        "Editing a definition changed the review schedule")
    conn:execsql([[
        CREATE TRIGGER reject_definition BEFORE UPDATE ON vocabulary
        BEGIN SELECT RAISE(FAIL, 'test rejection'); END;
    ]])
end)
-- Force getBookId to insert a new title before the rejected UPDATE.
do
    local other = {
        document = { file = "/other.epub", isXPointerInDocument = reader.document.isXPointerInDocument },
        rolling = true, doc_props = { title = "Replacement book" },
    }
    ReaderUI.init(other)
    local replacement = notes.capture(original.word, "new definition", other, selection)
    replacement.id = read.id
    assert(notes.saveDefinition(replacement, read) == nil)
    local unchanged = assert(notes.getCardById(read.id))
    assert(unchanged.note == "revised" and unchanged.source == read.source and unchanged.due_time == 1000)
    withDatabase(DB.path, function(conn)
        assert(tonumber(conn:rowexec("SELECT count(*) FROM title WHERE name = 'Replacement book'")) == 0,
            "An unsuccessful replacement left a new book title behind")
        conn:exec("DROP TRIGGER reject_definition")
    end)
    assert(notes.saveDefinition(replacement, read))
    local updated = assert(notes.getCardById(read.id))
    assert(updated.note == replacement.note and updated.source == replacement.source
        and updated.book_title == "Replacement book")
    withDatabase(DB.path, function(conn)
        local due, reviews, streak = conn:rowexec([[
            SELECT due_time - review_time, review_count, streak_count FROM vocabulary WHERE source IS NOT NULL
        ]])
        assert(tonumber(due) == 300 and tonumber(reviews) == 0 and tonumber(streak) == 0)
    end)
end

return notes, reader, ReaderUI, selection, original
