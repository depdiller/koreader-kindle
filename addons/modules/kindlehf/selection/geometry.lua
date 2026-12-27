local Screen = require("device").screen
local Geom = require("ui/geometry")
local Layout = require("kindle_action_layout")
local Geometry = {}

local function collect(boxes, highlight, rectangles, page)
    for _, box in ipairs(rectangles or {}) do
        local rect = box
        if page then rect = highlight.view:pageToScreenTransform(page, box) end
        if rect then
            local x = math.max(0, rect.x)
            local y = math.max(0, rect.y)
            local right = math.min(Screen:getWidth(), rect.x + rect.w)
            local bottom = math.min(Screen:getHeight(), rect.y + rect.h)
            if right > x and bottom > y then
                boxes[#boxes + 1] = Geom:new{ x = x, y = y, w = right - x, h = bottom - y }
            end
        end
    end
end

local function pageBoxes(document, selection, page, saved)
    local part = selection.ext and selection.ext[page]
    if part then
        return document:getPageBoxesFromPositions(page, part.pos0, part.pos1)
    end
    if selection.ext or not selection.pos0 or page ~= selection.pos0.page then return end
    if saved then return document:getPageBoxesFromPositions(page, selection.pos0, selection.pos1) end
    return selection.sboxes or selection.pboxes
end

function Geometry.boxes(highlight, index)
    local selection = highlight.selected_text
    if index then selection = highlight.ui.annotation.annotations[index] end
    local boxes = {}
    if not selection then return boxes end
    if highlight.ui.paging then
        for _, page in ipairs(highlight.view:getCurrentPageList()) do
            collect(boxes, highlight, pageBoxes(highlight.document, selection, page, index), page)
        end
    else
        local visible = index and highlight:getHighlightVisibleBoxes(index)
        collect(boxes, highlight, visible or selection.sboxes or selection.pboxes)
    end
    return boxes
end

function Geometry.anchor(self, dialog, index, size)
    local position = G_reader_settings:readSetting("highlight_dialog_position", "gesture")
    local boxes = Geometry.boxes(self, index)
    if #boxes == 0 and self.hold_screen_pos then
        local pos = self.hold_screen_pos
        boxes[1] = Geom:new{ x = pos.x, y = pos.y, w = 1, h = 1 }
    end
    return Layout.selectionAnchor(size or dialog:getContentSize(), boxes, position)
end

function Geometry.submenuAnchor(self, index, box, trigger)
    local parents = {}
    local menu = self.highlight_dialog
    while menu do
        parents[#parents + 1] = menu:getContentSize()
        menu = menu.highlight_submenu
    end
    return Layout.anchor(box, trigger, {
        parents = parents,
        frames = parents,
        selection = Geometry.boxes(self, index),
        prefer_down = true,
        side_margin = Layout.selectionSideMargin(),
    })
end

return Geometry
