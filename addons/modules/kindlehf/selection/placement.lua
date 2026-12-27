-- Policy for a cascade of reading commands. Layout supplies all actual
-- measurements and anchors. Smaller overlaps win, never an unattached menu.
local Placement = {}

function Placement.triggerAbove(y, height, screen_height, minimum_below)
    local below = screen_height - y - height
    return below < minimum_below and y > below
end

function Placement.alternatives(count, wrapped, column)
    if wrapped or count < 2 or count > 4 then return {} end
    if column.selection > 0 and count >= 3 then return { "line", "grid" } end
    if column.blocked > 0 or column.selection > 0 or not column.connected then return { "grid" } end
    return {}
end

function Placement.accept(shape, column, alternate)
    if not alternate.connected then return false end
    if shape == "line" then return alternate.blocked == 0 and alternate.selection == 0 end
    return alternate.blocked <= column.blocked and alternate.selection <= column.selection
end

function Placement.fits(candidate)
    return candidate.blocked == 0 and candidate.connected and candidate.selection == 0 and not candidate.cropped
end

function Placement.keepColumn(count, wrapped, column)
    return Placement.fits(column) or count == 1 or (count == 2 and not wrapped)
end

function Placement.gridWidths(measurements, separator)
    local widths = { 0, 0 }
    for i, size in ipairs(measurements) do
        local column = (i - 1) % 2 + 1
        widths[column] = math.max(widths[column], size.width, size.height)
    end
    local total = widths[1] + widths[2] + separator
    local result = {}
    for i = 1, #measurements do
        local column = (i - 1) % 2 + 1
        result[i] = i == #measurements and column == 1 and total or widths[column]
    end
    return result, total
end

function Placement.pageLimit(count, screen_height, target)
    return math.max(1, math.min(count - 1, math.floor(screen_height / target) - 1))
end

function Placement.neighbors(first, size, count)
    local previous = first > 1 and first - size or nil
    local following = first + size <= count and first + size or nil
    return previous, following
end

return Placement
