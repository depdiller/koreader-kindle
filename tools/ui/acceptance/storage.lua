local DataStorage = require("datastorage")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local JSON = require("json")
local LuaSettings = require("luasettings")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")
local http = require("socket.http")
local network = require("ui/network/manager")
local time = require("ui/time")

local db_path = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"
local endpoint = "http://sync-fixture.invalid"
local function top()
    return UIManager:getTopmostVisibleWidget()
end

local function gesture(kind, box)
    local pos = Geom:new{x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2)}
    UIManager:sendEvent(Event:new("Gesture", {ges = kind, pos = pos, time = time.now()}))
    UIManager:forceRePaint()
end

local function menuAction(menu, text, kind)
    UIManager:forceRePaint()
    for _, item in ipairs(assert(menu.item_group)) do
        if item.entry.text:match("^%s*" .. text .. "$") then
            gesture(kind or "tap", item[1].dimen)
            return
        end
    end
    error("Missing cloud menu action: " .. text)
end

local function button(dialog, text)
    for _, row in ipairs(dialog.buttontable.buttons_layout) do
        for _, item in ipairs(row) do
            if item.text == text then
                return item
            end
        end
    end
    error("Missing cloud dialog action: " .. text)
end

local function syncState()
    return G_reader_settings:readSetting("vocabulary_builder").server
end

local function notice(text, toast)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.text == text and (not not widget.toast) == toast then
            return widget
        end
    end
    error("Expected sync notice: " .. text)
end


local function progress()
    local conn = SQ3.open(db_path)
    local counts = conn:rowexec("SELECT review_count || '/' || streak_count FROM vocabulary WHERE word='harbour'")
    conn:close()
    return counts
end

local function cacheHeader()
    local file = io.open(db_path .. ".sync", "rb")
    if not file then return nil end
    local bytes = file:read(15)
    file:close()
    return bytes
end

