local Size = require("ui/size")
local Font = require("ui/font")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local Bidi = require("ui/bidi")
local Button = require("ui/widget/button")
local Notification = require("ui/widget/notification")
local UIManager = require("ui/uimanager")

local Labels = {}

local function labelPadding(action)
    return action.label_padding or (action.align == "left" and Size.padding.large or Size.padding.button)
end

-- ButtonTable adds this space outside the requested height.
function Labels.buttonHeight(target)
    return target - 2 * Size.padding.buttontable
end

function Labels.measure(action, target)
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
        math.max(label_h, Labels.buttonHeight(target))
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

function Labels.wrapLabel(action, max_lines)
    action.label_lines = max_lines
    action.avoid_text_truncation = false
    local label = wrappedLabel(action)
    action.height = math.max(action.height, label:getSize().h)
    local overflow = label.line_with_ellipsis ~= nil
    label:free(true)
    return overflow
end

function Labels.installWrappedLabels(dialog)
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

function Labels.compactTrigger(action)
    action.font_size = action.font_size or 16
    action.font_bold = false
    action.compact_trigger = true
    return action
end

function Labels.usesCompactSlot(action)
    return action.icon or action.compact_trigger
end

function Labels.styleToolbar(row)
    for i = 1, #row - 1 do
        if Labels.usesCompactSlot(row[i]) or Labels.usesCompactSlot(row[i + 1]) then
            row[i].no_vertical_sep = true
        end
    end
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

function Labels.selectionIcon(action, role, icons)
    local icon = (icons or selection_icons)[role or action.id]
    if not icon then return end
    local label = action.text
    action.text = nil
    action.icon = icon
    action.hold_callback = action.hold_callback or function()
        UIManager:show(Notification:new{ text = label })
    end
    return action
end

return Labels
