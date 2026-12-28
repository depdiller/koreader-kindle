-- Physical hit areas are independent of the optical icon bounds.
local Geometry = {}

function Geometry.header(width, y, target, gap, both, text)
    local step = target + gap
    local close = width - math.floor((target + gap) / 2) - 2
    local controls = {}
    local function add(name, center, size)
        controls[name] = { x = center - math.floor(size / 2), y = y, w = size, h = target }
    end
    add("close", close, target)
    add("size", close - step, target)
    add("pin", close - 2 * step, target)
    add("menu", width - close, target)
    if both then
        local extra = text and math.min(target, math.max(0, width - 8 * step)) or 0
        add("switch", close - 3 * step - math.ceil(extra / 2), target + extra)
    end
    local first = controls.switch or controls.pin
    local left = controls.menu.x + target + gap
    controls.title = { x = left, y = y, w = first.x - gap - left, h = target }
    return controls
end

function Geometry.height(screen, target, dock, minimum)
    local compact = math.max(math.floor(screen * 0.345 + 0.5), target + dock + minimum)
    local expanded = math.max(math.floor(screen * 0.55125 + 0.5), compact + target)
    return math.min(compact, screen), math.min(expanded, screen)
end

function Geometry.contains(box, pos)
    return box and pos.x >= box.x and pos.x < box.x + box.w
        and pos.y >= box.y and pos.y < box.y + box.h
end

return Geometry
