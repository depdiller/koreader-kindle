local context = ...
local after_reset = context.after_reset
local before_reset = context.before_reset
local conflict_source = context.conflict_source
local DB = context.DB
local expect = context.expect
local fixture = context.fixture
local hasTargetMarker = context.hasTargetMarker
local install = context.install
local messages = context.messages
local readFile = context.readFile
local run = context.run
local scratch = context.scratch
local seedCache = context.seedCache
local server = context.server
local setSchedule = context.setSchedule
local transport = context.transport
local withCache = context.withCache
local withDatabase = context.withDatabase
local writeFile = context.writeFile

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

local function pluginMerge()
    local main = readFile(install .. "/plugins/vocabbuilder.koplugin/main.lua")
    local merge = assert(main:match("(local function mergeVocabulary%(.-)\nlocal function syncVocabulary"))
    return assert(loadstring([[
        local DB, UIManager, InfoMessage, _, T = ...
    ]] .. merge .. "\nreturn mergeVocabulary", "@assembled-vocabulary-merge"))(
        DB, {nextTick = function(_, fn) fn() end, show = require("ui/uimanager").show},
        require("ui/widget/infomessage"), require("gettext"),
        function(msg, word) return (msg:gsub("%%1", word)) end)
end
local callback = pluginMerge()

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

return http_second, callback
