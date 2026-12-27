local DocSettings = require("docsettings")
local ReaderUI = require("apps/reader/readerui")
local UIManager = require("ui/uimanager")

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

return function(reader, item, output, case, findEditor)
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
