local UI = require("ui/uimanager")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local ReaderUI = require("apps/reader/readerui")
local time = require("ui/time")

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

return {
    gesture = gesture,
    center = center,
    tapButton = tapButton,
    select = select,
    gotoPage = gotoPage,
    startRange = startRange,
    openPDF = openPDF,
    verifyContents = verifyContents,
}
