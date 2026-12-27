-- An unreadable ancestor must never turn a three-way conflict into a first sync.
local t = ...
local lfs = require("libs/libkoreader-lfs")
local function edit(path, sql)
    t.withDatabase(path, function(conn) conn:exec(sql) end)
end

local function conflict(name, deletion)
    local path = t.fixture("ancestor-" .. name, {lead = "guide"}, false, false, true)
    local cloud = path .. ".remote"
    t.writeFile(cloud, t.readFile(path))
    t.seedCache(path, cloud)
    edit(path, "UPDATE title SET name='Local',filter=0")
    edit(cloud, deletion and "DELETE FROM vocabulary" or "UPDATE title SET name='Remote'")
    return path, cloud, path .. ".sync"
end

local function verify(path, cloud, cache, after_download)
    local a, b, c = t.readFile(path), t.readFile(cloud), t.readFile(cache)
    local requests = t.transport(path, {{ remote = cloud, upload_status = 204, after_download = after_download,
        on_upload = function(staged) t.writeFile(cloud, t.readFile(staged)) end }})
    local synced = t.run(path)
    local gets, puts = requests()
    assert(not synced and puts == 0, path .. " published without a trustworthy ancestor, PUT=" .. puts)
    assert(t.readFile(path) == a and t.readFile(cloud) == b and t.readFile(cache) == c,
        path .. " changed a protected copy")
    return gets
end

local function ioFailure(fault, deletion)
    local path, cloud, cache = conflict(fault .. (deletion and "-delete" or "-move"), deletion)
    local get_done, hit, reader = false, false, nil
    local attributes, open = lfs.attributes, t.sqlite.open
    lfs.attributes = function(file, ...)
        if file == cache then
            if fault == "stat" or (get_done and fault == "late-stat") then
                hit = true
                return nil, "injected I/O error", 5
            elseif get_done and fault == "vanished" then
                hit = true
                return nil, "file disappeared", 2
            end
        end
        return attributes(file, ...)
    end
    t.sqlite.open = function(file, mode)
        if file ~= cache or mode ~= "ro" then return open(file, mode) end
        if fault == "open" then
            hit = true
            error("injected cache open error")
        end
        reader = open(file, mode)
        if fault ~= "marker" then return reader end
        return {
            rowexec = function(_, sql)
                if sql:find("SELECT target FROM kindlehf_sync_target", 1, true) then
                    hit = true
                    error("injected marker read error")
                end
                return reader:rowexec(sql)
            end,
            close = function() reader:close() end,
        }
    end
    local ok, gets = pcall(verify, path, cloud, cache, function() get_done = true end)
    lfs.attributes, t.sqlite.open = attributes, open
    assert(ok, gets)
    local after_get = fault == "late-stat" or fault == "vanished"
    assert(hit and gets == (after_get and 1 or 0), fault .. " was not exercised")
    assert(not reader or reader._closed, "cache connection leaked")
    -- Once readable again, the original conflict must still be detected.
    local reason
    local requests = t.transport(path, {{remote = cloud}})
    assert(not t.run(path, function(...)
        local merged, word, kind = t.DB.onSync(...)
        if not merged and word == "lead" then reason = kind end
        return merged
    end))
    local reads, writes = requests()
    assert(reads == 1 and writes == 0 and reason == (deletion and "delete-edit" or "group"))
end

for _, fault in ipairs({"stat", "late-stat", "vanished", "open", "marker"}) do
    ioFailure(fault, true)
    ioFailure(fault, false)
end

-- Valid pre-marker and foreign-account caches are exercised by conflicts.lua.
-- A damaged marker table or unreadable file is neither of those cases.
for name, sql in pairs({
    empty = "DELETE FROM kindlehf_sync_target",
    invalid = "UPDATE kindlehf_sync_target SET target='invalid'",
    truncated = "UPDATE kindlehf_sync_target SET target='ab'",
    missing_cards = "DROP TABLE vocabulary",
    missing_column = "ALTER TABLE kindlehf_sync_target RENAME COLUMN target TO unknown",
    ambiguous = "INSERT INTO kindlehf_sync_target SELECT '0' || target FROM kindlehf_sync_target",
}) do
    local path, cloud, cache = conflict(name, true)
    edit(cache, sql)
    verify(path, cloud, cache)
