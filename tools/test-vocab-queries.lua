local install, database = arg[1], arg[2]
assert(install and database, "Usage: luajit tools/test-vocab-queries.lua KOREADER_DIR DATABASE_PATH")
package.path = install .. "/common/?.lua;" .. package.path

local ffi = require("ffi")
ffi.cdef[[void free(void*);]]
function ffi.loadlib(name)
    assert(name == "sqlite3")
    return ffi.load(ffi.os == "OSX" and "libsqlite3.dylib" or "libsqlite3.so.0")
end

package.preload["ffi/posix_h"] = function() return true end
local SQ3 = require("lua-ljsqlite3/init")
local modules = install .. "/patches/kindlehf/vocabulary/"
local SQLite = dofile(modules .. "sqlite.lua")
local Queries = dofile(modules .. "queries.lua")
local Writes = dofile(modules .. "writes.lua")
-- Exercise the same per-connection source validator as the plugin.
package.loaded.datastorage = { getDataDir = function() return install end, getSettingsDir = function() return "." end }
package.loaded["apps/reader/readerui"] = { init = function() end }
for _, name in ipairs({ "ui/event", "ffi/utf8proc", "libs/libkoreader-lfs", "logger", "util" }) do
    package.loaded[name] = {}
end
dofile(install .. "/patches/26-vocab-notes.lua")
local completeCards = assert(package.loaded.vocab_notes.completeCardCondition)
local writer = SQ3.open(database)
writer:execsql([[
    CREATE TABLE title (id INTEGER PRIMARY KEY, name TEXT, filter INTEGER);
    CREATE TABLE vocabulary (
        id TEXT PRIMARY KEY, word TEXT, title_id INTEGER, create_time INTEGER, review_time INTEGER,
        due_time INTEGER, review_count INTEGER, streak_count INTEGER, note TEXT,
        source TEXT DEFAULT '["/book","hash",1,"quote","title","author"]',
        prev_context TEXT, next_context TEXT, highlight TEXT, definition_kind TEXT, definition_word TEXT
    );
    INSERT INTO title VALUES (1, 'Visible', 1), (2, 'Hidden', 0);
]])
writer:close()

local connection
local fail_open, fail_read
local queries = Queries.new(SQLite, function(path, mode)
    assert(path == database and mode == "ro")
    if fail_open then error("injected open failure") end
    connection = SQ3.open(path, mode)
    return connection
end, database, function(text)
    if fail_read then error("injected read failure") end
    return string.lower(text)
end, function() return 100 end, completeCards)

