local Rows = {}

-- Differences of cumulative floors distribute spare pixels without losing space.
local function share(budget, count, index)
    return math.floor(index * budget / count) - math.floor((index - 1) * budget / count)
end

function Rows.touchTarget(dpi, touch_mm)
    return math.ceil((touch_mm or 9.6) * dpi / 25.4)
end

function Rows.columnWidth(width, columns, column, separator)
    return share(width - (columns - 1) * separator, columns, column)
end

-- Compact cells keep their measured widths. Flexible cells split any space that remains.
function Rows.fit(cells, width, separator)
    local available = width - (#cells - 1) * separator
    local total, height, flexible = 0, 0, 0
    for _, cell in ipairs(cells) do
        total = total + cell.width
        height = math.max(height, cell.height)
        if not cell.compact then flexible = flexible + 1 end
    end
    if total > available then return end

    local widths, remainder, index = {}, available - total, 0
    for i, cell in ipairs(cells) do
        widths[i] = cell.width
        if not cell.compact then
            index = index + 1
            widths[i] = widths[i] + share(remainder, flexible, index)
        end
    end
    return widths, height
end

function Rows.iconShape(count, cell_width, available, separator)
    if count == 0 then return 0, 0 end
    local capacity = math.max(1, math.floor((available + separator) / (cell_width + separator)))
    local columns = count > capacity and math.ceil(count / math.ceil(count / capacity)) or count
    return columns * (cell_width + separator) - separator, columns
end

return Rows
