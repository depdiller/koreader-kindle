-- One profile, three reader processes and one offline copy of the WebDAV file.
-- The KUAL test switches the installed files between invocations.
local install, scratch, path, remote, phase = unpack(arg)
local name = "vocabulary_builder-v2.sqlite3"
local function replay(t)
    local api = require("apps/cloudstorage/webdavapi")
    local url = t.server.address .. "/" .. t.server.url .. "/"
    local puts, reads = 0, 0
    function api:downloadFile(target, _, _, dest)
        reads = reads + 1
        if phase == "seed" then
            assert(target == url .. (reads == 1 and name or "vocabulary_builder.sqlite3"))
            return 404
        end
        assert(target == url .. name)
        t.writeFile(dest, t.readFile(remote))
        return 200, '"original"'
    end
    function api:uploadFile(target, _, _, file, etag, create)
        assert(target == url .. name)
        if phase == "seed" then assert(create and not etag)
        else assert(not create and etag == '"original"') end
        puts = puts + 1
        t.writeFile(remote, t.readFile(file))
        return 200
    end
    local function query(file, sql)
        return t.withDatabase(file, function(db) return db:rowexec(sql) end)
    end
    local function edit(file, sql)
        t.withDatabase(file, function(db) db:exec(sql) end)
    end
    local cache = path .. ".sync"
    local lineage = "SELECT lineage FROM kindlehf_sync_v2_guard"
    local original = phase ~= "seed" and query(cache, lineage)
    if phase == "seed" then
        edit(path, "UPDATE vocabulary SET note='base'")
    elseif phase == "rollback" then
        edit(path, "UPDATE vocabulary SET review_count=1, review_time=200, due_time=700")
        edit(remote, "UPDATE vocabulary SET note='remote'; UPDATE title SET name='Renamed'")
    else
        assert(phase == "return")
        edit(path, "UPDATE vocabulary SET note='local'")
        edit(remote, "UPDATE vocabulary SET review_count=2, review_time=300, due_time=900")
    end
    assert(t.run(path, nil, nil, name), t.warnings[#t.warnings] or "sync failed")
    assert(puts == 1 and reads == (phase == "seed" and 2 or 1))
    local id = query(remote, lineage)
    assert(#id == 32 and query(cache, lineage) == id and (not original or original == id))
    local expected = ({seed="Book/base/456", rollback="Renamed/remote/700", ["return"]="Renamed/local/900"})[phase]
    for _, file in ipairs({path, cache, remote}) do
        assert(query(file, [[SELECT title.name||'/'||note||'/'||due_time
            FROM vocabulary JOIN title ON title_id=title.id WHERE vocabulary.id='keep']]) == expected)
    end
    if phase == "rollback" then
        edit(path, "UPDATE vocabulary SET note='edit-A'")
        edit(remote, "UPDATE vocabulary SET note='edit-B'")
        local ancestor, cloud = t.readFile(cache), t.readFile(remote)
        assert(not t.run(path, nil, nil, name) and puts == 1)
        assert(t.readFile(cache) == ancestor and t.readFile(remote) == cloud)
        assert(query(path, "SELECT note FROM vocabulary WHERE id='keep'") == "edit-A")
        -- Resolve the fixture conflict explicitly before exercising the next version.
        edit(path, "UPDATE vocabulary SET note='edit-B'")
        assert(t.run(path, nil, nil, name) and puts == 2)
    end
    print("Vocabulary sync verified on " .. phase .. ", lineage preserved")
end
local helper = arg[0]:match("^(.*[/])") .. "test-vocab-sync.lua"
assert(loadfile(helper))({ args = { [0]=helper, install, scratch, "--transport-faults" }, transport = replay })
