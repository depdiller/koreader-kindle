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

-- Sample a line only once per panel size. Snapping the overlay to a line
-- boundary keeps the first/last visible row readable without reflowing CRE.
-- Never probe on a page turn or when replacing another article of this size.
function Geometry.align(session, width, screen, height, minimum)
    local reader = session.reader
    if not reader.rolling or height >= screen then return height end
    local heights = session.heights or {}
    session.heights = heights
    local key = session.at_top and -height or height
    if heights[key] then return math.max(minimum, heights[key]) end
    local edge = session.at_top and height or screen - height
    local doc = reader.document
    local ok, word = pcall(doc.getWordFromPosition, doc, { x = math.floor(width / 2), y = edge }, true)
    local mark = reader.highlight.selected_text
    if mark and mark.pos0 and mark.pos1 then doc:getTextFromXPointers(mark.pos0, mark.pos1, true) end
    local box = ok and word and word.sbox
    local aligned = height
    if box and box.y <= edge and edge < box.y + box.h and box.h < screen / 10 then
        local y = box.y
        if edge - y >= box.h / 2 then y = y + box.h end
        aligned = session.at_top and y or screen - y
    end
    heights[key] = aligned
    return math.max(minimum, aligned)
end

-- Choose the edge once, using the final line-aligned boundary. Later
-- replacements and page turns must not move a panel placed by the reader.
function Geometry.fit(session, width, screen, height, minimum)
    local aligned = Geometry.align(session, width, screen, height, minimum)
    if session.at_top ~= nil then return aligned end
    local reader = session.reader
    local selection = session.selection
    local highlight = reader.highlight
    local pos = selection and highlight.hold_screen_pos
    local bottom = pos and pos.y + 1 or 0
    if selection and selection.sboxes then
        for _, box in ipairs(selection.sboxes) do
            if reader.paging and highlight.hold_pos then
                box = reader.view:pageToScreenTransform(highlight.hold_pos.page, box)
            end
            if box then bottom = math.max(bottom, box.y + box.h) end
        end
    end
    session.at_top = bottom > screen - aligned
    if session.at_top then return Geometry.align(session, width, screen, height, minimum) end
    return aligned
end

function Geometry.contains(box, pos)
    return box and pos.x >= box.x and pos.x < box.x + box.w
        and pos.y >= box.y and pos.y < box.y + box.h
end

return Geometry
