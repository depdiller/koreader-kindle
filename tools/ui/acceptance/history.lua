local UI = require("ui/uimanager")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local time = require("ui/time")
local DocSettings = require("docsettings")
local screen = Device.screen

local assets = os.getenv("KINDLE_UI_DIR")
local dir
if assets then
    dir = assets .. "/acceptance/"
elseif debug.getinfo(1, "S").source:match("^@[^/]+$") then
    dir = "./"
else
    dir = assert(debug.getinfo(1, "S").source:match("^@(.*/)"))
end
local scenarios = dir .. "history/"

local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local function top()
    UI:forceRePaint()
    return assert(UI:getTopmostVisibleWidget())
end
local function gesture(name, pos)
    UI:sendEvent(Event:new("Gesture", {ges = name, pos = pos, time = time.now()}))
end
local function tap(widget)
    local b = assert(widget.dimen)
    gesture("tap", Geom:new{x = b.x + math.floor(b.w/2), y = b.y + math.floor(b.h/2)})
    return top()
end
local function button(dialog, label)
    local grid = dialog.buttontable or dialog.button_table or dialog
    for _, row in ipairs(grid.buttons_layout) do
        for _, b in ipairs(row) do
            if b.text == label then return b end
        end
    end
    error("Missing " .. label)
end
local function bounds(widget)
    local b = assert((widget.movable or widget).dimen)
    assert(b.w > 0 and b.h > 0 and b.x >= 0 and b.y >= 0
        and b.x + b.w <= screen:getWidth() and b.y + b.h <= screen:getHeight(), tostring(b))
    return table.concat({b.x,b.y,b.w,b.h}, ",")
end
local function replace(owner, key, value, action)
    local old = rawget(owner, key)
    owner[key] = value
    local ok, err = xpcall(action, debug.traceback)
    owner[key] = old
    assert(ok, err and err:match("^[^\n]+"))
end
local function book(name)
    local path = output .. "/" .. name .. ".txt"
    local stream = assert(io.open(path, "w"))
    stream:write(name)
    stream:close()
    return path
end
local function clear(base)
    local closing = {}
    for widget in UI:topdown_widgets_iter() do
        if widget == base then break end
        closing[#closing+1] = widget
    end
    for _, widget in ipairs(closing) do
        if UI:isWidgetShown(widget) then UI:close(widget) end
    end
    assert(top() == base)
end

local function fixedCallback(location, kind, callback, repair, label)
    local ok, err = pcall(callback)
    if os.getenv("KINDLE_ACCEPT_SIDE") == "base" then
        local expected = location .. ": attempt to call local '_' (a " .. kind .. " value)"
        assert(not ok and tostring(err):find(expected, 1, true), tostring(err))
        repair(label, expected)
        return false
    end
    assert(ok, err)
    return true
end

local metadata = "assistant.notebook-and-metadata/book-stars-tags-pins"

local controls = {
    UI = UI,
    Device = Device,
    Geom = Geom,
    DocSettings = DocSettings,
    screen = screen,
    dir = dir,
    top = top,
    gesture = gesture,
    tap = tap,
    button = button,
    bounds = bounds,
    replace = replace,
    book = book,
    clear = clear,
    fixedCallback = fixedCallback,
    metadata = metadata,
}

local history = assert(loadfile(scenarios .. "metadata.lua"))(controls)
local picker = assert(loadfile(scenarios .. "book-picker.lua"))(controls)
local notebook = assert(loadfile(scenarios .. "notebook.lua"))(controls)
local artifacts = assert(loadfile(scenarios .. "artifacts.lua"))(controls)
local xray = assert(loadfile(scenarios .. "xray.lua"))(controls)

return function(reader, _, probe, finish, repair)
    local base = top()
    for _, run in ipairs({xray, history, picker, notebook, artifacts}) do
        run(reader, probe, repair)
        clear(base)
    end
    dofile(dir .. "history-standalone.lua")(reader, nil, probe, finish)
end
