local dbg = require("dbg")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local fixture = ...
local assertOnScreen = fixture.lookup.assertOnScreen

local function widgetAction(widget, text)
    for _, row in ipairs(widget.layout) do
        for _, button in ipairs(row) do
            if (button.action_label or button.text) == text and not button.hidden then
                UIManager:forceRePaint()
                assertOnScreen(button.dimen)
                return button
            end
        end
    end
    error("Missing Vocabulary action: " .. text)
end

local function viewerAction(widget, text)
    local source = widget.source_action
    if source and (source.action_label or source.text) == text then return source end
    for _, row in ipairs(widget.buttons_table or widget.buttons) do
        for _, button in ipairs(row) do
            if button.text == text then return button end
        end
    end
    error("Missing reader action: " .. text)
end

local function deleteCard(card)
    card:onShowMenu()
    local menu = UIManager:getTopmostVisibleWidget()
    viewerAction(menu, "Delete").callback()
end

local function tap(x, y)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap", pos = Geom:new{ x = x, y = y }, time = time.now(),
    }))
end

local function vocabularyInputDialog(title)
    for widget in UIManager:topdown_widgets_iter() do
        if widget.title == title and widget.getInputText then return widget end
    end
    error("Missing Vocabulary input dialog: " .. title)
end

local function tapCenter(box)
    tap(box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2))
end

local function tapVocabularyMenuAction(output, phase, button, max_regions)
    UIManager:forceRePaint()
    local updates = {}
    local log, previous_count = dbg.v, UIManager.refresh_count
    UIManager.refresh_count = 0
    dbg.v = function(self, message, update, ...)
        if message == "triggering refresh" then updates[#updates + 1] = update end
        return log(self, message, update, ...)
    end
    local ok, err = pcall(function()
        tapCenter(button.dimen)
        UIManager:forceRePaint()
    end)
    dbg.v, UIManager.refresh_count = log, previous_count
    assert(ok, err)
    local metrics = assert(io.open(output .. "/vocabulary-actions-" .. phase .. ".tsv", "w"))
    metrics:write("mode\tx\ty\tw\th\n")
    local modes = {}
    for _, update in ipairs(updates) do
        local region = update.region
        metrics:write(("%s\t%d\t%d\t%d\t%d\n"):format(update.mode, region.x, region.y, region.w, region.h))
        modes[#modes + 1] = update.mode
    end
    metrics:close()
    local expected = phase .. " should repaint only the final state. Updates: " .. table.concat(modes, ", ")
    assert(#modes > 0 and #modes <= (max_regions or 1), expected)
    for _, mode in ipairs(modes) do assert(mode == "ui", expected) end
end

local function turnOffVocabularyContext(reader, output)
    reader:handleEvent(Event:new("ShowVocabBuilder"))
    local words = UIManager:getTopmostVisibleWidget()
    UIManager:forceRePaint()
    local hamburger = words.title_bar.left_button
    for _, enabled in ipairs({ true, false }) do
        tap(hamburger.dimen.x + hamburger.padding_left + math.floor(hamburger.width / 2),
            hamburger.dimen.y + hamburger.padding_top + math.floor(hamburger.height / 2))
        local menu = UIManager:getTopmostVisibleWidget()
        local context = menu.buttontable.buttons_layout[1][1]
        assert(context.text == "Save context")
        assert(context.checked_func() == enabled, "Save context menu shows the wrong setting")
        if enabled then
            tapVocabularyMenuAction(output, "context-off", context)
            assert(UIManager:getTopmostVisibleWidget() == words and not words._actions_menu
                and G_reader_settings:readSetting("vocabulary_builder").with_context == false,
                "Tapping Save context did not turn off capture of surrounding text")
        else
            menu:onClose()
        end
    end
    UIManager:close(words)
end

return {
    widgetAction = widgetAction,
    viewerAction = viewerAction,
    deleteCard = deleteCard,
    tap = tap,
    vocabularyInputDialog = vocabularyInputDialog,
    tapCenter = tapCenter,
    tapVocabularyMenuAction = tapVocabularyMenuAction,
    turnOffVocabularyContext = turnOffVocabularyContext,
}
