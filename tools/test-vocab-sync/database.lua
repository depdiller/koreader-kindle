local SQ3 = require("lua-ljsqlite3/init")

local context = ...
local DB = context.DB
local scratch = context.scratch

local function withDatabase(path, body)
    local conn = SQ3.open(path)
    local result = body(conn)
    conn:close()
    return result
end
assert(not DB:hasWord("lookup only"), "A fresh vocabulary imported dictionary history")
DB:insertOrUpdate{ word = "saved word", book_title = "Fixture", time = 20 }
DB:createDB()
local original_open = SQ3.open
local connection
SQ3.open = function(...)
    connection = original_open(...)
    return connection
end
assert(DB:hasWord("saved word") and connection._closed, "A saved word was lost or the lookup connection leaked")
assert(not DB:hasWord("missing word") and connection._closed, "A lookup for a missing word leaked a connection")
withDatabase(DB.path, function(conn) conn:exec("ALTER TABLE title RENAME TO invalid_title") end)
local lookup_ok = pcall(DB.hasWord, DB, "saved word")
assert(not lookup_ok and connection._closed, "A failing lookup leaked a connection")
SQ3.open = original_open
withDatabase(DB.path, function(conn) conn:exec("ALTER TABLE invalid_title RENAME TO title") end)

withDatabase(DB.path, function(conn)
    conn:execsql([[
        CREATE TRIGGER reject_lookup BEFORE INSERT ON vocabulary
        WHEN NEW.word = 'rejected' BEGIN SELECT RAISE(FAIL, 'test rejection'); END;
    ]])
end)
assert(not pcall(DB.insertOrUpdate, DB, { word = "rejected", book_title = "Rejected title", time = 30 }))
withDatabase(DB.path, function(conn)
    assert(tonumber(conn:rowexec("SELECT count(*) FROM title WHERE name = 'Rejected title'")) == 0,
        "An unsuccessful manual add left a book title behind")
    conn:exec("DROP TRIGGER reject_lookup")
end)

-- Simulate older devices and caches independently of the schema created by DB:init().
local legacy_schema = [[
    CREATE TABLE vocabulary (
        word TEXT NOT NULL PRIMARY KEY, title_id INTEGER, create_time INTEGER NOT NULL,
        review_time INTEGER, due_time INTEGER NOT NULL, review_count INTEGER NOT NULL DEFAULT 0,
        prev_context TEXT, next_context TEXT, streak_count INTEGER DEFAULT 0, highlight TEXT
    );
    CREATE TABLE title (id INTEGER PRIMARY KEY, name TEXT UNIQUE, filter INTEGER NOT NULL DEFAULT 1);
]]
local new_schema = withDatabase(DB.path, function(conn)
    return conn:exec("SELECT sql FROM sqlite_master WHERE type='table' AND name IN ('title','vocabulary')").sql
end)

local function fixture(name, words, legacy, no_highlight, use_id)
    local path = scratch .. "/" .. name .. ".db"
    withDatabase(path, function(conn)
        -- Commit only the seed data together. Each case still owns a fresh file.
        conn:exec("BEGIN")
        if use_id then
            for _, sql in ipairs(new_schema) do conn:exec(sql) end
        else
            conn:exec(legacy_schema)
        end
        conn:exec("INSERT INTO title (name) VALUES ('Fixture')")
        if not legacy and not use_id then conn:exec("ALTER TABLE vocabulary ADD COLUMN note TEXT") end
        if no_highlight then conn:exec("ALTER TABLE vocabulary DROP COLUMN highlight") end
        local stmt = conn:prepare(legacy
            and "INSERT INTO vocabulary (word, title_id, create_time, due_time) VALUES (?,1,5,50)"
            or "INSERT INTO vocabulary (word, title_id, create_time, due_time, note) VALUES (?,1,5,50,?)")
        for word, note in pairs(words) do
            if legacy then stmt:bind(word) else stmt:bind(word, note or nil) end
            stmt:step()
            stmt:clearbind():reset()
        end
        stmt:close()
        conn:exec("COMMIT")
    end)
    return path
end

local function expect(path, expected)
    withDatabase(path, function(conn)
        local rows = conn:exec("SELECT word, note FROM vocabulary") or { word = {} }
        local seen = 0
        for i, word in ipairs(rows.word) do
            assert(rows.note[i] == expected[word], word .. " has an unexpected definition")
            seen = seen + 1
        end
        local count = 0
        for _ in pairs(expected) do count = count + 1 end
        assert(seen == count, "Sync introduced or removed an unexpected word")
    end)
end

return withDatabase, fixture, expect
