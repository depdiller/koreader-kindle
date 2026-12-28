local Event = require("ui/event")
local Geom = require("ui/geometry")
local UI = require("ui/uimanager")
local screen = require("device").screen
local time = require("ui/time")

local function center(box)
    return Geom:new{
        x = math.floor(box.x + box.w / 2),
        y = math.floor(box.y + box.h / 2),
    }
end

return function(test)
    local reader = test.reader
    local controls = {}

    -- These are the same post-recognition gestures as in epub-selection.lua.
    local function gesture(kind, point, label, direction)
        assert(point.x >= 0 and point.x < screen:getWidth()
            and point.y >= 0 and point.y < screen:getHeight(), "Offscreen input: " .. label)
        test.record("input", kind, label, point.x, point.y)
        UI:sendEvent(Event:new("Gesture", { ges = kind, pos = point, time = time.now(),
            direction = direction, distance = direction and 120 }))
        UI:forceRePaint()
    end

    function controls.margin()
        gesture("tap", Geom:new{ x = 2, y = math.floor(screen:getHeight() / 3) }, "Margin")
    end

    function controls.swipe(box, direction)
        gesture("swipe", center(box), direction, direction)
    end

    function controls.phrase(first, last)
        gesture("hold", controls.word(first), first)
        gesture("hold_pan", controls.word(last), last)
        gesture("hold_release", controls.word(last), last)
    end

    function controls.tap(widget, label)
        assert(widget and widget.enabled ~= false, "Unavailable control: " .. label)
        local box = assert(widget.dimen, "Unpainted control: " .. label)
        assert(box.w > 0 and box.h > 0, "Empty control: " .. label)
        test.record("target", label, box.x, box.y, box.w, box.h)
        gesture("tap", center(box), label)
    end

    -- Pin paints its own title bar. Tap the rectangles produced by the last
    -- paint, not a second copy of the layout formula.
    local keys = { Expand = "size", Shrink = "size", Unpin = "pin", ["Close pinned"] = "close" }
    function controls.header(view, label)
        local box
        if label == "Pin" then
            box = view._pin_button
        elseif view._pin_buttons then
            box = view._pin_buttons[keys[label]]
        end
        if box then return { dimen = box } end
    end

    function controls.word(label)
        if reader.paging then
            for _, item in ipairs(reader.document:getTextBoxes(1)[1]) do
                local point = center(reader.view:pageToScreenTransform(1, Geom:new{
                    x = item.x0, y = item.y0, w = item.x1 - item.x0, h = item.y1 - item.y0,
                }))
                local pos = reader.view:screenToPageTransform(point)
                local word = pos and reader.document:getWordFromPosition(pos)
                if word and word.word == label then return point end
            end
            error("No hittable PDF word: " .. label)
        end
        -- The two adjacent test words are in the first sentence of the EPUB.
        for y = 8, math.floor(screen:getHeight() / 2), 8 do
            for x = 8, screen:getWidth() - 8, 8 do
                local point = Geom:new{ x = x, y = y }
                local word = reader.document:getWordFromPosition(point, true)
                if word and word.word == label and word.sbox then
                    local pos = center(word.sbox)
                    local hit = reader.document:getWordFromPosition(pos, true)
                    if hit and hit.word == label then return pos end
                end
            end
        end
        error("No hittable EPUB word: " .. label)
    end

    function controls.hold(label)
        local point = controls.word(label)
        gesture("hold", point, label)
        local selected = reader.highlight.selected_text
        assert(selected and selected.text == label, "Hold missed " .. label)
        return function() gesture("hold_release", point, label) end
    end

    function controls.tapText(label)
        gesture("tap", controls.word(label), label)
    end

    function controls.lookup(label)
        local release = controls.hold(label)
        release()
        assert(not reader.highlight.highlight_dialog, "Single word opened the selection menu")
        return test.await("ordinary dictionary for " .. label, function()
            local view = reader.dictionary.dict_window
            if view and view == test.top() and view.lookupword == label then return view end
        end)
    end

    function controls.reader()
        test.await("book without a popup or a temporary selection", function()
            return test.top() == reader and not reader.highlight.selected_text
                and not reader.highlight.highlight_dialog and not test.pin.current(reader)
        end)
    end

    return controls
end
