local DocSettings = require("docsettings")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")

return function(reader, filename, saved, output, controls)
    local gesture, center, tapButton = controls.gesture, controls.center, controls.tapButton
    local select, gotoPage, findEditor = controls.select, controls.gotoPage, controls.findEditor
    local highlight, document = reader.highlight, reader.document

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
    return reader
end
