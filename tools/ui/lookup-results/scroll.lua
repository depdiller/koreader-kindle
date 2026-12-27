local DictQuickLookup = require("ui/widget/dictquicklookup")
local UIManager = require("ui/uimanager")

local fixture = ...
local await = fixture.await
local gesture = fixture.gesture
local highlight = fixture.highlight
local initial_windows = fixture.initial_windows
local reader = fixture.reader
local record = fixture.record
local shot = fixture.shot
local top = fixture.top

local function checkScroll(surface, scroll)
    local text = assert(scroll.text_widget, "Expected the plain-text scroller")
    local start, first_end = text:getVisibleHeightRatios()
    local box = text.dimen
    local x, y = box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2)
    gesture("swipe", x, y, "north")
    UIManager:forceRePaint()
    local advanced = text:getVisibleHeightRatios()
    gesture("swipe", x, y, "south")
    UIManager:forceRePaint()
    local returned_to_start = text:getVisibleHeightRatios()
    assert(advanced > 0 and returned_to_start == 0, "Swipe did not navigate the " .. surface .. " result")
    record(surface, "state", "swipe", "advances,returns")
    scroll:scrollToBottom()
    UIManager:forceRePaint()
    local bottom_start, bottom = text:getVisibleHeightRatios()
    scroll:scrollToTop()
    UIManager:forceRePaint()
    local returned = text:getVisibleHeightRatios()
    assert(start == 0 and first_end < 1 and bottom_start > 0 and bottom == 1 and returned == 0,
        "The " .. surface .. " result did not scroll through its entire contents")
    record(surface, "state", "scroll", ("%g,%g,%g"):format(start, bottom, returned))
end

local function checkReader(surface)
    local clean = await(function()
        return top() == reader and not highlight.highlight_dialog and not highlight.hold_pos
            and not highlight.selected_text and not highlight.clear_id and not next(reader.view.highlight.temp)
            and #DictQuickLookup.window_list == initial_windows
    end, 2)
    assert(clean, surface .. " did not restore the clean Reader")
    record(surface, "state", "clear", clean)
    shot("result-restored-" .. surface)
end

return checkScroll, checkReader
