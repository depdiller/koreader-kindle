-- Run with the assembled koreader directory and an empty fixture directory.
local install, scratch = arg[1], arg[2]
assert(install and scratch, "Usage: luajit tools/test-vocab-sync.lua KOREADER_DIR FIXTURE_DIR")
package.path = install .. "/common/?.lua;" .. package.path

local function noop() end
local ffi = require("ffi")
ffi.cdef[[
    void free(void*);
    int mkdir(const char*, unsigned int);
    int rmdir(const char*);
]]
local active_staging, stage_creations = 0, 0
local function preload(name, value)
    package.preload[name] = function() return value end
end
preload("datastorage", { getSettingsDir = function() return scratch end })
preload("device", { canUseWAL = function() return false end })
preload("luadata", {
    open = function()
        return {
            has = function() return true end,
            readSetting = function() return { { word = "lookup only", book_title = "Fixture", time = 10 } } end,
        }
    end,
})
local warnings = {}
local function logWarning(_, message)
    table.insert(warnings, tostring(message))
end
preload("logger", { dbg = noop, warn = logWarning, err = logWarning })
preload("libs/libkoreader-lfs", {
    mkdir = function(path)
        assert(ffi.C.mkdir(path, 0x1C0) == 0, "could not create fixture staging")
        active_staging = active_staging + 1
        stage_creations = stage_creations + 1
        return true
    end,
    rmdir = function(path)
        assert(ffi.C.rmdir(path) == 0, "fixture staging leaked files")
        active_staging = active_staging - 1
        return true
    end,
    attributes = function(path)
        local file = io.open(path, "rb")
        if file then
            file:close()
            return true
        end
    end,
})
preload("ffi/posix_h", true)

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

-- Run the assembled SyncService, replacing only the network and UI.
local function readFile(path)
    local file = assert(io.open(path, "rb"))
    local contents = assert(file:read("*a"))
    assert(file:close())
    return contents
end
local function writeFile(path, contents)
    local file = assert(io.open(path, "wb"))
    assert(file:write(contents))
    assert(file:close())
end
local function basename(path)
    return path:match("([^/]+)$")
end
local defer, rerun
local messages = {}
preload("ffi/util", {
    basename = basename,
    copyFile = function(source_path, target_path) writeFile(target_path, readFile(source_path)) end,
})
preload("gettext", function(s) return s end)
preload("luasettings", {})
preload("util", {})
preload("ui/font", { getFace = noop })
preload("ui/widget/menu", { extend = function(_, opts) return opts end })
preload("ui/widget/notification", { new = function(_, opts) return opts end })
preload("ui/widget/infomessage", { new = function(_, opts) return opts end })
preload("ui/uimanager", { show = function(_, msg) table.insert(messages, msg.text) end })
preload("ui/network/manager", {
    willRerunWhenConnected = function(_, callback)
        if defer then rerun = callback end
        return defer
    end,
    willRerunWhenOnline = function() end,
})
local api = { getJoinedPath = function(_, left, right) return left .. "/" .. right end }
preload("apps/cloudstorage/webdavapi", api)
local SyncService = dofile(install .. "/frontend/apps/cloudstorage/syncservice.lua")
local server = { type = "webdav", address = "https://fixture.invalid", url = "books", username = "reader", password = "secret" }

local function transport(local_file, attempts)
    local gets, puts = 0, 0
    local expected_url = "https://fixture.invalid/books/" .. basename(local_file)
    function api:downloadFile(url, user, pass, path)
        assert(url == expected_url and user == "reader" and pass == "secret")
        gets = gets + 1
        local attempt = assert(attempts[gets], "unexpected GET")
        writeFile(path, attempt.remote and readFile(attempt.remote) or "an HTTP error response")
        if attempt.after_download then attempt.after_download() end
        return attempt.download_status or 200, "version-" .. gets
    end
    function api:uploadFile(url, user, pass, path, etag)
        assert(url == expected_url and user == "reader" and pass == "secret")
        assert(etag == "version-" .. gets and basename(path) == basename(local_file))
        puts = puts + 1
        local attempt = attempts[gets]
        assert(attempt.upload_status, "unexpected PUT")
        if attempt.expected then expect(path, attempt.expected) end
        if attempt.on_upload then attempt.on_upload() end
        return attempt.upload_status
    end
    return function() return gets, puts end