local function consume(spec)
    local chunks = {}
    for chunk in spec.source do chunks[#chunks + 1] = chunk end
    return table.concat(chunks)
end

local function run(reader, probe)
    G_reader_settings:saveSetting("flash_ui", false)
    LuaSettings:open(DataStorage:getSettingsDir() .. "/cloudstorage.lua"):saveSetting("cs_servers", {{
        name = "Web Archive", type = "webdav", address = endpoint, url = "/",
        username = "fixture-user", password = "fixture-password",
    }, {
        name = "Cloud Archive", type = "dropbox", address = "", url = "/", password = "fixture-token",
    }}):flush()
    assert(package.loaded.vocab_notes.saveDefinition{
        source = JSON.encode{"/books/fixture.epub", "fixture-id", 1, "harbour", "Sync fixture", ""},
        word = "harbour", book_title = "Sync fixture", note = "A safe place for ships.", time = 1700000000,
    })

    local conn = SQ3.open(db_path)
    conn:exec("UPDATE vocabulary SET review_count=5, streak_count=3 WHERE word='harbour'")
    conn:close()
    assert(progress() == "5/3")
    reader:handleEvent(Event:new("ShowVocabBuilder"))
    local words = top()
    assert(words ~= reader)
    local function settings()
        assert(top() == words)
        words:onShowMenu()
        UIManager:forceRePaint()
        gesture("tap", assert(top():getButtonById("cloud_sync")).dimen)
        return top()
    end
    local function chooseFolder(archive, name)
        menuAction(archive, name .. "/")
        menuAction(archive, "Long%-press to choose current folder", "hold")
        assert(top().title:find(name, 1, true))
        return top()
    end
    local function closeNotice(widget)
        UIManager:close(widget)
        UIManager:forceRePaint()
        assert(top() == words)
    end

    local function tap(dialog, text)
        UIManager:forceRePaint()
        gesture("tap", button(dialog, text).dimen)
    end
    local function reset()
        words:onShowMenu()
        tap(top(), "Reset all progress")
        local confirm = top()
        assert(confirm.text == "Reset progress of all words?")
        return confirm
    end
    local confirm = reset()
    probe("vocabulary.sync-settings/target-chooser-settings-and-confirmations", "reset-prompt", confirm.text)
    local function answer(dialog, text)
        local group = dialog.movable[1][1]
        tap({ buttontable = group[#group] }, text)
        assert(top() == words)
    end
    answer(confirm, "Cancel")
    assert(progress() == "5/3")
    probe("vocabulary.sync-settings/target-chooser-settings-and-confirmations", "reset-cancelled", progress())
    answer(reset(), "Reset")
    assert(progress() == "0/0")
    probe("vocabulary.sync-settings/target-chooser-settings-and-confirmations", "reset-applied", progress())

    local attempt, uploaded, requestError = 0, {}, nil
    local function request(spec)
        local dropbox = spec.url:find("dropboxapi.com/", 1, true)
        if dropbox then
            assert(spec.headers.Authorization == "Bearer fixture-token")
        else
            assert(spec.url:sub(1, #endpoint) == endpoint and spec.user == "fixture-user"
                and spec.password == "fixture-password")
        end
        local code, body
        if spec.url:match("/list_folder$") then
            local path = JSON.decode(consume(spec)).path
            assert(path == "" or path == "/cards")
            body = path == "" and '{"entries":[{".tag":"folder","name":"cards","path_display":"/cards"}]}'
                or '{"entries":[]}'
            code = 200
        elseif spec.method == "PROPFIND" then
            body = '<d:multistatus xmlns:d="DAV:"><d:response><d:href>/cards/</d:href>'
                .. '<d:resourcetype><d:collection/></d:resourcetype></d:response></d:multistatus>'
            code = 207
        else
            local path = dropbox and JSON.decode(spec.headers["Dropbox-API-Arg"]).path
                or spec.url:sub(#endpoint + 1)
            assert(syncState().type == (dropbox and "dropbox" or "webdav"), path)
            local target = "/cards/vocabulary_builder-v2.sqlite3"
            if spec.method == "GET" then
                assert(path == target or path == "/cards/vocabulary_builder.sqlite3", path)
                attempt = attempt + 1
                if attempt == 1 then
                    assert(dropbox and path == target)
                    code = 503
                elseif dropbox then
                    if attempt == 2 then
                        assert(path == target)
                        -- Hold the real download open before delivering any status or bytes.
                        require("socket").sleep(0.35)
                        assert(top() == words and #uploaded == 0 and not cacheHeader())
                        probe("vocabulary.sync-settings/failure-and-progress-notifications", "download-pending", path)
                    end
                    code, body = 409, '{"error":{".tag":"path","path":{".tag":"not_found"}}}'
                else
                    code = 404
                end
            else
                assert(path == target and spec.method == (dropbox and "POST" or "PUT"))
                local bytes = consume(spec)
                assert(bytes:sub(1, 15) == "SQLite format 3")
                uploaded[#uploaded + 1] = syncState().type
                code = dropbox and 200 or 204
            end
        end
        if spec.sink then
            if body then spec.sink(body) end
            spec.sink(nil)
        end
        return 1, code, {}, tostring(code)
    end
    http.request = function(spec)
        local ok, result, code, headers, status = xpcall(function() return request(spec) end, debug.traceback)
        if not ok then requestError = result:match("^[^\n]+"); error(result) end
        return result, code, headers, status
    end
    local function choose(menu, name, cancel)
        menuAction(menu, name)
        local archive = top()
        local dialog = chooseFolder(archive, "cards")
        assert(dialog.title:find("cards", 1, true))
        if cancel then
            probe("vocabulary.sync-settings/target-chooser-settings-and-confirmations", "dropbox-confirm", dialog.title:gsub("%s+", " "))
            tap(dialog, "Cancel")
            assert(top() == archive and not syncState())
            menuAction(archive, "Long%-press to choose current folder", "hold")
            dialog = top()
        elseif name == "Web Archive" then
            assert(syncState().type == "dropbox" and cacheHeader())
            probe("vocabulary.sync-settings/target-chooser-settings-and-confirmations", "confirm-webdav-switch", dialog.title:gsub("%s+", " "))
        else
            assert(syncState().type == "webdav" and cacheHeader())
            probe("vocabulary.sync-settings/target-chooser-settings-and-confirmations", "confirm-dropbox-switch", dialog.title:gsub("%s+", " "))
        end
        tap(dialog, "Choose")
        assert(not requestError, requestError)
        assert(syncState().name == name and syncState().url:match("^/?cards$"))
    end
    choose(settings(), "Cloud Archive", true)
    assert(attempt == 1 and not cacheHeader() and #uploaded == 0)
    local failure = notice("Something went wrong when syncing, please check your network connection and try again later.", false)
    probe("vocabulary.sync-settings/failure-and-progress-notifications", "dropbox-failure", failure.text)
    closeNotice(failure)
    local function sync(dialog, count)
        tap(dialog, "Synchronize now")
        assert(not requestError, requestError)
        local success = notice("Successfully synchronized.", true)
        assert(#uploaded == count and uploaded[count] == syncState().type)
        assert(cacheHeader() == "SQLite format 3" and progress() == "0/0")
        return success
    end
    local configured = settings()
    assert(configured.title:find("(Dropbox)", 1, true))
    probe("vocabulary.sync-settings/target-chooser-settings-and-confirmations", "dropbox-selected", configured.title:gsub("%s+", " "))
    local success = sync(configured, 1)
    probe("vocabulary.sync-settings/failure-and-progress-notifications", "dropbox-retry", success.text)
    closeNotice(success)
    local function switch(name, provider)
        tap(settings(), "Edit")
        choose(top(), name)
        assert(top() == words and not cacheHeader() and progress() == "0/0")
        local dialog = settings()
        assert(dialog.title:find(provider, 1, true) and dialog.title:find("/cards/", 1, true))
        return dialog
    end
    configured = switch("Web Archive", "(WebDAV)")
    probe("vocabulary.sync-settings/target-chooser-settings-and-confirmations", "switch-webdav", configured.title:gsub("%s+", " "))
    success = sync(configured, 2)
    probe("vocabulary.sync-settings/failure-and-progress-notifications", "webdav-success", success.text)
    closeNotice(success)
    configured = switch("Cloud Archive", "(Dropbox)")
    probe("vocabulary.sync-settings/target-chooser-settings-and-confirmations", "switch-dropbox", configured.title:gsub("%s+", " "))
    tap(configured, "Delete")
    assert(top() == words and not syncState() and not cacheHeader() and progress() == "0/0")
    probe("vocabulary.sync-settings/target-chooser-settings-and-confirmations", "target-deleted", tostring(syncState()))
    words:onClose()
    assert(top() == reader and not UIManager:isWidgetShown(words))
end

return function(reader, point, probe, finish)
    local original, connected, online = http.request, network.willRerunWhenConnected, network.willRerunWhenOnline
    network.willRerunWhenConnected = function() return false end
    network.willRerunWhenOnline = network.willRerunWhenConnected
    local ok, err = xpcall(function() run(reader, probe) end, debug.traceback)
    http.request, network.willRerunWhenConnected, network.willRerunWhenOnline = original, connected, online
    finish(ok, err)
end
