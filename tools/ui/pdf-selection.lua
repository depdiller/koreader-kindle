local Device = require("device")
local DocSettings = require("docsettings")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local function gesture(name, pos)
    UIManager:sendEvent(Event:new("Gesture", { ges = name, pos = pos, time = time.now() }))
    UIManager:forceRePaint()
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
    UIManager:forceRePaint()
end

local function startRange(reader)
    -- The built-in long-press mode still starts a cross-page selection.
    G_reader_settings:saveSetting("default_highlight_action", "select")
    local start = select(reader, 1, "Anchorage")
    G_reader_settings:saveSetting("default_highlight_action", "ask")
    return start
end

-- Read the active annotations from a fresh MuPDF serialization of the test fixture.
local function readFixtureMarkup(reader, output, label)
    local path = output .. "/" .. label .. ".pdf"
    reader.document._document:writeDocument(path)
    local stream = assert(io.open(path, "rb"))
    local pdf = stream:read("*a")
    stream:close()
    local page_numbers, page_count = {}, 0
    local kids = assert(pdf:match("/Type/Pages/Count%s+%d+/Kids%[([^%]]+)%]"))
    for ref in kids:gmatch("(%d+) 0 R") do
        page_count = page_count + 1
        page_numbers[ref] = page_count
    end
    local contents = {}
    for object in pdf:gmatch("\n%d+ 0 obj\n(.-)\nendobj") do
        if object:find("/Subtype/Highlight", 1, true) then
            local ref = assert(object:match("/P%s+(%d+) 0 R"))
            local page = assert(page_numbers[ref])
            assert(contents[page] == nil, "Fixture has more than one markup on the page")
            contents[page] = object:match("/Contents%(([^()]*)%)") or ""
        end
    end
    return contents
end

local function findEditor()
    for widget in UIManager:topdown_widgets_iter() do
        if widget.getInputText then return widget end
    end
end

