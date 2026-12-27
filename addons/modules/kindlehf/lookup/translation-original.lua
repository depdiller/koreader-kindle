local TextViewer = require("ui/widget/textviewer")
local FrameContainer = require("ui/widget/container/framecontainer")
local RightContainer = require("ui/widget/container/rightcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local IconWidget = require("ui/widget/iconwidget")
local BD = require("ui/bidi")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local UIManager = require("ui/uimanager")
local Size = require("ui/size")
local _ = require("gettext")
local Layout = require("kindle_action_layout")
local Quote = require("kindle_quote_style")
local Windows = require("kindle_dialog_ownership")
local TextMenus = require("vocab_windows")

local OriginalViewer = Quote.viewer:extend{}

function OriginalViewer:findDialog()
    TextViewer.findDialog(self)
    for widget in UIManager:topdown_widgets_iter() do
        if widget == self then break end
        if widget.getInputText then
            Windows.track(self, widget)
            break
        end
    end
end

function OriginalViewer:init(reinit)
    Quote.viewer.init(self, reinit)
    Layout.fitTitleMenuTarget(self.titlebar)
end

function OriginalViewer:onShowMenu()
    TextMenus.showTextMenu(self, nil, "text_menu")
end

local Original = {}

function Original.show(self)
    local browser = OriginalViewer:new{
        title = _("Original text"),
        text = self.context.original,
        text_type = "lookup",
    }
    self:showChild(browser)
end

local function makePanel(group, preview_width, icon_size, truncated)
    local panel = group
    local padding_vertical = Size.padding.default
    if truncated then
        local height = group:getSize().h
        local chevron = RightContainer:new{
            dimen = { w = preview_width, h = height },
            IconWidget:new{
                icon = BD.mirroredUILayout() and "chevron.left" or "chevron.right",
                width = icon_size,
                height = icon_size,
                alpha = true,
            },
        }
        panel = OverlapGroup:new{ group, chevron }
        padding_vertical = math.max(padding_vertical, math.ceil((Layout.target() - height) / 2))
    end
    return panel, padding_vertical
end

function Original.preview(self, full_height)
    local preview_padding = self.text_padding + self.text_margin
    local preview_width = self.width - 2 * preview_padding
    local preview = Quote.preview(self.context.original, preview_width, 2)
    local tight = full_height < Layout.target() * 5
    self.original_truncated = tight or preview.line_with_ellipsis ~= nil
    local heading = Quote.heading(_("Original text"))
    local icon_size = heading:getSize().h
    if self.original_truncated then
        local text_width = preview_width - icon_size - Size.padding.small
        heading:setMaxWidth(text_width)
        preview:free()
        preview = not tight and Quote.preview(self.context.original, text_width, 1)
    end
    local group = VerticalGroup:new{ align = "left", heading }
    if preview then
        group[#group + 1] = VerticalSpan:new{ width = Size.padding.small }
        group[#group + 1] = preview
    end
    local panel, padding_vertical = makePanel(group, preview_width, icon_size, self.original_truncated)
    return FrameContainer:new{
        bordersize = 0,
        padding = preview_padding,
        padding_top = padding_vertical,
        padding_bottom = padding_vertical,
        background = Quote.background,
        panel,
    }
end

return Original
