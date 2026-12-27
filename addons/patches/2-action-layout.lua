local DataStorage = require("datastorage")
local Device = require("device")
local Screen = Device.screen
local Size = require("ui/size")

local modules = DataStorage:getDataDir() .. "/patches/kindlehf/ui/"
local Labels = dofile(modules .. "action-labels.lua")
local Rows = dofile(modules .. "action-rows.lua")
local Layout = dofile(modules .. "action-placement.lua")

Layout.measure = Labels.measure
Layout.wrapLabel = Labels.wrapLabel
Layout.installWrappedLabels = Labels.installWrappedLabels
Layout.compactTrigger = Labels.compactTrigger
Layout.styleToolbar = Labels.styleToolbar
Layout.selectionIcon = Labels.selectionIcon
Layout.actionOrMenu = Rows.actionOrMenu

-- Measure each action once. The planner only sees numeric bounds and flags.
local function measureCells(actions)
    local target, cells = Layout.target(), {}
    for i, action in ipairs(actions) do
        local width, height = Layout.measure(action, target)
        action.height = height
        cells[i] = { width = width, height = height, compact = Labels.usesCompactSlot(action) }
    end
    return cells
end

local function applyWidths(row, widths, height, show_separators)
    if not widths then return end
    for i, action in ipairs(row) do
        action.width, action.height = widths[i], height
    end
    if not show_separators then Layout.styleToolbar(row) end
    return row
end

function Layout.fit(actions, width, show_separators)
    local widths, height = Rows.fit(measureCells(actions), width, Size.line.medium)
    return applyWidths(actions, widths, height, show_separators)
end

function Layout.target(touch_mm)
    return Rows.touchTarget(Device:getDeviceScreenDPI() or Screen:getDPI(), touch_mm)
end

function Layout.dictionaryEditInset(icon_size)
    return Rows.editInset(Layout.target(), icon_size, Size.padding.small, Size.padding.default)
end

function Layout.buttonHeight()
    return Labels.buttonHeight(Layout.target())
end

-- Combined width of both frame edges, excluding the button cells.
function Layout.menuFrameWidth()
    return 2 * (Size.border.window + Size.padding.button)
end

function Layout.fitIconTarget(button, target)
    local extra = target - button:getSize().h
    if extra > 0 then
        -- Extend the hit area below the icon without moving its glyph.
        button.padding_bottom = button.padding_bottom + extra
        button:update()
    end
end

function Layout.fitTitleMenuTarget(titlebar)
    Layout.fitIconTarget(titlebar.left_button, Layout.target())
end

function Layout.equalColumnWidth(width, count, column)
    return Rows.columnWidth(width, count, column, Size.line.medium)
end

function Layout.iconRowSize(actions, available)
    local target = Layout.target()
    local width, height = target, 0
    for _, action in ipairs(actions) do
        local w, h = Layout.measure(action, target)
        width = math.max(width, w)
        height = math.max(height, h)
    end
    local row_width, columns = Rows.iconShape(#actions, width, available, Size.line.medium)
    return math.max(target, row_width), height, columns
end

local function applyPlans(actions, plans, show_separators)
    local rows, index = {}, 1
    for i, plan in ipairs(plans) do
        local row = { unpack(actions, index, index + plan.count - 1) }
        applyWidths(row, plan.widths, plan.height, show_separators)
        rows[i], index = row, index + plan.count
    end
    return rows
end

function Layout.iconRows(actions, width, height, columns, fill_last_row, show_separators)
    local plans = Rows.iconRows(#actions, width, height, columns, fill_last_row, Size.line.medium)
    return applyPlans(actions, plans, show_separators)
end

function Layout.toolbarRows(actions, width)
    local plans = Rows.toolbarRows(measureCells(actions), width, Size.line.medium)
    return applyPlans(actions, plans)
end

local function measureLabels(labels)
    local target, cells = Layout.target(), {}
    for i, action in ipairs(labels) do
        action.font_size = action.font_size or 16
        action.font_bold = action.font_bold == true
        action.label_padding = action.label_padding or Size.padding.default
        local width, height = Layout.measure(action, target)
        action.height = height
        cells[i] = { width = width, icon = not not action.icon,
            multiline = not action.icon and action.text and action.text:find("\n", 1, true) ~= nil }
    end
    return cells
end

local function appendLabels(rows, labels, plans, on_label_overflow)
    local index = 1
    for _, plan in ipairs(plans) do
        local row, height = {}, 0
        for column, width in ipairs(plan.widths) do
            local action = labels[index]
            action.width = width
            if plan.wrap and Layout.wrapLabel(action, 3) and on_label_overflow then
                on_label_overflow(action)
            end
            height = math.max(height, action.height)
            row[column], index = action, index + 1
        end
        for _, action in ipairs(row) do action.height = height end
        rows[#rows + 1] = row
    end
end

function Layout.selectionRows(icons, labels, max_width, on_label_overflow, show_separators)
    local frame = Layout.menuFrameWidth()
    local available = max_width - frame
    local icon_width, icon_height, columns = Layout.iconRowSize(icons, available)
    local plans, inner = Rows.selectionRows(measureLabels(labels), icon_width, available, Size.line.medium)
    local rows = Layout.iconRows(icons, inner, icon_height, columns, true, show_separators)
    appendLabels(rows, labels, plans, on_label_overflow)
    return rows, inner + frame
end

-- The two-argument API preserves the released selection popup. Other screens
-- own their order and artwork and can reuse the same command descriptors.
local selection_order = { "lookup_selection", "translate_selection", "save_book_highlight",
    "book_note", "search_selection", "copy_selection" }

local function menuItems(actions)
    local items = {}
    for i, action in ipairs(actions) do
        local item = {}
        for key, value in pairs(action) do item[key] = value end
        items[i] = item
    end
    return items
end

function Layout.selectionMenu(actions, width, style)
    local items = style and menuItems(actions) or actions
    local primary, rest = Rows.selectionActions(items, style and (style.primary or {}) or selection_order)
    local icons, labels = {}, {}
    for _, action in ipairs(primary) do
        local button = Layout.selectionIcon(action, nil, style and style.icons)
        if button or action.icon then
            icons[#icons + 1] = action
        else
            labels[#labels + 1] = action
        end
    end
    for _, action in ipairs(rest) do
        if style or not action.icon then
            if not style and action.id == "save_definition" then action.font_bold = true end
            labels[#labels + 1] = action
        end
    end
    return Layout.selectionRows(icons, labels, width, nil, true)
end

package.loaded.kindle_action_layout = Layout
