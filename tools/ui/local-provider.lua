-- Query the installed dispatcher against a local recording handler. No credentials or network.
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local screen = require("device").screen
local time = require("ui/time")
local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local log = assert(io.open(output .. "/auth.tsv", "w"))
local deadline = time.now() + time.s(30)
local function record(...)
    local row = {}
    for i = 1, select("#", ...) do row[i] = tostring(select(i, ...)) end
    log:write(table.concat(row, "\t"), "\n")
    log:flush()
end
local function rect(name, box)
    record("box", name, box.x, box.y, box.w, box.h)
end
local function shot(name, widget)
    UIManager:forceRePaint()
    screen:shot(output .. "/" .. name .. ".png")
    record("scene", name, widget.item_group and widget.title_bar.title_widget.text or widget.title)
    rect("frame", (widget.dialog_frame or widget).dimen)
    if widget._input_widget and widget:isKeyboardVisible() then
        rect("keyboard", widget._input_widget.keyboard.dimen)
    end
end
local function tap(name, widget)
    local box = widget.dimen
    rect(name, box)
    local x, y = box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2)
    record("tap", name, x, y)
    UIManager:sendEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{ x = x, y = y }, time = time.now() }))
end
local function find(title)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.title and widget.title:find(title, 1, true) == 1 then return widget end
    end
    error("Missing " .. title)
end
local function action(dialog, label)
    for _, row in ipairs((dialog.button_table or dialog.buttontable).buttons_layout) do
        for _, b in ipairs(row) do
            if b.text == label then return b end
        end
    end
    error("Missing button " .. label)
end
local function notice(text)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.text == text then
            record("notice", widget.text)
            UIManager:close(widget)
            return
        end
    end
    error("Missing notice " .. text)
end
local function snapshot(plugin, name)
    local f = assert(io.open(plugin.settings_file, "rb"))
    local bytes = f:read("*a")
    f:close()
    local out = assert(io.open(output .. "/" .. name .. ".lua", "wb"))
    assert(out:write(bytes))
    assert(out:close())
    return assert(dofile(plugin.settings_file))
end

local function dispatch(plugin)
    local settings = require("luasettings"):open(plugin.settings_file)
    local providers = settings:readSetting("features").custom_providers
    assert(#providers == 2)
    local labels = {}
    for _, item in ipairs(plugin:buildApiKeysMenu()) do
        if item.text:find("★ ", 1, true) == 1 then table.insert(labels, item.text) end
    end
    record("keys", unpack(labels))
    local query = require("koassistant_gpt_query").query
    local handler = require("koassistant_api.custom_openai")
    local original, calls = handler.query, 0
    handler.query = function(_, history, config)
        assert(history[1].content == "local test" and not config.api_key)
        calls = calls + 1
        record("request", config.provider, config.base_url)
        return "offline-response"
    end
    local ok, err = pcall(function()
        for _, provider in ipairs(providers) do
            local response = query({{ role = "user", content = "local test" }},
                { provider = provider.id, model = "fixture-model" }, nil, settings)
            record("response", provider.id, provider.api_key_required, calls, response)
        end
    end)
    handler.query = original
    assert(ok, err)
end

local function run(reader)
    for name, loaded in pairs(require("userpatch").execution_status) do assert(loaded, name) end
    local plugin = assert(reader.koassistant)
    snapshot(plugin, "initial")
    plugin:showLocalProviderPresets()
    local picker = find("Select local provider")
    shot("picker", picker)
    tap("lm-studio", picker.buttontable.buttons_layout[1][1])
    local form = find("Add: LM Studio")
    assert(form:getFields()[2] == "http://localhost:1234/v1/chat/completions")
    shot("preset", form)
    tap("add", action(form, "Add"))
    notice("Added provider: LM Studio")
    snapshot(plugin, "saved")
    plugin:showAddCustomProviderDialog()
    local manual = find("Add Custom Provider")
    manual.input_fields[1]:setText("Manual")
    manual.input_fields[2]:setText("http://localhost:1234/v1/chat/completions")
    shot("manual", manual)
    tap("add", action(manual, "Add"))
    notice("Added provider: Manual")
    snapshot(plugin, "both")
    dispatch(plugin)
    assert(UIManager:getTopmostVisibleWidget() == reader)
    UIManager:forceRePaint()
    screen:shot(output .. "/assistant-settings.png")
    log:close()
    reader:onClose(false)
end

local task
local function verify()
    if not task then
        local reader = ReaderUI.instance
        if not reader or UIManager:getTopmostVisibleWidget() ~= reader then
            assert(time.now() < deadline, "Reader did not become visible")
            UIManager:scheduleIn(0.05, verify)
            return
        end
        task = coroutine.create(function() run(reader) end)
    end
    local ok, err = coroutine.resume(task)
    if ok and coroutine.status(task) == "suspended" then
        UIManager:tickAfterNext(verify)
        return
    end
    if not ok then print(debug.traceback(task, err)) else print("KINDLE_UI_TEST_OK") end
    UIManager:quit(ok and 0 or 1)
end
UIManager:tickAfterNext(verify)
