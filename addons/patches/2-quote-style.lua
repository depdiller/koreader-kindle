local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Math = require("optmath")
local Size = require("ui/size")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextViewer = require("ui/widget/textviewer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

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

local function lineHeight(face)
    return math.floor(face.size * 1.3 + 0.5)
end

function Quote.preview(text, width, max_lines)
    local face = Quote.face()
    return TextBoxWidget:new{
        text = text, width = width, face = face,
        fgcolor = Quote.ink, bgcolor = Quote.background,
        height = max_lines and max_lines * lineHeight(face),
        height_adjust = max_lines ~= nil, height_overflow_show_ellipsis = max_lines ~= nil,
        auto_para_direction = true,
    }
end

function Quote.panel(widget, padding)
    return FrameContainer:new{
        bordersize = 0, padding = padding, background = Quote.background, widget,
    }
end

local Pan

-- Observe the start before child dispatch, even if the drag later leaves the panel.
function Quote.enablePan(scroll, panel, getOffset, scrollFrom)
    if not Device:isTouchDevice() then return end
    if not Pan then
        Pan = dofile(require("datastorage"):getDataDir() .. "/patches/kindlehf/ui/quote-pan.lua")
    end
    local screen = Device.screen
    local pan = Pan.new(time.ms(screen.low_pan_rate and 200 or 120), getOffset, scrollFrom)
    local function onText(pos)
        local bar = scroll.v_scroll_bar
        return pos:intersectWith(panel.dimen)
            and not (bar.enable and bar.touch_dimen and pos:intersectWith(bar.touch_dimen))
    end
    local function screenshotDistance()
        return math.sqrt(screen:getWidth()^2 + screen:getHeight()^2) - screen:scaleBySize(200)
    end

    local handleEvent = scroll.handleEvent
    function scroll:handleEvent(event)
        if UIManager._input_gestures_disabled then
            pan:reset()
        elseif event.handler == "onGesture" and event.args[1] then
            local consumed, repaint = pan:handle(event.args[1], onText, screenshotDistance)
            if repaint then UIManager:forceRePaint() end
            if consumed then return true end
        end
        return handleEvent(self, event)
    end
end

function Quote.restoreOpacity(scroll)
    local movable = scroll.dialog.movable
    if movable and movable.alpha then
        movable.alpha = nil
        UIManager:setDirty(scroll.dialog, "ui", movable.dimen)
    end
end

local function enableTextPan(scroll, panel)
    function scroll:updateScrollBar()
        local low, high = self.text_widget:getVisibleHeightRatios()
        if low ~= self.prev_low or high ~= self.prev_high then
            Quote.restoreOpacity(self)
            ScrollTextWidget.updateScrollBar(self, false)
        end
    end

    local text = scroll.text_widget
    local function scrollToLine(line)
        local last = math.max(1, text:getAllLineCount() - text:getVisLineCount() + 1)
        line = math.max(1, math.min(last, line))
        if line == text.virtual_line_num then return end
        text:scrollLines(line - text.virtual_line_num)
        scroll:updateScrollBar()
        return true
    end

    -- Keep page turns and drags within the same range at the end of the quote.
    function scroll:scrollText(direction)
        scrollToLine(text.virtual_line_num + direction * text:getVisLineCount())
    end
    function scroll:scrollDown() self:scrollText(1) end
    function scroll:scrollUp() self:scrollText(-1) end

    Quote.enablePan(scroll, panel, function() return text.virtual_line_num end, function(origin, dy)
        return scrollToLine(origin + Math.round(-dy / scroll:getLineHeight()))
    end)
end

function Quote.body(text, width, height, owner)
    local padding = Size.padding.default
    local line_height = lineHeight(Quote.face())
    local max_lines = math.max(1, math.floor((height - 2 * padding) / line_height))
    local preview = Quote.preview(text, width - 2 * padding, max_lines)
    if not preview.line_with_ellipsis and preview:getSize().h + 2 * padding <= height then
        return Quote.panel(preview, padding)
    end
    preview:free()
    local scroll = ScrollTextWidget:new{
        text = text, width = width - 2 * padding, height = height - 2 * padding,
        face = Quote.face(), fgcolor = Quote.ink, bgcolor = Quote.background,
        auto_para_direction = true, dialog = owner,
    }
    local panel = Quote.panel(scroll, padding)
    enableTextPan(scroll, panel)
    return panel
end

local QuoteViewer = TextViewer:extend{
    frame_refresh_mode = "ui",
    fgcolor = Quote.ink,
    text_bgcolor = Quote.background,
    auto_para_direction = true,
}

function QuoteViewer:init(reinit)
    TextViewer.init(self, reinit)
    enableTextPan(self.scroll_text_w, self.textw)
end

Quote.viewer = QuoteViewer
package.loaded.kindle_quote_style = Quote
