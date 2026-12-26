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

-- Each plan consumes count consecutive actions. An oversized singleton keeps
-- its original width (possibly nil for ButtonTable to choose) and measured height.
function Rows.toolbarRows(cells, width, separator)
    local plans, row, used = {}, {}, 0
    local function finish()
        local widths, height = Rows.fit(row, width, separator)
        plans[#plans + 1] = { count = #row, widths = widths, height = height or row[1].height }
    end
    for _, cell in ipairs(cells) do
        if #row > 0 and used + separator + cell.width > width then
            finish()
            row, used = {}, 0
        end
        used = used + (#row > 0 and separator or 0) + cell.width
        row[#row + 1] = cell
    end
    if #row > 0 then finish() end
    return plans
end

-- Labels may widen the icon grid. Decide which labels can share a row
-- before distributing the final inner width, including any odd pixel.
function Rows.selectionRows(labels, icon_width, available, separator)
    local plans, inner, i = {}, icon_width, 1
    while i <= #labels do
        local first, second = labels[i], labels[i + 1]
        local count, width = 1, first.width
        if second and not first.multiline and not second.multiline then
            local pair = 2 * math.max(width, second.width) + separator
            if pair <= available then count, width = 2, pair end
        end
        plans[#plans + 1] = { count = count }
        inner = math.max(inner, math.min(available, width))
        i = i + count
    end
    i = 1
    for _, plan in ipairs(plans) do
        plan.widths = {}
        for column = 1, plan.count do
            plan.widths[column] = Rows.columnWidth(inner, plan.count, column, separator)
        end
        -- A pair always fits. Only single labels can need a multiline widget.
        local label = labels[i]
        plan.wrap = plan.count == 1 and not label.icon and (label.multiline or label.width > inner)
        i = i + plan.count
    end
    return plans, inner
end

return Rows
