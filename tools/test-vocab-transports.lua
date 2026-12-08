-- Real archive transport adapters with an offline HTTP boundary and WAL-backed SQLite.
local fixture = ...
local read, write, db = fixture.readFile, fixture.writeFile, fixture.withDatabase
local preload, noop = fixture.preload, fixture.noop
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
local lfs = require("libs/libkoreader-lfs")
local attributes = lfs.attributes
lfs.attributes = function(path, key)
    if key == "size" then return #read(path) end
    return attributes(path, key)
end
local cloud = fixture.install .. "/frontend/apps/cloudstorage/"
package.loaded["apps/cloudstorage/webdavapi"] = dofile(cloud .. "webdavapi.lua")
preload("apps/cloudstorage/dropboxapi", dofile(cloud .. "dropboxapi.lua"))

local function response(request, code, headers, body)
    if request.sink then
        if body then assert(request.sink(body)) end
        assert(request.sink(nil))
    end
    return 1, code, headers or {}, tostring(code)
end

local function body(request)
    local chunks = {}
    for chunk in request.source do chunks[#chunks + 1] = chunk end
    return table.concat(chunks)
end

local function edit(path, sql)
    db(path, function(conn) conn:exec(sql) end)
end

local targets = { fixture.server, { type = "dropbox", url = "/книги", password = "fixture-token" } }
for _, target in ipairs(targets) do
    local provider = target.type
    local is_dropbox = provider == "dropbox"
    local local_path = fixture.fixture(provider .. "-local", { device = "before WAL" })
    local remote = fixture.fixture(provider .. "-remote", { shared = "old server copy" })
    local sent = fixture.scratch .. "/" .. provider .. "-accepted.db"
    edit(local_path, [[ ALTER TABLE vocabulary ADD COLUMN source TEXT; PRAGMA journal_mode=WAL; ]])
    edit(remote, [[ ALTER TABLE vocabulary ADD COLUMN source TEXT;
        UPDATE vocabulary SET source='old source' WHERE word='shared'; ]])
    local writer = fixture.sqlite.open(local_path, "rw")
    writer:exec([[ PRAGMA wal_autocheckpoint=0;
        UPDATE vocabulary SET note='durable WAL definition', source='local source' WHERE word='device'; ]])
    assert(#read(local_path .. "-wal") > 0)

    local revision, tries, downloads, uploads = 1, 0, 0, 0
    local function rev() return ("%09x"):format(revision) end
    local name = local_path:match("([^/]+)$")
    http.request = function(request)
        local params
        if is_dropbox then
            local args = assert(request.url:match("%?arg=(.+)$"))
            assert(request.headers["Authorization"] == "Bearer fixture-token"
                and not request.headers["Dropbox-API-Arg"] and not args:find("[^%z\1-\127]"))
            params = JSON.decode(require("socket.url").unescape(args))
            assert(params.path == "/книги/" .. name)
        else
            assert(request.url == target.address .. "/" .. target.url .. "/" .. name
                and request.user == target.username and request.password == target.password)
        end
        if request.method == "GET" then
            downloads = downloads + 1
            local headers = is_dropbox and { ["dropbox-api-result"] = JSON.encode{ rev = rev() } }
                or { etag = '"' .. rev() .. '"' }
            return response(request, 200, headers, read(remote))
        end
        if is_dropbox then
            assert(request.method == "POST" and request.url:match("/files/upload%?")
                and params.autorename == false and params.strict_conflict == true
                and params.mode[".tag"] == "update" and params.mode.update == rev())
        else
            assert(request.method == "PUT" and request.headers["If-Match"] == '"' .. rev() .. '"')
        end
        local uploaded = body(request)
        uploads = uploads + 1
        local changed, err = pcall(writer.exec, writer, "UPDATE vocabulary SET note='unstaged local edit'")
        assert(not changed and err:find("locked", 1, true), "Upload did not hold the local writer lock")
        revision = revision + 1
        if uploads == 1 then
            edit(remote, [[ UPDATE vocabulary SET note='newer server copy', source='new server source' WHERE word='shared'; ]])
            local conflict = '{"error":{".tag":"path","path":{".tag":"conflict","conflict":{".tag":"file"}}}}'
            return response(request, is_dropbox and 409 or 412, nil, is_dropbox and conflict or "stale")
        end
        write(remote, uploaded)
        if uploads == 2 then
            write(sent, uploaded)
            return response(request, 503)
        end
        return response(request, 200)
    end
    local expected = { device = "durable WAL definition", shared = "newer server copy" }
    local first = fixture.run(local_path, nil, target)
    assert(uploads == 2)
    tries = tries + 1
    fixture.expect(sent, expected)
    if not first then
        assert(not io.open(local_path .. ".sync", "rb"))
        fixture.expect(local_path, { device = expected.device })
        assert(fixture.run(local_path, nil, target))
        tries = tries + 1
    end
    local accepted_reads, accepted_writes = downloads, uploads
    assert(fixture.run(local_path, nil, target))
    assert(downloads == accepted_reads + 1 and uploads == accepted_writes + 1)
    writer:close()
    fixture.expect(remote, expected)
    fixture.expect(local_path, expected)
    fixture.expect(local_path .. ".sync", expected)
    assert(not fixture.hasTargetMarker(remote) and not fixture.hasTargetMarker(local_path))
    print(table.concat({ provider, "wal-conflict-accepted-loss", tries, accepted_reads, accepted_writes }, "\t"))
    print(table.concat({ provider, "idempotent-repeat", downloads, uploads }, "\t"))
end

if fixture.mode == "candidate-switch" then
    local expected = { device = "durable WAL definition", shared = "newer server copy" }
    for _, origin in ipairs({ "other-provider", "older-unbound" }) do
        local name = "switch-" .. origin
        local path = fixture.fixture(name, {})
        local remote = fixture.scratch .. "/" .. name .. "-remote.db"
        write(remote, read(fixture.scratch .. "/webdav-remote.db"))
        local ancestor = fixture.scratch .. (origin == "other-provider" and "/webdav-local.db.sync" or "/webdav-remote.db")
        write(path .. ".sync", read(ancestor))
        assert(fixture.hasTargetMarker(path .. ".sync") == (origin == "other-provider"))
        local version, downloads, uploads = "000000001", 0, 0
        http.request = function(request)
            local params = JSON.decode(assert(request.headers["Dropbox-API-Arg"]))
            assert(not request.url:find("?", 1, true))
            assert(request.headers["Authorization"] == "Bearer another-account")
            assert(params.path == "/new-account/" .. name .. ".db")
            if request.method == "GET" then
                downloads = downloads + 1
                return response(request, 200, { ["dropbox-api-result"] = JSON.encode{ rev = version } }, read(remote))
            end
            assert(params.mode[".tag"] == "update" and params.mode.update == version)
            assert(params.autorename == false and params.strict_conflict == true)
            uploads = uploads + 1
            write(remote, body(request))
            version = "000000002"
            return response(request, 200)
        end
        local target = { type = "dropbox", url = "/new-account", password = "another-account" }
        local success = fixture.run(path, nil, target)
        assert(success and downloads == 1 and uploads == 1,
            origin .. ": " .. tostring(success) .. " " .. downloads .. "/" .. uploads .. " "
                .. tostring(fixture.warnings[#fixture.warnings]))
        fixture.expect(path, expected)
        fixture.expect(path .. ".sync", expected)
        fixture.expect(remote, expected)
        assert(fixture.hasTargetMarker(path .. ".sync") and not fixture.hasTargetMarker(remote))
        print(origin .. "\tnew-provider-protected\t" .. downloads .. "\t" .. uploads)
    end
end
