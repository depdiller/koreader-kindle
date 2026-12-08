local dbg = require("dbg")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local ReaderHighlight = require("apps/reader/modules/readerhighlight")
local ReaderDictionary = require("apps/reader/modules/readerdictionary")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local screen = Device.screen
local case = assert(os.getenv("KINDLE_VARIANT_CASE"))
local frames = {
    ["epub-selection"] = { "epub-opening-page", "epub-saved-selection", "epub-linked-selection",
        "epub-rtl-scroll-selection", "epub-rtl-multiline", "epub-rtl-rotated", "epub-annotation-return" },
    ["pdf-range"] = { "pdf-selection-end", "pdf-saved-selection-end", "pdf-reflow-selection" },
    ["xray-details"] = { "xray-bottom-right", "xray-closed-after-settings", "xray-connections-linked",
        "xray-rotation-before", "xray-rotation-after" },
}
local tracked = {}
for _, name in ipairs(assert(frames[case])) do tracked[name] = true end

local function write(trace, ...)
    for i = 1, select("#", ...) do
        if i > 1 then trace:write("\t") end
        trace:write((tostring(select(i, ...)):gsub("[%s]+", " ")))
    end
    trace:write("\n")
    trace:flush()
end

local function coordinates(box)
    if not box then return "" end
    return table.concat({ box.x, box.y, box.w, box.h }, ",")
end

local function framedShot(output, name, panel, trace)
    write(trace, name, coordinates(panel))
    local view = screen.bb:viewport(panel.x, panel.y, panel.w, panel.h)
    view:writePNG(output .. "/" .. name .. ".png", Device:hasBGRFrameBuffer())
    view:free()
end

local function actions(dialog)
    local result = {}
    for row, specs in ipairs(dialog.buttons) do
        for i, spec in ipairs(specs) do
            local button = assert(dialog.buttontable.buttons_layout[row][i])
            result[#result + 1] = (spec.id or spec.text or spec.icon) .. ":" .. tostring(button.enabled) .. ":" .. coordinates(button.dimen)
        end
    end
    return table.concat(result, "|")
end

local function selectionAt(reader, name, trace)
    local highlight = reader.highlight
    local popup = highlight.highlight_dialog
    local selected = highlight.selected_text
    if not (popup and selected and UIManager:isWidgetShown(popup)) then return end
    local first, last = selected.pos0, selected.pos1
    local pages = {}
    if selected.ext then
        for i = first.page, last.page do
            pages[#pages + 1] = #assert(selected.ext[i]).pboxes
        end
    end
    local page = reader.paging and reader.paging.current_page or reader.rolling.xpointer
    local function endpoint(position)
        if type(position) ~= "table" then return position or "" end
        return table.concat({ position.page, position.x, position.y }, ",")
    end
    write(trace, "selection", name, selected.text, page,
        endpoint(first), endpoint(last),
        table.concat(pages, ","), coordinates(popup:getContentSize()), actions(popup))
end

local function gesture(name, point)
    UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = point, time = time.now() }))
    UIManager:forceRePaint()
end

