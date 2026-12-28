local BB = require("ffi/blitbuffer")
local IconWidget = require("ui/widget/iconwidget")
local TextWidget = require("ui/widget/textwidget")
local Font = require("ui/font")
local Screen = require("device").screen

local Symbols = {}
local function scale(n)
    return Screen:scaleByDPI(n)
end

-- Match the ordinary TitleBar's scaleBySize icon, independent of the
-- physical tap target. mdlight/close.svg has its ink at y=10.5/20.
local function outline(bb, cx, cy, size)
    local black = BB.COLOR_BLACK
    if size then
        cy = cy + math.floor(size * 0.525 + 0.5) - math.floor(size / 2)
    else
        size = scale(32)
    end
    local radius = math.floor(size / 3 + 0.5)
    local half = math.floor(size * 3 / 8 + 0.5)
    local cap = math.floor(size / 4 + 0.5)
    local body = math.floor(size / 6 + 0.5)
    local stroke = math.max(1, math.floor(size / 17 + 0.5))
    local stem = math.max(2, 2 * math.floor(size / 28 + 0.5))
    local brim = cy + math.floor(size / 12 + 0.5)
    local shoulder = brim - radius + body
    bb:paintRect(cx - cap, cy - half, 2 * cap, stroke, black)
    for y = cy - half + stroke, brim - 1 do
        local edge = body + math.max(0, y - shoulder)
        bb:paintRect(cx - edge, y, stem, 1, black)
        bb:paintRect(cx + edge - stem, y, stem, 1, black)
    end
    bb:paintRect(cx - radius, brim, 2 * radius, stroke, black)
    bb:paintRect(cx - stem / 2, brim + stroke, stem, cy + half - brim - stroke, black)
end

-- Keep the pinned panel's original filled icon and geometry.
function Symbols.pin(bb, cx, cy, filled, size)
    if not filled then return outline(bb, cx, cy, size) end
    local black = BB.COLOR_BLACK
    local stroke = scale(2)
    local function bar(radius, y)
        bb:paintRect(cx - scale(radius), cy + scale(y), 2 * scale(radius), stroke, black)
    end
    bar(9, -12)
    bar(11, 3)
    bb:paintRect(cx - math.floor(stroke / 2), cy + scale(4), stroke, scale(8), black)
    local shoulder = scale(5)
    local body = scale(6)
    bb:paintRect(cx - body, cy - scale(11), 2 * body, scale(11), black)
    for i = 0, shoulder - 1 do
        local half = body + i
        bb:paintRect(cx - half, cy - 1 + i, 2 * half, 1, black)
    end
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
