-- Run the real patched database, SyncService and Dropbox adapter without a distribution build.
if not arg[1] then
    assert(os.execute([[
        set -eu
        stage=$(mktemp -d)
        trap 'rm -rf "$stage"' EXIT
        mkdir -p "$stage/scratch" "$stage/koreader/patches/kindlehf/vocabulary"
        cp -R addons/modules/kindlehf/vocabulary/storage "$stage/koreader/patches/kindlehf/vocabulary/"
        diff=addons/overrides/vocabbuilder.patch
        sed -n 's|^--- a/\(koreader/.*\.lua\)$|\1|p' "$diff" | while read -r file; do
            mkdir -p "$stage/$(dirname "$file")"
            cp "runtime/kindlehf-v2025.10/$file" "$stage/$file"
        done
        patch -s -f -F 0 -d "$stage" -p1 < "$diff"
        luajit tools/test-storage-sync-contract.lua "$stage"
    ]]) == 0)
    return
end

local completed = false
local function faults(f)
    local localDB = f.fixture("storage-local", { device = "local" }, false, false, true)
    local remote = f.fixture("storage-remote", { shared = "remote" }, false, false, true)
    local cache = localDB .. ".sync"
    f.seedCache(localDB, f.fixture("storage-ancestor", {}, false, false, true))
    local function version(path)
        return f.withDatabase(path, function(conn) return conn:rowexec("PRAGMA user_version") end)
    end
    local versions, bytes = {}, {}
    for i, path in ipairs({localDB, remote, cache}) do
        f.withDatabase(path, function(conn) conn:exec("PRAGMA user_version=" .. (20261214 - i)) end)
        versions[path], bytes[path] = version(path), f.readFile(path)
    end

    local http, downloads, uploads = {}, 0, 0
    f.preload("socket.http", http)
    f.preload("socket", {skip = function(n, ...) return select(n + 1, ...) end})
    f.preload("socketutil", {
        set_timeout = f.noop, reset_timeout = f.noop,
        chainSinkWithProgressCallback = function(sink) return sink end,
    })
    f.preload("document/documentregistry", {})
    f.preload("apps/cloudstorage/dropboxapi", dofile(f.install .. "/frontend/apps/cloudstorage/dropboxapi.lua"))
    local target = {type = "dropbox", url = "/cards", password = "fixture"}
    function http.request(spec)
        if spec.method ~= "GET" then
            uploads = uploads + 1
            error("Unexpected outgoing write")
        end
        assert(spec.url:match("/files/download$") and spec.headers.Authorization == "Bearer fixture")
        assert(spec.sink(bytes[remote]))
        assert(spec.sink(nil))
        downloads = downloads + 1
        return 1, 200, {["dropbox-api-result"] = '{"rev":"000000001"}'}, "200"
    end
    local function rejected()
        local before, start = downloads, #f.warnings
        assert(not f.run(localDB, nil, target, "vocabulary_builder-v2.sqlite3"))
        local logs = table.concat(f.warnings, "\n", start + 1)
        assert(downloads == before + 1 and uploads == 0, logs)
        for path, data in pairs(bytes) do
            assert(version(path) == versions[path] and f.readFile(path) == data, path)
        end
        return logs
    end

    local lfs = require("libs/libkoreader-lfs")
    local attributes, missed = lfs.attributes, false
    lfs.attributes = function(path, field)
        if path == localDB .. ".sync-stage/download" and downloads == 1 then
            assert(f.readFile(path) == bytes[remote])
            missed = true
            return nil, "injected stat failure"
        end
        return attributes(path, field)
    end
    local logs = rejected()
    lfs.attributes = attributes
    assert(missed and logs:find("Vocabulary download does not match server response", 1, true), logs)

    -- Fail after executing the merge inside the live transaction. A failed
    -- explicit rollback must still be followed by close (implicit rollback).
    local open = f.sqlite.open
    f.sqlite.open = function(path, mode)
        local conn = open(path, mode)
        if path ~= localDB or mode ~= "rw" then return conn end
        return setmetatable({
            exec = function(_, sql, ...)
                if sql == "ROLLBACK" then error("injected rollback failure") end
                local result = conn:exec(sql, ...)
                if sql:find("INSERT INTO main.vocabulary", 1, true) then
                    assert(conn:rowexec("SELECT note FROM vocabulary WHERE word='shared'") == "remote")
                    error("injected publication failure")
                end
                return result
            end,
            close = function()
                conn:close()
                error("injected close failure")
            end,
        }, {__index = function(_, name)
            return function(_, ...) return conn[name](conn, ...) end
        end})
    end
    logs = rejected()
    f.sqlite.open = open
    assert(logs:find("injected rollback failure.*injected close failure.*injected publication failure"), logs)
    completed = true
end

-- Supply the extra transport case through the existing fixture helper boundary.
local root = arg[1]
local runtime = "runtime/kindlehf-v2025.10/koreader/"
package.path = runtime .. "?.lua;" .. runtime .. "common/?.lua;" .. package.path
local harness = assert(loadfile("tools/test-vocab-sync.lua"))
harness({
    args = {[0] = "tools/test-vocab-sync.lua", root .. "/koreader", root .. "/scratch", "--transport-faults"},
    transport = faults,
})
assert(completed, "Sync harness did not run storage fault cases")
print("Storage: Dropbox stat and combined rollback/close failures passed")
