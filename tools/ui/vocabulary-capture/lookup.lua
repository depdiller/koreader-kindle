local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local session = ...
local endTest = session.endTest
local top = session.gestures.top
local reader = session.reader
local screen = session.screen

local function waitForLookup(previous, word, callback)
    local deadline = time.now() + time.s(8)
    local function step()
        local popup = reader.dictionary.dict_window
        if popup and popup ~= previous and UIManager:isWidgetShown(popup) then
            local ok, err = xpcall(function()
                assert(popup.lookupword == word, "Unexpected article: " .. tostring(popup.lookupword))
                callback(popup)
            end, debug.traceback)
            if not ok then endTest(false, err) end
        elseif time.now() >= deadline then
            endTest(false, "Dictionary lookup did not open: " .. word)
        else
            UIManager:scheduleIn(0.05, step)
        end
    end
    step()
end

local function bookLookup(word, callback)
    UIManager:forceRePaint()
    for y = 8, math.min(450, screen:getHeight() / 2), 5 do
        for x = 8, screen:getWidth() - 8, 8 do
            local point = Geom:new{ x = x, y = y }
            local page = reader.view:screenToPageTransform(point)
            local result = page and reader.document:getWordFromPosition(page, true)
            if result and result.word == word then
                reader.highlight:onHold(nil, { pos = point })
                local selection = assert(reader.highlight.selected_text)
                assert(selection.text == word)
                local previous = reader.dictionary.dict_window
                reader.dictionary:onLookupWord(word, true, nil, reader.highlight)
                waitForLookup(previous, word, function(popup) callback(popup, selection) end)
                return
            end
        end
    end
    error("Could not find fixture word " .. word)
end

local function followLink(popup, word, callback)
    -- Exercise the hyperlink callback installed in the native StarDict HTML viewer.
    local html = popup.text_widget.htmlbox_widget
    local box = html.dimen
    assert(html.html_link_tapped_callback)({ uri = "bword://" .. word,
        x0 = box.x, y0 = box.y, x1 = box.x + 30, y1 = box.y + 20 })
    waitForLookup(popup, word, callback)
end

local function add(popup)
    local button = assert(popup.button_table:getButtonById("vocabulary"))
    assert(button.text == "Add to Vocabulary")
    button.callback()
    local comparison = top()
    if comparison.comparison then comparison.button_table:getButtonById("add_new_card").callback() end
end

return {
    waitForLookup = waitForLookup,
    bookLookup = bookLookup,
    followLink = followLink,
    add = add,
}
