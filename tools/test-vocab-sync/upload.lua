local SQ3 = require("lua-ljsqlite3/init")

local context = ...
local callbacks = context.callbacks
local DB = context.DB
local expect = context.expect
local fixture = context.fixture
local fs = context.fs
local hasTargetMarker = context.hasTargetMarker
local http_second = context.http_second
local readFile = context.readFile
local run = context.run
local transport = context.transport
local warnings = context.warnings
local withCache = context.withCache
local withDatabase = context.withDatabase
local writeFile = context.writeFile

local gets, puts, counts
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
callbacks.defer = true
local before_defer = fs.stage_creations
assert(not run(wal_path))
assert(callbacks.rerun and counts() == 0 and fs.stage_creations == before_defer and not io.open(wal_path .. ".sync", "rb"))
callbacks.defer = false
callbacks.rerun()
gets, puts = counts()
assert(gets == 1 and puts == 1 and fs.active_staging == 0)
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
