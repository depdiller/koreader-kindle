-- Run against the same dialog ownership and hooks as the lookup contract.
-- Count live windows instead of comparing unstable Lua heap measurements.
local checks = {}
function checks.row(group)
    local pencil = require("ui/geometry"):new{ x = 490, y = 224, w = 61, h = 61 }
    group[2] = { dimen = pencil, getSize = function() return pencil end,
        image = { dimen = { x = 502, y = 224, w = 32, h = 32 } } }
    group[3] = { padding_right = 62,
        getSize = function(self) return { w = self.padding_right + 40 } end }
    group[1] = { setMaxWidth = function(self, width) self.max_width = width end }
end

function checks.header(window, bar)
    local canvas = {}
    bar.right_button.image = { dimen = { y = 173, w = 24, h = 24 } }
    bar:paintTo(canvas, 0, 162)
    if window.dict_frame then
        assert(not canvas.pin_y and not window._pin_button, "Pin displaced the title")
        local row = window.dict_frame[1][3]
        local group = row[1]
        local pencil = group[2].dimen
        row:paintTo({ paintRect = function() end }, 40, 224)
        local hit = window._pin_button
        assert(hit.x == 428 and hit.y == 224 and hit.w == pencil.w and hit.h == pencil.h)
        assert(group[1].max_width == 328)
        group[3].getSize = function(self) return { w = self.padding_right + 60 } end
        row:paintTo({ paintRect = function() end }, 40, 224)
        assert(group[1].max_width == 308 and window._pin_button.x == hit.x)
        pencil.x, group[2].image.dimen.x = 40, 52
        row:paintTo({ paintRect = function() end }, 40, 224)
        assert(window._pin_button.x == 102, "Mirrored Pin overlaps Edit")
        pencil.x, group[2].image.dimen.x = 490, 502
        row:paintTo({ paintRect = function() end }, 40, 224)
        return hit
    end
    local hit = window._pin_button
    assert(canvas.pin_y == 174 and hit.x == 438 and hit.y == 162 and hit.w == 61 and hit.h == 61)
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
