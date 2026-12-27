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

    local top = Anchors.overlapArea(x, y_min, box, boxes)
    local bottom = Anchors.overlapArea(x, y_max, box, boxes)
    return at(x, top < bottom and y_min or y_max)
end

-- Align the leading edge with the title icon. If neither side fits,
-- let the caller use the full placement search with protected controls.
function Anchors.title(box, icon, width, bottom, mirrored)
    local x = mirrored and icon.x + icon.w - box.w or icon.x
    local y = icon.y + icon.h
    if y + box.h > bottom then
        if icon.y < box.h or icon.y > bottom then return end
        y = icon.y - box.h
    end
    return { x = math.max(0, math.min(width - box.w, x)), y = y, w = box.w, h = 0 }
end

local function frameBands(frames, gap)
    local bands, thickness = {}, 2 * gap
    for _, frame in ipairs(frames) do
        local x, y = frame.x - gap, frame.y - gap
        local w, h = frame.w + thickness, frame.h + thickness
        bands[#bands + 1] = { x = x, y = y, w = w, h = thickness }
        bands[#bands + 1] = { x = x, y = y + h - thickness, w = w, h = thickness }
        bands[#bands + 1] = { x = x, y = y, w = thickness, h = h }
        bands[#bands + 1] = { x = x + w - thickness, y = y, w = thickness, h = h }
    end
    return bands
end

-- Candidate coordinates in discovery order. Ties keep the first position.
local function axis(origin, span, size, margin, center)
    local low, high = origin + margin, origin + span - size - margin
    local points, seen = {}, {}
    function points.clamp(value)
        return math.max(low, math.min(high, value))
    end
    local function add(value)
        value = points.clamp(value)
        if seen[value] then return end
        seen[value] = true
        points[#points + 1] = value
    end
    add(center)
    add(low)
    add(high)
    function points.edges(start, length, padding)
        add(start - size - padding)
        add(start + length + padding)
        if padding == 0 then
            add(start)
            add(start + length - size)
        end
    end
    return points
end

local function connection(search, score, x, y)
    local trigger, box = search.trigger, search.box
    local dx = math.max(trigger.x - x - box.w, x - trigger.x - trigger.w, 0)
    local dy = math.max(trigger.y - y - box.h, y - trigger.y - trigger.h, 0)
    local align = dy > 0 and math.abs(x - search.xc) or math.abs(y - search.yc)
    -- Touching a corner alone does not connect the popup to its trigger.
    score.attached = dx + dy <= search.trigger_gap and (dx == 0 and dy > 0 and align <= box.w / 2
        or dy == 0 and dx > 0 and align <= box.h / 2)
    local below = y >= trigger.y + trigger.h
    score.preferred = score.attached and dy > 0 and below == search.prefer_down
    score.distance = dx + dy
    score.lateral = dy == 0
    score.align = align
end

local function better(a, b, keep_selection)
    if not b then return true end
    if a.frame ~= b.frame then return a.frame < b.frame end
    if a.protected ~= b.protected then return a.protected < b.protected end
    if a.blocked ~= b.blocked then return a.blocked < b.blocked end
    if keep_selection and a.covered ~= b.covered then return a.covered < b.covered end
    if a.attached ~= b.attached then return a.attached end
    if a.covered ~= b.covered then return a.covered < b.covered end
    if a.preferred ~= b.preferred then return a.preferred end
    if a.distance ~= b.distance then return a.distance < b.distance end
    if a.lateral ~= b.lateral then return not a.lateral end
    return a.align < b.align
end

local function consider(search, x, y)
    -- Reuse two scores across the grid and skip losing overlaps early.
    local score, best, box = search.candidate, search.best, search.box
    score.frame = Anchors.overlapArea(x, y, box, search.borders)
    if best and score.frame > best.frame then return end
    score.protected = Anchors.overlapArea(x, y, box, search.protected)
    local tied = best and score.frame == best.frame
    if tied and score.protected > best.protected then return end
    score.blocked = Anchors.overlapArea(x, y, box, search.parents)
        + Anchors.overlapArea(x, y, box, search.triggers)
    if tied and score.protected == best.protected and score.blocked > best.blocked then return end
    score.covered = Anchors.overlapArea(x, y, box, search.selection)
    connection(search, score, x, y)
    if better(score, best, search.keep_selection) then
        score.x, score.y = x, y
        search.best, search.candidate = score, best or {}
    end
end

local function searchGrid(search, xs, ys)
    for _, x in ipairs(xs) do
        for _, y in ipairs(ys) do consider(search, x, y) end
    end
end

local function searchEdges(search, viewport, gap, margin)
    local box = search.box
    local xs = axis(viewport.x, viewport.w, box.w, margin, search.xc)
    local ys = axis(viewport.y, viewport.h, box.h, gap, search.yc)
    local function edges(rects, padding)
        for _, rect in ipairs(rects) do
            xs.edges(rect.x, rect.w, padding)
            ys.edges(rect.y, rect.h, padding)
        end
    end
    edges(search.triggers, gap)
    edges(search.parents, gap)
    edges(search.selection, 0)
    edges(search.protected, gap)
    edges(search.borders, 0)

    local parent = search.parents[#search.parents] or search.trigger
    local x, y = xs.clamp(search.xc), ys.clamp(search.yc)
    local above = ys.clamp(parent.y - box.h - gap)
    local below = ys.clamp(parent.y + parent.h + gap)
    consider(search, x, search.prefer_down and below or above)
    consider(search, x, search.prefer_down and above or below)
    consider(search, xs.clamp(parent.x - box.w - gap), y)
    consider(search, xs.clamp(parent.x + parent.w + gap), y)
    searchGrid(search, xs, ys)
    local best = search.best
    if not best.attached or best.covered > 0 or best.protected > 0 or best.frame > 0 then
        edges(search.parents, 1)
        edges(search.protected, 0)
        searchGrid(search, xs, ys)
    end
end

function Anchors.place(box, trigger, options, viewport, gap, trigger_gap, frame_clearance)
    local borders = frameBands(options.frames or {}, frame_clearance)
    local search = {
        box = box, trigger = trigger, triggers = { trigger }, candidate = {},
        parents = options.parents or {}, selection = options.selection or {},
        protected = options.protected or {}, borders = borders,
        prefer_down = options.prefer_down, keep_selection = options.keep_selection_visible,
        trigger_gap = trigger_gap + (#borders > 0 and frame_clearance or 0),
        xc = math.floor(trigger.x + (trigger.w - box.w) / 2),
        yc = math.floor(trigger.y + (trigger.h - box.h) / 2),
    }
    searchEdges(search, viewport, gap, options.side_margin or gap)
    local best = search.best
    local position = { x = best.x, y = best.y, w = box.w, h = 0 }
    return position, best.blocked + best.frame, best.attached, best.covered, best.frame > 0
end

return Anchors
