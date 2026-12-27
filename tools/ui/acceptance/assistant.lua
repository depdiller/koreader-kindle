local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function tap(x, y)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap", pos = Geom:new{ x = x, y = y }, time = time.now(),
    }))
    UIManager:forceRePaint()
end

local function tapButton(button)
    local box = button.dimen
    tap(box.x + math.floor(box.w / 2), box.y + 2)
end
local function replaceQuery(query)
    local scope = require("koassistant_dialogs").launchArtifactChat
    for index = 1, debug.getinfo(scope, "u").nups do
        local name, original = debug.getupvalue(scope, index)
        if name == "queryChatGPT" then
            debug.setupvalue(scope, index, query)
            return function() debug.setupvalue(scope, index, original) end
        end
    end
    error("Could not install the local KOAssistant request fixture")
end

local screen = Device.screen
local function top()
    UIManager:forceRePaint()
    return assert(UIManager:getTopmostVisibleWidget())
end

local function bounds(box)
    assert(box.w > 0 and box.h > 0 and box.x >= 0 and box.y >= 0
        and box.x + box.w <= screen:getWidth() and box.y + box.h <= screen:getHeight(),
        "Offscreen control " .. tostring(box))
    return table.concat({box.x, box.y, box.w, box.h}, ",")
end

local function layout(dialog)
    assert(top() == dialog)
    local result = {}
    if dialog.movable then result[1] = bounds(dialog.movable.dimen) end
    for _, row in ipairs((dialog.buttontable or dialog.button_table).buttons_layout) do
        for _, b in ipairs(row) do
            local box = b.dimen
            local pos = dialog.cropping_widget and table.concat({box.w, box.h}, ",") or bounds(box)
            result[#result + 1] = (b.text or b.icon or "?") .. "=" .. pos
        end
    end
    assert(#result > 0)
    return (table.concat(result, "|"):gsub("%c", " "))
end

local function named(dialog, label)
    for _, row in ipairs((dialog.buttontable or dialog.button_table).buttons_layout) do
        for _, b in ipairs(row) do
            if b.text == label then return b end
        end
    end
    error("Missing " .. label .. " in " .. layout(dialog))
end

local function editorWidget()
    for widget in UIManager:topdown_widgets_iter() do
        if widget._input_widget then return widget end
    end
    error("No editor")
end

local function closeTo(owner)
    for _ = 1, 8 do
        local widget = top()
        if widget == owner then return end
        assert(UIManager:isWidgetShown(owner) and widget ~= require("apps/reader/readerui").instance)
        UIManager:close(widget)
    end
    error("Did not return to owner")
end

local assets = os.getenv("KINDLE_UI_DIR")
local dir = assets and assets .. "/acceptance/" or debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
local scenarios = dir .. "assistant/"

local controls = {
    Device = Device,
    Event = Event,
    Geom = Geom,
    Size = Size,
    UIManager = UIManager,
    time = time,
    tapButton = tapButton,
    replaceQuery = replaceQuery,
    screen = screen,
    top = top,
    bounds = bounds,
    layout = layout,
    named = named,
    editorWidget = editorWidget,
    closeTo = closeTo,
}

local popupCases = assert(loadfile(scenarios .. "popups.lua"))(controls)
local viewerCases = assert(loadfile(scenarios .. "viewer.lua"))(controls)
local panels = assert(loadfile(scenarios .. "panels.lua"))(controls)
local streams = assert(loadfile(scenarios .. "streams.lua"))(controls)
local composer = assert(loadfile(scenarios .. "composer.lua"))(controls)

return function(reader, point, probe, finish, repair)
    panels(reader, probe)
    popupCases(reader, point, probe, repair)
    viewerCases(reader, probe, repair)
    composer(reader, probe, finish, streams)
end
