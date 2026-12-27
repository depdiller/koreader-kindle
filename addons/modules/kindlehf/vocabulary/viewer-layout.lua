-- Pixel budgeting for the saved definition, incoming definition and source.
-- All measurements (including glyph overhang) come from the rendering adapter.
local Layout = {}

function Layout.comparison(budget, saved, incoming)
    local height = math.min(saved, math.max(math.floor(budget / 2), budget - incoming))
    return height, math.min(incoming, budget - height)
end

function Layout.quote(remaining, desired, minimum)
    return math.min(
        math.max(remaining - desired, math.floor(remaining * 0.45)),
        remaining - math.min(desired, minimum))
end

function Layout.offset(size, screen_width, screen_height, owner, fixed_top, center_in_owner, margin)
    local center_x = math.floor((screen_width - size.w) / 2)
    local center_y = math.floor((screen_height - size.h) / 2)
    local left, top = center_x, fixed_top or center_y
    if owner then
        left = math.max(0, math.min(owner.x + math.floor((owner.w - size.w) / 2), screen_width - size.w))
        if center_in_owner then
            margin = margin or 0
            top = math.max(margin, math.min(owner.y + math.floor((owner.h - size.h) / 2),
                screen_height - size.h - margin))
        end
    end
    return { x = left - center_x, y = top - center_y }
end

return Layout
