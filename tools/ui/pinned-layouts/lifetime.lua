-- Run against the same dialog ownership and hooks as the lookup contract.
-- Count live windows instead of comparing unstable Lua heap measurements.
local checks = {}
function checks.header(window, bar)
    local canvas, button = {}, bar.right_button
    local glyph = { x = 523, y = 173, w = 24, h = 24 }
    button.image, button.ges_events = { dimen = glyph }, { tap = { {} }, hold = { {} } }
    bar:paintTo(canvas, 0, 162)
    local hit = window._pin_button
    assert(canvas.pin_y == 174 and hit.y == 162 and hit.w == 61 and hit.h == 61)
    if not window.dict_frame then return assert(hit.x == 438) end
    local close = button.ges_events.tap[1].range
    assert(canvas.pin_x == 485 and hit.x + hit.w == close.x and close.x == 516)
    assert(button.ges_events.hold[1].range == close)
    glyph.x = 558
    bar:paintTo(canvas, 0, 162)
    assert(canvas.pin_x == 508 and window._pin_button.x + hit.w == 539, "Wide Pin overlaps Close")
    glyph.x = 23
    bar:paintTo(canvas, 0, 162)
    assert(canvas.pin_x == 69 and window._pin_button.x == 62, "Mirrored Pin overlaps Close")
    glyph.x = 523
    bar:paintTo(canvas, 0, 162)
    return canvas.pin_x + 12
end

local function drag(reader, session)
    local Event = require("ui/event")
    local function move(ges, y, origin)
        reader.routed = nil
        local pos = { x = 70, y = y }
        session.view:handleEvent(Event:new("Gesture", { ges = ges, pos = pos, start_pos = origin }))
        return reader.routed
    end
    local book = { x = 70, y = 200 }
    local header = { x = 70, y = session.area.y + 20 }
    assert(not move("pan", 200, header) and not move("pan_release", 200))
    assert(move("pan", header.y, book) and move("pan_release", header.y))
    session.guard = {}
    assert(move("swipe", 200) and not session.guard)
end

function checks.stress(reader, pin, dictionary, Quick)
    local Mark = dofile("addons/modules/kindlehf/pin-reading/mark.lua")
    local h = reader.highlight
    local state = { current = function() return pin, pin.current(reader) end }
    h.ui, reader._kindle_pin_reading = reader, state
    reader.document.getTextFromXPointers = function() end
    local close = Quick.onClose
    function Quick:onClose(keep)
        close(self, keep)
        if self.dict_close_callback then self.dict_close_callback() end
    end

    local seen = setmetatable({}, { __mode = "k" })
    local function change(i)
        local session = pin.current(reader)
        local previous = Mark.capture(h, session, state)
        local mark = { position = {}, word = true, selection = { text = "word" .. i } }
        assert(Mark.lookup(h, state, pin, session, previous, mark))
    end
    h.hold_pos, h.selected_text = {}, { text = "start" }
    dictionary:onLookupWord("start", true, nil, h)
    dictionary.reply()
    assert(pin.toggle(dictionary.dict_window))
    local session = pin.current(reader)
    drag(reader, session)
    seen[session.view] = true
    for i = 1, 1000 do
        change(i)
        dictionary.reply()
        seen[session.view] = true
    end
    local accepted = h.selected_text
    local old = require("ui/widget/widget"):new{ invisible = true }
    require("ui/uimanager"):show(old)
    dictionary.lookup_progress_msg = old
    change(1001)
    old.invisible = false
    local stale = dictionary.reply
    dictionary.lookup_progress_msg = { invisible = true }
    change(1002)
    local dismiss = dictionary.dismissLookupInfo
    dictionary.dismissLookupInfo = function() error("dismissed a newer search") end
    stale()
    assert(not old.shown, "orphaned search dialog")
    dictionary.dismissLookupInfo, dictionary.lookup_progress_msg = dismiss, nil
    h:clear() -- ReaderDictionary cancels the last queued search.
    dictionary.done()
    assert(not session.pending and h.selected_text == accepted, "lost original mark after queued cancel")
    dictionary.done, dictionary.reply = nil, nil
    collectgarbage()
    collectgarbage()
    for item in pairs(seen) do assert(item == session.view, "retired dictionary retained") end
    local child = require("ui/widget/widget"):new{}
    local first = true
    function child:onCloseWidget()
        if first then first = false; error("child failed", 0) end
    end
    require("kindle_dialog_ownership").show(session.view, child)
    local closing = session.view
    local ok, err = pcall(pin.close, reader)
    assert(not ok and err == "child failed" and not pin.current(reader))
    assert(not child.shown and not closing.shown)
    reader._kindle_pin_reading = nil
end

return checks
