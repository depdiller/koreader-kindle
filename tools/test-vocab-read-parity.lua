local install, database, mode, schema = arg[1], arg[2], arg[3], arg[4]
local by_id = schema == "id"
assert(by_id or schema == "word")
assert(install and database and mode)
package.path = install .. "/common/?.lua;" .. install .. "/?.lua;" .. package.path

local ffi = require("ffi")
ffi.cdef[[void free(void*);]]
package.preload["ffi/posix_h"] = function() return true end
function ffi.loadlib(name)
    if ffi.os == "OSX" then
        local ok, library = pcall(ffi.load, "lib" .. name .. ".dylib")
        if ok then return library end
        return ffi.load("/opt/homebrew/lib/lib" .. name .. ".dylib")
    end
    return ffi.load(name == "sqlite3" and "libsqlite3.so.0" or "libutf8proc.so")
end

local SQ3 = require("lua-ljsqlite3/init")
local Utf8Proc = require("ffi/utf8proc")
local completeCards
if by_id then
    local directory = assert(database:match("^(.*)/vocabulary_builder%.sqlite3$"))
    package.loaded.datastorage = {
        getSettingsDir = function() return directory end,
        getDataDir = function() return install end,
    }
    package.loaded.device = { canUseWAL = function() return false end }
    package.loaded.logger = { dbg = function() end }
    if mode == "migrate" then
        local db = dofile(install .. "/plugins/vocabbuilder.koplugin/db.lua")
        assert(db.path == database)
        return
    end
    package.loaded["apps/reader/readerui"] = { init = function() end }
    for _, name in ipairs({ "ui/event", "libs/libkoreader-lfs", "util" }) do
        package.loaded[name] = {}
    end
    -- The evidence host has no LPeg. Use the archive's pure Lua decoder
    -- for these JSON arrays, keeping the real source and SQL predicates.
    package.loaded.json = require("dkjson")
    dofile(install .. "/patches/26-vocab-notes.lua")
    completeCards = assert(package.loaded.vocab_notes.completeCardCondition)
end

local native_open = SQ3.open
local conn, fail_open, opened = nil, false, 0
local function open(path, access)
    assert(path == database and access == "ro", "read API requested writable access")
    assert(not conn or conn._closed, "previous connection was leaked")
    if fail_open then error("injected open failure") end
    conn = native_open(path, access)
    opened = opened + 1
    return conn
end
local cutoff = 100
local modules = install .. "/patches/kindlehf/vocabulary/"
local query_file = io.open(modules .. "queries.lua", "r")
local query
if query_file then
    query_file:close()
    local SQLite = dofile(modules .. "sqlite.lua")
    query = dofile(modules .. "queries.lua").new(SQLite, open, database, Utf8Proc.lowercase,
        function() return cutoff end, completeCards)
else
    local patch = assert(io.open(install .. "/patches/27-vocab-anki.lua", "r"))
    local source = patch:read("*a")
    patch:close()
    local first = assert(source:find("local function readVocabulary(action)", 1, true))
    local last = assert(source:find("\nlocal function writeVocabulary(", first, true))
    local functions = assert(loadstring(source:sub(first, last - 1) .. [[
        return { getWords = getWords, getDueWords = getDueWords, getDueCardIds = getDueCardIds,
            getReviewCard = getReviewCard, summary = summary }
    ]], "@27-vocab-anki.lua:read-queries"))
    query = setfenv(functions, setmetatable({
        completeCards = completeCards, SQ3 = { open = open }, db_location = database, Utf8Proc = Utf8Proc,
        os = { time = function() return cutoff end },
    }, { __index = _G }))()
end

local function emit(kind, ...)
    io.write(kind)
    for i = 1, select("#", ...) do
        local value = select(i, ...)
        io.write("\t", value == nil and "\\N" or tostring(value))
    end
    io.write("\n")
end

local function measure(action, ...)
    local result, problem = action(...)
    assert(conn and conn._closed, "last read connection was leaked")
    return result, problem
end

local function words(label, text)
    local result, problem = measure(query.getWords, text)
    assert(result, tostring(problem))
    emit("list", label, #result)
    for _, row in ipairs(result) do
        if by_id then
            emit("word", row.word, row.due_time, row.book_title, row.id, row.excerpt)
        else
            emit("word", row.word, row.due_time, row.book_title or "", row.word, "")
        end
    end
end

words("all")
words("normalized", "STRASSE")
words("russian", "МОСКВА")
words("literal", "%_")
local due, error_message = measure(by_id and assert(query.getDueCardIds) or query.getDueWords, cutoff)
assert(due, tostring(error_message))
emit("due", #due, table.concat(due, " "))
local summary, summary_error = measure(query.summary)
assert(summary, tostring(summary_error))
emit("summary", summary.count, summary.due, summary.next_due)

for i = 5, #arg do
    local term = arg[i]
    local record, issue = measure(query.getReviewCard, term, cutoff)
    if mode == "legacy" and not by_id then
        assert(record == nil and tostring(issue):find("no such column: note", 1, true), tostring(issue))
        emit("card", term, "missing-note-column")
    elseif record == false then
        emit("card", term, false)
    else
        assert(record, tostring(issue))
        assert(not by_id or record.id == term)
        emit("card", term, record.word, record.create_time, record.review_time, record.due_time, record.review_count,
            record.streak_count, record.note, record.source, record.prev_context, record.next_context,
            record.highlight, record.book_title, record.definition_kind, record.definition_word)
    end
end

fail_open = true
local absent, open_problem = measure(query.getWords)
assert(absent == nil and tostring(open_problem):find("injected open failure", 1, true))
fail_open = false
emit("failure", "open", "closed")
emit("opened", opened)
