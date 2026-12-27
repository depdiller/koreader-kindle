local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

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

return {
    top = top,
    gesture = gesture,
    menuAction = menuAction,
    button = button,
    syncState = syncState,
    notice = notice,
}
