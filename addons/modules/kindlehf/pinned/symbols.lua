local IconWidget = require("ui/widget/iconwidget")
local TextWidget = require("ui/widget/textwidget")
local Font = require("ui/font")
local Screen = require("device").screen

local Symbols = {}
local function scale(n)
    return Screen:scaleByDPI(n)
end

-- Ordinary buttons follow the scaleBySize glyph of the adjacent control.
-- The compact toolbar uses the same DPI-based icon scale as the switch.
function Symbols.pin(bb, cx, cy, filled, size)
    size = size or scale(30)
    local icon = IconWidget:new{
        icon = filled and "hl.pinned" or "hl.pin", width = size, height = size, alpha = true,
    }
    local half = math.floor(size / 2)
    icon:paintTo(bb, cx - half, cy - half)
    icon:free()
end

function Symbols.text(bb, box, label, size, offset, bold, center)
    local widget = TextWidget:new{
        text = label, face = Font:getFace("cfont", size), bold = bold,
        max_width = math.max(1, box.w), padding = 0,
    }
    local dim = widget:getSize()
    local x = center and math.floor((box.w - dim.w) / 2) or 0
    local y = math.floor((box.h - dim.h) / 2) + scale(offset or 0)
    widget:paintTo(bb, box.x + x, box.y + y)
    widget:free()
    return dim.w
end

-- Preserve the result count even if the dictionary name is ellipsized.
function Symbols.source(bb, box, name, suffix)
    if suffix == "" then return Symbols.text(bb, box, name, 15, 11) end
    local count = TextWidget:new{ text = suffix, face = Font:getFace("cfont", 15), padding = 0 }
    local dim = count:getSize()
    local label = { x = box.x, y = box.y, w = box.w - dim.w, h = box.h }
    local width = label.w > 0 and Symbols.text(bb, label, name, 15, 11) or 0
    count:paintTo(bb, box.x + width, box.y + math.floor((box.h - dim.h) / 2) + scale(11))
    count:free()
end

function Symbols.center(box)
    return box.x + math.floor(box.w / 2), box.y + math.floor(box.h / 2)
end

function Symbols.icon(bb, box, name, size, angle)
    local side = scale(size)
    local icon = IconWidget:new{
        icon = name, width = side, height = side, rotation_angle = angle, alpha = true,
    }
    local x, y = Symbols.center(box)
    icon:paintTo(bb, x - math.floor(side / 2), y - math.floor(side / 2))
    icon:free()
end

return Symbols
