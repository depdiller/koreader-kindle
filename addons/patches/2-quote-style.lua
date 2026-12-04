local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local Size = require("ui/size")
local FrameContainer = require("ui/widget/container/framecontainer")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextViewer = require("ui/widget/textviewer")
local TextWidget = require("ui/widget/textwidget")

local Quote = {
    ink = Blitbuffer.COLOR_GRAY_3,
    background = Blitbuffer.COLOR_GRAY_E,
}

function Quote.face()
    return Font:getFace("x_smallinfofont", 17)
end

function Quote.heading(text)
    return TextWidget:new{ text = text, face = Quote.face(), bold = true, auto_para_direction = true }
end

function Quote.mark(text)
    return "【" .. text .. "】"
end

function Quote.preview(text, width, max_lines)
    local face = Quote.face()
    return TextBoxWidget:new{
        text = text, width = width, face = face,
        fgcolor = Quote.ink, bgcolor = Quote.background,
        height = max_lines and max_lines * math.floor(face.size * 1.3 + 0.5),
        height_adjust = max_lines ~= nil, height_overflow_show_ellipsis = max_lines ~= nil,
        auto_para_direction = true,
    }
end

function Quote.panel(widget, padding)
    return FrameContainer:new{
        bordersize = 0, padding = padding, background = Quote.background, widget,
    }
end

local function tint(scroll)
    -- ScrollTextWidget does not pass its background to the inner TextBoxWidget.
    local text = scroll.text_widget
    text.bgcolor = Quote.background
    text:free(false)
    text:getSize()
end

function Quote.body(text, width, height, owner)
    local padding = Size.padding.default
    local line_height = math.floor(Quote.face().size * 1.3 + 0.5)
    local max_lines = math.max(1, math.floor((height - 2 * padding) / line_height))
    local preview = Quote.preview(text, width - 2 * padding, max_lines)
    if not preview.line_with_ellipsis and preview:getSize().h + 2 * padding <= height then
        return Quote.panel(preview, padding)
    end
    preview:free()
    local scroll = ScrollTextWidget:new{
        text = text, width = width - 2 * padding, height = height - 2 * padding,
        face = Quote.face(), fgcolor = Quote.ink, auto_para_direction = true, dialog = owner,
    }
    tint(scroll)
    return Quote.panel(scroll, padding)
end

local QuoteViewer = TextViewer:extend{
    fgcolor = Quote.ink,
    auto_para_direction = true,
}

function QuoteViewer:init(reinit)
    TextViewer.init(self, reinit)
    self.textw.background = Quote.background
    tint(self.scroll_text_w)
end

Quote.viewer = QuoteViewer
package.loaded.kindle_quote_style = Quote
