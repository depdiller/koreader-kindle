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
local writer = SQ3.open(database)
writer:execsql([[
    CREATE TABLE title (id INTEGER PRIMARY KEY, name TEXT, filter INTEGER);
    CREATE TABLE vocabulary (
        word TEXT PRIMARY KEY, title_id INTEGER, create_time INTEGER, review_time INTEGER,
        due_time INTEGER, review_count INTEGER, streak_count INTEGER, note TEXT,
        source TEXT, prev_context TEXT, next_context TEXT, highlight TEXT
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
end, function() return 100 end)

assert(#queries.getWords() == 0 and connection._closed)
local empty = queries.summary()
assert(empty.count == 0 and empty.due == 0 and empty.next_due == nil and connection._closed)

writer = SQ3.open(database)
writer:execsql([[
    INSERT INTO vocabulary (word, title_id, create_time, due_time) VALUES
        ('future', 1, 200, 101),
        ('hidden', 2, 300, 1),
        ('alpha', NULL, 100, 100),
        ('earlier', 1, 99, 99);
    INSERT INTO vocabulary VALUES
        ('Match 100%', 1, 100, 10, 100, 3, 2, 'note', 'dictionary', 'before', 'after', 'passage');
]])
writer:close()

local words = queries.getWords()
assert(#words == 4 and words[1].word == "future" and words[2].word == "Match 100%"
    and words[3].word == "alpha" and words[4].word == "earlier")
assert(words[2].book_title == "Visible" and words[3].book_title == nil and connection._closed)
local matches = queries.getWords("MATCH 100%")
assert(#matches == 1 and matches[1].word == "Match 100%" and connection._closed)
assert(#queries.getWords("_") == 0 and connection._closed)
assert(table.concat(queries.getDueWords(100), ",") == "earlier,Match 100%,alpha" and connection._closed)

assert(queries.getReviewCard("hidden", 100) == false and connection._closed)
assert(queries.getReviewCard("future", 100) == false and connection._closed)
assert(queries.getReviewCard("Match 100%' OR TRUE --", 100) == false and connection._closed)
local card = queries.getReviewCard("Match 100%", 100)
assert(card.due_time == 100 and card.review_time == 10 and card.create_time == 100
    and card.review_count == 3 and card.streak_count == 2 and card.book_title == "Visible"
    and card.note == "note" and card.source == "dictionary" and card.prev_context == "before"
    and card.next_context == "after" and card.highlight == "passage" and connection._closed)
local normalized = queries.getReviewCard("alpha", 100)
assert(normalized.review_count == 0 and normalized.streak_count == 0 and connection._closed)
local summary = queries.summary()
assert(summary.count == 5 and summary.due == 3 and summary.next_due == 101 and connection._closed)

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
end, database, function() return 500 end)
local grade = {
    gotOrForgot = function(_, draft, is_got)
        assert(is_got)
        draft.review_count = draft.review_count + 1
        draft.streak_count = draft.streak_count + 1
        draft.review_time, draft.due_time = 120, 400
    end,
}
local function readWord(word)
    local conn = SQ3.open(database, "ro")
    local row = SQLite.runStatement(conn, [[
        SELECT review_count, streak_count, review_time, due_time, note
        FROM vocabulary WHERE word = ?
    ]], word)
    conn:close()
    return row
end

writer = SQ3.open(database)
SQLite.runStatement(writer, "UPDATE vocabulary SET note = ? WHERE word = ?", "changed by sync", card.word)
writer:close()
assert(writes.saveReview(grade, card, true) == false and write_connection._closed)
local changed = readWord(card.word)
assert(tonumber(changed[1]) == 3 and tonumber(changed[4]) == 100 and changed[5] == "changed by sync")

fail_open = false
local current = queries.getReviewCard(card.word, 100)
assert(writes.saveReview(grade, current, true) == true and write_connection._closed)
local graded = readWord(card.word)
assert(tonumber(graded[1]) == 4 and tonumber(graded[2]) == 3
    and tonumber(graded[3]) == 120 and tonumber(graded[4]) == 400 and graded[5] == "changed by sync")
assert(current.review_count == 3 and current.due_time == 100)
assert(writes.saveReview(grade, current, true) == false and write_connection._closed)

writer = SQ3.open(database)
writer:execsql([[
    CREATE TRIGGER protect_second BEFORE DELETE ON vocabulary WHEN old.word = 'earlier'
    BEGIN SELECT RAISE(ABORT, 'second delete blocked'); END;
]])
writer:close()
result, problem = writes.deleteWords({ card.word, "earlier" })
assert(result == nil and problem:find("second delete blocked", 1, true) and write_connection._closed)
assert(readWord(card.word)[5] == "changed by sync" and readWord("earlier"))

writer = SQ3.open(database)
writer:execsql("DROP TRIGGER protect_second")
writer:close()
assert(writes.deleteWords({ "earlier", "future" }) == true and write_connection._closed)
assert(not readWord("earlier") and not readWord("future"))
assert(writes.resetProgress() == true and write_connection._closed)
local reset = readWord(card.word)
assert(tonumber(reset[1]) == 0 and tonumber(reset[2]) == 0 and tonumber(reset[3]) == 120
    and tonumber(reset[4]) == 500 and reset[5] == "changed by sync")
assert(tonumber(readWord("hidden")[4]) == 500 and tonumber(readWord("alpha")[4]) == 500)

local unopenable = Writes.new(SQLite, function() error("injected write open failure") end, database, os.time)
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
