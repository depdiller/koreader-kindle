-- Run with the assembled koreader directory and an empty fixture directory.
local install, scratch = arg[1], arg[2]
local reset_only = arg[3] == "--reset-only"
local statistics_only = arg[3] == "--statistics-only"
assert(install and scratch, "Usage: luajit tools/test-vocab-sync.lua KOREADER_DIR FIXTURE_DIR")
package.path = install .. "/?.lua;" .. install .. "/common/?.lua;" .. package.path

local function noop() end
local ffi = require("ffi")
ffi.cdef[[
    void free(void*);
    int mkdir(const char*, unsigned int);
    int rmdir(const char*);
    void* opendir(const char*);
    int closedir(void*);
    long readlink(const char*, char*, unsigned long);
    int fork(void);
    int pipe(int*);
    long read(int, void*, unsigned long);
    long write(int, const void*, unsigned long);
    int close(int);
    int pause(void);
    int kill(int, int);
    int waitpid(int, int*, int);
    void _exit(int);
]]
local active_staging, stage_creations = 0, 0
local staging_paths = {}
local function preload(name, value)
    package.preload[name] = function() return value end
end
preload("datastorage", { getDataDir = function() return install end, getSettingsDir = function() return scratch end })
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
local source_inode = 1
preload("libs/libkoreader-lfs", {
    mkdir = function(path)
        assert(ffi.C.mkdir(path, 0x1C0) == 0, "could not create fixture staging")
        staging_paths[path] = true
        active_staging = active_staging + 1
        stage_creations = stage_creations + 1
        return true
    end,
    rmdir = function(path)
        assert(ffi.C.rmdir(path) == 0, "fixture staging leaked files")
        if staging_paths[path] then
            staging_paths[path] = nil
            active_staging = active_staging - 1
        end
        return true
    end,
    dir = function(path)
        local escaped_path = "'" .. path:gsub("'", "'\\''") .. "'"
        local handle = assert(io.popen("ls -1a " .. escaped_path))
        local files = {}
        for file in handle:lines() do files[#files + 1] = file end
        assert(handle:close())
        return function() return table.remove(files) end
    end,
    symlinkattributes = function(path, name)
        assert(name == "mode")
        if ffi.C.readlink(path, ffi.new("char[1]"), 1) >= 0 then return "link" end
        local directory = ffi.C.opendir(path)
        if directory ~= nil then
            assert(ffi.C.closedir(directory) == 0)
            return "directory"
        end
        local file = io.open(path, "rb")
        if file then
            file:close()
            return "file"
        end
    end,
    attributes = function(path, field)
        if path == "/book.epub" or path == "/other.epub" then
            local attributes = { mode = "file", dev = 1, ino = source_inode, size = 100, modification = 1, change = 1 }
            return field and attributes[field] or attributes
        end
        local file, err = io.open(path, "rb")
        if field == "size" then assert(file, err) end
        if file then
            local value = field == "size" and assert(file:seek("end")) or true
            assert(file:close())
            return value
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
assert(DB.onSync(write_failure, nil, scratch .. "/no-download.db"))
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

local function transport(local_file, attempts, target)
    local gets, puts = 0, 0
    target = target or server
    local expected_url = target.address .. "/" .. target.url .. "/" .. basename(local_file)
    function api:downloadFile(url, user, pass, path)
        assert(url == expected_url and user == target.username and pass == target.password)
        gets = gets + 1
        local attempt = assert(attempts[gets], "unexpected GET")
        writeFile(path, attempt.remote and readFile(attempt.remote) or "an HTTP error response")
        if attempt.after_download then attempt.after_download() end
        return attempt.download_status or 200, '"version-' .. gets .. '"'
    end
    function api:uploadFile(url, user, pass, path, etag, create_only)
        assert(url == expected_url and user == target.username and pass == target.password)
        assert(basename(path) == basename(local_file))
        if attempts[gets].download_status == 404 then
            assert(etag == nil and create_only)
        else
            assert(etag == '"version-' .. gets .. '"' and not create_only)
        end
        puts = puts + 1
        local attempt = attempts[gets]
        assert(attempt.upload_status, "unexpected PUT")
        if attempt.expected then expect(path, attempt.expected) end
        if attempt.on_upload then attempt.on_upload(path) end
        return attempt.upload_status
    end
    return function() return gets, puts end
end

local function run(local_file, merge, target, remote_name)
    local synced
    local staging_before = active_staging
    SyncService.sync(target or server, local_file, merge or DB.onSync, false, function(path, sync_files, merge_db, confirmed_target, legacy_target)
        synced = DB.withSyncFiles(path, sync_files, merge_db, confirmed_target, legacy_target)
    end, remote_name)
    assert(active_staging == staging_before, "scope did not remove temporary databases")
    return synced
end

-- Use the shipped Statistics entry point and schema with the shared SyncService.
-- A stale validator must trigger a new download and keep new pages from both devices.
local function testStatisticsSync()
    local stats_path = scratch .. "/statistics.sqlite3"
    local statistics = readFile(install .. "/plugins/statistics.koplugin/main.lua")
    local schema = assert(statistics:match("(local STATISTICS_DB_PAGE_STAT_DATA_SCHEMA.-)\nfunction ReaderStatistics:upgradeDB"))
    local sync = assert(statistics:match("(function ReaderStatistics:canSync%(%).-)%s+return ReaderStatistics%s*$"))
    local loadStatistics = assert(loadstring([[
        local SQ3, Device, SyncService, UIManager, InfoMessage, _, db_location, logger = ...
        local ReaderStatistics = {}
        local DB_SCHEMA_VERSION = 0
    ]] .. schema .. "\n" .. sync .. "\nreturn ReaderStatistics", "@assembled-statistics-sync"))
    local calls = 0
    local stats = loadStatistics(SQ3, require("device"), {
        sync = function(...)
            assert(select("#", ...) == 3, "Statistics changed its SyncService call")
            local target, path, merge = ...
            assert(target == server and path == stats_path and type(merge) == "function")
            calls = calls + 1
            return SyncService.sync(...)
        end,
    }, { show = noop, nextTick = function(_, callback) callback() end },
        require("ui/widget/infomessage"), require("gettext"), stats_path, require("logger"))

    local function statsFixture(path, new_page, duration)
        withDatabase(path, function(conn)
            stats:createDB(conn)
            conn:exec([[
                INSERT INTO book (id, title, authors, md5, pages, last_open)
                    VALUES (1, 'Fixture Book', 'Reader', 'fixture-md5', 100, 1);
                INSERT INTO page_stat_data VALUES (1, 1, 100, 5, 100);
            ]])
            if new_page then
                local stmt = conn:prepare("INSERT INTO page_stat_data VALUES (1, ?, 200, ?, 100)")
                stmt:bind(new_page, duration)
                stmt:step()
                stmt:close()
            end
        end)
        return path
    end

    local function expectStats(path, pages, duration)
        withDatabase(path, function(conn)
            local read, time = conn:rowexec("SELECT total_read_pages, total_read_time FROM book")
            assert(tonumber(read) == pages and tonumber(time) == duration, "Unexpected synced Statistics totals")
        end)
    end

    statsFixture(stats_path, 2, 10)
    statsFixture(stats_path .. ".sync")
    local first = statsFixture(scratch .. "/stats-first-download.sqlite3", 3, 20)
    local second = statsFixture(scratch .. "/stats-second-download.sqlite3", 3, 25)
    local original_base = readFile(stats_path .. ".sync")
    local statistics_requests = transport(stats_path, {
        { remote = first, upload_status = 412, on_upload = function(path)
            assert(path == stats_path and readFile(path .. ".sync") == original_base)
            expectStats(path, 3, 35)
        end },
        { remote = second, upload_status = 204, on_upload = function(path)
            assert(path == stats_path and readFile(path .. ".sync") == original_base)
            expectStats(path, 3, 40)
        end },
    })
    local reader = setmetatable({ settings = { sync_server = server, is_enabled = true } }, { __index = stats })
    reader:onSyncBookStats()
    local stats_gets, stats_puts = statistics_requests()
    assert(stats_gets == 2 and stats_puts == 2 and messages[#messages] == "Successfully synchronized.")
    expectStats(stats_path, 3, 40)
    expectStats(stats_path .. ".sync", 3, 40)
    if statistics_only then
        local accepted = scratch .. "/stats-accepted.sqlite3"
        writeFile(accepted, readFile(stats_path .. ".sync"))
        local repeated = transport(stats_path, {
            { remote = accepted, upload_status = 204, on_upload = function(path)
                assert(path == stats_path)
                expectStats(path, 3, 40)
                writeFile(accepted, readFile(path))
            end },
        })
        reader:onSyncBookStats()
        local replay_gets, replay_puts = repeated()
        assert(replay_gets == 1 and replay_puts == 1 and calls == 2)
        assert(messages[#messages] == "Successfully synchronized.")
        expectStats(stats_path, 3, 40)
        expectStats(stats_path .. ".sync", 3, 40)
        print("statistics\tinitial-success-after-412\t2\t2\t3")
        print("statistics\tidempotent-repeat\t1\t1\t3")
    end
    local lfs = require("libs/libkoreader-lfs")
    assert(not lfs.symlinkattributes(stats_path .. ".temp", "mode"))
    assert(not lfs.symlinkattributes(stats_path .. ".sync-stage", "mode"))
end

if statistics_only then
    testStatisticsSync()
    return
end

local function hasTargetMarker(path)
    return withDatabase(path, function(conn)
        return conn:rowexec("SELECT name FROM sqlite_master WHERE name = 'kindlehf_sync_target'") ~= nil
    end)
end

local function seedCache(path, base, target)
    local current, ancestor = readFile(path), readFile(base)
    writeFile(path, ancestor)
    transport(path, { { download_status = 404, upload_status = 201 } }, target)
    assert(run(path, nil, target), warnings[#warnings] or "Could not establish a common ancestor fixture")
    local cache = path .. ".sync"
    -- The archived client stores an unbound ancestor without a target table.
    if not hasTargetMarker(cache) then
        writeFile(path, current)
        return
    end
    local marker = withDatabase(cache, function(conn)
        return conn:rowexec("SELECT target FROM kindlehf_sync_target")
    end)
    -- Use the requested ancestor bytes while retaining the confirmed target identity.
    writeFile(cache, ancestor)
    withDatabase(cache, function(conn)
        conn:exec("CREATE TABLE kindlehf_sync_target (target TEXT PRIMARY KEY NOT NULL)")
        local stmt = conn:prepare("INSERT INTO kindlehf_sync_target VALUES (?)")
        stmt:bind(marker):step()
        stmt:close()
    end)
    writeFile(path, current)
end

local function withCache(name, local_words, base_words)
    local path = fixture(name, local_words)
    seedCache(path, fixture(name .. "-cache", base_words))
    return path
end

if arg[3] == "--mixed-versions" or arg[3] == "--transport-faults" then
    local helper_dir = assert(arg[0]:match("^(.*[/])"))
    local mixed = arg[3] == "--mixed-versions"
    local helper = mixed and "test-vocab-mixed.lua" or "test-vocab-transports.lua"
    assert(loadfile(helper_dir .. helper))({
        mode = arg[4], shared = arg[5], scratch = scratch, install = install,
        ffi = ffi, sqlite = SQ3, fixture = fixture, withDatabase = withDatabase,
        readFile = readFile, writeFile = writeFile, expect = expect, run = run,
        transport = transport, seedCache = seedCache, hasTargetMarker = hasTargetMarker,
        server = server, warnings = warnings, preload = preload, noop = noop,
    })
    return
end

local function reviewSchedule(path)
    return withDatabase(path, function(conn)
        local due, reviews, streak, review_time = conn:rowexec([[
            SELECT due_time, review_count, streak_count, review_time FROM vocabulary WHERE word = 'word'
        ]])
        return table.concat({ tonumber(due), tonumber(reviews), tonumber(streak), tonumber(review_time) }, "\t")
    end)
end

local function expectSchedule(path, expected, message)
    assert(reviewSchedule(path) == table.concat(expected, "\t"),
        message or "Sync did not preserve the complete review schedule")
end

local function setSchedule(path, due, reviews, streak, review_time)
    withDatabase(path, function(conn)
        local stmt = conn:prepare([[
            UPDATE vocabulary SET due_time = ?, review_count = ?, streak_count = ?, review_time = ? WHERE word = 'word'
        ]])
        stmt:bind(due, reviews, streak, review_time):step()
        stmt:close()
    end)
end

local before_reset = { 3000, 4, 3, 500 }
local after_reset = { 1000, 0, 0, 500 }
local all_resets_preserved = true
for _, first in ipairs({ "reset device", "unchanged device" }) do
    local suffix = first:gsub(" ", "-")
    local remote = fixture("reset-remote-" .. suffix, { word = "base" })
    setSchedule(remote, unpack(before_reset))

    local function newDevice(name)
        local directory = scratch .. "/reset-" .. name .. "-" .. suffix
        assert(ffi.C.mkdir(directory, 0x1C0) == 0)
        local path = directory .. "/vocabulary_builder.sqlite3"
        writeFile(path, readFile(remote))
        seedCache(path, remote)
        return path
    end

    local device_a, device_b = newDevice("a"), newDevice("b")
    setSchedule(device_a, unpack(after_reset))

    local attempt = 0
    local reset_preserved = true
    local function syncSchedule(path, expected)
        attempt = attempt + 1
        local uploaded = scratch .. "/reset-upload-" .. suffix .. "-" .. attempt .. ".db"
        local snapshot = transport(path, { {
            remote = remote, upload_status = 204, expected = { word = "base" },
            on_upload = function(staged)
                if reset_only then
                    writeFile(uploaded, readFile(staged))
                else
                    expectSchedule(staged, expected, "SYNC_RESET_RESTORED_REMOTE_SCHEDULE")
                end
                writeFile(remote, readFile(staged))
            end,
        } })
        assert(run(path), warnings[#warnings] or "Review schedule sync failed")
        local downloads, uploads = snapshot()
        assert(downloads == 1 and uploads == 1)
        local schedule = reviewSchedule(path)
        assert(reviewSchedule(path .. ".sync") == schedule and reviewSchedule(remote) == schedule,
            "The committed review schedule differs from the accepted upload")
        assert(not hasTargetMarker(remote) and not hasTargetMarker(path))
        if reset_only then
            print(table.concat({ "reset_sync", suffix, attempt, path == device_a and "a" or "b",
                schedule, downloads, uploads }, "\t"))
            reset_preserved = reset_preserved and schedule == table.concat(expected, "\t")
        else
            expectSchedule(path, expected)
            assert(hasTargetMarker(path .. ".sync"))
        end
    end

    if first == "unchanged device" then syncSchedule(device_b, before_reset) end
    syncSchedule(device_a, after_reset)
    syncSchedule(device_b, after_reset)
    syncSchedule(device_a, after_reset)
    if reset_only then
        print(table.concat({ "reset_complete", suffix, tostring(reset_preserved) }, "\t"))
        all_resets_preserved = all_resets_preserved and reset_preserved
    else
        expectSchedule(device_b, after_reset)
    end
end
if reset_only then
    if not all_resets_preserved then
        io.stderr:write("SYNC_RESET_RESTORED_REMOTE_SCHEDULE\n")
        os.exit(1)
    end
    return
end

-- A foreign or pre-upgrade cache must never justify a delete on a different target.
do
    local target = { type = "webdav", address = server.address, url = server.url, username = "other", password = server.password }
    for _, legacy in ipairs({ true, false }) do
        local name = legacy and "legacy-unbound" or "different-account"
        local profile = fixture(name, {})
        local shared = fixture(name .. "-shared", { word = "unrelated" })
        if legacy then
            writeFile(profile .. ".sync", readFile(shared))
        else
            seedCache(profile, shared, server)
        end
        local previous_cache = readFile(profile .. ".sync")
        local sync_to_target = transport(profile, { { remote = shared, upload_status = 200, expected = { word = "unrelated" },
            on_upload = function(staged)
                assert(readFile(profile .. ".sync") == previous_cache)
                assert(not hasTargetMarker(staged))
                writeFile(shared, readFile(staged))
            end,
        } }, target)
        assert(run(profile, nil, target))
        local target_gets, target_puts = sync_to_target()
        assert(target_gets == 1 and target_puts == 1)
        expect(profile, { word = "unrelated" })
        expect(profile .. ".sync", { word = "unrelated" })
        assert(hasTargetMarker(profile .. ".sync") and not hasTargetMarker(profile) and not hasTargetMarker(shared))

        -- This is a genuine deletion from the new confirmed ancestor.
        withDatabase(profile, function(conn) conn:exec("DELETE FROM vocabulary") end)
        transport(profile, { { remote = shared, upload_status = 200, expected = {} } }, target)
        assert(run(profile, nil, target))
        expect(profile, {})
        expect(profile .. ".sync", {})
    end
end

local concurrent = withCache("schedule-diverged", { word = "base" }, { word = "base" })
local concurrent_remote = fixture("schedule-diverged-remote", { word = "base" })
setSchedule(concurrent .. ".sync", unpack(before_reset))
setSchedule(concurrent, unpack(after_reset))
setSchedule(concurrent_remote, 4000, 5, 4, 700)
local concurrent_before, concurrent_cache, remote_before = readFile(concurrent), readFile(concurrent .. ".sync"), readFile(concurrent_remote)
local concurrent_requests = transport(concurrent, { { remote = concurrent_remote } })
local sync_conflict
assert(not run(concurrent, function(...)
    local merged, word, kind = DB.onSync(...)
    sync_conflict = not merged and word == "word" and kind == "schedule"
    return merged
end))
local concurrent_gets, concurrent_puts = concurrent_requests()
assert(sync_conflict and concurrent_gets == 1 and concurrent_puts == 0)
assert(readFile(concurrent) == concurrent_before and readFile(concurrent .. ".sync") == concurrent_cache
    and readFile(concurrent_remote) == remote_before, "Schedule conflict changed a shared copy")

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

-- Three-way delete versus edit, both directions, including a sibling with
-- the same spelling. Drive the real staged transport and permit no upload.
local function deleteVersusEdit(field, change, deleted_here)
    local prefix = "remove-" .. field .. (deleted_here and "-here" or "-there")
    local base = fixture(prefix .. "-base", {}, false, false, true)
    withDatabase(base, function(conn)
        conn:exec([[INSERT INTO vocabulary (id, word, title_id, create_time, due_time, note, source)
            VALUES ('river','bank',1,5,50,'shore','A'), ('money','bank',1,6,60,'finance','B')]])
    end)
    -- Fork this case's closed ancestor into independent local and remote files.
    local here, there = scratch .. "/" .. prefix .. "-local.db", scratch .. "/" .. prefix .. "-remote.db"
    local seed = readFile(base)
    writeFile(here, seed)
    writeFile(there, seed)
    seedCache(here, base)
    withDatabase(deleted_here and here or there, function(conn)
        conn:exec("DELETE FROM vocabulary WHERE id='river'")
    end)
    withDatabase(deleted_here and there or here, function(conn)
        conn:exec("UPDATE vocabulary SET " .. change .. " WHERE id='river'")
    end)
    local cache = here .. ".sync"
    local a, b, c = readFile(here), readFile(there), readFile(cache)
    local requests = transport(here, { { remote = there, upload_status = 200 } })
    local main = readFile(install .. "/plugins/vocabbuilder.koplugin/main.lua")
    local merge = assert(main:match("(local function mergeVocabulary%(.-)\nlocal function syncVocabulary"))
    local callback = assert(loadstring([[
        local DB, UIManager, InfoMessage, _, T = ...
    ]] .. merge .. "\nreturn mergeVocabulary", "@assembled-vocabulary-merge"))(
        DB, {nextTick = function(_, fn) fn() end, show = require("ui/uimanager").show},
        require("ui/widget/infomessage"), require("gettext"),
        function(msg, word) return (msg:gsub("%%1", word)) end)
    local before = #messages
    local synced = run(here, callback)
    local reads, writes = requests()
    assert(not synced and reads == 1 and writes == 0, prefix .. " did not stop the merge before upload")
    assert(#messages == before + 1 and messages[#messages]:find('"bank" was edited on one device and deleted', 1, true),
        prefix .. " missing or duplicate notification: " .. tostring(messages[#messages]))
    assert(readFile(here) == a and readFile(there) == b and readFile(cache) == c,
        prefix .. " modified the surviving card, its sibling or the confirmed ancestor")
    -- Resolve by restoring the shared version on the edited device. Deletion
    -- must now propagate for just the one ID, without a permanent conflict.
    withDatabase(deleted_here and there or here, function(conn)
        conn:exec("UPDATE vocabulary SET note='shore', source='A', due_time=50, definition_kind=NULL, "
            .. "highlight=NULL WHERE id='river'")
    end)
    transport(here, { { remote = there, upload_status = 200, expected = {bank="finance"} } })
    assert(run(here))
    expect(here, {bank="finance"})
    expect(cache, {bank="finance"})
end
for _, direction in ipairs({true, false}) do
    deleteVersusEdit("note", "note='river edge'", direction)
    deleteVersusEdit("source", "source='new book'", direction)
    deleteVersusEdit("review", "due_time=51", direction)
    deleteVersusEdit("metadata", "definition_kind='translation'", direction)
    deleteVersusEdit("context", "highlight='river bank'", direction)
end

local fail = withCache("http-fail", { word = "base" }, { word = "base" })
local fail_before = readFile(fail)
local fail_cache = readFile(fail .. ".sync")
for _, attempt in ipairs({
    { download_status = 500 },
    { download_status = 200 }, -- corrupt remote content
    { remote = http_second, upload_status = 500 },
    { remote = http_second, upload_status = 202 },
    { remote = http_second, upload_status = 200, on_upload = function() error("transport aborted") end },
}) do
    counts = transport(fail, { attempt, { download_status = 500 } })
    assert(not run(fail))
    gets, puts = counts()
    assert(gets == (attempt.upload_status and 2 or 1) and puts == (attempt.upload_status and 1 or 0))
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

-- A lost PUT response can be confirmed only by downloading the same bytes.
local accepted = withCache("http-accepted-without-reply", { word = "local" }, { word = "base" })
local accepted_remote = fixture("http-accepted-shared", { word = "base" })
local accepted_cache = readFile(accepted .. ".sync")
local accepted_requests = transport(accepted, {
    { remote = accepted_remote, upload_status = 503, expected = { word = "local" }, on_upload = function(staged)
        writeFile(accepted_remote, readFile(staged))
        assert(readFile(accepted .. ".sync") == accepted_cache)
        error("response lost after server accepted the staged database")
    end },
    { remote = accepted_remote },
})
assert(run(accepted))
local accepted_gets, accepted_puts = accepted_requests()
assert(accepted_gets == 2 and accepted_puts == 1)
expect(accepted, { word = "local" })
expect(accepted .. ".sync", { word = "local" })
assert(hasTargetMarker(accepted .. ".sync") and not hasTargetMarker(accepted_remote))

-- If another writer recreates a deleted word before the confirmation GET,
-- keep the previous common base. The next merge must preserve the newer word.
local after_crash = withCache("http-after-crash", {}, { word = "old definition" })
local remote_recreated = fixture("remote-recreated", { word = "old definition" })
local old_cache = readFile(after_crash .. ".sync")
local crash_requests = transport(after_crash, {
    { remote = remote_recreated, upload_status = 503, expected = {}, on_upload = function(staged)
        writeFile(remote_recreated, readFile(staged))
        withDatabase(remote_recreated, function(conn)
            conn:exec("INSERT INTO vocabulary (word, title_id, create_time, due_time, note) VALUES ('word',1,10,50,'new definition')")
        end)
    end },
    { remote = remote_recreated },
})
assert(not run(after_crash))
local crash_gets, crash_puts = crash_requests()
assert(crash_gets == 2 and crash_puts == 1)
expect(after_crash, {})
expect(remote_recreated, { word = "new definition" })
assert(readFile(after_crash .. ".sync") == old_cache)
transport(after_crash, { {
    remote = remote_recreated, upload_status = 200, expected = { word = "new definition" },
} })
assert(run(after_crash))
expect(after_crash, { word = "new definition" })
expect(after_crash .. ".sync", { word = "new definition" })

local local_recreated = fixture("local-recreated", { word = "new local definition" })
local remote_deleted = fixture("remote-deleted-old-word", {})
local cached_deleted = fixture("cached-old-word", { word = "old definition" })
withDatabase(local_recreated, function(conn) conn:exec("UPDATE vocabulary SET create_time = 10") end)
assert(DB.onSync(local_recreated, cached_deleted, remote_deleted))
expect(local_recreated, { word = "new local definition" })

-- A separate process dies during staging. While it lives, its files stay intact.
local abandoned = fixture("abandoned-staging", { word = "my word" })
local stage_directory = abandoned .. ".sync-stage"
local ready = ffi.new("int[2]")
assert(ffi.C.pipe(ready) == 0)
local child = ffi.C.fork()
assert(child >= 0)
if child == 0 then
    ffi.C.close(ready[0])
    DB.withSyncFiles(abandoned, function(upload, _, income)
        writeFile(upload, "partial staging")
        writeFile(income .. "-wal", "SQLite sidecar from interrupted sync")
        writeFile(upload .. "-mj1234ABCD", "SQLite super-journal from interrupted sync")
        assert(ffi.C.write(ready[1], "s", 1) == 1)
        while true do ffi.C.pause() end
    end, DB.onSync, "test-target")
    ffi.C._exit(1)
end
ffi.C.close(ready[1])
local staged = ffi.C.read(ready[0], ffi.new("char[1]"), 1)
ffi.C.close(ready[0])
local entered = false
local competing = pcall(DB.withSyncFiles, abandoned, function() entered = true end, DB.onSync, "test-target")
assert(ffi.C.kill(child, 9) == 0 or staged == 0)
assert(ffi.C.waitpid(child, nil, 0) == child)
assert(staged == 1 and not competing and not entered)
assert(readFile(stage_directory .. "/" .. basename(abandoned)) == "partial staging")
assert(readFile(stage_directory .. "/download-wal") == "SQLite sidecar from interrupted sync")
assert(readFile(stage_directory .. "/" .. basename(abandoned) .. "-mj1234ABCD") == "SQLite super-journal from interrupted sync")
transport(abandoned, { { download_status = 404, upload_status = 201, expected = { word = "my word" } } })
assert(run(abandoned))
local lfs = package.loaded["libs/libkoreader-lfs"]
assert(not lfs.symlinkattributes(stage_directory, "mode"))
expect(abandoned .. ".sync", { word = "my word" })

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


testStatisticsSync()

local exhausted = withCache("http-exhausted", { word = "base" }, { word = "base" })

-- Exercise both assembled transports, with the HTTP server interleaving two first syncs.
local JSON = require("json")
local http = {}
preload("socket.http", http)
preload("socket", { skip = function(n, ...) return select(n + 1, ...) end })
preload("socketutil", {
    set_timeout = noop,
    reset_timeout = noop,
    chainSinkWithProgressCallback = function(sink) return sink end,
})
preload("document/documentregistry", {})
-- A newer client may depend on fields unknown to this release.
do
    local function future(path)
        withDatabase(path, function(conn)
            conn:exec("ALTER TABLE vocabulary ADD COLUMN extra TEXT DEFAULT 'keep'; PRAGMA user_version=20261215")
        end)
    end
    local function unchanged(path)
        withDatabase(path, function(conn)
            assert(tonumber(conn:rowexec("PRAGMA user_version")) == 20261215, "Future schema downgraded")
            assert(conn:rowexec("SELECT extra FROM vocabulary LIMIT 1") == "keep")
        end)
    end
    for _, fault in ipairs({ "future", "stat" }) do
        local here = fixture("protected-" .. fault, { here = "local" })
        local remote = fixture("download-" .. fault, { there = "remote" })
        if fault == "future" then future(remote) end
        local lfs = require("libs/libkoreader-lfs")
        local attributes = lfs.attributes
        local counts = transport(here, { { remote = remote, upload_status = 204, after_download = function()
            if fault == "stat" then lfs.attributes = function() return nil, "I/O error", 5 end end
        end } })
        local synced = run(here)
        lfs.attributes = attributes
        local gets, puts = counts()
        assert(not synced and gets == 1 and puts == 0, "Unsafe publish after " .. fault)
        expect(here, { here = "local" })
        expect(remote, { there = "remote" })
    end
    for _, side in ipairs({ "local", "remote", "cache" }) do
        local paths = {}
        for _, name in ipairs({ "local", "remote", "cache" }) do
            paths[name] = fixture("future-" .. side .. "-" .. name, { safe = "prior" })
        end
        future(paths[side])
        assert(not DB.onSync(paths["local"], paths.cache, paths.remote), "Merged future " .. side)
        unchanged(paths[side])
        for _, path in pairs(paths) do expect(path, { safe = "prior" }) end
    end
end

package.loaded["apps/cloudstorage/webdavapi"] = dofile(install .. "/frontend/apps/cloudstorage/webdavapi.lua")
preload("apps/cloudstorage/dropboxapi", dofile(install .. "/frontend/apps/cloudstorage/dropboxapi.lua"))

local function response(request, code, headers, body)
    if request.sink then
        if body then assert(request.sink(body)) end
        assert(request.sink(nil))
    end
    return 1, code, headers or {}, tostring(code)
end

local function requestBody(request)
    local chunks = {}
    for chunk in request.source do chunks[#chunks + 1] = chunk end
    return table.concat(chunks)
end

local dropbox = { type = "dropbox", url = "/книги", password = "fixture-token" }
local refresh_dropbox = { type = "dropbox", url = dropbox.url, address = "fixture-app:fixture-secret", password = "fixture-refresh" }
local not_found = '{"error":{".tag":"path","path":{".tag":"not_found"}}}'
local path_conflict = '{"error":{".tag":"path","path":{".tag":"conflict","conflict":{".tag":"file"}}}}'

for _, target in ipairs({ server, refresh_dropbox }) do
    local is_dropbox = target.type == "dropbox"
    local device_a = fixture(target.type .. "-device-a", { apple = "A" })
    local device_b = fixture(target.type .. "-device-b", { banana = "B" })
    local remote_file = scratch .. "/" .. target.type .. "-server.db"
    local remote_name = "vocabulary_builder-v2.sqlite3"
    local legacy_file = fixture(target.type .. "-server-legacy", { shared = "Shared definition" })
    local legacy_bytes = readFile(legacy_file)
    local revision, reads, legacy_reads, writes = 0, 0, 0, {}
    local legacy_status = 200
    local function seedLegacyCache(device, expected)
        local cache = device .. ".sync"
        writeFile(cache, readFile(fixture(target.type .. "-legacy-cache", expected)))
        local fields = { target.type, target.address or "", target.url, target.username or "", basename(device) }
        if is_dropbox then fields[#fields + 1] = target.password end
        withDatabase(cache, function(conn)
            conn:exec("CREATE TABLE kindlehf_sync_target (target TEXT PRIMARY KEY NOT NULL)")
            local stmt = conn:prepare("INSERT INTO kindlehf_sync_target VALUES (?)")
            stmt:bind(require("ffi/sha2").sha256(JSON.encode(fields))):step()
            stmt:close()
        end)
        os.remove(scratch .. "/" .. target.type .. "-legacy-cache.db")
    end
    local uploading_device = "A"
    local oauth_requests, access_tokens = 0, {}
    local function rev()
        return ("%09x"):format(revision)
    end
    http.request = function(request)
        local args, path
        if is_dropbox then
            if request.url == "https://api.dropbox.com/oauth2/token" then
                assert(request.method == "POST")
                assert(request.headers["Authorization"] == "Basic " .. require("ffi/sha2").bin_to_base64(target.address))
                assert(requestBody(request) == "grant_type=refresh_token&refresh_token=fixture-refresh")
                oauth_requests = oauth_requests + 1
                access_tokens[uploading_device] = "fixture-access-" .. oauth_requests
                return response(request, 200, nil, JSON.encode{ access_token = access_tokens[uploading_device] })
            end
            assert(request.headers["Authorization"] == "Bearer " .. access_tokens[uploading_device])
            assert(not request.headers["Dropbox-API-Arg"], "non-ASCII Dropbox path was passed in a header")
            local encoded_args = assert(request.url:match("%?arg=(.+)$"))
            assert(not encoded_args:find("[^%z\1-\127]"))
            args = JSON.decode(require("socket.url").unescape(encoded_args))
            path = assert(args.path:match("^/книги/(.+)$"))
        else
            path = assert(request.url:match("^https://fixture%.invalid/books/(.+)$"))
            assert(request.user == "reader" and request.password == "secret")
        end
        if path == basename(device_a) then
            assert(request.method == "GET", "The upgraded client wrote into the legacy cloud file")
            legacy_reads = legacy_reads + 1
            return response(request, legacy_status, nil, legacy_status == 200 and legacy_bytes or "legacy unavailable")
        end
        assert(path == remote_name, "Sync used an unexpected remote filename")
        if request.method == "GET" then
            reads = reads + 1
            if revision == 0 then
                return response(request, is_dropbox and 409 or 404, nil, is_dropbox and not_found or "missing")
            end
            local headers = is_dropbox and { ["dropbox-api-result"] = JSON.encode{ rev = rev() } }
                or { etag = '"' .. rev() .. '"' }
            return response(request, 200, headers, readFile(remote_file))
        end

        local body = requestBody(request)
        local create_only
        if is_dropbox then
            assert(request.method == "POST" and request.url:match("/files/upload%?"))
            assert(args.autorename == false and args.strict_conflict == true and not request.headers["If-Match"])
            create_only = args.mode == "add"
            if not create_only then assert(args.mode[".tag"] == "update" and args.mode.update == rev()) end
        else
            assert(request.method == "PUT")
            create_only = request.headers["If-None-Match"] == "*"
            assert(request.headers["If-Match"] == (not create_only and '"' .. rev() .. '"' or nil))
        end
        if create_only and uploading_device == "A" and revision == 0 then
            uploading_device = "B"
            assert(run(device_b, nil, target, remote_name), target.type .. " winning first sync failed")
            uploading_device = "A"
        end
        if create_only and revision > 0 then
            local code = is_dropbox and 409 or 412
            writes[#writes + 1] = { uploading_device, code, create_only }
            assert(not io.open(device_a .. ".sync", "rb"))
            expect(device_a, { apple = "A" })
            return response(request, code, nil, is_dropbox and path_conflict or "already present")
        end
        revision = revision + 1
        writeFile(remote_file, body)
        writes[#writes + 1] = { uploading_device, 200, create_only }
        return response(request, 200)
    end
    -- Give the databases separately located files with the same remote basename.
    local second_directory = scratch .. "/" .. target.type .. "-second"
    assert(ffi.C.mkdir(second_directory, 0x1C0) == 0)
    local second_file = second_directory .. "/" .. basename(device_a)
    assert(os.rename(device_b, second_file))
    device_b = second_file
    seedLegacyCache(device_b, { shared = "Shared definition", deleted = "Deleted from the old cloud" })
    withDatabase(device_b, function(conn)
        conn:exec([[INSERT INTO vocabulary (word, title_id, create_time, due_time, note)
            VALUES ('shared', 1, 5, 50, 'Edited on the upgraded device'), ('deleted', 1, 5, 50, 'Deleted from the old cloud')]])
    end)
    -- Unavailable legacy data should leave the new location and local files untouched.
    legacy_status = 503
    local original_a = readFile(device_a)
    assert(not run(device_a, nil, target, remote_name) and #writes == 0 and readFile(device_a) == original_a)
    reads, legacy_reads, oauth_requests = 0, 0, 0
    legacy_status = 200
    assert(run(device_a, nil, target, remote_name), target.type .. " conflicted first sync failed: " .. tostring(warnings[#warnings]))
    assert(reads == 3 and legacy_reads == 2 and #writes == 3)
    assert(writes[1][1] == "B" and writes[1][2] == 200 and writes[1][3])
    assert(writes[2][1] == "A" and writes[2][2] == (is_dropbox and 409 or 412) and writes[2][3])
    assert(writes[3][1] == "A" and writes[3][2] == 200 and not writes[3][3])
    expect(remote_file, { apple = "A", banana = "B", shared = "Edited on the upgraded device" })
    expect(device_a, { apple = "A", banana = "B", shared = "Edited on the upgraded device" })
    expect(device_a .. ".sync", { apple = "A", banana = "B", shared = "Edited on the upgraded device" })
    expect(device_b, { banana = "B", shared = "Edited on the upgraded device" })
    assert(readFile(legacy_file) == legacy_bytes)
    if is_dropbox then
        local function cacheIdentity()
            return withDatabase(device_a .. ".sync", function(conn)
                return conn:rowexec("SELECT target FROM kindlehf_sync_target")
            end)
        end
        local identity, previous_access_token = cacheIdentity(), access_tokens.A
        withDatabase(device_a, function(conn)
            conn:exec("UPDATE vocabulary SET due_time = 75, note = 'A revised' WHERE word = 'apple'")
        end)
        assert(run(device_a, nil, target, remote_name), "Dropbox refresh lost the common ancestor")
        assert(oauth_requests == 3 and access_tokens.A ~= previous_access_token and cacheIdentity() == identity)
        assert(target.password == "fixture-refresh")
        expect(remote_file, { apple = "A revised", banana = "B", shared = "Edited on the upgraded device" })
        withDatabase(remote_file, function(conn)
            assert(tonumber(conn:rowexec("SELECT due_time FROM vocabulary WHERE word = 'apple'")) == 75)
        end)
    end
    -- Once a versioned target exists, an old cache must not treat a later
    -- addition made by an older device as a deletion in the new cloud file.
    seedLegacyCache(device_b, { late = "Added after the split" })
    withDatabase(device_b, function(conn)
        conn:exec([[INSERT INTO vocabulary (id, word, title_id, create_time, due_time, note)
            VALUES ('legacy:5:6C617465', 'late', 1, 5, 50, 'Added after the split')]])
    end)
    uploading_device = "B"
    assert(run(device_b, nil, target, remote_name))
    withDatabase(remote_file, function(conn)
        assert(conn:rowexec("SELECT note FROM vocabulary WHERE word = 'late'") == "Added after the split")
    end)
    -- Simulate removal of the new remote file and an unavailable legacy server.
    revision = 0
    legacy_status = 503
    assert(run(device_b, nil, target, remote_name) and legacy_reads == 2,
        "A confirmed versioned target imported the legacy file again")
end

local unscoped_dropbox = { type = "dropbox", url = "/books", password = "fixture-token" }
local legacy_upload = false
http.request = function(request)
    local args = JSON.decode(request.headers["Dropbox-API-Arg"])
    assert(args.path == "/books/" .. basename(unscoped))
    if request.method == "GET" then
        return response(request, 200, { etag = '"legacy-tag"' }, readFile(http_second))
    end
    assert(request.method == "POST" and request.url:match("/files/upload$"))
    assert(args.mode == "overwrite" and args.autorename == false and args.strict_conflict == false)
    assert(request.headers["If-Match"] == '"legacy-tag"')
    legacy_upload = requestBody(request) == readFile(http_second)
    return response(request, 200)
end
SyncService.sync(unscoped_dropbox, unscoped, function(local_file, _, income_file)
    writeFile(local_file, readFile(income_file))
    return true
end, false)
assert(legacy_upload and readFile(unscoped .. ".sync") == readFile(http_second))

local function rejectsUnverified(target, code, headers, body)
    local path = fixture(target.type .. "-unverified", { word = "local" })
    writeFile(path .. ".sync", readFile(http_second))
    local before, cache_before = readFile(path), readFile(path .. ".sync")
    local requests, merged = 0, false
    http.request = function(request)
        requests = requests + 1
        assert(request.method == "GET", "unverified remote database was overwritten")
        return response(request, code, headers, body)
    end
    assert(not run(path, function()
        merged = true
        return true
    end, target))
    assert(not merged and requests == 1 and readFile(path) == before and readFile(path .. ".sync") == cache_before)
    assert(os.remove(path) and os.remove(path .. ".sync"))
end

for _, headers in ipairs({ {}, { etag = 'W/"weak"' }, { etag = "*" }, { etag = "unquoted" } }) do
    rejectsUnverified(server, 200, headers, readFile(http_second))
end
for _, metadata in ipairs({ "{}", '{"rev":"not-hexadecimal"}', "invalid JSON" }) do
    rejectsUnverified(dropbox, 200, { ["dropbox-api-result"] = metadata }, readFile(http_second))
end
rejectsUnverified(dropbox, 409, nil, '{"error":{".tag":"path","path":{".tag":"not_file"}}}')

local exhausted_before, exhausted_cache = readFile(exhausted), readFile(exhausted .. ".sync")
local reads, writes = 0, 0
http.request = function(request)
    if request.method == "GET" then
        reads = reads + 1
        assert(reads <= 3, "too many retry attempts")
        return response(request, 200, { etag = '"another-version"' }, readFile(http_second))
    end
    writes = writes + 1
    assert(request.headers["If-Match"] == '"another-version"')
    requestBody(request)
    return response(request, 412)
end
assert(not run(exhausted) and reads == 3 and writes == 3)
assert(readFile(exhausted) == exhausted_before and readFile(exhausted .. ".sync") == exhausted_cache)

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
source_inode = 2
assert(not source_matches(), "An open preview should reject a replacement at the saved path")
source_inode = 1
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
ReaderUI.init(other_reader)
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

-- Identifier migration preserves old keys, but new instances of the same word travel independently.
do
    local spelling = "lead"
    local legacy_local = fixture("id-migration-local", { [spelling] = "legacy definition" })
    local legacy_remote = fixture("id-migration-remote", { [spelling] = "legacy definition" })
    local legacy_base = fixture("id-migration-base", { [spelling] = "legacy definition" })
    assert(DB.onSync(legacy_local, legacy_base, legacy_remote))
    assert(DB.onSync(legacy_remote, legacy_base, legacy_local))
    local function leadId(path)
        return withDatabase(path, function(conn)
            return conn:rowexec("SELECT id FROM vocabulary WHERE word = 'lead'")
        end)
    end
    local legacy_id = leadId(legacy_local)
    assert(legacy_id == "legacy:5:6C656164" and leadId(legacy_remote) == legacy_id)
    local function insert(path, note, source, kind, definition_word)
        return withDatabase(path, function(conn)
            local stmt = conn:prepare([[
                INSERT INTO vocabulary (word, title_id, create_time, due_time, note, source, definition_kind, definition_word)
                VALUES ('lead', 1, 25, 50, ?, ?, ?, ?) RETURNING id
            ]])
            local row = stmt:bind(note, source, kind, definition_word):step()
            stmt:close()
            return row[1]
        end)
    end
    local local_id = insert(legacy_local, "to guide", "local passage", "dictionary", "lead")
    local remote_id = insert(legacy_remote, "a metal", "remote passage", "dictionary", "lead")
    assert(local_id:match("^[0-9a-f]+$") and #local_id == 32 and local_id ~= remote_id)
    assert(DB.onSync(legacy_local, legacy_base, legacy_remote))
    local function cards(path)
        return withDatabase(path, function(conn)
            return conn:exec("SELECT id, note, source, definition_kind, definition_word, due_time FROM vocabulary ORDER BY id")
        end)
    end
    local merged = cards(legacy_local)
    assert(#merged.id == 3 and merged.id[3] == legacy_id, "Same-spelling cards shared an identity")

    local shared = scratch .. "/id-migration-shared.db"
    local function seedPeers()
        local snapshot = readFile(legacy_local)
        writeFile(shared, snapshot)
        writeFile(legacy_remote, snapshot)
    end
    seedPeers()
    local function change(path, sql, card_id)
        withDatabase(path, function(conn)
            local stmt = conn:prepare(sql)
            stmt:bind(card_id):step()
            stmt:close()
        end)
    end
    change(legacy_local, "UPDATE vocabulary SET due_time = 80 WHERE id = ?", local_id)
    change(legacy_remote, "UPDATE vocabulary SET due_time = 90 WHERE id = ?", remote_id)
    change(legacy_remote, "UPDATE vocabulary SET note = 'a metallic element', source = 'new passage',"
        .. " definition_kind = 'ai', definition_word = 'lead metal' WHERE id = ?", remote_id)
    assert(DB.onSync(legacy_local, shared, legacy_remote))
    local function testCard(path, card_id, note, source, kind, definition_word, due_time)
        local result = cards(path)
        for i, id in ipairs(result.id) do
            if id == card_id then
                assert(result.note[i] == note and result.source[i] == source and result.definition_kind[i] == kind
                    and result.definition_word[i] == definition_word and tonumber(result.due_time[i]) == due_time,
                    "An edit from another card leaked into " .. card_id)
                return
            end
        end
        error("Missing card " .. card_id)
    end
    testCard(legacy_local, local_id, "to guide", "local passage", "dictionary", "lead", 80)
    testCard(legacy_local, remote_id, "a metallic element", "new passage", "ai", "lead metal", 90)

    seedPeers()
    change(legacy_local, "UPDATE vocabulary SET note = 'different definition' WHERE id = ?", remote_id)
    change(legacy_remote, "UPDATE vocabulary SET definition_word = 'other headword', source = 'other passage' WHERE id = ?", remote_id)
    local before, before_remote = readFile(legacy_local), readFile(legacy_remote)
    local synced, conflict = DB.onSync(legacy_local, shared, legacy_remote)
    assert(not synced and conflict == spelling, "Concurrent definition and provenance changes silently combined")
    assert(readFile(legacy_local) == before and readFile(legacy_remote) == before_remote, "Conflicting sync changed an input")
    writeFile(legacy_local, readFile(shared))
    writeFile(legacy_remote, readFile(shared))

    change(legacy_local, "DELETE FROM vocabulary WHERE id = ?", local_id)
    local new_id = insert(legacy_local, "to be in front", "later in the book", "dictionary", "lead")
    assert(new_id ~= local_id and DB.onSync(legacy_remote, shared, legacy_local))
    merged = cards(legacy_remote)
    assert(#merged.id == 3, "Deleting and recreating a same-spelling card affected a sibling")
    for _, id in ipairs(merged.id) do assert(id ~= local_id, "The removed card was resurrected") end
    testCard(legacy_remote, new_id, "to be in front", "later in the book", "dictionary", "lead", 50)
    testCard(legacy_remote, remote_id, "a metallic element", "new passage", "ai", "lead metal", 90)

    local downgrade = fixture("id-migration-downgrade", { [spelling] = "legacy definition" })
    local before_downgrade = readFile(legacy_remote)
    local downloaded, _, kind = DB.onSync(legacy_remote, shared, downgrade)
    assert(not downloaded and kind == "legacy", "A legacy upload could erase cards after a confirmed ID-based sync")
    assert(readFile(legacy_remote) == before_downgrade, "Rejecting a downgrade changed the local database")
end

-- Native SQL can already be hot before Words registers its first Lua scalar.
do
    local conn = SQ3.open(":memory:")
    conn:exec([[
        CREATE TABLE vocabulary (id INTEGER, note TEXT, source TEXT);
        WITH RECURSIVE cards(i) AS (SELECT 1 UNION ALL SELECT i+1 FROM cards WHERE i<300)
        INSERT INTO vocabulary SELECT i, 'Definition', NULL FROM cards;
    ]])
    local set_source = conn:prepare("UPDATE vocabulary SET source = ? WHERE id % 2 = 1")
    set_source:bind(original.source):step()
    set_source:close()
    local function selectCards(condition)
        return conn:exec("SELECT id FROM vocabulary WHERE " .. condition .. " ORDER BY id").id
    end

    jit.opt.start("hotloop=1", "hotexit=1")
    for _ = 1, 200 do assert(#selectCards("id > 0") == 300) end
    local condition = notes.completeCardCondition(conn)
    local cards = selectCards(condition)
    assert(#cards == 150 and cards[1] == 1 and cards[150] == 299,
        "Vocabulary must filter complete cards after SQLite's query loop has been compiled")
    conn:close()
end

-- Last operation, since the current client must now refuse the active database.
withDatabase(DB.path, function(conn) conn:exec("PRAGMA user_version=20261215") end)
assert(not pcall(DB.createDB, DB), "Opened a newer vocabulary for migration")
withDatabase(DB.path, function(conn)
    assert(tonumber(conn:rowexec("PRAGMA user_version")) == 20261215, "Local schema downgraded")
end)

print("Vocabulary saves and sync verified on local SQLite, WAL, and scripted WebDAV and Dropbox fixtures")
