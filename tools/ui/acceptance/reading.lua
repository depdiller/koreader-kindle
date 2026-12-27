-- Live Reader acceptance, shared by the release and the candidate.
local UI = require("ui/uimanager")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local time = require("ui/time")
local Layout = require("kindle_action_layout")

local function top()
    UI:forceRePaint()
    return UI:getTopmostVisibleWidget()
end

local function gesture(name, pos)
    UI:sendEvent(Event:new("Gesture", { ges = name, pos = pos, time = time.now() }))
end

local function edge(button, right)
    local box = assert(button.dimen)
    return Geom:new{ x = box.x + (right and box.w - 3 or 2), y = box.y + math.floor(box.h / 2) }
end

local function tap(button, right)
    gesture("tap", edge(button, right))
    return top()
end

local function trace(dialog)
    local result, line = {}, 0
    for i, row in ipairs(dialog.buttons) do
        if #row > 0 then line = line + 1 end
        for j, spec in ipairs(row) do
            local button = dialog.buttontable.buttons_layout[line][j]
            local box = button.dimen
            assert(box.w > 0 and box.h > 0 and box.x >= 0 and box.y >= 0
                and box.x + box.w <= Screen:getWidth() and box.y + box.h <= Screen:getHeight(),
                "Offscreen action " .. tostring(spec.text or spec.icon) .. " " .. tostring(box))
            result[#result+1] = table.concat({i, j, spec.icon or spec.text, tostring(button.enabled),
                tostring(spec.no_vertical_sep == true), box.x, box.y, box.w, box.h}, ":")
        end
    end
    assert(#result > 0)
    return table.concat(result, "|")
end

local icons = { "hl.search", "hl.lighten", "hl.note", "hl.copy", "hl.translate", "hl.dict" }
local function toolbar(panel)
    local row = panel.buttontable.buttons_layout[1]
    for i, name in ipairs(icons) do
        assert(row[i].icon == name and row[i].dimen.w >= Layout.target() - 1, name)
    end
    return row
end

local function selectWord(h, point)
    gesture("hold", point)
    assert(h.selected_text and h.selected_text.text == "Reader", "Word missing")
    gesture("hold_release", point)
    local panel = assert(h.highlight_dialog)
    assert(top() == panel)
    return panel
end

local directory = assert(os.getenv("KINDLE_ACCEPT_DIR")) .. "/reading/"
local controls = {
    top = top,
    gesture = gesture,
    edge = edge,
    tap = tap,
    trace = trace,
    toolbar = toolbar,
    selectWord = selectWord,
}
local actions = dofile(directory .. "toolbar.lua")(controls)
local styles, overlap = dofile(directory .. "annotations.lua")(controls)

return function(reader, point, probe, finish)
    local h = reader.highlight
    actions(h, point, probe)
    local panel = selectWord(h, point)
    local source = h.selected_text
    local index = assert(h:saveHighlightFormatted(false))
    UI:close(panel)
    top()
    styles(reader, index, "book-page", probe)
    reader:handleEvent(Event:new("SetViewMode", "scroll"))
    top()
    assert(reader.view.view_mode == "scroll")
    styles(reader, index, "book-scroll", probe)
    h:deleteHighlight(index)
    overlap(reader, source, probe)

    local ReaderUI = require("apps/reader/readerui")
    reader:onClose()
    ReaderUI:doShowReader(assert(os.getenv("KINDLE_ACCEPT_PDF")))
    top()
    local pdf = assert(ReaderUI.instance)
    assert(pdf.paging and pdf.document.is_pdf)
    pdf.view:onSetScrollMode(false)
    top()
    local box = pdf.document:getTextBoxes(1)[1][1]
    local rect = pdf.view:pageToScreenTransform(1, Geom:new{
        x=box.x0, y=box.y0, w=box.x1-box.x0, h=box.y1-box.y0,
    })
    local pos = Geom:new{x=math.floor(rect.x+rect.w/2), y=math.floor(rect.y+rect.h/2)}
    gesture("hold", pos)
    assert(pdf.highlight.selected_text.text == "Anchorage")
    gesture("hold_release", pos)
    local root = assert(pdf.highlight.highlight_dialog)
    top()
    index = assert(pdf.highlight:saveHighlightFormatted(false))
    UI:close(root)
    top()
    styles(pdf, index, "pdf-page", probe)
    pdf.view:onSetScrollMode(true)
    top()
    assert(pdf.view.page_scroll)
    styles(pdf, index, "pdf-scroll", probe)
    pdf.highlight:deleteHighlight(index)
    finish(true)
end
