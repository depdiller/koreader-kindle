local Font = require("ui/font")
local Size = require("ui/size")
local Geom = require("ui/geometry")
local Blitbuffer = require("ffi/blitbuffer")
local Button = require("ui/widget/button")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local LineWidget = require("ui/widget/linewidget")
local VerticalGroup = require("ui/widget/verticalgroup")
local TextWidget = require("ui/widget/textwidget")
local Layout = require("kindle_action_layout")
local subtitle_color = Blitbuffer.COLOR_GRAY_6
local list_info_face = Font:getFace("cfont", 14)

local action_rule_height = Size.line.medium

local function actionRule(width)
    return LineWidget:new{
        dimen = Geom:new{ w = width, h = action_rule_height },
        background = Blitbuffer.COLOR_GRAY,
    }
end

local ActionButton = Button:extend{}

function ActionButton:init()
    Button.init(self)
    if not self.detail then return end
    local space = self.label_container.dimen.h - self.label_widget:getSize().h
    local face = list_info_face
    if math.ceil(face.ftsize:getHeightAndAscender()) > space then
        local size = TextWidget:getFontSizeToFitHeight("cfont", space, 0)
        face = Font:getFace("cfont", size)
    end
    local detail = TextWidget:new{
        text = self.detail, face = face, fgcolor = subtitle_color, padding = 0,
        max_width = self.label_container.dimen.w,
    }
    self.label_container[1] = VerticalGroup:new{ align = "center", self.label_widget, detail }
end

local function actionRow(width, height, specs)
    local group, buttons = HorizontalGroup:new{ align = "center" }, {}
    for i, spec in ipairs(specs) do
        local bold = spec[3] == true
        local w = Layout.equalColumnWidth(width, #specs, i)
        local button = ActionButton:new{
            text = spec[1], detail = spec.detail, callback = spec[2], width = w, height = height,
            padding_v = 0, padding_h = Size.padding.button, margin = 0, bordersize = 0,
            radius = 0, text_font_size = 18, text_font_bold = bold,
        }
        if i > 1 then
            table.insert(group, LineWidget:new{
                dimen = Geom:new{ w = action_rule_height, h = height - 2 * Size.padding.small },
                background = Blitbuffer.COLOR_GRAY,
            })
        end
        table.insert(group, button)
        table.insert(buttons, button)
    end
    return group, buttons
end

return { row = actionRow, rule = actionRule, rule_height = action_rule_height }
