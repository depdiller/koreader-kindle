local UI = require("ui/uimanager")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local Screen = require("device").screen
local time = require("ui/time")

local function top()
    return UI:getTopmostVisibleWidget()
end

local function rect(b)
    assert(b.w > 0 and b.h > 0 and b.x >= 0 and b.y >= 0
        and b.x + b.w <= Screen:getWidth() and b.y + b.h <= Screen:getHeight(),
        "Offscreen control " .. tostring(b))
    return ("%d,%d,%d,%d"):format(b.x, b.y, b.w, b.h)
end

local function tap(button)
    UI:forceRePaint()
    local b = button.dimen
    local x, y = b.x + math.floor(b.w/2), b.y + math.floor(b.h/2)
    local trace = rect(b) .. "@" .. x .. "," .. y
    UI:sendEvent(Event:new("Gesture", { ges = "tap", pos = Geom:new{x=x,y=y}, time = time.now() }))
    UI:forceRePaint()
    return trace
end

local function key(dialog, id)
    return assert(dialog.button_table:getButtonById(id), id)
end

local function row(view, i, j)
    local layout = view.button_table.buttons_layout
    return layout[#layout - #view.buttons_table + i][j]
end

local function editor()
    for w in UI:topdown_widgets_iter() do
        if w._input_widget then return w end
    end
    error("Missing note editor")
end

local function keyboard(edit)
    UI:forceRePaint()
    local kb = edit._input_widget.keyboard
    assert(edit:isKeyboardVisible() and UI:isWidgetShown(kb) and edit._input_widget.focused)
    local frame = edit.dialog_frame.dimen
    assert(frame.y + frame.h <= kb.dimen.y, "Keyboard covers editor")
    return rect(frame) .. "/" .. rect(kb.dimen)
end

local function save(edit)
    return tap(edit.button_table.buttons_layout[1][3])
end

local function newNote(reader, point)
    local h = reader.highlight
    h:onHold(nil, {pos = point})
    assert(h.selected_text.text == "Reader")
    h:onHoldRelease()
    UI:forceRePaint()
    local menu = h.highlight_dialog
    for i, buttons in ipairs(menu.buttons) do
        for j, spec in ipairs(buttons) do
            if spec.icon == "hl.note" or spec.text == "Add note…" then
                -- The annotation timestamp is displayed in the editor header.
                local source = reader.annotation
                local previous, add = rawget(source, "addItem"), source.addItem
                source.addItem = function(self, item)
                    item.datetime = "2024-01-01 10:00:00"
                    return add(self, item)
                end
                local ok, trace = pcall(tap, menu.buttontable.buttons_layout[i][j])
                source.addItem = previous
                if not ok then error(trace, 0) end
                return editor(), trace
            end
        end
    end
    error("Missing Add note")
end

local function editNotes(reader, point, probe)
    local items = reader.annotation.annotations
    assert(#items == 0)
    for _, action in ipairs({"cancel", "hide-cancel", "empty-save"}) do
        local draft = newNote(reader, point)
        local kb = draft._input_widget.keyboard
        assert(UI:isWidgetShown(kb))
        if action == "hide-cancel" then
            draft:onCloseKeyboard()
            assert(not draft:isKeyboardVisible())
        end
        local tap_box = action == "empty-save" and save(draft) or tap(key(draft, "close"))
        assert(#items == 0 and not UI:isWidgetShown(draft) and not UI:isWidgetShown(kb)
            and top() == reader, "Dismissed draft retained an annotation or a window")
        probe("notes.editor/new-edit-and-keyboard", "draft-" .. action, tap_box)
    end
    local edit, trace = newNote(reader, point)
    assert(edit:getInputText() == "")
    probe("notes.editor/new-edit-and-keyboard", "note-empty", trace .. "/" .. keyboard(edit))
    local languages = {}
    for lang in pairs(edit._input_widget.keyboard.lang_to_keyboard_layout) do
        languages[#languages+1] = lang
    end
    table.sort(languages)
    for _, lang in ipairs(languages) do
        edit._input_widget.keyboard:setKeyboardLayout(lang)
        local kb = edit._input_widget.keyboard
        assert(kb:getKeyboardLayout() == lang and #kb.layout > 0 and edit:getInputText() == "")
        probe("notes.editor/new-edit-and-keyboard", "note-layout-" .. lang:lower():gsub("_","-"),
            lang .. "/" .. #kb.layout .. "/" .. keyboard(edit))
    end
    edit._input_widget.keyboard:setKeyboardLayout("en")
    for _, mode in ipairs({"Shift", "Sym", "Shift", "ABC"}) do
        local kb = edit._input_widget.keyboard
        local layer = kb.keyboard_layer
        kb:setLayer(mode)
        assert(layer ~= kb.keyboard_layer)
        probe("notes.editor/new-edit-and-keyboard", "note-layer-" .. kb.keyboard_layer,
            mode .. "/" .. keyboard(edit))
    end
    edit.fullscreen = true
    edit:reinit()
    assert(edit.covers_fullscreen and edit.dialog_frame)
    probe("notes.editor/new-edit-and-keyboard", "note-fullscreen", keyboard(edit))
    trace = save(edit)
    assert(#items == 0 and not UI:isWidgetShown(edit) and top() == reader)
    probe("notes.editor/new-edit-and-keyboard", "note-empty-save", trace .. "/" .. #items)
    edit = newNote(reader, point)
    trace = tap(edit.button_table.buttons_layout[1][2])
    assert(edit:getInputText() == items[1].text)
    probe("notes.editor/new-edit-and-keyboard", "note-paste", trace .. "/" .. keyboard(edit))
    local body = ("A long note with a final line.\n"):rep(60) .. "Last line."
    edit:setInputText(body, true)
    trace = tap(key(edit,"book_passage"))
    local passage = top()
    assert(passage.text == items[1].text and not edit:isKeyboardVisible())
    probe("notes.editor/preview-and-save-failure", "note-draft-passage", trace .. "/" .. #passage.text)
    passage:onClose()
    assert(edit:getInputText() == body)
    probe("notes.editor/new-edit-and-keyboard", "note-draft-return", #body .. "/" .. keyboard(edit))
    trace = save(edit)
    assert(#items == 1 and items[1].note == body and items[1].drawer == "none")
    probe("notes.editor/new-edit-and-keyboard", "note-marker", trace .. "/" .. items[1].drawer)
    edit = newNote(reader, point)
    UI:sendEvent(Event:new("TextInput", "B"))
    assert(edit:getInputText() == "B")
    save(edit)
    assert(#items == 2)
    for i,item in ipairs(items) do
        item.datetime = "2024-01-01 10:00:0" .. i
        item.datetime_updated = nil
    end
    if items[1].note ~= body then items[1],items[2] = items[2],items[1] end
    items[1].text = ("The full original text. "):rep(80)
    reader.highlight:showChooseHighlightDialog({1,2})
    local nav = top()
    assert(nav.text == body and nav.passage_button_table)
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "note-long", tostring(#nav.text))
    trace = tap(nav.passage_button_table:getButtonById("full_book_passage"))
    assert(top().text == items[1].text and UI:isWidgetShown(nav))
    probe("notes.view-and-bookmarks/note-full-passage-and-source-menu", "note-full-source", trace .. "/" .. #top().text)
    top():onClose()
    assert(top() == nav)
    trace = tap(key(nav,"next_note"))
    nav = top()
    assert(nav.text == "B")
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "note-next", trace .. "/" .. nav.text)
    trace = tap(key(nav,"previous_note"))
    nav = top()
    assert(nav.text == body)
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "note-previous", trace .. "/" .. #nav.text)
    trace = tap(key(nav,"edit_book_note"))
    edit = editor()
    assert(edit:getInputText() == body)
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "note-edit", trace .. "/" .. keyboard(edit))
    trace = tap(key(edit,"close"))
    assert(top() == nav and not edit:isKeyboardVisible())
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "note-cancel", trace)
    trace = tap(nav.titlebar.left_button)
    assert(top():getButtonById("remove_book_note"))
    probe("notes.view-and-bookmarks/note-full-passage-and-source-menu", "note-menu", trace)
    trace = tap(top():getButtonById("remove_book_note"))
    assert(top().text == "Remove this note?")
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "note-confirm", trace .. "/" .. top().text)
    UI:close(top())
    nav:onClose()
    reader.bookmark:showBookmarkDetails(1)
    local details = top()
    UI:forceRePaint()
    assert(details.note_context)
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-details", rect(details.frame.dimen))
    trace = tap(key(details,"full_book_passage"))
    assert(top().text == items[1].text)
    probe("notes.view-and-bookmarks/note-full-passage-and-source-menu", "bookmark-full", trace)
    top():onClose()
    trace = tap(row(details,1,3))
    details = top()
    assert(details.buttons_table[1][2].enabled and not details.buttons_table[1][3].enabled)
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-next", trace)
    trace = tap(row(details,3,2))
    edit = editor()
    assert(edit:getInputText() == "B")
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-edit", trace .. "/" .. keyboard(edit))
    tap(key(edit,"close"))
    assert(top() == details)
    trace = tap(row(details,1,2))
    assert(top() ~= details and not top().buttons_table[1][2].enabled)
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-previous", trace)
    trace = tap(row(top(),1,4))
    assert(top().text == "B")
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-last", trace)
    trace = tap(row(top(),2,2))
    edit = editor()
    assert(edit:getInputText() == "Reader")
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-text", trace .. "/" .. keyboard(edit))
    edit:setInputText("Changed",true)
    local layout = edit.button_table.buttons_layout
    trace = tap(layout[#layout][2])
    assert(items[2].text_edited and items[2].text == "Changed" and top().note_context)
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-save", trace .. "/" .. items[2].text)
    trace = tap(row(top(),2,1))
    assert(not items[2].text_edited and items[2].text == "Reader")
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-reset", trace .. "/" .. items[2].text)
    trace = tap(row(top(),1,1))
    assert(top().text == body)
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-first", trace)
    trace = tap(row(top(),4,1))
    assert(top() == reader)
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation", "bookmark-go", trace)
    assert(reader.rolling.mark_func)
end

local function gesture(name, pos)
    UI:sendEvent(Event:new("Gesture", { ges = name, pos = pos, time = time.now() }))
    UI:forceRePaint()
end

local function center(box)
    return Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) }
end

local function tapButton(dialog, id)
    local button = assert(dialog:getButtonById(id), "Missing control " .. id)
    gesture("tap", center(button.dimen))
end

local function word(reader, page)
    local box = reader.document:getTextBoxes(page)[1][1]
    local rect = reader.view:pageToScreenTransform(page, Geom:new{
        x = box.x0, y = box.y0, w = box.x1 - box.x0, h = box.y1 - box.y0,
    })
    return center(assert(rect, "Fixture word is outside the viewport"))
end

local function select(reader, page, label)
    local point = word(reader, page)
    gesture("hold", point)
    local selection = assert(reader.highlight.selected_text, "Hold did not select a PDF word")
    assert(selection.text == label, "Wrong PDF word: " .. selection.text)
    gesture("hold_release", point)
    return point
end

local function gotoPage(reader, page)
    reader.paging:onGotoPage(page)
    UI:forceRePaint()
end

local function startRange(reader)
    -- The built-in long-press mode still starts a cross-page selection.
    G_reader_settings:saveSetting("default_highlight_action", "select")
    local start = select(reader, 1, "Anchorage")
    G_reader_settings:saveSetting("default_highlight_action", "ask")
    return start
end

-- Read the active annotations from a fresh MuPDF serialization of the test fixture.
local function readFixtureMarkup(reader)
    local path = reader.document.file .. ".inspection.pdf"
    reader.document._document:writeDocument(path)
    local stream = assert(io.open(path, "rb"))
    local pdf = stream:read("*a")
    stream:close()
    assert(os.remove(path))
    local page_numbers, page_count = {}, 0
    local kids = assert(pdf:match("/Type/Pages/Count%s+%d+/Kids%[([^%]]+)%]"))
    for ref in kids:gmatch("(%d+) 0 R") do
        page_count = page_count + 1
        page_numbers[ref] = page_count
    end
    -- MuPDF retains unreachable objects when saving without garbage collection.
    local contents, objects = {}, {}
    for id, object in pdf:gmatch("\n(%d+) 0 obj\n(.-)\nendobj") do objects[id] = object end
    for page_id, number in pairs(page_numbers) do
        local page_dict = assert(objects[page_id])
        local indirect = page_dict:match("/Annots%s+(%d+) 0 R")
        local refs = indirect and assert(objects[indirect]) or page_dict:match("/Annots%s*%[([^%]]*)%]") or ""
        for id in refs:gmatch("(%d+) 0 R") do
            local object = assert(objects[id])
            assert(object:find("/Subtype/Highlight", 1, true))
            local ref = assert(object:match("/P%s+(%d+) 0 R"))
            local page = assert(page_numbers[ref])
            assert(page == number and contents[page] == nil, "Fixture has more than one markup on the page")
            contents[page] = object:match("/Contents%(([^()]*)%)") or ""
        end
    end
    return contents
end


local function openPDF(reader, file)
    reader:onClose()
    ReaderUI:doShowReader(file)
    UI:forceRePaint()
    local pdf = assert(ReaderUI.instance)
    assert(pdf.document.file == file and pdf.paging)
    pdf.highlight.highlight_write_into_pdf = true
    return pdf
end

local function verifyContents(reader, expected)
    local contents = readFixtureMarkup(reader)
    for page = 1, 4 do
        if page == 2 or not expected then
            assert(not contents[page])
        else
            assert(contents[page] == expected, "PDF mismatch on " .. page .. ": " .. tostring(contents[page]))
        end
    end
    return contents[1]
end

local function failure(reader, probe, phase, action, repair)
    local item = assert(reader.annotation.annotations[1])
    local pdf = reader.document
    local old = item.note
    local draft = phase .. " " .. action
    local label = phase .. "-" .. action
    item.datetime = "2024-01-01 10:00:00"
    reader.highlight:editNote(1)
    local edit = editor()
    assert(edit:getInputText() == old)
    edit:setInputText(draft, true)
    local calls = 0
    local seam = phase == "cache" and "resetTileCacheValidity" or "_writeNotePlacement"
    local previous = rawget(pdf, seam)
    pdf[seam] = function(self, update, index, value)
        if phase ~= "cache" then
            if index ~= 2 then return update(index, value) end
            if phase == "after" then update(index, value) end
        end
        calls = calls + 1
        error("Injected " .. label)
    end
    local ok, trace = pcall(save, edit)
    pdf[seam] = previous
    if not ok then error(trace, 0) end
    local notice = top()
    assert(calls == 1 and notice.text == "Could not save this note. Your draft is still open.", label)
    assert(edit:getInputText() == draft and item.note == old)
    local size = rect(notice.movable.dimen)
    probe("notes.editor/preview-and-save-failure", "note-notice-" .. label, trace .. "/" .. size .. "/" .. notice.text)
    UI:close(notice)
    probe("notes.editor/new-edit-and-keyboard", "note-failed-" .. label, draft .. "/" .. keyboard(edit))
    -- The release committed the draft before reporting a cache failure.
    local release = phase == "cache" and os.getenv("KINDLE_ACCEPT_SIDE") == "base"
    local failed = verifyContents(reader, release and draft or old)
    if action == "retry" then
        trace = save(edit)
    else
        trace = tap(key(edit,"close"))
    end
    local expected = action == "retry" and draft or old
    assert(not UI:isWidgetShown(edit) and not edit:isKeyboardVisible() and item.note == expected)
    reader = openPDF(reader, pdf.file)
    assert(reader.annotation.annotations[1].note == expected)
    local stored = require("docsettings"):open(reader.document.file):readSetting("annotations")
    assert(stored[1].note == expected)
    local persisted = verifyContents(reader, release and action == "cancel" and draft or expected)
    if phase == "cache" then
        local result = table.concat({failed, persisted, reader.annotation.annotations[1].note, stored[1].note}, "/")
        if action == "cancel" then
            repair("cache-cancel", result)
            return reader
        end
        repair("cache-retry", result)
    end
    probe("reader.pdf-range/write-delete-and-partial-failure", "pdf-reopened-" .. label,
        trace .. "/" .. stored[1].note .. "/" .. persisted)
    return reader
end

local function segments(reader, probe, count, label)
    local h = reader.highlight
    for page = 1,count do
        gotoPage(reader,page)
        local boxes = h:getHighlightVisibleBoxes(1) or {}
        local segments = {}
        for _,box in ipairs(boxes) do
            segments[#segments+1] = rect(assert(reader.view:pageToScreenTransform(page,box)))
        end
        assert((#segments == 0) == (page == 2))
        probe("reader.pdf-range/reflow-and-cross-page-range", label .. page,
            page .. "/" .. #segments .. "/" .. table.concat(segments,";"))
    end
end

-- Extend the four-page acceptance fixture inside its temporary directory.
-- Midway pages share a content stream, but each has a distinct page object.
local function longFixture(filename)
    local stream = assert(io.open(filename,"rb"))
    local bytes = stream:read("*a")
    stream:close()
    local objects, refs = {}, {"4 0 R","6 0 R","8 0 R"}
    for id, object in bytes:gmatch("(%d+) 0 obj\n(.-)\nendobj") do
        objects[tonumber(id)] = object
    end
    assert(#objects == 11 and objects[8]:find("/Contents 9 0 R",1,true))
    for id = 12,27 do
        objects[id] = objects[8]
        refs[#refs+1] = id .. " 0 R"
    end
    refs[#refs+1] = "10 0 R"
    objects[2] = "<< /Type /Pages /Count " .. #refs .. " /Kids [" .. table.concat(refs," ") .. "] >>"
    local pdf, offsets = "%PDF-1.4\n", {}
    for id, object in ipairs(objects) do
        offsets[id] = ("%010d 00000 n \n"):format(#pdf)
        pdf = pdf .. id .. " 0 obj\n" .. object .. "\nendobj\n"
    end
    local output = filename .. ".long.pdf"
    stream = assert(io.open(output,"wb"))
    assert(stream:write(pdf, "xref\n0 ", #objects+1, "\n0000000000 65535 f \n", table.concat(offsets),
        "trailer << /Size ", #objects+1, " /Root 1 0 R >>\nstartxref\n", #pdf, "\n%%EOF\n"))
    assert(stream:close())
    return output, #refs
end

-- Document accepts tiles created in the same whole second as a write.
-- Separate rendering and native mutations to exercise real invalidation.
local function nextSecond(guarded, action)
    local rendered = os.time()
    UI:scheduleIn(1.1, function() guarded(function()
        assert(os.time() > rendered)
        action()
    end) end)
end

local function deleteRange(reader, probe, filename, long, count)
    local trace = tap(top().movable[1][1][3].buttons_layout[1][2])
    assert(#reader.annotation.annotations == 0)
    reader = openPDF(reader, filename)
    assert(#reader.annotation.annotations == 0)
    verifyContents(reader,nil)
    probe("reader.pdf-range/write-delete-and-partial-failure","pdf-deleted",trace .. "/" .. #reader.annotation.annotations)
    local highlight = reader.highlight
    gotoPage(reader, 1)
    reader.paging:onToggleReflow()
    UI:forceRePaint()
    assert(reader.document.configurable.text_wrap == 1)
    local kopt = require("document/koptinterface")
    local lines = assert(kopt:getReflowedTextBoxesFromScratch(reader.document, 1))
    local first_line = assert(lines[1])
    local first_word = assert(first_line[1])
    local reflowRect = reader.view:pageToScreenTransform(1, Geom:new{
        x = first_word.x0, y = first_line.y0, w = first_word.x1 - first_word.x0,
        h = first_line.y1 - first_line.y0,
    })
    local point = center(assert(reflowRect, "Reflowed PDF word is outside the viewport"))
    gesture("hold", point)
    local selection = assert(highlight.selected_text)
    local word = assert(selection.text:match("^%a+"), "No reflowed PDF word was selected")
    local expected = assert(reader.view:pageToScreenTransform(1, selection.sboxes[1]))
    local native = selection.pboxes[1]
    local misplaced = reader.view:pageToScreenTransform(1, native)
    assert(not misplaced or misplaced.x ~= expected.x or misplaced.y ~= expected.y,
        "Expected different PDF coordinates after reflow")
    gesture("hold_release", point)
    assert(highlight.highlight_dialog)
    probe("reader.pdf-range/reflow-and-cross-page-range","pdf-reflow",word .. "/" .. rect(expected))
    highlight:onClose()
    reader = openPDF(reader,long)
    reader.highlight.highlight_write_into_pdf = false
    reader.view:onSetScrollMode(false)
    reader.zooming:setZoomMode("page",true)
    startRange(reader)
    gotoPage(reader,count)
    select(reader,count,"Harbour")
    local selected = assert(reader.highlight.selected_text)
    assert(selected.pos0.page == 1 and selected.pos1.page == count)
    local _, repeats = selected.text:gsub("Midway","")
    assert(repeats == count-3)
    probe("reader.pdf-range/reflow-and-cross-page-range","pdf-long-range",tostring(repeats))
    tapButton(reader.highlight.highlight_dialog,"save_book_highlight")
    assert(#reader.annotation.annotations == 1)
    segments(reader,probe,count,"pdf-long-segments-")
end

local function saveRange(reader, probe, filename, long, count, guarded, finish, repair)
    local h = reader.highlight
    h.highlight_write_into_pdf = true
    tapButton(h.highlight_dialog,"save_book_highlight")
    local item = assert(reader.annotation.annotations[1])
    reader.view:onSetScrollMode(false)
    segments(reader,probe,4,"pdf-segments-")
    h:writePdfAnnotation("content",item,"Original")
    item.note = "Original"
    verifyContents(reader,item.note)
    for _,phase in ipairs({"before","after"}) do
        for _,action in ipairs({"cancel","retry"}) do
            reader = failure(reader,probe,phase,action)
        end
    end
    reader = failure(reader,probe,"cache","cancel", repair)
    reader = failure(reader,probe,"cache","retry", repair)
    item = reader.annotation.annotations[1]
    reader.highlight:showHighlightNoteOrDialog(1)
    local note = top()
    local trace = tap(note.titlebar.left_button)
    assert(top():getButtonById("highlight_menu"))
    probe("notes.view-and-bookmarks/note-full-passage-and-source-menu","note-highlight-actions",trace)
    trace = tap(top():getButtonById("highlight_menu"))
    assert(top() == note._highlight_menu)
    probe("notes.view-and-bookmarks/note-full-passage-and-source-menu","note-highlight-edit",trace)
    top():onClose()
    tap(note.titlebar.left_button)
    trace = tap(top():getButtonById("remove_note_text"))
    assert(top().text == "Remove the note text and keep the highlight?")
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation","note-remove-text",trace)
    trace = tap(top().movable[1][1][3].buttons_layout[1][2])
    assert(not item.note and top() == reader)
    verifyContents(reader,"")
    probe("reader.pdf-range/write-delete-and-partial-failure","pdf-clear-text",trace)
    reader.bookmark:showBookmarkDetails(1)
    local details = top()
    assert(details.text == "")
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation","bookmark-empty",tostring(#details.text))
    trace = tap(row(details,3,2))
    local edit = editor()
    assert(edit:getInputText() == "")
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation","bookmark-add",trace .. "/" .. keyboard(edit))
    edit:setInputText("Delete me",true)
    trace = save(edit)
    assert(item.note == "Delete me" and top().note_context)
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation","bookmark-added",trace .. "/" .. item.note)
    top():onClose()
    reader.highlight:showHighlightNoteOrDialog(1)
    tap(top().titlebar.left_button)
    trace = tap(top():getButtonById("remove_annotation"))
    assert(top().text == "Remove this annotation and its note?")
    probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation","note-remove-annotation",trace)
    nextSecond(guarded, function()
        deleteRange(reader,probe,filename,long,count)
        finish(true)
    end)
end

local function pdfCases(reader, probe, guarded, finish, repair)
    local filename = assert(os.getenv("KINDLE_ACCEPT_PDF"))
    local long, count = longFixture(filename)
    reader = openPDF(reader, filename)
    local h = reader.highlight
    h.highlight_write_into_pdf = false
    reader.view:onSetScrollMode(false)
    local start = startRange(reader)
    assert(h.select_mode)
    probe("reader.pdf-range/reflow-and-cross-page-range", "pdf-start", tostring(start.x) .. "," .. start.y)
    gesture("tap",start)
    assert(not h.select_mode and #reader.annotation.annotations == 0)
    probe("reader.pdf-range/reflow-and-cross-page-range", "pdf-cancel", tostring(#reader.annotation.annotations))
    reader.zooming:setZoomMode("pagewidth",true)
    reader.view:onSetScrollMode(true)
    startRange(reader)
    gotoPage(reader,4)
    select(reader,4,"Harbour")
    local selected = assert(h.selected_text)
    assert(selected.pos0.page == 1 and selected.pos1.page == 4 and #selected.ext[2].pboxes == 0)
    assert(selected.text:find("Midway",1,true))
    probe("reader.pdf-range/reflow-and-cross-page-range", "pdf-range", tostring(#selected.text))
    nextSecond(guarded, function()
        assert(h.selected_text == selected)
        saveRange(reader,probe,filename,long,count,guarded,finish, repair)
    end)
end

local function preview(reader, probe, finish, guarded, repair)
    reader.highlight:showHighlightNoteOrDialog(1)
    local nav = top()
    local mode = Screen:getRotationMode()
    local trace = tap(key(nav,"view_note_page"))
    local view = assert(nav._book_passage)
    local request = assert(view.requests and view.requests.pending or view.page_request)
    local queued = assert(reader.thumbnail.thumbnails_requests[request])
    local late = assert(queued[1].when_generated_callback)
    reader.thumbnail:ensureTileGeneration()
    assert(reader.thumbnail.req_in_progress.batch_id == request and not view.image and top() == view)
    probe("notes.view-and-bookmarks/note-full-passage-and-source-menu","note-preview-loading",trace .. "/" .. view.page)
    UI:broadcastEvent(Event:new("SetRotationMode",(mode+1)%4))
    local cancelledDeadline = time.now() + time.s(15)
    local function rotated()
        guarded(function()
            assert(Screen:getRotationMode() ~= mode and not UI:isWidgetShown(view) and not nav._book_passage)
            assert(not reader.thumbnail.thumbnails_requests[request] and not view.image)
            -- A cancelled child process may still populate the thumbnail cache.
            -- Let it exit before the second rotation invalidates the old layout.
            if reader.thumbnail.req_in_progress then
                assert(time.now() < cancelledDeadline,"Cancelled thumbnail did not finish")
                return UI:scheduleIn(0.1, rotated)
            end
            probe("notes.view-and-bookmarks/note-full-passage-and-source-menu","note-preview-rotated",rect(Screen:getSize()))
            if UI:isWidgetShown(nav) then nav:onClose() end
            UI:broadcastEvent(Event:new("SetRotationMode",mode))
            UI:tickAfterNext(function() guarded(function()
                assert(Screen:getRotationMode() == mode)
                reader.highlight:showHighlightNoteOrDialog(1)
                local owner = top()
                tap(key(owner,"view_note_page"))
                local current = assert(owner._book_passage)
                late(setmetatable({}, {__index = function() error("Read stale tile") end}),request,true)
                assert(top() == current and not view.image)
                local deadline = time.now() + time.s(15)
                local function ready()
                    guarded(function()
                        if not current.image then
                            assert(time.now() < deadline,"Thumbnail timeout")
                            return UI:scheduleIn(0.1, ready)
                        end
                        assert(current.page == reader.document:getPageFromXPointer(reader.annotation.annotations[1].pos0))
                        probe("notes.view-and-bookmarks/note-full-passage-and-source-menu","note-preview-rendered",tostring(current.page))
                        local close = tap(current.close_button)
                        assert(top() == owner and not owner._book_passage)
                        probe("notes.view-and-bookmarks/note-full-passage-and-source-menu","note-preview-back",close)
                        tap(owner.titlebar.left_button)
                        tap(top():getButtonById("remove_book_note"))
                        local removed = tap(top().movable[1][1][3].buttons_layout[1][2])
                        assert(top() == reader and #reader.annotation.annotations == 1 and reader.annotation.annotations[1].note == "B")
                        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation","note-removed",removed)
                        reader.bookmark:showBookmarkDetails(1)
                        local confirm = tap(row(top(),3,1))
                        assert(top().text == "Remove this note?")
                        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation","bookmark-remove",confirm)
                        removed = tap(top().movable[1][1][3].buttons_layout[1][2])
                        assert(top() == reader and #reader.annotation.annotations == 0)
                        probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation","bookmark-removed",removed)
                        pdfCases(reader,probe,guarded,finish, repair)
                    end)
                end
                ready()
            end) end)
        end)
    end
    UI:tickAfterNext(rotated)
end

return function(reader, point, probe, finish, repair)
    local function guarded(action)
        local ok, err = xpcall(action, debug.traceback)
        if not ok then finish(false,err) end
    end
    editNotes(reader, point, probe)
    -- Go to bookmark paints a temporary marker directly to the screen.
    -- Observe it on its own page and wait for removal before rotating.
    local deadline = time.now() + time.s(10)
    local marked = false
    local function checkMarker()
        guarded(function()
            local rolling = reader.rolling
            assert(time.now() < deadline and top() == reader)
            if rolling.unmark_func and not marked then
                local marker = assert(rolling.mark_orig_content_bb)
                probe("notes.view-and-bookmarks/reader-note-bookmarks-details-and-navigation","bookmark-marker",
                    marker:getWidth() .. "x" .. marker:getHeight())
                marked = true
            end
            if rolling.mark_func or rolling.unmark_func then
                return UI:scheduleIn(0.1,checkMarker)
            end
            assert(marked and not rolling.mark_orig_content_bb)
            preview(reader,probe,finish,guarded, repair)
        end)
    end
    UI:scheduleIn(0.1,checkMarker)
end
