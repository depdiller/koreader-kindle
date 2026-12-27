-- Two devices use the same WebDAV path, independent databases, title IDs and filters.
local ffi = require("ffi")
local t = ...
local function edit(path, sql)
    t.withDatabase(path, function(db) db:exec(sql) end)
end

local function peers(name)
    local cloud = t.fixture("books-" .. name, {}, false, false, true)
    edit(cloud, [[
        INSERT INTO title (id,name) VALUES (2,'Other');
        INSERT INTO vocabulary (id,word,title_id,create_time,due_time,note,source,definition_kind,definition_word)
        VALUES ('verb','lead',1,5,50,'guide','anchor','dictionary','lead'),
               ('metal','lead',2,6,60,'element','another','dictionary','Pb')
    ]])
    local function device(suffix)
        local dir = t.scratch .. "/books-" .. name .. suffix
        assert(ffi.C.mkdir(dir, 0x1C0) == 0)
        local path = dir .. "/vocabulary_builder.sqlite3"
        t.writeFile(path, t.readFile(cloud))
        t.seedCache(path, cloud)
        return path
    end
    local left, right = device("-a"), device("-b")
    edit(left, "UPDATE title SET filter=0")
    edit(right, "UPDATE title SET id=id+20; UPDATE vocabulary SET title_id=title_id+20")
    return left, right, cloud
end

