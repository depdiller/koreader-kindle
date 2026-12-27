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

function Rows.editInset(target, icon_size, small_padding, default_padding)
    return math.max(0, math.floor((target - icon_size + small_padding - default_padding) / 2))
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

local function equalWidths(count, width, columns, separator)
    local widths = {}
    for i = 1, count do
        widths[i] = Rows.columnWidth(width, columns, i, separator)
    end
    return widths
end

function Rows.iconRows(count, width, height, columns, fill_last, separator)
    local plans = {}
    if count == 0 then return plans end
    assert(columns > 0, "A nonempty icon grid needs a column")
    for first = 1, count, columns do
        local size = math.min(columns, count - first + 1)
        plans[#plans + 1] = {
            count = size, height = height,
            widths = equalWidths(size, width, fill_last and size or columns, separator),
        }
    end
    return plans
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
        plan.widths = equalWidths(plan.count, inner, plan.count, separator)
        -- A pair always fits. Only single labels can need a multiline widget.
        local label = labels[i]
        plan.wrap = plan.count == 1 and not label.icon and (label.multiline or label.width > inner)
        i = i + plan.count
    end
    return plans, inner
end

-- A singleton keeps its own callback and state.
function Rows.actionOrMenu(actions, menu)
    if #actions <= 1 then return actions[1] end
    return menu
end

-- Text selection menus have a fixed primary order. Already decorated actions
-- and repeated references to a primary button do not become secondary labels.
local primary = { "lookup_selection", "translate_selection", "save_book_highlight",
    "book_note", "search_selection", "copy_selection" }

function Rows.selectionActions(actions)
    local by_id, selected, icons, labels = {}, {}, {}, {}
    for _, action in ipairs(actions) do
        if type(action.id) == "string" then by_id[action.id] = action end
    end
    for _, id in ipairs(primary) do
        local action = by_id[id]
        if action then
            icons[#icons + 1] = action
            selected[action] = true
        end
    end
    for _, action in ipairs(actions) do
        if not selected[action] and not action.icon then labels[#labels + 1] = action end
    end
    return icons, labels
end

return Rows
