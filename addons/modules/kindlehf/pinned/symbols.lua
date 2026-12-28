local BB = require("ffi/blitbuffer")
local IconWidget = require("ui/widget/iconwidget")
local TextWidget = require("ui/widget/textwidget")
local Font = require("ui/font")
local Screen = require("device").screen

local Symbols = {}
local function scale(n)
    return Screen:scaleByDPI(n)
end

-- KOReader v2025.10 has no pin asset. Rasterize the same upright pin for
-- the two states, keeping the outline and changing just the head fill.
function Symbols.pin(bb, cx, cy, filled)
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
    if filled then
        bb:paintRect(cx - body, cy - scale(11), 2 * body, scale(11), black)
    else
        bb:paintRect(cx - body, cy - scale(11), stroke, scale(11), black)
        bb:paintRect(cx + body - stroke, cy - scale(11), stroke, scale(11), black)
    end
    for i = 0, shoulder - 1 do
        local half = body + i
        local y = cy - 1 + i
        if filled then
            bb:paintRect(cx - half, y, 2 * half, 1, black)
        else
            bb:paintRect(cx - half, y, stroke, 1, black)
            bb:paintRect(cx + half - stroke, y, stroke, 1, black)
        end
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
