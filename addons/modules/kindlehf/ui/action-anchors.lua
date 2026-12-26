local Anchors = {}

function Anchors.overlapArea(x, y, box, rectangles)
    local area = 0
    for _, rect in ipairs(rectangles) do
        local w = math.min(rect.x + rect.w, x + box.w) - math.max(rect.x, x)
        local h = math.min(rect.y + rect.h, y + box.h) - math.max(rect.y, y)
        area = area + math.max(0, w) * math.max(0, h)
    end
    return area
end

function Anchors.selection(box, boxes, bounds, position, screen_w, screen_h, padding, side_margin)
    side_margin = side_margin or padding
    local x_min, x_max = side_margin, screen_w - side_margin - box.w
    local y_min, y_max = padding, screen_h - padding - box.h
    local center = math.floor((screen_w - box.w) / 2)
    local function at(x, y)
        -- Supplying the menu width keeps MovableContainer's RTL alignment symmetric.
        return { x = x, y = y, w = box.w, h = 0 }, true
    end

    if position == "center" then return end
    if position == "top" then return at(center, y_min) end
    if position == "bottom" then return at(center, y_max) end

    if not bounds then return end
    local x = math.max(x_min, math.min(x_max, math.floor(bounds.x + (bounds.w - box.w) / 2)))
    local y = math.max(y_min, math.min(y_max, math.floor(bounds.y + (bounds.h - box.h) / 2)))
    local above, below = bounds.y - padding - box.h, bounds.y + bounds.h + padding
    if below <= y_max then return at(x, below) end
    if above >= y_min then return at(x, above) end

    -- A tall selection can leave usable room beside the text, especially in landscape.
    local left, right = bounds.x - padding - box.w, bounds.x + bounds.w + padding
    if left >= x_min and (right > x_max or x - left <= right - x) then return at(left, y) end
    if right <= x_max then return at(right, y) end

    if Anchors.overlapArea(x, y_min, box, boxes) < Anchors.overlapArea(x, y_max, box, boxes) then
        return at(x, y_min)
    end
    return at(x, y_max)
end

-- Align the leading edge with the title icon. If neither side fits,
-- let the caller use the full placement search with protected controls.
function Anchors.title(box, icon, width, bottom, mirrored)
    local x = mirrored and icon.x + icon.w - box.w or icon.x
    local below, above = icon.y + icon.h, icon.y - box.h
    local y
    if below + box.h <= bottom then
        y = below
    elseif above >= 0 and icon.y <= bottom then
        y = above
    else
        return
    end
    return { x = math.max(0, math.min(width - box.w, x)), y = y, w = box.w, h = 0 }
end

