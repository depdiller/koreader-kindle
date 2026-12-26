local DataStorage = require("datastorage")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local JSON = require("json")
local LuaSettings = require("luasettings")
local ReaderUI = require("apps/reader/readerui")
local SQ3 = require("lua-ljsqlite3/init")
local UIManager = require("ui/uimanager")
local http = require("socket.http")
local network = require("ui/network/manager")
local time = require("ui/time")

local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local db_path = DataStorage:getSettingsDir() .. "/vocabulary_builder.sqlite3"
local screen = Device.screen
local stages, requests = {}, {}
local endpoint = "http://sync-fixture.invalid"
local deadline = time.now() + time.s(20)
local offline = true

local function top()
    return UIManager:getTopmostVisibleWidget()
end

local function bounds(box)
    assert(box and box.w > 0 and box.h > 0)
    return {box.x, box.y, box.w, box.h}
end

local function frame(name, widget, box)
    assert(UIManager:isWidgetShown(widget), name)
    UIManager:forceRePaint()
    screen:shot(output .. "/" .. name .. ".png")
    stages[#stages + 1] = {name = name, box = bounds(box or widget.dimen), text = widget.text or widget.title}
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

local function copy(from, to)
    local src = io.open(from, "rb")
    if not src then return false end
    local dst = assert(io.open(to, "wb"))
    assert(dst:write(src:read("*a")))
    assert(src:close() and dst:close())
    return true
end

local function snapshot(name)
    local conn = SQ3.open(db_path)
    local ok, err = pcall(conn.exec, conn, "VACUUM INTO '" .. (output .. "/" .. name .. ".sqlite3"):gsub("'", "''") .. "'")
    conn:close()
    assert(ok, err)
end

local function request(spec)
    assert(type(spec) == "table" and spec.url:sub(1, #endpoint) == endpoint)
    assert(spec.user == "fixture-user" and spec.password == "fixture-password")
    local path = spec.url:sub(#endpoint + 1)
    local code
    if spec.method == "PROPFIND" then
        local dirs = path == "/" and {"/first/", "/second/"} or {path}
        local xml = {'<d:multistatus xmlns:d="DAV:">'}
        for _, dir in ipairs(dirs) do
            xml[#xml + 1] = '<d:response><d:href>' .. dir .. '</d:href><d:resourcetype><d:collection/></d:resourcetype></d:response>'
        end
        xml[#xml + 1] = '</d:multistatus>'
        spec.sink(table.concat(xml))
        spec.sink(nil)
        code = 207
    elseif spec.method == "GET" then
        spec.sink(nil)
        code = offline and 503 or 404
    elseif spec.method == "PUT" then
        local file = assert(io.open(output .. "/uploaded.sqlite3", "wb"))
        while true do
            local chunk, err = spec.source()
            assert(not err, err)
            if not chunk then break end
            assert(file:write(chunk))
        end
        assert(file:close())
        code = 204
    else
        error("Unexpected WebDAV method: " .. tostring(spec.method))
    end
    requests[#requests + 1] = {spec.method, path, code}
    return 1, code, {}, tostring(code)
end

local function notice(text, toast)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.text == text and (not not widget.toast) == toast then
            return widget
        end
    end
    error("Expected sync notice: " .. text)
end

local function run(reader)
    G_reader_settings:saveSetting("flash_ui", false)
    LuaSettings:open(DataStorage:getSettingsDir() .. "/cloudstorage.lua"):saveSetting("cs_servers", {{
        name = "Fixture Archive", type = "webdav", address = endpoint, url = "/",
        username = "fixture-user", password = "fixture-password",
    }}):flush()
    assert(package.loaded.vocab_notes.saveDefinition{
        source = JSON.encode{"/books/fixture.epub", "fixture-id", 1, "harbour", "Sync fixture", ""},
        word = "harbour", book_title = "Sync fixture", note = "A safe place for ships.", time = 1700000000,
    })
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
    local function openArchive(menu)
        menuAction(menu, "Fixture Archive")
        local archive = top()
        assert(archive ~= menu)
        return archive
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

    snapshot("before")
    local selector = settings()
    frame("selector", selector)
    local archive = openArchive(selector)
    frame("archive", archive)
    local confirm = chooseFolder(archive, "first")
    frame("confirm-first", confirm, button(confirm, "Choose").dimen)
    gesture("tap", button(confirm, "Cancel").dimen)
    assert(top() == archive and not syncState())
    menuAction(archive, "Long%-press to choose current folder", "hold")
    confirm = top()
    gesture("tap", button(confirm, "Choose").dimen)
    assert(syncState().url == "first" or syncState().url == "/first")
    local failure = notice("Something went wrong when syncing, please check your network connection and try again later.", false)
    frame("failed", failure)
    closeNotice(failure)
    assert(not copy(db_path .. ".sync", output .. "/unexpected.sqlite3"))
    snapshot("after-failure")

    offline = false
    local configured = settings()
    assert(configured.title:find("/first/", 1, true))
    frame("configured", configured, button(configured, "Synchronize now").dimen)
    gesture("tap", button(configured, "Synchronize now").dimen)
    local success = notice("Successfully synchronized.", true)
    frame("success", success, success.frame.dimen)
    closeNotice(success)
    assert(copy(db_path .. ".sync", output .. "/committed.sqlite3"))
    snapshot("after-success")

    configured = settings()
    gesture("tap", button(configured, "Edit").dimen)
    archive = openArchive(top())
    confirm = chooseFolder(archive, "second")
    frame("confirm-second", confirm, button(confirm, "Choose").dimen)
    gesture("tap", button(confirm, "Choose").dimen)
    assert(top() == words and (syncState().url == "second" or syncState().url == "/second"))
    assert(not copy(db_path .. ".sync", output .. "/unexpected.sqlite3"))
    configured = settings()
    assert(configured.title:find("/second/", 1, true))
    frame("configured-after-edit", configured, button(configured, "Delete").dimen)
    gesture("tap", button(configured, "Delete").dimen)
    assert(top() == words and not syncState())
    assert(not copy(db_path .. ".sync", output .. "/unexpected.sqlite3"))
    snapshot("after-delete")
    words:onClose()
    assert(top() == reader and not UIManager:isWidgetShown(words))
    reader:onClose(false)

    local file = assert(io.open(output .. "/sync-ui.json", "w"))
    assert(file:write(JSON.encode{stages = stages, requests = requests, returned = ReaderUI.instance == nil}))
    assert(file:close())
end

local function verify()
    local reader = ReaderUI.instance
    if not reader or top() ~= reader then
        assert(time.now() < deadline, "Reader did not become visible")
        UIManager:scheduleIn(0.05, verify)
        return
    end
    local native_http, connected = http.request, network.willRerunWhenConnected
    http.request = request
    network.willRerunWhenConnected = function() return false end
    local ok, err = xpcall(function()
        for name, loaded in pairs(require("userpatch").execution_status) do assert(loaded, name) end
        screen:shot(output .. "/highlight.png")
        run(reader)
        local file = assert(io.open(output .. "/memory.tsv", "w"))
        file:write("stage\tlua_kib\nreader\t", collectgarbage("count"), "\n")
        file:close()
    end, debug.traceback)
    http.request, network.willRerunWhenConnected = native_http, connected
    if ok then print("KINDLE_UI_TEST_OK") else print(err) end
    UIManager:quit(ok and 0 or 1)
end

UIManager:tickAfterNext(verify)
