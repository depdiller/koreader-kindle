local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local session = ...
local screen = session.screen

local function top()
    return UIManager:getTopmostVisibleWidget()
end

local function gesture(name, point)
    UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = point, time = time.now() }))
end

local function tap(box)
    gesture("tap", Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) })
end

local function shot(output, name)
    UIManager:forceRePaint()
    screen:shot(output .. "/" .. name .. ".png")
end

local function action(widget, label)
    for _, row in ipairs(widget.layout) do
        for _, button in ipairs(row) do
            if button.text and button.text:find(label, 1, true) == 1 then return button end
        end
    end
    error("Missing Vocabulary action: " .. label)
end

local function dismiss(text)
    local notice = top()
    assert(type(notice.text) == "string" and notice.text:find(text, 1, true), "Missing status: " .. text)
    UIManager:close(notice)
end

local function selectDefinition(popup, first, last)
    UIManager:forceRePaint()
    local textbox = popup.stw_widget.text_widget
    local function point(character)
        local x, y = textbox:_getXYForCharPos(character)
        return Geom:new{ x = textbox.dimen.x + x + 1, y = textbox.dimen.y + y + 3 }
    end
    gesture("hold", point(first))
    if last then gesture("hold_pan", point(last)) end
    gesture("hold_release", point(last or first))
    local menu = top()
    assert(menu ~= popup and menu:getButtonById("save_definition"), "No definition selection menu")
    return menu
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

return {
    top = top,
    gesture = gesture,
    tap = tap,
    shot = shot,
    action = action,
    dismiss = dismiss,
    selectDefinition = selectDefinition,
    replaceQuery = replaceQuery,
}