local function frameBands(frames, gap)
    local bands = {}
    for _, frame in ipairs(frames) do
        local x, y = frame.x - gap, frame.y - gap
        local w, h = frame.w + 2 * gap, frame.h + 2 * gap
        local thickness = 2 * gap
        bands[#bands + 1] = { x = x, y = y, w = w, h = thickness }
        bands[#bands + 1] = { x = x, y = y + h - thickness, w = w, h = thickness }
        bands[#bands + 1] = { x = x, y = y, w = thickness, h = h }
        bands[#bands + 1] = { x = x + w - thickness, y = y, w = thickness, h = h }
    end
    return bands
end

function Anchors.place(box, trigger, options, viewport, gap, trigger_gap, frame_clearance)
    local parents, selection = options.parents or {}, options.selection or {}
    local protected = options.protected or {}
    local borders = frameBands(options.frames or {}, frame_clearance)
    local parent = parents[#parents] or trigger
    local side_margin = options.side_margin or gap
    local xmin, ymin = viewport.x + side_margin, viewport.y + gap
    local xmax = math.max(xmin, viewport.x + viewport.w - box.w - side_margin)
    local ymax = math.max(ymin, viewport.y + viewport.h - box.h - gap)
    local xc = math.floor(trigger.x + (trigger.w - box.w) / 2)
    local yc = math.floor(trigger.y + (trigger.h - box.h) / 2)
    local function clamp(value, lo, hi)
        return math.max(lo, math.min(hi, value))
    end
    local xs, ys, has_x, has_y = {}, {}, {}, {}
    local function addX(x)
        x = clamp(x, xmin, xmax)
        if has_x[x] then return end
        has_x[x], xs[#xs + 1] = true, x
    end
    local function addY(y)
        y = clamp(y, ymin, ymax)
        if has_y[y] then return end
        has_y[y], ys[#ys + 1] = true, y
    end

    -- The smallest overlap occurs at an edge or where the popup is centered on the trigger.
    addX(xc)
    addY(yc)
    addX(xmin)
    addX(xmax)
    addY(ymin)
    addY(ymax)
    local function addEdges(rect, padding)
        local right, bottom = rect.x + rect.w, rect.y + rect.h
        addX(rect.x - box.w - padding)
        addX(right + padding)
        addY(rect.y - box.h - padding)
        addY(bottom + padding)
        if padding == 0 then
            addX(rect.x)
            addX(right - box.w)
            addY(rect.y)
            addY(bottom - box.h)
        end
    end
    addEdges(trigger, gap)
    for _, rect in ipairs(parents) do addEdges(rect, gap) end
    for _, rect in ipairs(selection) do addEdges(rect, 0) end
    for _, rect in ipairs(protected) do addEdges(rect, gap) end
    for _, rect in ipairs(borders) do addEdges(rect, 0) end

    if #borders > 0 then trigger_gap = trigger_gap + frame_clearance end
    local best, frame_overlap, obscured, blocked, covered, detached, preference, distance, side, alignment
    local trigger_rects = { trigger }
    local function improves(f, p, b, d, c, preferred, g, lateral, align)
        if not best then return true end
        if f ~= frame_overlap then return f < frame_overlap end
        if p ~= obscured then return p < obscured end
        if b ~= blocked then return b < blocked end
        if options.keep_selection_visible and c ~= covered then return c < covered end
        if d ~= detached then return d < detached end
        if c ~= covered then return c < covered end
        if preferred ~= preference then return preferred < preference end
        if g ~= distance then return g < distance end
        if lateral ~= side then return lateral < side end
        return align < alignment
    end
    local function consider(x, y)
        local f = Anchors.overlapArea(x, y, box, borders)
        if frame_overlap and f > frame_overlap then return end
        local p = Anchors.overlapArea(x, y, box, protected)
        if f == frame_overlap and p > obscured then return end
        local b = Anchors.overlapArea(x, y, box, parents) + Anchors.overlapArea(x, y, box, trigger_rects)
        if f == frame_overlap and p == obscured and b > blocked then return end
        local c = Anchors.overlapArea(x, y, box, selection)
        local dx = math.max(trigger.x - x - box.w, x - trigger.x - trigger.w, 0)
        local dy = math.max(trigger.y - y - box.h, y - trigger.y - trigger.h, 0)
        local g = dx + dy
        local align = dy > 0 and math.abs(x - xc) or math.abs(y - yc)
        -- A nearby corner alone does not visually connect the menu to the button.
        local d = g <= trigger_gap and (dx == 0 and dy > 0 and align <= box.w / 2
            or dy == 0 and dx > 0 and align <= box.h / 2) and 0 or 1
        local lateral = dy == 0 and 1 or 0
        local preferred = 0
        if d == 0 and options.prefer_down ~= nil then
            local below = y >= trigger.y + trigger.h
            preferred = dy > 0 and below == options.prefer_down and 0 or 1
        end
        if improves(f, p, b, d, c, preferred, g, lateral, align) then
            best, frame_overlap, obscured, blocked, covered, detached, preference, distance, side, alignment =
                { x = x, y = y, w = box.w, h = 0 }, f, p, b, c, d, preferred, g, lateral, align
        end
    end
    local x, y = clamp(xc, xmin, xmax), clamp(yc, ymin, ymax)
    local above = clamp(parent.y - box.h - gap, ymin, ymax)
    local below = clamp(parent.y + parent.h + gap, ymin, ymax)
    consider(x, options.prefer_down and below or above)
    consider(x, options.prefer_down and above or below)
    consider(clamp(parent.x - box.w - gap, xmin, xmax), y)
    consider(clamp(parent.x + parent.w + gap, xmin, xmax), y)
    for _, cx in ipairs(xs) do
        for _, cy in ipairs(ys) do consider(cx, cy) end
    end
    if detached ~= 0 or covered > 0 or obscured > 0 or frame_overlap > 0 then
        -- Try tighter positions around the controls while preserving frame clearance.
        for _, rect in ipairs(parents) do addEdges(rect, 1) end
        for _, rect in ipairs(protected) do addEdges(rect, 0) end
        for _, cx in ipairs(xs) do
            for _, cy in ipairs(ys) do consider(cx, cy) end
        end
    end
    return best, blocked + frame_overlap, detached == 0, covered, frame_overlap > 0
end

return Anchors
