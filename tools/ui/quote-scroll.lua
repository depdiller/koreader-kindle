local dbg = require("dbg")
local Device = require("device")
local Detector = require("device/gesturedetector")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Math = require("optmath")
local time = require("ui/time")
local UIManager = require("ui/uimanager")

local QuoteScroll = {}

local function send(gesture)
    UIManager:sendEvent(Event:new("Gesture", gesture))
    UIManager:forceRePaint()
end

local function drag(area, points, duration)
    local detector = Detector:new{
        input = { main_finger_slot = 0, setTimeout = function() end, clearTimeout = function() end },
        screen = Device.screen, clock_id = 1, active_contacts = {}, previous_tap = {}, contact_count = 0,
    }
    local tev = { slot = 0, id = 1 }
    local start_time = time.now()
    local events = {}
    for i, point in ipairs(points) do
        tev.x, tev.y = area.x + point[1], area.y + point[2]
        tev.timev = start_time + time.ms(Math.round(duration * (i - 1) / (#points - 1)))
        if i == #points then tev.id = -1 end
        for _, gesture in ipairs(detector:feedEvent{ tev }) do
            send(gesture)
            events[gesture.ges] = true
            if point.after then point.after() end
        end
    end
    assert(detector.contact_count == 0)
    return events
end

local function htmlOffset(scroll)
    local html = scroll.htmlbox_widget
    return Math.round(scroll.v_scroll_bar.low * html.dimen.h * html.page_count)
end

local function captureRefresh(action)
    UIManager:forceRePaint()
    local log, previous_count = dbg.v, UIManager.refresh_count
    local updates = {}
    dbg.v = function(self, message, update, ...)
        if message == "triggering refresh" then updates[#updates + 1] = update end
        return log(self, message, update, ...)
    end
    -- Exercise the page-refresh threshold where a regional partial would flash.
    UIManager.refresh_count = math.max(0, UIManager.FULL_REFRESH_COUNT - 2)
    local ok, err = pcall(function()
        action()
        UIManager:forceRePaint()
    end)
    dbg.v, UIManager.refresh_count = log, previous_count
    assert(ok, err)
    return updates
end

function QuoteScroll.checkWindow(open, owner, output, trigger)
    local open_updates = captureRefresh(open)
    local viewer = UIManager:getTopmostVisibleWidget()
    assert(viewer ~= owner and UIManager:isWidgetShown(owner), "The window did not open")
    local area = viewer.frame.dimen:copy()
    Device.screen:shot(output .. "-open.png")
    local close_updates = captureRefresh(function() viewer:onClose() end)
    assert(UIManager:getTopmostVisibleWidget() == owner, "Closing the window did not restore its owner")
    Device.screen:shot(output .. "-close.png")
    local metrics = assert(io.open(output .. ".tsv", "w"))
    metrics:write("phase\tmode\tx\ty\tw\th\n")
    for _, phase in ipairs({ { "open", open_updates }, { "close", close_updates } }) do
        for _, update in ipairs(phase[2]) do
            local region = update.region
            metrics:write(("%s\t%s\t%d\t%d\t%d\t%d\n"):format(phase[1], update.mode,
                region.x, region.y, region.w, region.h))
        end
    end
    metrics:close()
    -- KOReader may draw button feedback before it opens the viewer.
    local feedback = open_updates[1]
    if trigger and feedback and feedback.mode == "fast" and trigger:contains(feedback.region) then
        table.remove(open_updates, 1)
    end
    for _, phase in ipairs({ { "opening", open_updates }, { "closing", close_updates } }) do
        local updates = phase[2]
        assert(#updates == 1 and updates[1].mode == "ui" and updates[1].region == area,
            phase[1] .. " the window must refresh its frame once without flashing")
    end
end

function QuoteScroll.check(viewer, scroll)
    local text = scroll.text_widget
    local function position()
        return text and text.virtual_line_num or htmlOffset(scroll)
    end
    local function toTop()
        if text then scroll:scrollToTop() else scroll:scrollToRatio(0) end
        UIManager:forceRePaint()
    end
    UIManager:forceRePaint()
    local area = scroll.dimen:copy()
    local x, y = math.floor(area.w / 2), math.floor(area.h * 0.6)
    local pan_threshold = Device.screen:scaleByDPI(35)
    -- The first move must start the pan even when the quote viewport is short.
    local distance = math.max(math.floor(area.h / 3), 2 * pan_threshold)
    local first = text and 1 or 0
    local function displacement(pixels)
        return text and Math.round(pixels / scroll:getLineHeight()) or pixels
    end
    local log = dbg.v
    local ok, err = xpcall(function()
        for _, slow in ipairs({ false, true }) do
            toTop()
            local updates = 0
            dbg.v = function(self, message, update, ...)
                if message == "triggering refresh" then
                    assert(update.mode == "ui" or update.mode == "fast", "Unexpected flash while dragging")
                    if update.region == area then
                        assert(update.mode == "ui", "The quote needs a grayscale refresh")
                        updates = updates + 1
                    else
                        assert(viewer.button_table and viewer.button_table.dimen:contains(update.region),
                            "Drag refreshed outside the quote and its navigation buttons")
                    end
                end
                return log(self, message, update, ...)
            end
            local events = drag(area, {
                { x, y },
                { x, y - math.floor(distance * 0.55), after = function()
                    assert(position() > first and updates == 1, "Quote did not follow the finger")
                end },
                { x, y - math.floor(distance * 0.7) },
                { x, y - distance },
            }, slow and 1100 or 300)
            assert(events.pan and events[slow and "pan_release" or "swipe"], "Unexpected gesture sequence")
            assert(position() == first + displacement(distance), "Quote lost the release position")
            dbg.v = log
        end
        toTop()
        dbg.v = function(self, message, ...)
            assert(message ~= "triggering refresh", "A short diagonal flashed the screen")
            return log(self, message, ...)
        end
        -- Cross the detector threshold before lifting, even in a short text viewport.
        local diagonal_y = math.max(distance, Device.screen:scaleByDPI(70))
        local diagonal_x = math.floor(diagonal_y * 0.8)
        local angled = drag(area, {
            { x, y }, { x + math.floor(diagonal_x * 0.65), y - math.floor(diagonal_y * 0.65) },
            { x + diagonal_x, y - diagonal_y },
        }, 300)
        assert(angled.swipe and position() == first, "A short diagonal unexpectedly scrolled the quote")
        dbg.v = log

        -- Finish above the quote after hitting the scrollbar with the same contact.
        toTop()
        local bar = assert(scroll.v_scroll_bar.touch_dimen)
        local bar_x = bar.x - area.x + math.floor(bar.w / 2)
        local start_x = bar_x + (bar_x < x and 1 or -1) * math.floor(area.w * 0.1)
        local first_y = y - pan_threshold
        local events = drag(area, { { start_x, y }, { start_x, first_y },
            { bar_x, math.floor(first_y / 2) }, { bar_x, -5 } }, 1100)
        assert(events.pan and events.pan_release and position() == first + displacement(y + 5),
            "A drag that left the quote was lost or taken over by the scrollbar")
        assert(UIManager:isWidgetShown(viewer), "Dragging dismissed the quote window")

        if text then
            scroll:scrollToBottom()
            local last = position()
            text:scrollLines(-3)
            scroll:updateScrollBar()
            scroll:scrollText(1)
            assert(position() == last, "The last page went past the end of the quote")
            local step = scroll:getLineHeight() * 2
            drag(area, { { x, y }, { x, y + step, after = function()
                assert(position() == last - 2, "A drag from the last page jumped")
            end }, { x, y } }, 650)
            assert(position() == last, "Reversing the drag lost the last position")
        end
        toTop()
        UIManager:setIgnoreTouchInput(true)
        local dragged, err = pcall(drag, area, {
            { x, y }, { x, y - pan_threshold }, { x, y - math.max(distance, pan_threshold + 1) },
        }, 1100)
        UIManager:setIgnoreTouchInput(false)
        assert(dragged, err)
        assert(position() == first, "A quote scrolled while touch input was disabled")
    end, debug.traceback)
    dbg.v = log
    assert(ok, err)
end

function QuoteScroll.checkHtmlSelection(viewer)
    local scroll = viewer.scroll_text_w
    local html = scroll.htmlbox_widget
    local area = html.dimen
    local height = area.h
    local offset = math.floor(height * 0.6)
    scroll:scrollToRatio((offset + height / 2) / (height * html.page_count))
    assert(htmlOffset(scroll) == offset)
    UIManager:forceRePaint()
    local selectText = viewer.handleTextSelection
    local selected
    viewer.handleTextSelection = function(_, text) selected = text end
    local ok, err = xpcall(function()
        for number = 1, 2 do
            local page = html.document:openPage(number)
            local lines = page:getPageText()
            page:close()
            local top = height * (number - 1) - offset
            local point, last, expected
            for _, line in ipairs(lines) do
                if line.y0 + top >= 0 and line.y1 + top < height and #line >= 2 then
                    local function center(word)
                        return Geom:new{
                            x = area.x + math.floor((word.x0 + word.x1) / 2),
                            y = area.y + top + math.floor((line.y0 + line.y1) / 2),
                        }
                    end
                    point, last = center(line[1]), center(line[2])
                    expected = line[1].word .. " " .. line[2].word
                    break
                end
            end
            assert(point, "HTML selection fixture has no visible text on one side of the page boundary")
            selected = nil
            send{ ges = "hold", pos = point }
            send{ ges = "hold_pan", pos = last }
            assert(html.highlight_text == expected, "Could not extend the HTML selection under the finger")
            send{ ges = "hold_release", pos = last }
            assert(selected == expected and html.page_number == number, "Selected text came from the wrong HTML page")
        end
    end, debug.traceback)
    viewer.handleTextSelection = selectText
    assert(ok, err)
end

return QuoteScroll
