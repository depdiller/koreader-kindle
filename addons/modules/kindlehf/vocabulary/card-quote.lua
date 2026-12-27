local BD = require("ui/bidi")
local Font = require("ui/font")
local Size = require("ui/size")
local Button = require("ui/widget/button")
local FrameContainer = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local InputContainer = require("ui/widget/container/inputcontainer")
local VerticalGroup = require("ui/widget/verticalgroup")
local TextWidget = require("ui/widget/textwidget")
local GestureRange = require("ui/gesturerange")
local _ = require("gettext")
local Layout = require("kindle_action_layout")
local Quote = require("kindle_quote_style")

local list_info_face = Font:getFace("cfont", 14)
local touchTarget = Layout.target

local function tappableQuote(panel, action)
    if not action then return panel end
    local container = InputContainer:new{ dimen = panel:getSize():copy(), panel }
    container.ges_events.TapQuote = { GestureRange:new{ ges = "tap", range = container.dimen } }
    function container:onTapQuote()
        if not action.enabled then return end
        action.callback()
        return true
    end
    return container
end

local function quoteArrow(label, callback)
    local icon_size = Quote.face().size
    local button = Button:new{
        icon = BD.mirroredUILayout() and "chevron.left" or "chevron.right",
        icon_width = icon_size, icon_height = icon_size,
        width = icon_size + 2 * Size.padding.default, height = touchTarget(),
        padding_h = 0, padding_v = 0, bordersize = 0, radius = 0, margin = 0,
        background = Quote.background, callback = callback,
    }
    button.label_widget:free()
    button.label_widget.alpha = true
    button.action_label = label
    return button
end

local function linkedQuote(panel, action, align)
    if not action then return panel end
    local row = HorizontalGroup:new{ align = align or "center", panel, action }
    return tappableQuote(Quote.panel(row, 0), action)
end

local function build(self, inset, available, desired_definition, min_definition, layout)
    local padding = Size.padding.default
    local source_action = self.open_source and quoteArrow(_("View in book"), self.open_source)
    local quote_width = self.width - 2 * inset - (source_action and source_action:getSize().w or 0)
    local book = FrameContainer:new{
        padding = 0, padding_left = padding, padding_right = padding, padding_top = padding,
        bordersize = 0,
        TextWidget:new{
            text = self.book_label, face = list_info_face, bold = true, fgcolor = Quote.ink,
            max_width = quote_width - 2 * padding,
        },
    }
    local remaining = available - book:getSize().h - padding
    local quote_height = layout.quote(remaining, desired_definition, min_definition)
    local quote = Quote.body(self.quote, quote_width, quote_height, self)
    if source_action and quote[1].v_scroll_bar then
        -- Swipes and the scrollbar navigate the quote. A tap opens the book.
        quote[1].ges_events.TapScrollText = nil
    end
    local source = linkedQuote(Quote.panel(VerticalGroup:new{ align = "left", book, quote }, 0),
        source_action, "top")
    return source, quote, source_action
end

return { build = build, arrow = quoteArrow, link = linkedQuote }
