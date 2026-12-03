local Device = require("device")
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

local function chooseRange(highlight)
    local dialog = assert(highlight.highlight_dialog)
    assert(dialog:getButtonById("highlight_more"), "PDF selection cannot be continued under More")
    tapButton(dialog, "highlight_more")
    tapButton(UIManager:getTopmostVisibleWidget(), "extend_book_selection")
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

        local start = select(reader, 1, "Anchorage")
        chooseRange(highlight)
        assert(highlight.select_mode and #reader.annotation.annotations == 1)
        gesture("tap", start)
        assert(not highlight.select_mode and #reader.annotation.annotations == 0,
            "Cancel left a temporary PDF annotation")

        reader.zooming:setZoomMode("pagewidth", true)
        reader.view:onSetScrollMode(true)
        assert(reader.view.page_scroll)
        select(reader, 1, "Anchorage")
        chooseRange(highlight)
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
        Device.screen:shot(output .. "/pdf-selection-end.png")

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
        Device.screen:shot(output .. "/pdf-saved-selection-end.png")
        checkLookup()
        assert(#reader.annotation.annotations == 1)

        local function pdfData(name)
            local path = output .. "/" .. name .. ".pdf"
            -- A fresh copy exposes the active object values after an incremental update.
            reader.document._document:writeDocument(path)
            local pdf = assert(io.open(path, "rb"))
            local content = pdf:read("*a")
            pdf:close()
            return content
        end
        local note = "Reviewing the coast"
        saved.note = note
        highlight:writePdfAnnotation("content", saved, note)
        assert(pdfData("pdf-with-note"):find(note, 1, true), "MuPDF did not save note content in the annotation")
        highlight:removeBookNoteText(saved)
        local content = pdfData("pdf-after-remove-note")
        assert(not saved.note and content:find("/Subtype/Highlight", 1, true)
            and not content:find(note, 1, true), "MuPDF did not clear the note and preserve highlight markup")
    end, debug.traceback)
    finish(ok, err)
end
