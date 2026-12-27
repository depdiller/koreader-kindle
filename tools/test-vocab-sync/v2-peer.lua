-- The first v2 release (8d22a5e) uses the same remote name and user_version,
-- but can silently discard edits when a peer deletes or renames a card.
local t, peers, edit, card, sync, blocked, rename, remove, original = ...
local change = "UPDATE vocabulary SET note='edited' WHERE id='verb'"
local updated = "/edited/anchor/dictionary/lead/50"
local peer = os.getenv("KINDLEHF_VOCAB_V2_PEER")

local function markers(path, guarded, bound)
    t.withDatabase(path, function(db)
        local function has(name)
            return db:rowexec("SELECT name FROM sqlite_master WHERE type='table' AND name='" .. name .. "'") ~= nil
        end
        assert(has("kindlehf_sync_v2_guard") == guarded, path)
        assert(has("kindlehf_sync_target") == bound, path)
        if guarded then
            assert(tonumber(db:rowexec("SELECT count(*) FROM kindlehf_sync_v2_guard")) == 0)
            assert(tonumber(db:rowexec("PRAGMA user_version")) == 20261214)
        end
    end)
end

-- Replay the actual released SQLite merge, lock, snapshot and publish code.
-- Only the transfer of the downloaded and uploaded bytes is in-process.
local function oldWriter(path, cloud, action)
    edit(path, action)
    if peer then
        local settings = assert(path:match("^(.*)/vocabulary_builder.sqlite3$"))
        local environment = setmetatable({ require = function(name)
            if name == "datastorage" then return {getSettingsDir = function() return settings end} end
            return require(name)
        end }, {__index = _G})
        local loadDB = assert(loadfile(peer .. "/plugins/vocabbuilder.koplugin/db.lua"))
        local db = setfenv(loadDB, environment)()
        assert(db.path == path)
        local target = t.withDatabase(path .. ".sync", function(conn)
            return conn:rowexec("SELECT target FROM kindlehf_sync_target")
        end)
        assert(db.withSyncFiles(path, function(upload, cache, income, merge, publish)
            assert(cache == path .. ".sync")
            t.writeFile(income, t.readFile(cloud))
            assert(merge(upload, cache, income))
            return publish(function(staged)
                t.writeFile(cloud, t.readFile(staged))
                return 204
            end, upload, '"fixture"') == 204
        end, db.onSync, target))
    else
        -- The released writer uploads its own title on a simultaneous edit
        -- and omits the locally deleted ID even if the remote was just edited.
        t.writeFile(cloud, t.readFile(path))
        t.seedCache(path, cloud)
    end
    markers(path, false, false)
    markers(cloud, false, false)
    markers(path .. ".sync", false, true)
end

for _, operation in ipairs({"delete", "rename", "edit"}) do
    local here, there, cloud = peers("v2-" .. operation)
    local deleted, renamed = operation == "delete", operation == "rename"
    if deleted then edit(here, change) end
    if renamed then edit(here, rename) end
    local expected = (renamed and "Renamed/0" or "Fixture/0") .. (deleted and updated or original)
    sync(here, cloud, expected, 0)
    markers(here, false, false)
    markers(cloud, true, false)
    markers(here .. ".sync", true, true)
    oldWriter(there, cloud, deleted and remove or change)
    if deleted then
        assert(not card(cloud, "verb"))
    else
        assert(card(cloud, "verb") == "Fixture/1" .. updated)
    end
    if deleted or renamed then
        for _ = 1, 2 do blocked(here, cloud, "update all devices") end
        assert(card(here, "verb") == expected and card(here .. ".sync", "verb") == expected)
        -- After saving a copy, the user accepts the cloud deletion or group.
        if deleted then
            edit(here, [[INSERT INTO vocabulary (id, word, title_id, create_time, due_time, note,
                source, definition_kind, definition_word)
                SELECT 'copy', word, title_id, 200, 500, note, source, definition_kind, definition_word
                FROM vocabulary WHERE id='verb']])
        end
        edit(here, deleted and remove or "UPDATE title SET name='Fixture' WHERE name='Renamed'")
    end
    -- A non-destructive edit from the old writer needs no intervention.
    local local_card, peer_card
    if not deleted then local_card, peer_card = "Fixture/0" .. updated, "Fixture/1" .. updated end
    sync(here, cloud, local_card, 0)
    markers(cloud, true, false)
    sync(there, cloud, peer_card, 1)
    sync(here, cloud, local_card, 0)
    if deleted then
        for _, file in ipairs({here, there, cloud, here .. ".sync", there .. ".sync"}) do
            assert(card(file, "copy"):find("/edited/anchor/dictionary/lead/500", 1, true))
        end
    end
end

-- A first conditional create has no incoming database. Its snapshot must
-- already be guarded. A second upgraded device can then propagate a deletion.
do
    local here, there, cloud = peers("v2-initial")
    local requests = t.transport(here, {{download_status = 404, upload_status = 201, on_upload = function(staged)
        t.writeFile(cloud, t.readFile(staged))
    end}})
    assert(t.run(here, t.plugin_merge))
    local gets, puts = requests()
    assert(gets == 1 and puts == 1)
    markers(here, false, false)
    markers(cloud, true, false)
    markers(here .. ".sync", true, true)
    sync(there, cloud, "Fixture/1" .. original, 1)
    edit(there, remove)
    sync(there, cloud, nil, 1)
    sync(here, cloud, nil, 0)
end

print(peer and "Vocabulary v2 protected against the released 8d22a5e writer"
    or "Vocabulary v2 protected against unmarked snapshots")
