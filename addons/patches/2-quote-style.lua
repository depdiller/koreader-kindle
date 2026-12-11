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

-- Observe the gesture before child dispatch: a pan that starts on text can
-- cross the scrollbar or leave the panel without changing what owns it.
function Quote.enablePan(scroll, panel, getOffset, scrollFrom)
    if not Device:isTouchDevice() then return end
    local handleEvent = scroll.handleEvent
    local screen = Device.screen
    local interval = time.ms(screen.low_pan_rate and 200 or 120)
    local start, offset, last_update

    local function onText(pos)
        local bar = scroll.v_scroll_bar
        return pos:intersectWith(panel.dimen)
            and not (bar.enable and bar.touch_dimen and pos:intersectWith(bar.touch_dimen))
    end

    local function isDiagonal(ges)
        local direction = ges.direction
        return direction == "northeast" or direction == "northwest"
            or direction == "southeast" or direction == "southwest"
    end

    local function isVertical(ges)
        return ges.direction == "north" or ges.direction == "south"
    end

    function scroll:handleEvent(event)
        if UIManager._input_gestures_disabled then
            start, offset, last_update = nil, nil, nil
            return handleEvent(self, event)
        end
        local ges = event.handler == "onGesture" and event.args[1]
        if ges then
            if ges.ges == "pan" and ges.start_pos and onText(ges.start_pos) then
                local dy = ges.pos.y - ges.start_pos.y
                if not start and isVertical(ges) then
                    start, offset = ges.start_pos, getOffset()
                end
                if start and (not last_update or ges.time - last_update >= interval) then
                    if scrollFrom(offset, dy) then
                        last_update = ges.time
                    end
                end
                return true
            elseif ges.ges == "swipe" or ges.ges == "pan_release" or ges.ges == "multiswipe" then
                local first, origin = start, offset
                start, offset, last_update = nil, nil, nil
                local starts_in_quote = ges.ges == "swipe" and onText(ges.pos)
                local diagonal = starts_in_quote and isDiagonal(ges)
                if diagonal and ges.distance then
                    -- Leave the native corner-to-corner screenshot gesture available.
                    local screen_diagonal = math.sqrt(screen:getWidth()^2 + screen:getHeight()^2)
                    if ges.distance >= screen_diagonal - screen:scaleBySize(200) then
                        -- A curved swipe may have looked vertical at first. The
                        -- screenshot handler captures the framebuffer immediately.
                        if first and scrollFrom(origin, 0) then UIManager:forceRePaint() end
                        return handleEvent(self, event)
                    end
                end
                if first then
                    local last = ges.end_pos or ges.pos
                    scrollFrom(origin, last.y - first.y)
                    return true
                end
                if starts_in_quote and ges.end_pos and isVertical(ges) then
                    scrollFrom(getOffset(), ges.end_pos.y - ges.pos.y)
                    return true
                end
                if diagonal then return true end -- Avoid the parent's full-screen refresh.
            elseif ges.ges == "touch" then
                start, offset, last_update = nil, nil, nil
            end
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
    local line_height = math.floor(Quote.face().size * 1.3 + 0.5)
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
    fgcolor = Quote.ink,
    text_bgcolor = Quote.background,
    auto_para_direction = true,
}

function QuoteViewer:init(reinit)
    TextViewer.init(self, reinit)
    enableTextPan(self.scroll_text_w, self.textw)
end

function QuoteViewer:onShow()
    UIManager:setDirty(self, function()
        return "ui", self.frame.dimen
    end)
    return true
end

function QuoteViewer:onCloseWidget()
    UIManager:setDirty(nil, function()
        return "ui", self.frame.dimen
    end)
end

Quote.viewer = QuoteViewer
package.loaded.kindle_quote_style = Quote
