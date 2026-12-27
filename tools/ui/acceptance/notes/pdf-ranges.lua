local UI = require("ui/uimanager")
local Geom = require("ui/geometry")

return function(controls, pdfControls, failure)
    local top, rect, tap, row, editor = controls.top, controls.rect, controls.tap, controls.row, controls.editor
    local keyboard, save = controls.keyboard, controls.save
    local gesture, center, tapButton = pdfControls.gesture, pdfControls.center, pdfControls.tapButton
    local select, gotoPage, startRange = pdfControls.select, pdfControls.gotoPage, pdfControls.startRange
    local openPDF, verifyContents = pdfControls.openPDF, pdfControls.verifyContents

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

    return pdfCases
end
