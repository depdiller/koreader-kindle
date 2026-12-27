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

local function startRange(reader)
    -- The built-in long-press mode still starts a cross-page selection.
    G_reader_settings:saveSetting("default_highlight_action", "select")
    local start = select(reader, 1, "Anchorage")
    G_reader_settings:saveSetting("default_highlight_action", "ask")
    return start
end

local function findEditor()
    for widget in UIManager:topdown_widgets_iter() do
        if widget.getInputText then return widget end
    end
end

local directory = assert(os.getenv("KINDLE_UI_DIR")) .. "/pdf-selection/"
local checkPartialWrite = dofile(directory .. "partial-write.lua")
local checkPersistence = dofile(directory .. "persistence.lua")
local checkReflow = dofile(directory .. "reflow.lua")
local checkVocabularyPreview = dofile(directory .. "vocabulary-preview.lua")

local controls = {
    gesture = gesture,
    center = center,
    tapButton = tapButton,
    select = select,
    gotoPage = gotoPage,
    findEditor = findEditor,
}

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
            checkPartialWrite(reader, saved, output, failure_case, findEditor)
            return finish(true)
        end

        reader = checkPersistence(reader, filename, saved, output, controls)
        checkReflow(reader, output, controls)
        checkVocabularyPreview(filename, selection, output, finish)
    end, debug.traceback)
    if not ok then finish(false, err) end
end
