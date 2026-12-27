local _ = require("gettext")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function waitForLookup(reader, previous, on_ready, finish)
    local deadline = time.now() + time.s(5)
    local function step()
        local popup = reader.dictionary.dict_window
        if popup and popup ~= previous and UIManager:isWidgetShown(popup) then
            local ok, err = xpcall(on_ready, debug.traceback, popup)
            if not ok then finish(false, err) end
        elseif time.now() >= deadline then
            finish(false, "Dictionary lookup did not open")
        else
            UIManager:scheduleIn(0.05, step)
        end
    end
    step()
end

local function assertOnScreen(box)
    assert(box.x >= 0 and box.y >= 0 and box.w > 0 and box.h > 0
        and box.x + box.w <= Device.screen:getWidth() and box.y + box.h <= Device.screen:getHeight(),
        "Dictionary action extends off screen")
end

local function checkMenuFrame(box, frame)
    local gap = require("kindle_action_layout").frameClearance()
    assert(box.x >= frame.x + gap and box.x + box.w <= frame.x + frame.w - gap,
        "Menu frame merges with the Dictionary's side border")
    local inside = box.y >= frame.y + gap and box.y + box.h <= frame.y + frame.h - gap
    assert(inside or box.y + box.h <= frame.y - gap or box.y >= frame.y + frame.h + gap,
        "Menu crosses the Dictionary's top or bottom border")
end

local function selectDefinition(popup)
    local inner = assert(popup.stw_widget.text_widget)
    -- Character 5 of "A person who reads." is inside the word "person".
    local x, y = inner:_getXYForCharPos(5)
    local point = Geom:new{ x = inner.dimen.x + x, y = inner.dimen.y + y + 3 }
    popup:handleEvent(Event:new("Gesture", { ges = "hold", pos = point, time = time.now() }))
    popup:handleEvent(Event:new("Gesture", { ges = "hold_release", pos = point, time = time.now() }))
    local menu = UIManager:getTopmostVisibleWidget()
    assert(menu ~= popup and menu.getButtonById and menu:getButtonById("lookup_selection")
        and menu:getButtonById("save_definition"), "Definition menu did not open")
    UIManager:forceRePaint()
    local box = menu.movable.dimen
    assertOnScreen(box)
    checkMenuFrame(box, popup.dict_frame.dimen)
    local layout = require("kindle_action_layout")
    for id, icon in pairs({ lookup_selection = "hl.dict", copy_selection = "hl.copy", book_note = "hl.note" }) do
        local button = menu:getButtonById(id)
        if id ~= "book_note" and (id ~= "copy_selection" or Device:hasClipboard()) then assert(button) end
        if button then
            assert(button.icon == icon and button.hold_callback and not button.text)
            assert(button.dimen.w >= layout.target() and button.dimen.h >= layout.target())
        end
    end
    assert(menu:getButtonById("save_definition").text_font_bold)
    local selection = layout.textSelection(inner)
    assert(#selection > 0 and layout.overlapArea(box.x, box.y, box, selection) == 0,
        "Definition menu covers the selected words despite available space")
    return menu
end

local function dismissNotification(text)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.toast and widget.text == text then
            UIManager:close(widget)
            return
        end
    end
    error("Expected Vocabulary notification: " .. text)
end

local function tapBox(box)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap", pos = Geom:new{
            x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2),
        }, time = time.now(),
    }))
end

local function openDictionaryCard(popup)
    local button = assert(popup.button_table:getButtonById("vocabulary"))
    if button.text == _("View card") then return button.callback() end
    if not popup._vocabulary_status_hit then UIManager:forceRePaint() end
    tapBox(assert(popup._vocabulary_status_hit))
end

return {
    waitForLookup = waitForLookup,
    assertOnScreen = assertOnScreen,
    checkMenuFrame = checkMenuFrame,
    selectDefinition = selectDefinition,
    dismissNotification = dismissNotification,
    tapBox = tapBox,
    openDictionaryCard = openDictionaryCard,
}