end
for _, data in ipairs({"", "broken SQLite"}) do
    local path, cloud, cache = conflict("unreadable-" .. #data, false)
    t.writeFile(cache, data)
    verify(path, cloud, cache)
end

-- A real SQLite read lock failure on an otherwise mergeable pair must be
-- retryable without discarding the ancestor or the local-only rename.
do
    local path, cloud, cache = conflict("locked", false)
    edit(cloud, "UPDATE title SET name='Fixture'")
    local writer = t.sqlite.open(cache, "rw")
    writer:exec("BEGIN EXCLUSIVE")
    local ok, gets = pcall(verify, path, cloud, cache)
    writer:exec("ROLLBACK")
    writer:close()
    assert(ok, gets)
    assert(gets == 0)
    local requests = t.transport(path, {{ remote = cloud, upload_status = 204,
        on_upload = function(staged) t.writeFile(cloud, t.readFile(staged)) end }})
    assert(t.run(path))
    local reads, writes = requests()
    assert(reads == 1 and writes == 1)
    for _, copy in ipairs({path, cloud, cache}) do
        t.withDatabase(copy, function(db)
            assert(db:rowexec("SELECT name FROM title JOIN vocabulary ON title.id=title_id") == "Local")
        end)
    end
end

-- A v2 ancestor with a damaged group must not downgrade a rename to an
-- unchanged card. The peer has already deleted that card.
for _, fault in ipairs({
    {"no-title", "DROP TABLE title"},
    {"no-row", "DELETE FROM title"},
    {"no-name", "UPDATE title SET name=NULL"},
    {"no-reference", "UPDATE vocabulary SET title_id=NULL"},
    {"no-link", "ALTER TABLE vocabulary RENAME COLUMN title_id TO broken"},
}) do
    for _, deletion in ipairs({"live", "cloud"}) do
        local path = t.fixture("v2-" .. deletion .. "-" .. fault[1], {lead="guide"}, false, false, true)
        local cloud, cache = path .. ".remote", path .. ".sync"
        t.writeFile(cloud, t.readFile(path))
        -- Establish a real guarded ancestor before editing either copy.
        local requests = t.transport(path, {{ remote = cloud, upload_status = 204,
            on_upload = function(staged) t.writeFile(cloud, t.readFile(staged)) end }})
        assert(t.run(path))
        local gets, puts = requests()
        assert(gets == 1 and puts == 1)
        edit(deletion == "live" and path or cloud, "DELETE FROM vocabulary")
        edit(deletion == "live" and cloud or path, "UPDATE title SET name='Renamed'")
        edit(cache, fault[2])
        verify(path, cloud, cache)
    end
end

-- Also reject malformed copies when the records would otherwise agree.
-- A column missing on disk is different from a valid nullable value.
for _, fault in ipairs({
    {"no-title", "DROP TABLE title"},
    {"no-row", "DELETE FROM title"},
    {"no-name", "UPDATE title SET name=NULL"},
    {"name-column", "ALTER TABLE title RENAME COLUMN name TO broken"},
    {"filter-column", "ALTER TABLE title RENAME COLUMN filter TO broken"},
    {"identity", "ALTER TABLE vocabulary RENAME COLUMN id TO broken"},
    {"group", "ALTER TABLE vocabulary RENAME COLUMN title_id TO broken"},
    {"text", "ALTER TABLE vocabulary RENAME COLUMN note TO broken"},
    {"provenance", "ALTER TABLE vocabulary RENAME COLUMN source TO broken"},
    {"definition", "ALTER TABLE vocabulary RENAME COLUMN definition_word TO broken"},
    {"schedule", "ALTER TABLE vocabulary RENAME COLUMN review_time TO broken"},
    {"progress", "ALTER TABLE vocabulary RENAME COLUMN streak_count TO broken"},
    {"guard", "CREATE TABLE kindlehf_sync_v2_guard (broken INTEGER)"},
    {"empty-lineage", "CREATE TABLE kindlehf_sync_v2_guard (version INTEGER, lineage TEXT)"},
    {"broken-lineage", [[CREATE TABLE kindlehf_sync_v2_guard (version INTEGER, lineage TEXT);
        INSERT INTO kindlehf_sync_v2_guard VALUES(1,'truncated')]]},
    {"unknown-lineage", [[CREATE TABLE kindlehf_sync_v2_guard (version INTEGER, lineage TEXT);
        INSERT INTO kindlehf_sync_v2_guard VALUES(2,lower(hex(randomblob(16))))]]},
    {"duplicate-lineage", [[CREATE TABLE kindlehf_sync_v2_guard (version INTEGER, lineage TEXT);
        INSERT INTO kindlehf_sync_v2_guard VALUES(1,lower(hex(randomblob(16)))),(1,lower(hex(randomblob(16))))]]},
}) do
    for _, side in ipairs({"live", "cloud", "cache"}) do
        local path = t.fixture("v2-damaged-" .. side .. "-" .. fault[1], {lead="guide"}, false, false, true)
        edit(path, "PRAGMA user_version=20261214")
        local cloud, cache = path .. ".remote", path .. ".sync"
        t.writeFile(cloud, t.readFile(path))
        t.seedCache(path, cloud)
        edit(({live=path, cloud=cloud, cache=cache})[side], fault[2])
        verify(path, cloud, cache)
    end
end

-- Migrated cards can legitimately have no book. Deletion of a card that
-- remains ungrouped on both sides must still propagate.
do
    local path = t.fixture("v2-ungrouped", {lead="guide"}, false, false, true)
    edit(path, "UPDATE vocabulary SET title_id=NULL")
    local cloud = path .. ".remote"
    t.writeFile(cloud, t.readFile(path))
    t.seedCache(path, cloud)
    edit(cloud, "DELETE FROM vocabulary")
    local requests = t.transport(path, {{remote=cloud, upload_status=204, expected={}}})
    assert(t.run(path))
    local gets, puts = requests()
    assert(gets == 1 and puts == 1)
    for _, copy in ipairs({path, path .. ".sync", cloud}) do
        t.withDatabase(copy, function(db)
            assert(tonumber(db:rowexec("SELECT count(*) FROM vocabulary")) == 0)
        end)
    end
end
