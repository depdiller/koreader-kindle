local context = ...
local DB = context.DB
local expect = context.expect
local fs = context.fs
local install = context.install
local noop = context.noop
local preload = context.preload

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
local callbacks = {}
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
        if callbacks.defer then callbacks.rerun = callback end
        return callbacks.defer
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
    local staging_before = fs.active_staging
    SyncService.sync(target or server, local_file, merge or DB.onSync, false, function(path, sync_files, merge_db, confirmed_target, legacy_target)
        synced = DB.withSyncFiles(path, sync_files, merge_db, confirmed_target, legacy_target)
    end, remote_name)
    assert(fs.active_staging == staging_before, "scope did not remove temporary databases")
    return synced
end

return readFile, writeFile, basename, messages, server, transport, run, SyncService, callbacks
