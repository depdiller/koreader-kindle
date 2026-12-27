local Device = require("device")
local DrawContext = require("ffi/drawcontext")
local Math = require("optmath")
local UIManager = require("ui/uimanager")

local RequestScroll = {}

local function installPainting(html, dimen, height, getOffset, getPage)
    local pages = {}

    local function releasePage(number, bb)
        bb:free()
        pages[number] = nil
    end

    local freeBb = html.freeBb
    function html:freeBb()
        self:unscheduleClearHighlightAndRedraw()
        for number, bb in pairs(pages) do
            releasePage(number, bb)
        end
        freeBb(self)
    end

    local function renderPage(number)
        local page = html.document:openPage(number)
        html.document:setColorRendering(Device.screen:isColorEnabled())
        local bb = page:draw_new(DrawContext.new(), dimen.w, height, 0, 0)
        page:close()
        pages[number] = bb
        return bb
    end

    -- Keep KOReader's HTML pagination and styling. Paint only the visible
    -- slices, with at most two page buffers alive at any scroll position.
    function html:paintTo(bb, x, y)
        dimen.x, dimen.y = x, y
        local offset = getOffset()
        local first, last = getPage(offset), getPage(offset + height - 1)
        for number, page_bb in pairs(pages) do
            if number < first or number > last then
                releasePage(number, page_bb)
            end
        end
        for number = first, last do
            local top = (number - 1) * height - offset
            local from = math.max(0, -top)
            local to = math.min(height, height - top)
            bb:blitFrom(pages[number] or renderPage(number), x, y + top + from, 0, from, dimen.w, to - from)
            if number == self.page_number and self.highlight_rects then
                for _, rect in ipairs(self.highlight_rects) do
                    local rect_from = math.max(from, rect.y)
                    local rect_to = math.min(to, rect.y + rect.h)
                    if rect_to > rect_from then
                        bb:darkenRect(x + rect.x, y + top + rect_from, rect.w, rect_to - rect_from,
                            self.highlight_lighten_factor)
                    end
                end
            end
        end
    end
end

local function installSelection(html, dimen, height, getOffset, getPage)
    local holdStart, holdPan, holdRelease = html.onHoldStartText, html.onHoldPanText, html.onHoldReleaseText
    local function onSelectionPage(ges)
        local pos = ges.pos:copy()
        pos.y = pos.y + getOffset() - (html.page_number - 1) * height
        return { pos = pos }
    end

    -- Selection remains page-local, as in HtmlBoxWidget. Start on whichever
    -- page is under the finger and translate each subsequent hold coordinate.
    function html:onHoldStartText(arg, ges)
        if not self:getPosFromAbsPos(ges.pos) then return false end
        self:setPageNumber(getPage(getOffset() + ges.pos.y - dimen.y))
        return holdStart(self, arg, onSelectionPage(ges))
    end

    function html:onHoldPanText(arg, ges)
        return holdPan(self, arg, onSelectionPage(ges))
    end

    function html:onHoldReleaseText(callback, ges)
        return holdRelease(self, callback, onSelectionPage(ges))
    end

    function html:redrawHighlight()
        UIManager:setDirty(self.dialog, "ui", dimen)
    end
end

function RequestScroll.enable(scroll, panel, quote)
    local html = scroll.htmlbox_widget
    local dimen = html.dimen
    local height = dimen.h
    local total_height = height * html.page_count
    local last_offset = total_height - height
    local offset = 0

    local function getOffset()
        return offset
    end

    local function getPage(y)
        return 1 + math.floor(y / height)
    end

    installPainting(html, dimen, height, getOffset, getPage)

    local function setOffset(value)
        value = math.max(0, math.min(last_offset, Math.round(value)))
        if offset == value then return end
        offset = value
        html:setPageNumber(getPage(offset))
        html:clearHighlight()
        scroll.v_scroll_bar:set(offset / total_height, (offset + height) / total_height)
        quote.restoreOpacity(scroll)
        -- Rotation can restore the offset before the quote has been painted.
        UIManager:setDirty(scroll.dialog, function() return "ui", scroll.dimen end)
        return true
    end

    function scroll:scrollText(direction)
        return setOffset(offset + height * direction)
    end

    function scroll:onScrollUp()
        return self:scrollText(-1)
    end

    function scroll:onScrollDown()
        return self:scrollText(1)
    end

    function scroll:scrollToRatio(ratio)
        return setOffset(ratio * total_height - height / 2)
    end

    installSelection(html, dimen, height, getOffset, getPage)
    quote.enablePan(scroll, panel, getOffset, function(origin, dy)
        return setOffset(origin - dy)
    end)
end

return RequestScroll