local function card(path, id)
    return t.withDatabase(path, function(db)
        return db:rowexec([[
            SELECT name||'/'||filter||'/'||note||'/'||source||'/'||definition_kind||'/'||definition_word||'/'||due_time
            FROM vocabulary JOIN title ON title_id=title.id WHERE vocabulary.id=']] .. id .. "'")
    end)
end

local function sync(path, cloud, expected, filter)
    local function check(copy)
        local actual = card(copy, "verb")
        assert(actual == expected, copy .. " expected " .. tostring(expected) .. ", got " .. tostring(actual))
        assert(card(copy, "metal") == "Other/" .. filter .. "/element/another/dictionary/Pb/60",
            "A sibling with the same spelling changed")
    end
    local counts = t.transport(path, {{ remote = cloud, upload_status = 204, on_upload = function(staged)
        t.writeFile(cloud, t.readFile(staged))
    end }})
    assert(t.run(path, t.plugin_merge), t.messages[#t.messages])
    local gets, puts = counts()
    assert(gets == 1 and puts == 1)
    check(cloud)
    check(path)
    check(path .. ".sync")
end

local function blocked(path, cloud, message)
    local cache = path .. ".sync"
    local a, b, c = t.readFile(path), t.readFile(cloud), t.readFile(cache)
    local count = #t.messages
    local requests = t.transport(path, {{ remote = cloud }})
    assert(not t.run(path, t.plugin_merge))
    local gets, puts = requests()
    assert(gets == 1 and puts == 0)
    assert(#t.messages == count + 1 and t.messages[#t.messages]:find(message, 1, true), t.messages[#t.messages])
    assert(t.readFile(path) == a and t.readFile(cloud) == b and t.readFile(cache) == c)
end

local rename = "UPDATE title SET name='Renamed' WHERE name='Fixture'"
local move = "UPDATE vocabulary SET title_id=(SELECT id FROM title WHERE name='Other') WHERE id='verb'"
local remove = "DELETE FROM vocabulary WHERE id='verb'"
local original = "/guide/anchor/dictionary/lead/50"
for _, change in ipairs({rename, move}) do
    local group = change == rename and "Renamed" or "Other"
    for _, first in ipairs({"a", "b"}) do
        local a, b, cloud = peers(group .. first)
        local editor, peer = a, b
        if first == "b" then editor, peer = b, a end
        if change == move then edit(a, "UPDATE title SET filter=1 WHERE name='Fixture'") end
        edit(editor, change)
        for _, path in ipairs({editor, peer, editor, peer}) do
            local filter = path == a and 0 or 1
            sync(path, cloud, group .. "/" .. filter .. original, filter)
        end
        if change == rename then
            -- A stale, unreferenced title must not block a rename back on the receiving device.
            edit(peer, "UPDATE title SET name='Fixture' WHERE name='Renamed'")
            for _, path in ipairs({peer, editor}) do
                local filter = path == a and 0 or 1
                sync(path, cloud, "Fixture/" .. filter .. original, filter)
            end
        end
    end
    for _, deletion in ipairs({"local", "remote"}) do
        local a, _, cloud = peers(group .. deletion)
        edit(deletion == "local" and a or cloud, remove)
        edit(deletion == "local" and cloud or a, change)
        blocked(a, cloud, '"lead" was edited on one device and deleted')
    end
end

do
    local a, b, cloud = peers("diverged")
    edit(a, move)
    edit(b, [[INSERT INTO title (name) VALUES ('Third');
        UPDATE vocabulary SET title_id=(SELECT id FROM title WHERE name='Third') WHERE id='verb']])
    sync(a, cloud, "Other/0" .. original, 0)
    blocked(b, cloud, 'book group for "lead"')
    blocked(b, cloud, 'book group for "lead"')
    edit(b, move)
    sync(b, cloud, "Other/1" .. original, 1)
    sync(a, cloud, "Other/0" .. original, 0)
end

-- Merge group, definition with source, and review independently.
for _, side in ipairs({"local", "remote"}) do
    local a, _, cloud = peers("parallel-" .. side)
    edit(side == "local" and a or cloud, rename)
    edit(side == "local" and cloud or a, [[UPDATE vocabulary SET note='show',source='second anchor',
        definition_kind='translation',definition_word='direct',due_time=77 WHERE id='verb']])
    sync(a, cloud, "Renamed/0/show/second anchor/translation/direct/77", 0)
end

-- A filter change or a different numeric ID is not a group edit.
for _, deletion in ipairs({"local", "remote"}) do
    local _, b, cloud = peers("unchanged-" .. deletion)
    edit(b, "UPDATE title SET filter=0 WHERE name='Fixture'")
    edit(deletion == "local" and b or cloud, remove)
    sync(b, cloud, nil, 1)
end

-- A rejected PUT must undo a staged rename, including the title row.
do
    local a, _, cloud = peers("rejected")
    edit(cloud, rename)
    local local_bytes, cache, shared = t.readFile(a), t.readFile(a .. ".sync"), t.readFile(cloud)
    local offered
    local requests = t.transport(a, {{ remote = cloud, upload_status = 403,
        on_upload = function(staged) offered = card(staged, "verb") end }})
    assert(not t.run(a, t.plugin_merge))
    local gets, puts = requests()
    assert(gets == 1 and puts == 1 and offered == "Renamed/0" .. original)
    assert(t.readFile(a) == local_bytes and t.readFile(a .. ".sync") == cache and t.readFile(cloud) == shared)
    sync(a, cloud, "Renamed/0" .. original, 0)
end

-- A partial move must not rename the group of an unshared local card.
do
    local a, b, cloud = peers("split")
    edit(a, [[INSERT INTO vocabulary (id,word,title_id,create_time,due_time,note,source,definition_kind,definition_word)
        VALUES ('new','lead',1,5,50,'guide','anchor','dictionary','lead')]])
    edit(b, rename)
    sync(b, cloud, "Renamed/1" .. original, 1)
    sync(a, cloud, "Renamed/1" .. original, 0)
    for _, path in ipairs({a, a .. ".sync", cloud}) do
        assert(card(path, "new") == "Fixture/0" .. original)
    end
end

-- A replaced last card must not hide an unrelated book. A different
-- passage in the same renamed book keeps the device's filter.
for name, origin in pairs({
    different = '"/old.epub","abc"', changed = '"/new.epub","abc"', same = '"/new.epub","def"',
}) do
    local a, b, cloud = peers("replace-last-" .. name)
    local original_source = [[UPDATE vocabulary SET source='[]] .. origin .. [[,"/one","lead","Fixture",""]'
        WHERE id='verb']]
    for _, path in ipairs({a, b, cloud, a .. ".sync", b .. ".sync"}) do edit(path, original_source) end
    local source = '["/new.epub","def","/two","lead","New",""]'
    edit(b, [[INSERT INTO title (name) VALUES ('New');
        UPDATE vocabulary SET title_id=(SELECT id FROM title WHERE name='New'),note='direct',
            source=']] .. source .. [[',review_time=100,due_time=400,review_count=0,streak_count=0 WHERE id='verb';
        DELETE FROM title WHERE name='Fixture';
        INSERT INTO vocabulary (id,word,title_id,create_time,due_time,note,source,definition_kind,definition_word)
            SELECT 'new','also',title_id,101,401,'too','["/new.epub","def","/three","also","New",""]',
                'dictionary','also' FROM vocabulary WHERE id='verb']])
    local suffix = "/direct/" .. source .. "/dictionary/lead/400"
    local group = name == "same" and "New/0" or "New/1"
    sync(b, cloud, "New/1" .. suffix, 1)
    sync(a, cloud, group .. suffix, 0)
    for _, path in ipairs({a, a .. ".sync", cloud}) do
        assert(card(path, "new"):find(group .. "/too/", 1, true) == 1)
    end
end

-- Exercise DB.onSync directly against real pre-ID layouts, independently of
-- both the current schema fixture and the service's upload/notification path.
local function legacy(name, book)
    local path = t.scratch .. "/old-books-" .. name .. ".db"
    edit(path, [[
        CREATE TABLE vocabulary (word TEXT PRIMARY KEY, create_time INTEGER, due_time INTEGER);
        INSERT INTO vocabulary VALUES ('lead',5,50)
    ]])
    if book then
        edit(path, "ALTER TABLE vocabulary ADD COLUMN book_title TEXT; UPDATE vocabulary SET book_title='" .. book .. "'")
    end
    return path
end

local function legacyTitle(path)
    return t.withDatabase(path, function(db)
        assert(not db:rowexec("SELECT name FROM pragma_table_info('vocabulary') WHERE name='book_title'"))
        return db:rowexec("SELECT name FROM vocabulary JOIN title ON title_id=title.id WHERE word='lead'")
    end)
end

do
    local here = legacy("mine", "My group")
    local base = legacy("before", "Old")
    local there = legacy("theirs", "Old")
    local previous, downloaded = t.readFile(base), t.readFile(there)
    assert(t.DB.onSync(here, base, there) and legacyTitle(here) == "My group")
    assert(t.readFile(base) == previous and t.readFile(there) == downloaded)
    edit(there, "UPDATE vocabulary SET book_title='Their group'")
    local before = t.readFile(here)
    local merged, word, kind = t.DB.onSync(here, base, there)
    assert(not merged and word == "lead" and kind == "group" and t.readFile(here) == before)
end

do
    local base = legacy("no-book")
    local here = legacy("named", "Device")
    local there = legacy("cloud", "Cloud")
    assert(t.DB.onSync(here, base, there) and legacyTitle(here) == "Cloud")
    edit(there, "DELETE FROM vocabulary")
    assert(t.DB.onSync(here, base, there) and not legacyTitle(here))
end

do
    local base = legacy("known", "Fixture")
    local here = legacy("moved", "Mine")
    local there = legacy("unknown")
    assert(t.DB.onSync(here, base, there) and legacyTitle(here) == "Mine")
    edit(here, "DELETE FROM vocabulary")
    assert(t.DB.onSync(here, base, there) and not legacyTitle(here))
end

local directory = assert(debug.getinfo(1, "S").source:match("^@(.*/)"))
assert(loadfile(directory .. "v2-peer.lua"))(t, peers, edit, card, sync, blocked, rename, remove, original)