local function anchorBoxes(boxes)
    local output = {}
    for _, box in ipairs(assert(boxes)) do output[#output + 1] = coordinates(box) end
    return table.concat(output, "|")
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

local function extendEPUB(trace, output, later, finish)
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

return function(reader, point, output, finish)
    local trace = assert(io.open(output .. "/reader-variants.tsv", "w"))
    local own_shot, original_shot = rawget(screen, "shot"), screen.shot
    local original_log, original_show, original_lookup = dbg.v, UIManager.show, ReaderHighlight.lookupDict
    local previews = case == "epub-selection" and require("kindle_vocab_passage")
    local original_preview = previews and previews.show
    local details = setmetatable({}, { __mode = "v" })
    local shown_count, refresh, phase = 0, nil, nil
    local start_pos, pdf_lookup

    function dbg:v(message, update, ...)
        if message == "triggering refresh" then refresh = { update.mode, coordinates(update.region) } end
        return original_log(self, message, update, ...)
    end

    function screen:shot(path, ...)
        local name = path:match("([^/]+)%.png$")
        if tracked[name] then
            phase = name
            write(trace, "frame", name, self:getWidth(), self:getHeight(), unpack(assert(refresh)))
            local active = assert(ReaderUI.instance)
            selectionAt(active, name, trace)
            if name == "pdf-saved-selection-end" then
                framedShot(output, "pdf-saved-panel", active.highlight.highlight_dialog:getContentSize(), trace)
            end
        end
        return original_shot(self, path, ...)
    end

    function UIManager:show(widget, ...)
        local result = original_show(self, widget, ...)
        if case == "epub-selection" then
            local active = ReaderUI.instance
            local highlight = active and active.highlight
            if highlight and widget == highlight.highlight_dialog
                    and highlight.selected_text and highlight.selected_text.text == "Gateway" then
                local follow = false
                for _, row in ipairs(widget.buttons) do
                    for _, button in ipairs(row) do
                        if button.text == "Follow Link" then follow = button.enabled ~= false end
                    end
                end
                local link = assert(highlight.selected_link)
                write(trace, "epub-link", active.rolling.current_page, active.rolling.xpointer, link.xpointer, follow)
            end
        elseif case == "xray-details" then
            if widget.dismissContextMenus then
                shown_count = shown_count + 1
                details[shown_count] = widget
            elseif widget.word and widget.button_table and widget.onLookupInputWord then
                write(trace, "xray-dictionary", widget.word, phase or "")
            end
        end
        return result
    end

    if case == "pdf-range" then
        function ReaderHighlight:lookupDict(index)
            local dictionary = self.ui.dictionary
            local lookup = dictionary.onLookupWord
            local arguments
            dictionary.onLookupWord = function(target, ...)
                arguments = table.pack(...)
                return lookup(target, ...)
            end
            local ok, err = xpcall(function() original_lookup(self, index) end, debug.traceback)
            dictionary.onLookupWord = lookup
            assert(ok, err)
            assert(arguments and arguments[4] == self, "PDF action did not dispatch Dictionary for this selection")
            local anchors = anchorBoxes(arguments[3])
            write(trace, "pdf-dictionary", phase, arguments[1], anchors)
            if phase == "pdf-selection-end" then
                pdf_lookup = { word = arguments[1], anchors = arguments[3], page = self.ui.paging.current_page }
            end
        end
    end
    if previews then
        function previews.show(owner, active, page, count, ...)
            local preview = original_preview(owner, active, page, count, ...)
            if active.document.file == os.getenv("KINDLE_SELECTION_EPUB") then
                write(trace, "epub-source", page, count, preview.page, active.rolling.current_page, active.rolling.xpointer)
            end
            return preview
        end
    end

    local complete = false
    local function done(ok, err)
        if complete then return end
        complete = true
        screen.shot, dbg.v, UIManager.show, ReaderHighlight.lookupDict = own_shot, original_log, original_show, original_lookup
        if previews then previews.show = original_preview end
        trace:close()
        finish(ok, err)
    end

    local function protected(task)
        local ok, err = xpcall(task, debug.traceback)
        if not ok then done(false, err) end
    end
    local function later(task)
        UIManager:tickAfterNext(protected, task)
    end

    protected(function()
        if case == "xray-details" then
            assert(reader.document:getPageCount() >= 2, "X-Ray fixture needs a second reading page")
            reader.rolling:onGotoPage(2)
            UIManager:forceRePaint()
            start_pos = assert(reader.rolling.xpointer)
        end
        dofile(assert(os.getenv("KINDLE_VARIANT_SOURCE")))(reader, point, output, function(ok, err)
            if not ok then return done(false, err) end
            if case == "epub-selection" then
                return protected(function() extendEPUB(trace, output, later, done) end)
            end
            if case == "xray-details" then
                UIManager:scheduleIn(0.7, protected, function()
                    collectgarbage("collect")
                    collectgarbage("collect")
                    local remaining = 0
                    for _ in pairs(details) do remaining = remaining + 1 end
                    write(trace, "xray-closed", shown_count, remaining, start_pos, reader.rolling.xpointer,
                        UIManager:getTopmostVisibleWidget() == reader)
                    done(true)
                end)
                return
            end
            protected(function()
                local active = assert(ReaderUI.instance)
                local lookup = assert(pdf_lookup)
                assert(active.document.file == os.getenv("KINDLE_SELECTION_PDF"))
                active.paging:onGotoPage(lookup.page)
                UIManager:forceRePaint()
                ReaderDictionary.onLookupWord(active.dictionary, lookup.word, false, lookup.anchors, active.highlight)
                local popup = assert(active.dictionary.dict_window)
                assert(UIManager:isWidgetShown(popup) and popup.highlight == active.highlight, "Missing PDF Dictionary window")
                UIManager:forceRePaint()
                local panel = coordinates(popup.dict_frame.dimen)
                popup:onClose(true)
                UIManager:forceRePaint()
                write(trace, "pdf-dictionary-open", popup.word, anchorBoxes(popup.word_boxes), panel, lookup.page,
                    active.paging.current_page, not UIManager:isWidgetShown(popup) and UIManager:getTopmostVisibleWidget() == active)
                done(true)
            end)
        end)
    end)
end
