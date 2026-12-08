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
local Queries = dofile(install .. "/patches/kindlehf/vocabulary/queries.lua")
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
local queries = Queries.new(function(path, mode)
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
