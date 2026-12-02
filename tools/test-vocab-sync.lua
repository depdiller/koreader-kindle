-- Run with the assembled koreader directory and an empty fixture directory.
local install, scratch = arg[1], arg[2]
assert(install and scratch, "Usage: luajit tools/test-vocab-sync.lua KOREADER_DIR FIXTURE_DIR")
package.path = install .. "/common/?.lua;" .. package.path

local function noop() end
local function preload(name, value)
    package.preload[name] = function() return value end
end
preload("datastorage", { getSettingsDir = function() return scratch end })
preload("device", { canUseWAL = function() return false end })
preload("luadata", { open = function() return { has = function() return false end } end })
preload("logger", { dbg = noop, warn = noop })
preload("libs/libkoreader-lfs", {
    attributes = function(path)
        local file = io.open(path, "rb")
        if file then
            file:close()
            return true
        end
    end,
})
preload("ffi/posix_h", true)

local ffi = require("ffi")
ffi.cdef[[void free(void*);]]
function ffi.loadlib(name)
    assert(name == "sqlite3")
    return ffi.load(ffi.os == "OSX" and "libsqlite3.dylib" or "libsqlite3.so.0")
end
local SQ3 = require("lua-ljsqlite3/init")
local DB = dofile(install .. "/plugins/vocabbuilder.koplugin/db.lua")
local function withDatabase(path, body)
    local conn = SQ3.open(path)
    local result = body(conn)
    conn:close()
    return result
end
local schema = withDatabase(DB.path, function(conn)
    return conn:exec("SELECT sql FROM sqlite_master WHERE type='table' AND name IN ('title','vocabulary')").sql
end)

local function fixture(name, words, legacy, no_highlight)
    local path = scratch .. "/" .. name .. ".db"
    withDatabase(path, function(conn)
        for _, sql in ipairs(schema) do conn:exec(sql) end
        conn:exec("INSERT INTO title (name) VALUES ('Fixture')")
        if not legacy then conn:exec("ALTER TABLE vocabulary ADD COLUMN note TEXT") end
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
    end)
    return path
end

local function expect(path, expected)
    withDatabase(path, function(conn)
        local rows = conn:exec("SELECT word, note FROM vocabulary")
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

local downloaded = scratch .. "/not-downloaded.db"
assert(DB.onSync(DB.path, scratch .. "/no-cache.db", downloaded))
assert(not io.open(downloaded, "rb"), "First sync created a fake download")

local local_path = fixture("local", {
    local_edit = "new local", remote_edit = "base", keep = "local definition", fill = false,
    remote_deleted = "old", both_deleted = "old",
})
local income_path = fixture("remote", {
    local_edit = "base", remote_edit = "new remote", keep = false, fill = "added remotely",
    remote_only = "new word", local_deleted = "old",
})
local cached_path = fixture("cached", {
    local_edit = "base", remote_edit = "base", keep = "local definition", fill = false,
    remote_deleted = "old", local_deleted = "old", both_deleted = "old",
})
assert(DB.onSync(local_path, cached_path, income_path))
expect(local_path, {
    local_edit = "new local", remote_edit = "new remote", keep = "local definition",
    fill = "added remotely", remote_only = "new word",
})

local old_local = fixture("old-local", { legacy = true }, true)
local old_cache = fixture("old-cache", { legacy = true }, true)
local new_remote = fixture("new-remote", { legacy = "downloaded definition" })
assert(DB.onSync(old_local, old_cache, new_remote))
expect(old_local, { legacy = "downloaded definition" })
local old_remote = fixture("old-remote", { legacy = true }, true, true)
assert(DB.onSync(old_local, old_cache, old_remote))
expect(old_local, { legacy = "downloaded definition" })

local conflicts = fixture("conflict-local", { edit = "first definition", will_delete = "keep until sync" })
local conflict_source = fixture("conflict-remote", { edit = "second definition", will_restore = "old" })
local conflict_base = fixture("conflict-cache", {
    edit = "base", will_delete = "keep until sync", will_restore = "old",
})
local ok, word = DB.onSync(conflicts, scratch .. "/no-cache.db", conflict_source)
assert(not ok and word == "edit")
ok, word = DB.onSync(conflicts, conflict_base, conflict_source)
assert(not ok and word == "edit")
expect(conflicts, { edit = "first definition", will_delete = "keep until sync" })
expect(conflict_source, { edit = "second definition", will_restore = "old" })

local write_failure = fixture("sql-failure", { remote_deleted = "use rollback" })
local failure_remote = fixture("sql-failure-remote", { new_word = "never partially copy" })
local failure_base = fixture("sql-failure-cache", { remote_deleted = "use rollback" })
withDatabase(write_failure, function(conn)
    conn:execsql([[
        CREATE TRIGGER reject_note BEFORE INSERT ON vocabulary
        BEGIN SELECT RAISE(FAIL, 'test rejection'); END;
    ]])
end)
assert(not DB.onSync(write_failure, failure_base, failure_remote))
expect(write_failure, { remote_deleted = "use rollback" })

print("Vocabulary sync verified on local SQLite fixtures")