end

local function withCache(name, local_words, base_words)
    local path = fixture(name, local_words)
    local base = fixture(name .. "-cache", base_words)
    assert(os.rename(base, path .. ".sync"))
    return path
end

local function run(local_file, merge)
    local synced
    SyncService.sync(server, local_file, merge or DB.onSync, false, function(path, sync_files, merge_db)
        synced = DB.withSyncFiles(path, sync_files, merge_db)
    end)
    assert(active_staging == 0, "scope did not remove temporary databases")
    return synced
end

local retry = withCache("http-retry", { word = "base" }, { word = "base" })
local retry_local_before = readFile(retry)
local retry_cache_before = readFile(retry .. ".sync")
local function unchangedBeforeUpload()
    assert(readFile(retry) == retry_local_before, "local database changed before server acceptance")
    assert(readFile(retry .. ".sync") == retry_cache_before, "sync cache changed before server acceptance")
end
local http_first = fixture("http-first", { word = "remote first", stale = "never accepted" })
local http_second = fixture("http-second", { word = "remote second" })
local counts = transport(retry, {
    { remote = http_first, expected = { word = "remote first", stale = "never accepted" },
        upload_status = 412, on_upload = unchangedBeforeUpload },
    { remote = http_second, expected = { word = "remote second" },
        upload_status = 201, after_download = unchangedBeforeUpload, on_upload = unchangedBeforeUpload },
})
assert(run(retry))
local gets, puts = counts()
assert(gets == 2 and puts == 2 and messages[#messages] == "Successfully synchronized.")
expect(retry, { word = "remote second" })
expect(retry .. ".sync", { word = "remote second" })

local live_conflict = withCache("http-conflict", { edit = "local edit" }, { edit = "base" })
local conflict_local_before = readFile(live_conflict)
local conflict_cache_before = readFile(live_conflict .. ".sync")
counts = transport(live_conflict, { { remote = conflict_source } })
local merge_result, conflict_word
assert(not run(live_conflict, function(...)
    merge_result, conflict_word = DB.onSync(...)
    return merge_result
end))
assert(merge_result == false and conflict_word == "edit")
gets, puts = counts()
assert(gets == 1 and puts == 0)
assert(readFile(live_conflict) == conflict_local_before)
assert(readFile(live_conflict .. ".sync") == conflict_cache_before)

local fail = withCache("http-fail", { word = "base" }, { word = "base" })
local fail_before = readFile(fail)
local fail_cache = readFile(fail .. ".sync")
for _, attempt in ipairs({
    { download_status = 500 },
    { download_status = 200 }, -- corrupt remote content
    { remote = http_second, upload_status = 500 },
    { remote = http_second, upload_status = 200, on_upload = function() error("transport aborted") end },
}) do
    counts = transport(fail, { attempt })
    assert(not run(fail))
    gets, puts = counts()
    assert(gets == 1 and puts == (attempt.upload_status and 1 or 0))
    assert(readFile(fail) == fail_before and readFile(fail .. ".sync") == fail_cache)
end

local changed = withCache("http-changed", { word = "base" }, { word = "base" })
local changed_cache_before = readFile(changed .. ".sync")
counts = transport(changed, { {
    remote = http_second,
    after_download = function()
        withDatabase(changed, function(conn)
            conn:exec("UPDATE vocabulary SET note = 'concurrently saved' WHERE word = 'word'")
        end)
    end,
} })
assert(not run(changed))
gets, puts = counts()
assert(gets == 1 and puts == 0, "a stale SQLite snapshot was uploaded")
assert(warnings[#warnings]:find("Vocabulary changed while syncing", 1, true))
expect(changed, { word = "concurrently saved" })
assert(readFile(changed .. ".sync") == changed_cache_before)

local wal_path = fixture("http-wal", { word = "base" })
withDatabase(wal_path, function(conn) conn:exec("PRAGMA journal_mode=WAL") end)
local writer = SQ3.open(wal_path, "rw")
writer:exec("PRAGMA wal_autocheckpoint=0; UPDATE vocabulary SET note = 'only in WAL' WHERE word = 'word'")
assert(#readFile(wal_path .. "-wal") > 0)
counts = transport(wal_path, { {
    download_status = 404, upload_status = 201, expected = { word = "only in WAL" },
    on_upload = function()
        local written, err = pcall(writer.exec, writer, "UPDATE vocabulary SET note = 'late edit'")
        assert(not written and err:find("locked", 1, true))
    end,
} })
defer = true
local before_defer = stage_creations
assert(not run(wal_path))
assert(rerun and counts() == 0 and stage_creations == before_defer and not io.open(wal_path .. ".sync", "rb"))
defer = false
rerun()
gets, puts = counts()
assert(gets == 1 and puts == 1 and active_staging == 0)
writer:close()
expect(wal_path, { word = "only in WAL" })
expect(wal_path .. ".sync", { word = "only in WAL" })

-- The existing unscoped caller (Statistics) still gets its ordinary files and
-- replaces its own cache after the shared upload.
local unscoped = scratch .. "/legacy-unscoped.db"
writeFile(unscoped, "unchanged input")
writeFile(unscoped .. ".sync", "base")
transport(unscoped, { { remote = http_second, upload_status = 204 } })
SyncService.sync(server, unscoped, function(local_file, cache_file, income_file)
    assert(local_file == unscoped and cache_file == unscoped .. ".sync" and income_file == unscoped .. ".temp")
    assert(readFile(local_file) == "unchanged input" and readFile(cache_file) == "base")
    writeFile(local_file, readFile(income_file))
    return true
end, false)
assert(readFile(unscoped) == readFile(http_second))
assert(readFile(unscoped .. ".sync") == readFile(http_second))
assert(not io.open(unscoped .. ".temp", "rb"))

local migrations = {}
preload("userpatch", {
    registerPatchPluginFunc = function(name, callback)
        assert(name == "vocabbuilder")
        table.insert(migrations, callback)
    end,
})
preload("ui/event", {})
package.loaded.util.partialMD5 = function(path)
    if path == "/book.epub" then return "fixture-md5" end
    if path == "/other.epub" then return "other-md5" end
end
dofile(install .. "/patches/26-vocab-notes.lua")
migrations[1]()
migrations[1]()
local notes = assert(package.loaded.vocab_notes)
G_reader_settings = { readSetting = function() return { with_context = false } end }
local reader = {
    document = { file = "/book.epub", isXPointerInDocument = function(_, pos) return pos == "/fixture" end },
    rolling = true, doc_props = { title = "Fixture", authors = "_AUTHOR" },
}
local selection = { text = "السياق", pos0 = "/fixture" }
local long_text = ("длинное определение\nالسياق\n"):rep(300)
local original = notes.capture("مفردة", long_text, reader, selection)
assert(notes.saveDefinition(original))
local read = assert(notes.getCard("مفردة"))
assert(read.note == long_text and notes.resolveSource(read, reader) == "/fixture")
assert(not notes.resolveSource(read, { document = { file = "/moved.epub" }, rolling = true }))
withDatabase(DB.path, function(conn)
    conn:exec("UPDATE vocabulary SET due_time=1000, review_count=9, streak_count=4 WHERE source IS NOT NULL")
end)
local blank_source = notes.capture("مفردة", "revised", nil, nil)
local ok, snapshot = notes.saveDefinition(blank_source)
assert(ok == false and snapshot.note == long_text and snapshot.source == read.source)
assert(notes.saveDefinition(blank_source, snapshot))
ok, read = notes.saveDefinition(original, snapshot)
assert(ok == false and read.note == "revised" and read.source == original.source)
withDatabase(DB.path, function(conn)
    local due, reviews, streak = conn:rowexec("SELECT due_time, review_count, streak_count FROM vocabulary WHERE source IS NOT NULL")
    assert(tonumber(due) == 1000 and tonumber(reviews) == 9 and tonumber(streak) == 4,
        "Editing a definition changed the review schedule")
    conn:execsql([[
        CREATE TRIGGER reject_definition BEFORE UPDATE ON vocabulary
        BEGIN SELECT RAISE(FAIL, 'test rejection'); END;
    ]])
end)
assert(notes.saveDefinition(original, read) == nil)
assert(notes.getCard("مفردة").note == "revised", "An unsuccessful definition replacement changed the card")

local function withSource(path, values)
    withDatabase(path, function(conn)
        conn:exec("ALTER TABLE vocabulary ADD COLUMN source TEXT")
        local stmt = conn:prepare("UPDATE vocabulary SET source = ? WHERE word = ?")
        for word, source in pairs(values) do
            stmt:bind(source, word):step()
            stmt:clearbind():reset()
        end
        stmt:close()
    end)
    return path
end
local all = { edited = "base note", no_remote_note = "local definition", fill = false }
local anchored_local = withSource(fixture("anchored-local", all),
    { edited = "base source", no_remote_note = "local source", fill = "word-only source" })
local anchored_base = withSource(fixture("anchored-base", all),
    { edited = "base source", no_remote_note = "local source", fill = "word-only source" })
local anchored_remote = withSource(fixture("anchored-remote",
    { edited = "remote note", no_remote_note = false, fill = "first definition" }),
    { edited = "remote source", no_remote_note = "unpaired source", fill = "defined source" })
assert(DB.onSync(anchored_local, anchored_base, anchored_remote))
expect(anchored_local, { edited = "remote note", no_remote_note = "local definition", fill = "first definition" })
withDatabase(anchored_local, function(conn)
    assert(conn:rowexec("SELECT source FROM vocabulary WHERE word='edited'") == "remote source")
    assert(conn:rowexec("SELECT source FROM vocabulary WHERE word='no_remote_note'") == "local source")
    assert(conn:rowexec("SELECT source FROM vocabulary WHERE word='fill'") == "defined source")
end)
local conflicting_remote = withSource(fixture("conflicting-source", {edited = "remote note"}), {edited = "diverged source"})
local sync_ok = DB.onSync(anchored_local, anchored_base, conflicting_remote)
assert(not sync_ok, "Simultaneous changes to a definition's source were silently merged")

local shared_word, shared_note = "shared", "unchanged definition"
local same_note = { [shared_word] = shared_note }
local other_reader = {
    document = { file = "/other.epub", isXPointerInDocument = function(_, pos) return pos == "/fixture" end },
    rolling = true, doc_props = { title = "Other book" },
}
local local_anchor = notes.capture(shared_word, shared_note, reader, selection)
local remote_anchor = notes.capture(shared_word, shared_note, other_reader, selection)
assert(local_anchor.source and remote_anchor.source and local_anchor.source ~= remote_anchor.source)
local legacy_source_base = fixture("legacy-source-base", same_note)
local legacy_source_local = withSource(fixture("legacy-source-local", same_note), { [shared_word] = local_anchor.source })
local legacy_source_remote = withSource(fixture("legacy-source-remote", same_note), { [shared_word] = remote_anchor.source })
local local_before = readFile(legacy_source_local)
local cache_before = readFile(legacy_source_base)
local remote_before = readFile(legacy_source_remote)
assert(not DB.onSync(legacy_source_local, legacy_source_base, legacy_source_remote),
    "Two different book sources silently synced against a legacy source-less cache")
assert(readFile(legacy_source_local) == local_before and readFile(legacy_source_base) == cache_before
    and readFile(legacy_source_remote) == remote_before, "Failed source merge changed an input")

print("Vocabulary saves and sync verified on local SQLite, WAL, and scripted WebDAV fixtures")
