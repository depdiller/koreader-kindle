local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local time = require("ui/time")
local screen = Device.screen

local function gesture(name, point)
    UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = point, time = time.now() }))
    UIManager:forceRePaint()
end

local function findWord(reader, word)
    for y = 16, screen:getHeight() - 32, 6 do
        for x = 16, screen:getWidth() - 16, 8 do
            local point = Geom:new{ x = x, y = y }
            local hit = reader.document:getWordFromPosition(point, true)
            if hit and hit.word == word then return point end
        end
    end
    error("Could not locate EPUB word " .. word)
end

return function(trace, output, later, finish, write, framedShot)
    local reader = assert(ReaderUI.instance)
    local highlight = reader.highlight
    local reader_pos = assert(reader.rolling.xpointer)
    local saved = assert(reader.annotation.annotations[1])
    local mode, width, height = screen:getRotationMode(), screen:getWidth(), screen:getHeight()
    local first, last = findWord(reader, "Harbour"), findWord(reader, "مرفأ")
    assert(first.y ~= last.y, "Arabic and English fixture words are on one line")
    gesture("hold", first)
    gesture("hold_pan", last)
    local selected = assert(highlight.selected_text)
    local boxes = assert(reader.document:getScreenBoxesFromPositions(selected.pos0, selected.pos1, true))
    write(trace, "epub-multiline", #boxes, first.y, last.y)
    gesture("hold_release", last)
    screen:shot(output .. "/epub-rtl-multiline.png")
    local popup = assert(highlight.highlight_dialog)
    UIManager:broadcastEvent(Event:new("SetRotationMode", (mode + 1) % 4))
    later(function()
        UIManager:forceRePaint()
        write(trace, "epub-rotated", screen:getWidth(), screen:getHeight(), UIManager:isWidgetShown(popup) == true)
        if UIManager:isWidgetShown(popup) then UIManager:close(popup) end
        UIManager:forceRePaint()
        screen:shot(output .. "/epub-rtl-rotated.png")
        UIManager:broadcastEvent(Event:new("SetRotationMode", mode))
        later(function()
            UIManager:forceRePaint()
            assert(screen:getWidth() == width and screen:getHeight() == height)
            write(trace, "epub-position", reader_pos, reader.rolling.xpointer)
            local persisted = assert(reader.annotation.annotations[1])
            write(trace, "epub-annotation", #reader.annotation.annotations, persisted == saved,
                persisted.text, persisted.note, persisted.pos0, persisted.pos1)
            highlight:showHighlightNoteOrDialog(1)
            UIManager:forceRePaint()
            local note = UIManager:getTopmostVisibleWidget()
            assert(note ~= reader and note.button_table:getButtonById("view_note_page"))
            screen:shot(output .. "/epub-annotation-return.png")
            framedShot(output, "epub-note-panel", note.frame.dimen, trace)
            note:onClose()
            finish(true)
        end)
    end)
end
