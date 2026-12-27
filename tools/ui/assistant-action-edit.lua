-- Exercise UI-created actions and the real offline request builder in a cold second process.
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local screen = require("device").screen

local phase = assert(os.getenv("KINDLE_ACTION_EDIT_PHASE"))
local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local log = assert(io.open(output .. "/" .. phase .. ".tsv", "w"))
local deadline = time.now() + time.s(30)

local function record(...)
    local fields = {}
    for i = 1, select("#", ...) do fields[i] = tostring(select(i, ...)) end
    log:write(table.concat(fields, "\t"), "\n")
    log:flush()
end

local function find(title)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.title and widget.title:find(title, 1, true) == 1 then return widget end
    end
    error("Missing " .. title)
end

local function button(dialog, label, prefix)
    for _, row in ipairs((dialog.button_table or dialog.buttontable).buttons_layout) do
        for _, item in ipairs(row) do
            if (not prefix and item.text == label) or (prefix and item.text:find(label, 1, true) == 1) then
                return item
            end
        end
    end
    error(dialog.title .. ": missing " .. label)
end

local function gesture(widget, kind)
    UIManager:forceRePaint()
    local box = widget.dimen
    local x, y = box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2)
    assert(x >= 0 and x < screen:getWidth() and y >= 0 and y < screen:getHeight(), "Gesture target is off-screen")
    UIManager:sendEvent(Event:new("Gesture", { ges = kind, pos = Geom:new{ x = x, y = y }, time = time.now() }))
    record("input", kind, (widget.text or "menu row"):match("[^\n]+"), x, y)
end

local function tap(dialog, label, prefix)
    gesture(button(dialog, label, prefix), "tap")
end

local function menu_item(menu, predicate)
    for index, value in ipairs(menu.item_table) do
        if predicate(value) then
            menu:switchItemTable(menu.title, menu.item_table, index)
            for _, item in ipairs(menu.item_group) do
                if item.idx == index then return item end
            end
        end
    end
    error("Action missing from the rendered menu")
end

local function notice(text)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.text == text then
            record("notice", widget.text)
            UIManager:close(widget)
            return
        end
    end
    error("Missing notice: " .. text)
end

local assets = os.getenv("KINDLE_UI_DIR") or debug.getinfo(1, "S").source:match("^@(.+)/") or "."
local dir = assets .. "/assistant-action-edit/"

local controls = {
    Event = Event,
    Geom = Geom,
    UIManager = UIManager,
    time = time,
    screen = screen,
    output = output,
    record = record,
    find = find,
    button = button,
    gesture = gesture,
    tap = tap,
    menu_item = menu_item,
    notice = notice,
}

local write_action, read_action = assert(loadfile(dir .. "custom.lua"))(controls)
local write_pinned_actions, read_pinned_action = assert(loadfile(dir .. "pinned.lua"))(controls)

local function verify()
    local reader = ReaderUI.instance
    if not reader or UIManager:getTopmostVisibleWidget() ~= reader then
        assert(time.now() < deadline, "Reader did not become visible")
        UIManager:scheduleIn(0.05, verify)
        return
    end
    local ok, err = xpcall(function()
        for name, loaded in pairs(require("userpatch").execution_status) do assert(loaded, name) end
        local plugin = assert(reader.koassistant)
        local pinned = os.getenv("KINDLE_ACTION_EDIT_SCENARIO") == "pinned"
        if phase == "write" then
            if pinned then write_pinned_actions(plugin) else write_action(plugin) end
        else
            if pinned then read_pinned_action(reader, plugin) else read_action(reader, plugin) end
        end
        log:close()
        reader:onClose(false)
    end, debug.traceback)
    if not ok then
        print(err)
    elseif phase == "write" then
        print("ACTION_EDIT_WRITE_OK")
    else
        print("KINDLE_UI_TEST_OK")
    end
    UIManager:quit(ok and 0 or 1)
end

UIManager:tickAfterNext(verify)
