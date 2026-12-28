local Screen = require("device").screen
local Bidi = require("ui/bidi")
local Size = require("ui/size")
local _ = require("gettext")
local Layout = require("kindle_action_layout")

local function dimensions()
    local frame = Layout.menuFrameWidth()
    local max_width = Screen:getWidth() - 2 * Layout.selectionSideMargin()
    return {
        target = Layout.target(), separator = Size.line.medium, frame = frame,
        max_width = max_width, max_inner = max_width - frame, mirrored = Bidi.mirroredUILayout(),
    }
end

local function buttons(highlight, index, limits, collect)
    local forward = limits.mirrored and " ←" or " →"
    local icons, tools, ai = collect(highlight, index, {
        definition = _("Quick Define"), explain = _("Explain"), ask = _("Ask AI…") .. forward,
    })
    local primary, flip = {}
    local custom = package.loaded.kindle_layout_actions
    if custom and custom.custom("book") then
        for _, item in ipairs(icons) do
            item.button.id = item.button.id or item.role
            primary[#primary + 1] = item.button
        end
        local groups
        groups, flip = custom.rows("book", { primary, tools }, highlight)
        primary, tools = groups[1], groups[2]
    else
        for _, item in ipairs(icons) do
            primary[#primary + 1] = Layout.selectionIcon(item.button, item.role)
        end
    end
    for _, group in ipairs({ primary, tools, ai }) do
        for _, button in ipairs(group) do
            button.font_size = button.font_size or 18
            button.font_bold = false
        end
    end
    return primary, tools, ai, flip
end

local function addAssistant(primary, tools, actions, target, open)
    local button = Layout.actionOrMenu(actions, Layout.compactTrigger{
        id = "highlight_ai", text = _("AI…"),
        font_size = #tools == 0 and 24 or 18,
        callback = open,
    })
    if not button then return end
    if #tools == 0 and button.compact_trigger and button.text == "AI…" then Layout.selectionIcon(button) end
    local width = Layout.measure(button, target)
    if #tools == 0 and button.compact_trigger and width == target then
        primary[#primary + 1] = button
    else
        tools[#tools + 1] = button
    end
    return button
end

local function inlineAssistant(primary, tools, ai, limits, dialogs)
    local inner, icon_height, columns = Layout.iconRowSize(primary, limits.max_inner)
    if not ai or #tools ~= 1 or tools[1] ~= ai or #primary == 0 or columns ~= #primary then return end
    local width, height = Layout.measure(ai, limits.target)
    local cell = (inner + limits.separator) / columns - limits.separator
    width = math.max(width, cell)
    local total = inner + limits.separator + width
    if total > limits.max_inner then return end
    local rows = Layout.iconRows(primary, inner, math.max(icon_height, height), columns)
    ai.width, ai.height = width, rows[1][1].height
    rows[1][#primary + 1] = ai
    Layout.styleToolbar(rows[1])
    return dialogs.new(rows, total + limits.frame)
end

-- Measurement mutates each spec. A second layout pass for the scrollbar
-- must start without the previous widths or full-name callbacks.
local function copies(actions)
    local result = {}
    for i, action in ipairs(actions) do
        local copy = {}
        for key, value in pairs(action) do copy[key] = value end
        result[i] = copy
    end
    return result
end

local function stacked(highlight, primary, tools, max_width, dialogs, flip)
    local function build(width)
        local rows, total = Layout.selectionRows(copies(primary), copies(tools), width, function(action)
            local run = action.callback
            action.callback = function() dialogs.fullName(highlight.highlight_dialog, action.text, run) end
        end)
        if flip then rows = package.loaded.kindle_layout_actions.flip(rows, #primary) end
        return dialogs.new(rows, total)
    end
    local dialog = build(max_width)
    if dialog.cropping_widget and dialog.movable[1]:getSize().w > max_width then
        local scrollbar = dialog.cropping_widget:getScrollbarWidth()
        dialog:free()
        dialog = build(max_width - scrollbar)
    end
    return dialog
end

local function orient(highlight, index, dialog, dialogs, policy)
    local rows = dialog.buttons
    if #rows <= 1 or not dialog:getButtonById("highlight_ai") then return dialog end
    local size = dialog.movable[1]:getSize()
    local anchor = highlight:_getHighlightAnchor(dialog, index, size)
    local height = Screen:getHeight()
    local y = anchor and anchor.y or math.floor((height - size.h) / 2)
    if not policy.triggerAbove(y, size.h, height, 2 * Layout.target() + 2 * Size.padding.small) then
        return dialog
    end
    -- Keep the AI trigger on the outside edge when the submenu must open above.
    table.insert(rows, 1, table.remove(rows))
    local width = dialog.width
    dialog:free()
    return dialogs.new(rows, width)
end

return function(dialogs, policy, openActions, collect)
    return function(highlight, index)
        local limits = dimensions()
        local primary, tools, actions, flip = buttons(highlight, index, limits, collect)
        local ai = addAssistant(primary, tools, actions, limits.target, function()
            openActions(highlight, index, actions, limits)
        end)
        if #primary == 0 and #tools == 0 then return end
        local dialog = inlineAssistant(primary, tools, ai, limits, dialogs)
            or stacked(highlight, primary, tools, limits.max_width, dialogs, flip)
        if flip == nil then dialog = orient(highlight, index, dialog, dialogs, policy) end
        dialogs.show(highlight, index, dialog)
    end
end