assert(#queries.getWords() == 0 and connection._closed)
local empty = queries.summary()
assert(empty.count == 0 and empty.due == 0 and empty.next_due == nil and connection._closed)

writer = SQ3.open(database)
writer:execsql([[
    INSERT INTO vocabulary (id, word, title_id, create_time, due_time, note) VALUES
        ('future', 'future', 1, 200, 101, 'later'),
        ('hidden', 'hidden', 2, 300, 1, 'filtered'),
        ('alpha', 'alpha', NULL, 100, 100, 'first'),
        ('earlier', 'earlier', 1, 99, 99, 'earlier'),
        ('blank', 'alpha', 1, 100, 20, '   '),
        ('bad', 'alpha', 1, 100, 25, 'broken');
    UPDATE vocabulary SET source = 'invalid' WHERE id = 'bad';
    INSERT INTO vocabulary (id, word, title_id, create_time, review_time, due_time, review_count,
        streak_count, note, prev_context, next_context, highlight, definition_kind, definition_word) VALUES
        ('b', 'Match 100%', 1, 100, 10, 100, 3, 2, 'other', 'before', 'after', 'passage', 'dictionary', 'Match'),
        ('a', 'Match 100%', 1, 100, 10, 100, 3, 2, 'note', 'before', 'after', 'passage', 'dictionary', 'Match');
]])
writer:close()

local words = assert(queries.getWords())
assert(#words == 5 and words[1].word == "future" and words[2].id == "a"
    and words[3].id == "b" and words[4].word == "alpha" and words[5].word == "earlier")
assert(words[2].book_title == "Visible" and words[4].book_title == "" and connection._closed)
assert(words[2].excerpt == "note" and words[3].excerpt == "other" and words[4].excerpt == "")
local matches = queries.getWords("MATCH 100%")
assert(#matches == 2 and matches[1].word == "Match 100%" and connection._closed)
assert(#queries.getWords("_") == 0 and connection._closed)
assert(table.concat(queries.getDueCardIds(100), ",") == "earlier,a,b,alpha" and connection._closed)

for _, id in ipairs({ "hidden", "future", "blank", "bad", "a' OR TRUE --" }) do
    assert(queries.getReviewCard(id, 100) == false and connection._closed)
end
local card = assert(queries.getReviewCard("a", 100))
assert(card.id == "a" and card.word == "Match 100%" and card.definition_kind == "dictionary"
    and card.definition_word == "Match" and card.due_time == 100 and card.review_time == 10 and card.create_time == 100
    and card.review_count == 3 and card.streak_count == 2 and card.book_title == "Visible"
    and card.note == "note" and card.source == '["/book","hash",1,"quote","title","author"]' and card.prev_context == "before"
    and card.next_context == "after" and card.highlight == "passage" and connection._closed)
local normalized = queries.getReviewCard("alpha", 100)
assert(normalized.review_count == 0 and normalized.streak_count == 0 and connection._closed)
local summary = queries.summary()
assert(summary.count == 6 and summary.due == 4 and summary.next_due == 101 and connection._closed)

fail_read = true
local result, problem = queries.getWords("match")
assert(result == nil and problem:find("injected read failure", 1, true) and connection._closed)
fail_open = true
result, problem = queries.getWords()
assert(result == nil and problem:find("injected open failure", 1, true))
print("Vocabulary reads and SQLite connection lifetime verified")

local write_connection
local writes = Writes.new(SQLite, function(path, mode)
    assert(path == database and mode == "rw")
    write_connection = SQ3.open(path, mode)
    return write_connection
end, database, function() return 500 end, completeCards)
local grade = {
    gotOrForgot = function(_, draft, is_got)
        assert(is_got)
        draft.review_count = draft.review_count + 1
        draft.streak_count = draft.streak_count + 1
        draft.review_time, draft.due_time = 120, 400
    end,
}
local function readCard(id)
    local conn = SQ3.open(database, "ro")
    local row = SQLite.runStatement(conn, [[
        SELECT review_count, streak_count, review_time, due_time, note
        FROM vocabulary WHERE id = ?
    ]], id)
    conn:close()
    return row
end

writer = SQ3.open(database)
SQLite.runStatement(writer, "UPDATE vocabulary SET note = ? WHERE id = ?", "changed by sync", card.id)
writer:close()
assert(writes.saveReview(grade, card, true) == false and write_connection._closed)
local changed = readCard(card.id)
assert(tonumber(changed[1]) == 3 and tonumber(changed[4]) == 100 and changed[5] == "changed by sync")

fail_open, fail_read = false, false
for _, field in ipairs({ "definition_word", "definition_kind", "source", "word", "prev_context",
        "next_context", "highlight", "book_title" }) do
    local stale = assert(queries.getReviewCard(card.id, 100))
    stale[field] = "outdated"
    assert(writes.saveReview(grade, stale, true) == false and write_connection._closed)
end
local current = assert(queries.getReviewCard(card.id, 100))
writer = SQ3.open(database)
writer:execsql([[
    CREATE TRIGGER reject_grade BEFORE UPDATE ON vocabulary
    BEGIN SELECT RAISE(ABORT, 'grade blocked'); END;
]])
result, problem = writes.saveReview(grade, current, true)
assert(result == nil and problem:find("grade blocked", 1, true) and write_connection._closed)
assert(tonumber(readCard(card.id)[1]) == 3 and current.review_count == 3)
writer:exec("DROP TRIGGER reject_grade")
writer:close()
assert(writes.saveReview(grade, current, true) == true and write_connection._closed)
local graded = readCard(card.id)
assert(tonumber(graded[1]) == 4 and tonumber(graded[2]) == 3
    and tonumber(graded[3]) == 120 and tonumber(graded[4]) == 400 and graded[5] == "changed by sync")
assert(tonumber(readCard("b")[1]) == 3 and readCard("b")[5] == "other")
assert(current.review_count == 3 and current.due_time == 100)
assert(writes.saveReview(grade, current, true) == false and write_connection._closed)

writer = SQ3.open(database)
writer:execsql([[
    CREATE TRIGGER protect_second BEFORE DELETE ON vocabulary WHEN old.id = 'earlier'
    BEGIN SELECT RAISE(ABORT, 'second delete blocked'); END;
]])
writer:close()
result, problem = writes.deleteCards({ card.id, "earlier" })
assert(result == nil and problem:find("second delete blocked", 1, true) and write_connection._closed)
assert(readCard(card.id)[5] == "changed by sync" and readCard("earlier"))

writer = SQ3.open(database)
writer:execsql("DROP TRIGGER protect_second")
writer:close()
assert(writes.deleteCards({ "earlier", "future", "b" }) == true and write_connection._closed)
assert(not readCard("earlier") and not readCard("future") and not readCard("b") and readCard("a"))
assert(writes.resetProgress() == true and write_connection._closed)
local reset = readCard(card.id)
assert(tonumber(reset[1]) == 0 and tonumber(reset[2]) == 0 and tonumber(reset[3]) == 120
    and tonumber(reset[4]) == 500 and reset[5] == "changed by sync")
assert(tonumber(readCard("hidden")[4]) == 500 and tonumber(readCard("alpha")[4]) == 500)

assert(tonumber(readCard("blank")[4]) == 20 and tonumber(readCard("bad")[4]) == 25)

-- A cleanup failure after commit must not turn a successful write into a retry.
local function faultyOpen(path, mode)
    local conn = SQ3.open(path, mode)
    return {
        exec = function(_, sql) return conn:exec(sql) end,
        prepare = function(_, sql) return conn:prepare(sql) end,
        close = function() conn:close() error("injected close failure") end,
    }
end
local faulty = Writes.new(SQLite, faultyOpen, database, os.time, completeCards)
local committed, err, cleanup = faulty.deleteCards({ "alpha" })
assert(committed and not err and cleanup:find("injected close failure", 1, true) and not readCard("alpha"))

local unopenable = Writes.new(SQLite, function() error("injected write open failure") end, database, os.time, completeCards)
result, problem = unopenable.resetProgress()
assert(result == nil and problem:find("injected write open failure", 1, true))
local bad_bind_closed
local fake_conn = { prepare = function()
    return {
        bind = function() error("injected bind error") end,
        step = function() error("a failed bind must never step") end,
        close = function() bad_bind_closed = true end,
    }
end }
local ok
ok, problem = pcall(SQLite.runStatement, fake_conn, "unused", "bad parameter")
assert(not ok and problem:find("injected bind error", 1, true) and bad_bind_closed)
print("Vocabulary guard, write rollback, reset and statement cleanup verified")
