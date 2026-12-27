local Screen = require("device").screen
local util = require("util")
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")

local function measureColumn(actions, limits)
    local rows, inner, height = {}, limits.target, 0
    for i, action in ipairs(actions) do
        local item = {}
        for key, value in pairs(action) do item[key] = value end
        item.align = "left"
        item.callback = action.callback
        local width, h = Layout.measure(item, limits.target)
        item.width = width
        inner = math.max(inner, width)
        height = math.max(height, h)
        rows[i] = { item }
    end
    return rows, math.min(limits.max_inner, inner), height
end

local function wrapColumn(rows, inner, height, fullName)
    local wrapped = false
    for _, row in ipairs(rows) do
        local item = row[1]
        local wrap = not item.icon and item.text and (item.width > inner or item.text:find("\n", 1, true))
        item.width, item.height = inner, height
        if wrap then
            wrapped = true
            if Layout.wrapLabel(item, 3) then
                local run = item.callback
                item.callback = function() fullName(item.text, run) end
            end
        end
    end
    return wrapped
end

local function singleLine(rows, limits)
    local line, width = {}, limits.separator * (#rows - 1)
    for i, row in ipairs(rows) do
        local item = util.tableDeepCopy(row[1])
        item.align = "center"
        item.label_padding = math.ceil(limits.target / 5)
        item.width = Layout.measure(item, limits.target)
        width = width + item.width
        line[i] = item
    end
    if width <= limits.max_inner then return { line }, width end
end

local function twoColumns(rows, limits, policy)
    local sizes = {}
    for i, row in ipairs(rows) do
        local width, height = Layout.measure(row[1], limits.target)
        sizes[i] = { width = width, height = height }
    end
    local widths, width = policy.gridWidths(sizes, limits.separator)
    if width > limits.max_inner then return end
    local grid = {}
    for i, row in ipairs(rows) do
        local item = util.tableDeepCopy(row[1])
        item.width = widths[i]
        local line = math.ceil(i / 2)
        grid[line] = grid[line] or {}
        grid[line][(i - 1) % 2 + 1] = item
    end
    return grid, width
end

local shapes = { line = singleLine, grid = twoColumns }

local function choose(menu, rows, inner, wrapped)
    local policy = menu.policy
    local column = menu.place(rows, inner)
    for _, shape in ipairs(policy.alternatives(#rows, wrapped, column)) do
        local items, width = shapes[shape](rows, menu.limits, policy)
        if items then
            local alternate = menu.place(items, width)
            if policy.accept(shape, column, alternate) then
                column.dialog:free()
                return alternate
            end
            alternate.dialog:free()
        end
    end
    if policy.keepColumn(#rows, wrapped, column) then return column end
    column.dialog:free()
end

local function pageRows(items, inner, mirrored, first, count, previous, following)
    local page = {}
    for i = first, math.min(first + count - 1, #items) do
        page[#page + 1] = util.tableDeepCopy(items[i])
    end
    local controls = {
        { icon = mirrored and "chevron.right" or "chevron.left", enabled = previous ~= nil, callback = previous },
        { icon = mirrored and "chevron.left" or "chevron.right", enabled = following ~= nil, callback = following },
    }
    Layout.fit(controls, inner)
    page[#page + 1] = controls
    return page
end

local function pageSize(menu, rows, inner, wrapped)
    local size = menu.policy.pageLimit(#rows, Screen:getHeight(), menu.limits.target)
    -- Later pages may contain taller labels. Probe the tallest without reordering actions.
    local largest = rows
    if wrapped then
        largest = { unpack(rows) }
        table.sort(largest, function(a, b) return a[1].height > b[1].height end)
    end
    while size > 1 do
        local probe = menu.place(pageRows(largest, inner, menu.limits.mirrored, 1, size), inner)
        local fits = menu.policy.fits(probe)
        probe.dialog:free()
        if fits then break end
        size = size - 1
    end
    return size
end

local function showPages(menu, rows, inner, wrapped)
    local limits = menu.limits
    inner = math.max(2 * limits.target + limits.separator, inner)
    for _, row in ipairs(rows) do row[1].width = inner end
    local size = pageSize(menu, rows, inner, wrapped)
    local function showPage(first)
        local function change(next_first)
            if not next_first then return end
            return function()
                Windows.close(menu.parent.highlight_submenu)
                showPage(next_first)
            end
        end
        local previous, following = menu.policy.neighbors(first, size, #rows)
        local page = pageRows(rows, inner, limits.mirrored, first, size, change(previous), change(following))
        menu.show(menu.place(page, inner))
    end
    showPage(1)
end

-- Keep the trigger and dimensions fixed across pages, but query the live
-- selection and owner for each new dialog.
return function(dialogs, policy)
    return function(highlight, index, actions, limits)
        local parent = highlight.highlight_dialog
        local trigger = parent:getButtonById("highlight_ai").dimen:copy()
        local menu = { policy = policy, limits = limits, parent = parent }
        function menu.place(items, width)
            local dialog = dialogs.new(items, width + limits.frame)
            local point, blocked, connected, selection, backdrop = highlight:_getSubmenuAnchor(
                index, dialog.movable[1]:getSize(), trigger)
            return {
                dialog = dialog, point = point, backdrop = backdrop, cropped = dialog.cropping_widget,
                blocked = blocked, connected = connected, selection = selection,
            }
        end
        function menu.show(candidate)
            dialogs.submenu(highlight, parent, candidate.dialog, candidate.point, candidate.backdrop)
        end
        local rows, inner, height = measureColumn(actions, limits)
        local wrapped = wrapColumn(rows, inner, height, function(text, run)
            dialogs.fullName(parent.highlight_submenu, text, run)
        end)
        local candidate = choose(menu, rows, inner, wrapped)
        if candidate then menu.show(candidate) else showPages(menu, rows, inner, wrapped) end
    end
end