local function checkPartialWrite(reader, item, output, case)
    assert(case == "cancel" or case == "retry", "Unknown PDF write case")
    local phase = os.getenv("KINDLE_PDF_WRITE_INJECTION") or "before"
    assert(phase == "before" or phase == "after", "Unknown PDF write injection phase")
    local highlight, document = reader.highlight, reader.document
    local filename = document.file
    local old_note, draft = "Original note in sidecar", "Draft for all pages"
    local expected, pages = {}, {}
    for page = item.pos0.page, item.pos1.page do
        local part = item.ext[page]
        if part and #part.pboxes > 0 then
            pages[#pages + 1] = page
            expected[page] = "Original content on page " .. page
            document:updateHighlightContents(page, highlight:getSavedExtendedHighlightPage(item, page), expected[page])
        end
    end
    assert(#pages >= 3, "The fixture needs three visible markup placements")
    item.note = old_note
    local seeded = readFixtureMarkup(reader, output, "pdf-write-seeded")
    for _, page in ipairs(pages) do
        assert(seeded[page] == expected[page], "Could not seed PDF annotation content")
    end
    assert(seeded[2] == nil, "The empty page should have no markup")
    highlight:editNote(1)
    local editor = findEditor()
    assert(editor and editor:getInputText() == old_note, "Stock book note editor did not open")
    editor:setInputText(draft)
    local save = editor.buttons[1][3].callback
    local injected = 0
    local seam, replace
    if document.updateHighlightContentsBatch then
        seam = "_writeNotePlacement"
        replace = function(self, update, index, value)
            if index ~= 2 then return update(index, value) end
            injected = injected + 1
            if phase == "after" then update(index, value) end
            error("Injected failure on the second markup placement")
        end
    else
        seam = "updateHighlightContents"
        local write = document[seam]
        replace = function(self, page, part, value)
            if page ~= pages[2] then return write(self, page, part, value) end
            injected = injected + 1
            if phase == "after" then write(self, page, part, value) end
            error("Injected failure on the second markup placement")
        end
    end
    local previous = rawget(document, seam)
    document[seam] = replace
    local ok, err = pcall(save)
    document[seam] = previous
    if not ok then error(err, 0) end
    assert(injected == 1, "The write did not reach the injected MuPDF failure")
    assert(UIManager:isWidgetShown(editor) and editor:getInputText() == draft and item.note == old_note,
        "Failed Save lost the draft or changed the sidecar value")
    local failed_sidecar = item.note
    local notice = UIManager:getTopmostVisibleWidget()
    assert(notice and notice.text == "Could not save this note. Your draft is still open.",
        "Failed Save did not report the error")
    UIManager:close(notice)
    local before_retry = readFixtureMarkup(reader, output, "pdf-write-after-failure")
    if case == "cancel" then
        assert(editor:onCloseDialog(), "Could not cancel the failed draft")
    else
        save()
        assert(item.note == draft, "Retry did not update the sidecar value")
    end
    assert(not UIManager:isWidgetShown(editor), "The resolved editor stayed open")
    reader:onClose()
    ReaderUI:doShowReader(filename)
    UIManager:forceRePaint()
    local reopened = assert(ReaderUI.instance)
    local reopened_markup = readFixtureMarkup(reopened, output, "pdf-write-reopened")
    local sidecar = assert(DocSettings:open(filename):readSetting("annotations"))
    local report = assert(io.open(output .. "/pdf-write.tsv", "w"))
    report:write("page\tseeded\tfailed\treopened\n")
    for _, page in ipairs(pages) do
        report:write(("%d\t%s\t%s\t%s\n"):format(page, seeded[page], before_retry[page], reopened_markup[page]))
    end
    report:write(("sidecar\t%s\t%s\t%s\n"):format(old_note, failed_sidecar, sidecar[1].note))
    report:close()
    assert(reopened_markup[2] == nil, "The empty page gained markup")
    assert(sidecar[1].note == (case == "cancel" and old_note or draft), "Unexpected reopened sidecar value")
    for _, page in ipairs(pages) do
        if case == "cancel" then
            assert(reopened_markup[page] == expected[page], "PDF_PARTIAL_PAGE_WRITE_PERSISTED")
            assert(before_retry[page] == expected[page], "PDF_PARTIAL_PAGE_WRITE_BEFORE_CANCEL")
        else
            assert(reopened_markup[page] == draft, "Retry did not update all PDF placements")
            assert(before_retry[page] == expected[page], "PDF_PARTIAL_PAGE_WRITE_BEFORE_RETRY")
        end
    end
end

local function checkReflow(reader, output)
    local highlight = reader.highlight
    gotoPage(reader, 1)
    reader.paging:onToggleReflow()
    UIManager:forceRePaint()
    assert(reader.document.configurable.text_wrap == 1)
    local kopt = require("document/koptinterface")
    local lines = assert(kopt:getReflowedTextBoxesFromScratch(reader.document, 1))
    local first_line = assert(lines[1])
    local first_word = assert(first_line[1])
    local rect = reader.view:pageToScreenTransform(1, Geom:new{
        x = first_word.x0, y = first_line.y0, w = first_word.x1 - first_word.x0,
        h = first_line.y1 - first_line.y0,
    })
    local point = center(assert(rect, "Reflowed PDF word is outside the viewport"))
    gesture("hold", point)
    local selection = assert(highlight.selected_text)
    local word = assert(selection.text:match("^%a+"), "No reflowed PDF word was selected")
    local expected = assert(reader.view:pageToScreenTransform(1, selection.sboxes[1]))
    local native = selection.pboxes[1]
    local misplaced = reader.view:pageToScreenTransform(1, native)
    assert(not misplaced or misplaced.x ~= expected.x or misplaced.y ~= expected.y,
        "Expected different PDF coordinates after reflow")
    gesture("hold_release", point)
    Device.screen:shot(output .. "/pdf-reflow-selection.png")

    local lookup = reader.dictionary.onLookupWord
    local function verify(box, index)
        local lookup_count = 0
        reader.dictionary.onLookupWord = function(_, text, _, boxes, source)
            lookup_count = lookup_count + 1
            assert(source == highlight and text == word)
            local actual = assert(boxes[1], "Reflowed PDF word has no dictionary anchor")
            assert(actual.x == box.x and actual.y == box.y and actual.w == box.w and actual.h == box.h,
                ("Wrong reflowed PDF anchor: %s vs %s"):format(tostring(actual), tostring(box)))
        end
        tapButton(assert(highlight.highlight_dialog), "lookup_book_selection")
        reader.dictionary.onLookupWord = lookup
        assert(lookup_count == 1)
        highlight:clear()
        if index then assert(highlight:getHighlightVisibleBoxes(index)) end
    end
    verify(expected)

    gesture("hold", point)
    gesture("hold_release", point)
    tapButton(highlight.highlight_dialog, "save_book_highlight")
    local index = #reader.annotation.annotations
    local visible = assert(highlight:getHighlightVisibleBoxes(index))
    local saved_box = assert(reader.view:pageToScreenTransform(1, visible[1]))
    gesture("tap", center(saved_box))
    local editor = UIManager:getTopmostVisibleWidget()
    assert(editor ~= reader and editor.buttons[1][6].text == "…")
    gesture("tap", center(editor.buttontable.buttons_layout[1][6].dimen))
    verify(saved_box, index)
end

local function checkVocabularyPreview(filename, selection, output, finish)
    local reader = assert(ReaderUI.instance)
    reader:onClose()
    ReaderUI:doShowReader(filename)
    UIManager:forceRePaint()
    reader = assert(ReaderUI.instance)
    local notes = require("vocab_notes")
    local card = notes.capture("PDF source fixture", "A test definition", reader, selection)
    local position, available, range = notes.resolveSource(card, reader)
    assert(position == selection.pos0.page and range and range[2].page == selection.pos1.page,
        "Vocabulary did not retain the PDF selection coordinates")
    local previews = require("kindle_vocab_passage")
    local preview = previews.show(reader, reader, position, reader.document:getPageCount(), available, { range = range })
    local origin = reader.paging.current_page
    local deadline = time.now() + time.s(12)
    local function step()
        local pending = preview.requests and preview.requests.pending or preview.page_request
        if pending and time.now() < deadline then
            UIManager:scheduleIn(0.05, step)
            return
        end
        local ok, err = xpcall(function()
            local image = assert(not pending and preview.image, "PDF source page did not render")
            local gray = 0
            for y = 0, image:getHeight() - 1, 3 do
                for x = 0, image:getWidth() - 1, 3 do
                    local shade = image:getPixel(x, y):getColor8().a
                    if shade >= 140 and shade <= 210 then gray = gray + 1 end
                end
            end
            assert((gray > 30) == (preview.page ~= 2), "Wrong highlight on PDF source page " .. preview.page)
            UIManager:forceRePaint()
            Device.screen:shot(output .. "/pdf-vocabulary-source-" .. preview.page .. ".png")
            if preview.page < selection.pos1.page then
                preview:onNextPage()
                deadline = time.now() + time.s(12)
                UIManager:nextTick(step)
            else
                preview:onClose()
                assert(reader.paging.current_page == origin and #reader.annotation.annotations == 1,
                    "Vocabulary preview changed the reader or its original annotations")
                finish(true)
            end
        end, debug.traceback)
        if not ok then finish(false, err) end
    end
    step()
end

return function(current_reader, _, output, finish)
    local ok, err = xpcall(function()
        local filename = assert(os.getenv("KINDLE_SELECTION_PDF"))
        current_reader:onClose()
        ReaderUI:doShowReader(filename)
        UIManager:forceRePaint()
        local reader = assert(ReaderUI.instance)
        assert(reader.document.file == filename and reader.paging)
        local highlight = reader.highlight
        reader.view:onSetScrollMode(false)

        local start = startRange(reader)
        assert(highlight.select_mode and #reader.annotation.annotations == 1)
        gesture("tap", start)
        assert(not highlight.select_mode and #reader.annotation.annotations == 0,
            "Cancel left a temporary PDF annotation")

        reader.zooming:setZoomMode("pagewidth", true)
        reader.view:onSetScrollMode(true)
        assert(reader.view.page_scroll)
        startRange(reader)
        local end_page = reader.document:getPageCount()
        gotoPage(reader, end_page)
        for _, page in ipairs(reader.view:getCurrentPageList()) do
            assert(page ~= 1, "Fixture must hide the start of the PDF selection")
        end
        local last = select(reader, end_page, "Harbour")
        local root = assert(highlight.highlight_dialog, "Ending the range did not open its actions")
        local selection = assert(highlight.selected_text)
        assert(selection.pos0.page == 1 and selection.pos1.page == end_page and selection.ext[end_page])
        assert(selection.text:find("Anchorage", 1, true) and selection.text:find("Midway", 1, true)
            and selection.text:find("Harbour", 1, true), "PDF selection lost text from a page")
        assert(selection.text:find("print. Midway", 1, true) and selection.text:find("print. Harbour", 1, true),
            "Text across PDF pages has no word separator")
        assert(selection.ext[2] and #selection.ext[2].pboxes == 0, "Blank page contributed selection boxes")
        local document = reader.document
        local getTextBoxes = document.getTextBoxes
        local lookups = 0
        document.getTextBoxes = function(self, page)
            lookups = lookups + 1
            return getTextBoxes(self, page)
        end
        local extracted, part = pcall(highlight.getExtendedHighlightPage, highlight, selection.pos0, selection.pos1, 1)
        document.getTextBoxes = getTextBoxes
        assert(extracted, part)
        assert(lookups == 1, "Unexpected number of PDF text box lookups: " .. lookups)
        assert(part.text ~= "" and selection.text:sub(1, #part.text) == part.text,
            "PDF extraction changed the first page of the range")
        -- Only the regular range scenario consumes these two pre-fault frames.
        local failure_case = os.getenv("KINDLE_PDF_WRITE_FAILURE_CASE")
        if not failure_case then
            Device.screen:shot(output .. "/pdf-selection-end.png")
        end

        local lookup = reader.dictionary.onLookupWord
        local function checkLookup()
            local lookup_count = 0
            reader.dictionary.onLookupWord = function(_, text, _, boxes, source)
                lookup_count = lookup_count + 1
                assert(source == highlight and text:find("Midway", 1, true))
                assert(boxes and #boxes > 0, "Offscreen PDF start discarded all dictionary anchors")
                for _, box in ipairs(boxes) do
                    assert(box.w > 0 and box.h > 0 and box.x >= 0 and box.y >= 0)
                    assert(box.x + box.w <= Device.screen:getWidth() and box.y + box.h <= Device.screen:getHeight())
                end
                for _, box in ipairs(boxes) do
                    if last.x >= box.x and last.x <= box.x + box.w
                            and last.y >= box.y and last.y <= box.y + box.h then
                        return
                    end
                end
                error("Dictionary anchors missed the selection on the visible PDF page")
            end
            tapButton(highlight.highlight_dialog, "lookup_book_selection")
            reader.dictionary.onLookupWord = lookup
            assert(lookup_count == 1)
        end
        checkLookup()
        assert(not UIManager:isWidgetShown(root))

        -- Save through the selection toolbar and reopen the annotation from its visible end.
        highlight.highlight_write_into_pdf = true
        highlight:onShowHighlightMenu()
        UIManager:forceRePaint()
        tapButton(highlight.highlight_dialog, "save_book_highlight")
        local saved = assert(reader.annotation.annotations[1], "Highlight button did not save the PDF range")
        assert(saved.ext[1] and saved.ext[2] and #saved.ext[2].pboxes == 0 and saved.ext[end_page])
        gesture("tap", last)
        local editor = UIManager:getTopmostVisibleWidget()
        assert(editor ~= reader and editor.buttons[1][6].text == "…")
        gesture("tap", center(editor.buttontable.buttons_layout[1][6].dimen))
        if not failure_case then
            Device.screen:shot(output .. "/pdf-saved-selection-end.png")
        end
        checkLookup()
        assert(#reader.annotation.annotations == 1)

        if failure_case then
            checkPartialWrite(reader, saved, output, failure_case)
            return finish(true)
        end

        local function pdfData(name)
            local path = output .. "/" .. name .. ".pdf"
            -- A fresh copy exposes the active object values after an incremental update.
            reader.document._document:writeDocument(path)
            local pdf = assert(io.open(path, "rb"))
            local content = pdf:read("*a")
            pdf:close()
            return content
        end
        local note, marker = "Reviewing the coast", "Coastal marker without PDF markup"
        local util = require("ffi/util")
        local function saveEditor(text)
            local editor = assert(findEditor(), "Book note editor not found")
            editor:setInputText(text, true)
            UIManager:forceRePaint()
            gesture("tap", center(editor.button_table.buttons_layout[1][3].dimen))
            assert(not UIManager:isWidgetShown(editor), "Save left the Book note editor open")
        end
        local function reopen(stage, expected_count, expected_note, marker_only)
            reader:onClose()
            util.copyFile(filename, output .. "/pdf-note-" .. stage .. ".pdf")
            local annotations = DocSettings:open(filename):readSetting("annotations") or {}
            local item = annotations[1]
            assert(#annotations == expected_count and (not item or item.note == expected_note),
                "Unexpected persisted PDF note sidecar")
            if item then assert((item.drawer == "none") == (marker_only == true)) end
            local metrics = assert(io.open(output .. "/pdf-note-persistence.tsv", stage == "saved" and "w" or "a"))
            metrics:write(("%s\t%d\t%s\t%s\t%s\t%s\n"):format(stage, #annotations, tostring(item and item.note),
                tostring(item and item.drawer), tostring(item and item.pos0.page), tostring(item and item.pos1.page)))
            metrics:close()
            ReaderUI:doShowReader(filename)
            UIManager:forceRePaint()
            reader = assert(ReaderUI.instance)
            highlight = reader.highlight
            highlight.highlight_write_into_pdf = true
            assert(#reader.annotation.annotations == #annotations)
            if item then assert(reader.annotation.annotations[1].note == item.note) end
            return reader.annotation.annotations[1]
        end
        if document.updateHighlightContentsBatch then
            local middle = saved.ext[3]
            saved.ext[3] = nil
            local ok, problem = pcall(highlight.writePdfAnnotation, highlight, "content", saved, note)
            saved.ext[3] = middle
            assert(not ok and problem:find("Missing saved PDF note placement geometry", 1, true))
            assert(not pdfData("pdf-with-missing-placement"):find(note, 1, true),
                "Incomplete sidecar coordinates allowed a partial note update")
        end
        highlight:editNote(1)
        saveEditor(note)
        assert(saved.note == note, "Saving through the editor did not update the book note")
        assert(pdfData("pdf-with-note"):find(note, 1, true), "MuPDF did not save note content in the annotation")
        saved = reopen("saved", 1, note)
        local origin = reader.paging.current_page
        highlight:showHighlightNoteOrDialog(1)
        local book_note = UIManager:getTopmostVisibleWidget()
        UIManager:forceRePaint()
        gesture("tap", center(assert(book_note.button_table:getButtonById("view_note_page")).dimen))
        local preview = assert(book_note._book_passage)
        assert(preview.page == saved.pos0.page and preview.page ~= origin, "PDF preview must open at the annotation start")
        preview:onClose()
        assert(UIManager:getTopmostVisibleWidget() == book_note and reader.paging.current_page == origin)
        book_note:onClose()
        highlight:removeBookNoteText(saved)
        local content = pdfData("pdf-after-remove-note")
        assert(not saved.note and content:find("/Subtype/Highlight", 1, true)
            and not content:find(note, 1, true), "MuPDF did not clear the note and preserve highlight markup")

        reopen("text-removed", 1)
        highlight:deleteHighlight(1)
        reopen("deleted", 0)

        gotoPage(reader, 1)
        select(reader, 1, "Anchorage")
        highlight:addNote()
        highlight:onClose()
        saveEditor(marker)
        reopen("marker", 1, marker, true)
        highlight:deleteHighlight(1)
        reopen("marker-deleted", 0)

        reader.view:onSetScrollMode(false)
        gotoPage(reader, 3)
        G_reader_settings:saveSetting("default_highlight_action", "select")
        select(reader, 3, "Midway")
        G_reader_settings:saveSetting("default_highlight_action", "ask")
        gotoPage(reader, 4)
        select(reader, 4, "Harbour")
        highlight:onShowHighlightMenu()
        UIManager:forceRePaint()
        tapButton(highlight.highlight_dialog, "save_book_highlight")
        highlight:editNote(1)
        saveEditor(note)
        reopen("contiguous-saved", 1, note)
        highlight:deleteHighlight(1)
        reopen("contiguous-deleted", 0)
        checkReflow(reader, output)
        checkVocabularyPreview(filename, selection, output, finish)
    end, debug.traceback)
    if not ok then finish(false, err) end
end
