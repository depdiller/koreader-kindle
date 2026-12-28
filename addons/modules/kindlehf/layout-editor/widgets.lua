local Screen = require("device").screen
local Layout = require("kindle_action_layout")
local CheckMark = require("ui/widget/checkmark")
local RadioMark = require("ui/widget/radiomark")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local IconWidget = require("ui/widget/iconwidget")
local Underline = require("ui/widget/container/underlinecontainer")
local Frame = require("ui/widget/container/framecontainer")
local Text = require("ui/widget/textwidget")
local Font = require("ui/font")
local BB = require("ffi/blitbuffer")
local Size = require("ui/size")

local Widgets = {}

function Widgets:section(title, hint)
    local inset = Size.padding.large
    local width = self.width - Layout.menuFrameWidth() - 2 * inset
    local label = Text:new{ text = title, face = Font:getFace("cfont", 18), bold = true }
    local info = hint and Text:new{ text = hint, face = Font:getFace("cfont", 16), fgcolor = BB.COLOR_GRAY_6 }
    local gap = width - label:getSize().w
    local fits = info and info:getSize().w + inset <= gap
    local space = HorizontalSpan:new{ width = fits and gap - info:getSize().w or gap }
    local group = HorizontalGroup:new{ label, space, fits and info or nil }
    self.sections[#self.rows + 1] = Frame:new{
        background = BB.COLOR_GRAY_E, bordersize = 0,
        padding_left = inset, padding_right = inset, group,
    }
end

local function glyph(name, enabled)
    local size = Screen:scaleBySize(32)
    return IconWidget:new{ icon = name, width = size, height = size, dim = not enabled }
end

-- Keep marks and examples inside the same button and feedback region.
local function decorate(button, spec)
    local container = button.label_container
    if spec.selected then
        container[1] = Underline:new{ color = BB.COLOR_BLACK, padding = 0, container[1] }
    elseif spec.mark or spec.sample then
        local mark = spec.radio and RadioMark or CheckMark
        local first = spec.mark and mark:new{ checked = spec.checked, enabled = spec.enabled }
            or glyph(spec.sample, spec.enabled)
        local group = HorizontalGroup:new{ first, HorizontalSpan:new{ width = Size.padding.default }, container[1] }
        if group:getSize().w > container.dimen.w then return end
        container[1], button.frame.radius = group, 0
        if spec.examples then
            local sample = HorizontalGroup:new{ group, HorizontalSpan:new{ width = Size.padding.large },
                glyph("hl.translate", spec.enabled), glyph("hl.dict", spec.enabled) }
            if sample:getSize().w <= container.dimen.w then container[1] = sample end
        end
    end
end

function Widgets.decorate(page, dialog)
    -- ButtonTable has a leading span per row. Captions share that slot,
    -- outside focus and gesture targets. Leave a scrolling grid untouched.
    local grid = dialog.buttontable
    local space = Screen:getHeight() - dialog.title_group:getSize().h - grid:getSize().h
        - 2 * (Size.border.window + Size.margin.default) - Size.line.medium
    for i, row in ipairs(page.rows) do
        for j, spec in ipairs(row) do decorate(grid.buttons_layout[i][j], spec) end
        local caption = page.sections[i]
        local start = 4 * (i - 1) + 1
        local line = grid.container[start + 1]
        if not dialog.cropping_widget and line and line[1] == grid.buttons_layout[i][1] then
            if i > 1 and i == #page.rows then
                grid.container[start - 1].background = BB.COLOR_BLACK
            end
            if caption and caption:getSize().h <= space then
                grid.container[start] = caption
                space = space - caption:getSize().h
            end
        end
    end
    if not dialog.cropping_widget then grid.container:resetLayout() end
end

return Widgets
