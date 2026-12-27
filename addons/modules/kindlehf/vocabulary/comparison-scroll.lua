local util = require("util")

-- The non-ASCII characters in Unicode's White_Space property.
local comparison_spaces = {}
for space in ("\u{85}\u{A0}\u{1680}\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}\u{2006}"
        .. "\u{2007}\u{2008}\u{2009}\u{200A}\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}"):gmatch(util.UTF8_CHAR_PATTERN) do
    comparison_spaces[space] = true
end

local function comparisonLineHasText(text)
    if text:find("[^%s\128-\255]") then return true end
    for char in text:gmatch(util.UTF8_CHAR_PATTERN) do
        if #char > 1 and not comparison_spaces[char] then return true end
    end
    return false
end

local function firstVisibleTextLine(textbox, first)
    local last = math.min(first + textbox:getVisLineCount() - 1, textbox:getAllLineCount())
    -- Keep paragraph breaks inside the viewport. Only skip lines at its top.
    for i = first, last do
        local line = textbox.vertical_string_list[i]
        if line.end_offset and line.end_offset >= line.offset then
            local text = textbox.use_xtext and textbox._xtext:getText(line.offset, line.end_offset)
                or textbox:_getLineText(line)
            if comparisonLineHasText(text) then return i end
        end
    end
    return first
end

local function alignComparisonText(scroller)
    local textbox = scroller.text_widget
    local update = textbox._updateLayout
    local logical_top = textbox.virtual_line_num
    local painted_top = logical_top
    local scrolling
    scroller.comparison_position = 1

    function textbox:_updateLayout(...)
        if scrolling then
            logical_top = self.virtual_line_num
            painted_top = firstVisibleTextLine(textbox, logical_top)
            self.virtual_line_num = painted_top
        end
        return update(self, ...)
    end

    -- Native scrolling and the scrollbar use the original line numbers. Rendering
    -- and selection use the painted position so a blank line cannot shift page steps.
    local function useLogicalTop(method)
        local scroll = textbox[method]
        textbox[method] = function(self, ...)
            local before = logical_top
            scrolling = true
            self.virtual_line_num = logical_top
            scroll(self, ...)
            self.virtual_line_num = painted_top
            scrolling = false
            if logical_top ~= before then
                scroller.comparison_position = self.vertical_string_list[logical_top].offset
            end
        end
    end
    for _, method in ipairs{ "scrollUp", "scrollDown", "scrollLines", "scrollToTop", "scrollToBottom", "scrollToRatio" } do
        useLogicalTop(method)
    end
    function textbox:getVisibleHeightRatios()
        local count = self:getAllLineCount()
        if count == 0 then return 0, 1 end
        return (logical_top - 1) / count, (logical_top - 1 + self:getVisLineCount()) / count
    end
    function scroller:onScrollUp()
        if logical_top <= 1 then return end
        self:scrollText(-1)
        return true
    end
    function scroller:onScrollDown()
        if logical_top + textbox:getVisLineCount() > textbox:getAllLineCount() then return end
        self:scrollText(1)
        return true
    end
    painted_top = firstVisibleTextLine(textbox, logical_top)
    if painted_top ~= logical_top then
        textbox.virtual_line_num = painted_top
        textbox:_updateLayout()
    end
end

local function restoreComparisonPosition(scroller, position)
    if not position or position <= 1 then return end
    local box = scroller.text_widget
    if scroller.v_scroll_bar.enable then
        local lines = box.vertical_string_list
        local first, last = 1, #lines
        while first < last do
            local middle = math.floor((first + last + 1) / 2)
            if lines[middle].offset <= position then first = middle else last = middle - 1 end
        end
        box:scrollLines(first - 1)
        scroller:updateScrollBar()
    end
    -- Keep the original character even if the new wrapping or height changes the top line.
    scroller.comparison_position = position
end

return { align = alignComparisonText, restore = restoreComparisonPosition }
