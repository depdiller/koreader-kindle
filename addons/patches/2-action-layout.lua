local DataStorage = require("datastorage")
local Device = require("device")
local Screen = Device.screen
local Size = require("ui/size")
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local Bidi = require("ui/bidi")
local Button = require("ui/widget/button")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")

local modules = DataStorage:getDataDir() .. "/patches/kindlehf/ui/"
local Rows = dofile(modules .. "action-rows.lua")
local Layout = dofile(modules .. "action-placement.lua")
Layout.refresh = dofile(modules .. "action-refresh.lua")

local function labelPadding(action)
    return action.label_padding or (action.align == "left" and Size.padding.large or Size.padding.button)
end

function Layout.measure(action, target)
    local label_w, label_h = action.icon_width or Button.icon_width, action.icon_height or Button.icon_height
    if not action.icon and action.text then
        local label = TextWidget:new{
            text = action.text,
            face = Font:getFace(action.font_face or Button.text_font_face, action.font_size),
            bold = action.font_bold,
            lang = action.lang,
        }
        local size = label:getSize()
        label_w, label_h = size.w, size.h
        label:free()
    end
    return math.max(target, action.min_width or 0, label_w + 2 * labelPadding(action)),
        math.max(label_h, target - 2 * Size.padding.buttontable)
end

local function wrappedLabel(action, fgcolor)
    local face = Font:getFace(action.font_face or Button.text_font_face, action.font_size)
    local line_height = 0.2
    local alignment = action.align == "left" and (Bidi.mirroredUILayout() and "right" or "left") or "center"
    return TextBoxWidget:new{
        text = action.text,
        face = face,
        bold = action.font_bold,
        lang = action.lang,
        width = action.width - 2 * labelPadding(action),
        height = action.label_lines * math.floor((1 + line_height) * face.size + 0.5),
        height_adjust = true,
        height_overflow_show_ellipsis = true,
        line_height = line_height,
        alignment = alignment,
        alignment_strict = true,
        auto_para_direction = true,
        fgcolor = fgcolor,
    }
end

function Layout.wrapLabel(action, max_lines)
    action.label_lines = max_lines
    action.avoid_text_truncation = false
    local label = wrappedLabel(action)
    action.height = math.max(action.height, label:getSize().h)
    local overflow = label.line_with_ellipsis ~= nil
    label:free(true)
    return overflow
end

function Layout.installWrappedLabels(dialog)
    for i, row in ipairs(dialog.buttons) do
        for j, action in ipairs(row) do
            if action.label_lines then
                local button = dialog.buttontable.buttons_layout[i][j]
                local original = button.label_widget
                local label = wrappedLabel(action, original.fgcolor)
                -- ButtonTable has already reserved the measured label height.
                -- Keep the original frame, focus and gesture ranges.
                button.label_widget = label
                button.label_container[1] = label
                original:free(true)
            end
        end
    end
end

function Layout.compactTrigger(action)
    action.font_size = action.font_size or 16
    action.font_bold = false
    action.compact_trigger = true
    return action
end

local function usesCompactSlot(action)
    return action.icon or action.compact_trigger
end

function Layout.styleToolbar(row)
    for i = 1, #row - 1 do
        if usesCompactSlot(row[i]) or usesCompactSlot(row[i + 1]) then
            row[i].no_vertical_sep = true
        end
    end
end

-- Measure each action once. The planner only sees numeric bounds and flags.
local function measureCells(actions)
    local target, cells = Layout.target(), {}
    for i, action in ipairs(actions) do
        local width, height = Layout.measure(action, target)
        action.height = height
        cells[i] = { width = width, height = height, compact = usesCompactSlot(action) }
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
    return math.max(0, math.floor((Layout.target() - icon_size + Size.padding.small - Size.padding.default) / 2))
end

function Layout.buttonHeight()
    return Layout.target() - 2 * Size.padding.buttontable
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

-- A group of one action keeps the action's own label, state and callback.
function Layout.actionOrMenu(actions, menu)
    if #actions <= 1 then return actions[1] end
    return menu
end

-- These assets share the stock Button icon box and the app bar's SVG canvas.
local selection_icons = {
    lookup_selection = "hl.dict",
    translate_selection = "hl.translate",
    save_book_highlight = "hl.lighten",
    book_note = "hl.note",
    search_selection = "hl.search",
    copy_selection = "hl.copy",
    highlight_ai = "hl.ai",
}

function Layout.selectionIcon(action, role)
    local icon = selection_icons[role or action.id]
    if not icon then return end
    local label = action.text
    action.text = nil
    action.icon = icon
    action.hold_callback = action.hold_callback or function()
        UIManager:show(Notification:new{ text = label })
    end
    return action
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

function Layout.iconRows(actions, width, height, columns, fill_last_row, show_separators)
    local rows = {}
    for i, action in ipairs(actions) do
        local row_index = math.floor((i - 1) / columns) + 1
        local row_start = (row_index - 1) * columns
        local row_columns = fill_last_row and math.min(columns, #actions - row_start) or columns
        rows[row_index] = rows[row_index] or {}
        action.width = Layout.equalColumnWidth(width, row_columns, i - row_start)
        action.height = height
        table.insert(rows[row_index], action)
    end
    if not show_separators then
        for _, row in ipairs(rows) do Layout.styleToolbar(row) end
    end
    return rows
end

function Layout.toolbarRows(actions, width)
    local plans = Rows.toolbarRows(measureCells(actions), width, Size.line.medium)
    local rows, index = {}, 1
    for i, plan in ipairs(plans) do
        local row = { unpack(actions, index, index + plan.count - 1) }
        applyWidths(row, plan.widths, plan.height)
        rows[i], index = row, index + plan.count
    end
    return rows
end

function Layout.selectionRows(icons, labels, max_width, on_label_overflow, show_separators)
    local frame = 2 * (Size.border.window + Size.padding.button)
    local available = max_width - frame
    local icon_width, icon_height, columns = Layout.iconRowSize(icons, available)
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
    local plans, inner = Rows.selectionRows(cells, icon_width, available, Size.line.medium)
    local rows = Layout.iconRows(icons, inner, icon_height, columns, true, show_separators)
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
    return rows, inner + frame
end

function Layout.selectionMenu(actions, width)
    local by_id = {}
    for _, action in ipairs(actions) do
        if selection_icons[action.id] then by_id[action.id] = action end
    end
    local icons, labels = {}, {}
    for _, id in ipairs({ "lookup_selection", "translate_selection", "save_book_highlight",
        "book_note", "search_selection", "copy_selection" }) do
        local action = by_id[id]
        if action then icons[#icons + 1] = Layout.selectionIcon(action) end
    end
    for _, action in ipairs(actions) do
        if not action.icon then
            if action.id == "save_definition" then action.font_bold = true end
            labels[#labels + 1] = action
        end
    end
    return Layout.selectionRows(icons, labels, width, nil, true)
end

package.loaded.kindle_action_layout = Layout
