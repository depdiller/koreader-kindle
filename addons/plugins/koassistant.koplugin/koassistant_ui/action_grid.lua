local Button = require("ui/widget/button")
local Device = require("device")
local Font = require("ui/font")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")

local Screen = Device.screen
local ActionGrid = {}

function ActionGrid.actionOrMenu(actions, menu)
    local layout = package.loaded.kindle_action_layout
    if layout then return layout.actionOrMenu(actions, menu) end
    if #actions <= 1 then return actions[1] end
    return menu
end

function ActionGrid.target(touch_mm)
    local layout = package.loaded.kindle_action_layout
    if layout and (not touch_mm or layout.buttonHeight) then return layout.target(touch_mm) end
    return math.ceil((touch_mm or 9.6) * (Device.display_dpi or Screen:getDPI()) / 25.4)
end

function ActionGrid.buttonHeight(touch_mm)
    -- ButtonTable applies vertical padding outside the height override.
    return math.max(Screen:scaleBySize(26), ActionGrid.target(touch_mm) - 2 * Size.padding.buttontable)
end

function ActionGrid.labelWidth(text, bold, align, font_size)
    local label = TextWidget:new{
        text = text,
        face = Font:getFace(Button.text_font_face, font_size or Button.text_font_size),
        bold = bold == true,
    }
    local padding = align == "left" and Size.padding.large or Size.padding.button
    local width = label:getSize().w + 2 * padding
    label:free()
    return math.max(ActionGrid.target(), width)
end

-- Preserve command order and pair adjacent actions when both labels fit at normal size.
function ActionGrid.layout(buttons, max_width, touch_mm, font_size)
    local frame_padding = 2 * (Size.border.window + Size.padding.button)
    local min_cell = Screen:scaleBySize(112)
    local widths = {}
    local height = ActionGrid.buttonHeight(touch_mm)
    for i, button in ipairs(buttons) do
        button.height = height
        button.font_bold = false
        button.font_size = button.font_size or font_size
        local label_width = ActionGrid.labelWidth(button.text, false, button.align, button.font_size)
        widths[i] = math.max(min_cell, label_width + 2 * Size.margin.default)
    end

    local rows, asymmetric, inner_width = {}, {}, 0
    local i = 1
    while i <= #buttons do
        local right = widths[i + 1]
        local pair_width = right and widths[i] + right + Size.line.medium
        if pair_width and pair_width + frame_padding <= max_width then
            local row = { buttons[i], buttons[i + 1] }
            rows[#rows + 1] = row
            local equal_width = 2 * math.max(widths[i], right) + Size.line.medium
            if equal_width + frame_padding > max_width then
                -- Keep equal columns except where a longer label would force an extra row.
                asymmetric[#asymmetric + 1] = { row = row, left = widths[i], right = right }
            else
                pair_width = equal_width
            end
            inner_width = math.max(inner_width, pair_width)
            i = i + 2
        else
            rows[#rows + 1] = { buttons[i] }
            inner_width = math.max(inner_width, widths[i])
            i = i + 1
        end
    end
    for _, pair in ipairs(asymmetric) do
        local available = inner_width - Size.line.medium
        local extra = math.floor((available - pair.left - pair.right) / 2)
        pair.row[1].width = pair.left + extra
        pair.row[2].width = available - pair.row[1].width
    end
    return rows, math.min(max_width, inner_width + frame_padding)
end

return ActionGrid
