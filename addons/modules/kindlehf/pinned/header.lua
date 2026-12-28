local Geom = require("ui/geometry")
local BB = require("ffi/blitbuffer")
local Screen = require("device").screen
local Layout = require("kindle_action_layout")
local _ = require("gettext")
local load = ...
local Symbols = load("symbols")
local Geometry = load("geometry")

local Header = {}

-- TitleBar extends Close two icon widths towards the title. Give it its
-- own full target beside Pin, leaving the glyph and outer padding in place.
local function fitClose(button, side)
    if not button.padding_left then return end
    button._pin_left = button._pin_left or button.padding_left
    local left = side and math.max(0, side - button.width - button.padding_right) or button._pin_left
    if left == button.padding_left then return end
    button.padding_left = left
    button.horizontal_group:resetLayout()
    button.button:resetLayout()
    button:update()
end

-- Translation uses a full-width TextBoxWidget even for short titles.
local function fitTitle(bar, available)
    local title, group = bar.title_widget, bar.inner_title_group
    if not group then return end
    local native = title._pin_width or title.max_width or title.width
    title._pin_width = native
    local width = available and math.max(1, available - group[1].width) or native
    if title.setMaxWidth then
        if title.max_width == width then return end
        title:setMaxWidth(width)
    else
        if title.width == width then return end
        title:free()
        title.width = width
        title.height = available and title.text_height or nil
        title.height_overflow_show_ellipsis = available ~= nil
        title.line_with_ellipsis = nil
        title:init()
    end
    group:resetLayout()
    bar.title_group:resetLayout()
end

-- Share Edit's geometry and baseline. The result count already reserves
-- Edit's width in the overlap group. Put Pin in the same trailing inset.
local function wordRow(view)
    local row = view.dict_frame[1][3]
    local group = row[1]
    local edit, count = group[2], group[3]
    if row._pin_painter or not edit or not edit.image then return end
    local paint, padding = row.paintTo, count and count.padding_right
    local status = view._vocabulary_status
    local max_status = status and status.max_width
    row._pin_painter = true
    function row:paintTo(bb, x, y)
        local enabled = not view._pin_session and not view._pin_disabled
        local step = edit:getSize().w + 1 -- GestureRange includes the far edge.
        local inset = enabled and step + Screen:scaleByDPI(8) or 0
        if count then count.padding_right = padding + inset end
        local reserved = count and count:getSize().w or edit:getSize().w + inset
        local width = math.max(1, group:getSize().w - reserved)
        if view._vocabulary_word_width then
            if view._vocabulary_word_width ~= width then
                -- Preserve room for the headword even with large result and card counts.
                local limit = enabled and math.max(Layout.target(), width - 2 * Layout.target()) or max_status
                if status then status:setMaxWidth(limit) end
                view._vocabulary_word_width = width
                view:updateVocabularyStatus(view._vocabulary_badge_count)
            end
        elseif group[1] and group[1].max_width ~= width then
            group[1]:setMaxWidth(width)
        end
        paint(self, bb, x, y)
        view._pin_button = nil
        if not enabled then return end
        local hit, glyph = edit.dimen:copy(), edit.image.dimen
        local offset = hit.x < x + self.dimen.w / 2 and step or -step
        hit.x = hit.x + offset
        view._pin_button = hit
        local cx, cy = Symbols.center(glyph)
        Symbols.pin(bb, cx + offset, cy, false, glyph.w)
    end
end

function Header.ordinary(view)
    if view.dict_frame then return wordRow(view) end
    local bar = view.titlebar
    if not bar or not bar.right_button or bar._pin_painter then return end
    local paint = bar.paintTo
    bar._pin_painter = true
    function bar:paintTo(bb, x, y)
        local button = self.right_button
        if view._pin_disabled then
            view._pin_button = nil
            fitClose(button)
            fitTitle(self)
            return paint(self, bb, x, y)
        end
        local side, gap = Layout.target(), Screen:scaleByDPI(8)
        fitClose(button, side)
        local inset = (button.dimen and button.dimen.w or side) + gap
        local offset = self.width - inset - side
        fitTitle(self, offset - gap)
        paint(self, bb, x, y)
        local glyph = button.image and button.image.dimen
        if glyph and glyph.x and glyph.x < x + self.width / 2 then offset = inset end
        -- Keep Close's flash in place when extending its hit area.
        local top = y
        local frame = view.frame
        if frame and frame.dimen and button.dimen and button.dimen.h < side then
            top = math.max(frame.dimen.y, y + button.dimen.h - side)
            local hit = button.dimen:copy()
            hit.y, hit.h = top, side
            for _, ranges in pairs(button.ges_events) do
                ranges[1].range = hit
            end
        end
        local box = Geom:new{ x = x + offset, y = top, w = side, h = side }
        view._pin_button = box
        local cx, cy = Symbols.center(box)
        if glyph and glyph.y and glyph.h and glyph.h > 0 then
            cy = glyph.y + math.floor(glyph.h * 0.525 + 0.5) -- mdlight/close.svg optical centre
        end
        Symbols.pin(bb, cx, cy, false, glyph and glyph.w)
    end
end

local function caption(session, bb, box)
    local view = session.view
    local dict = session.channel == "dict"
    if not dict then
        local pair = view.title:gsub("^.- · ", "")
        Symbols.text(bb, box, session.text, 19, -11, true)
        Symbols.text(bb, box, pair, 15, 11)
        return
    end
    if view.results[view.dict_index].no_result then
        return Symbols.text(bb, box, session.text, 20, 0, true)
    end
    local source = view.displaydictname
    if session.expanded then return Symbols.text(bb, box, source, 19, 0, true) end
    local suffix = #view.results > 1 and (" · %d/%d"):format(view.dict_index, #view.results) or ""
    local saved = view._vocabulary_badge_visible
    local word = box
    if saved then
        local side = Layout.target()
        word = { x = box.x, y = box.y, w = box.w - side, h = box.h }
        view._vocabulary_status_hit = Geom:new{ x = box.x + word.w, y = box.y, w = side, h = side }
        Symbols.icon(bb, view._vocabulary_status_hit, "hl.vocab", 28)
    end
    Symbols.text(bb, word, view.displayword, 20, -11, true)
    Symbols.source(bb, word, source, suffix)
end

function Header.layout(area, config)
    return Geometry.header(area.w, area.y, Layout.target(), Screen:scaleByDPI(8),
        config.channels == "both", config.switchStyle == "text")
end

function Header.paint(session, bb, area, config, hit)
    local view, channel = session.view, session.channel
    local side = Layout.target()
    view._pin_buttons = hit
    local border = Screen:scaleByDPI(1)
    local edge = session.at_top and area.y + area.h - border or area.y
    bb:paintRect(0, edge, area.w, border, BB.COLOR_BLACK)
    bb:paintRect(0, area.y + side - border, area.w, border, BB.COLOR_GRAY_6)
    Symbols.icon(bb, hit.menu, "appbar.menu", 31)
    -- Existing native menus anchor on the image, not on the full tap area.
    local title = view.dict_title or view.titlebar
    local button = title.left_button
    title.dimen = Geom:new{ x = 0, y = area.y, w = area.w, h = side }
    if button then
        button.dimen = Geom:new(hit.menu)
        local x, y = Symbols.center(hit.menu)
        local r = Screen:scaleByDPI(12)
        button.image.dimen = Geom:new{ x = x - r, y = y - r, w = 2 * r, h = 2 * r }
    end
    caption(session, bb, hit.title)
    if hit.switch then
        if config.switchStyle == "text" then
            local label = channel == "dict" and _("Translate") or _("Dictionary")
            Symbols.text(bb, hit.switch, label, 16, 0, false, true)
        else
            Symbols.icon(bb, hit.switch, channel == "dict" and "hl.translate" or "hl.dict", 34)
        end
    end
    local cx, cy = Symbols.center(hit.pin)
    Symbols.pin(bb, cx, cy, true)
    local down = session.expanded ~= session.at_top
    Symbols.icon(bb, hit.size, "chevron.up", 31, down and 180 or 0)
    Symbols.icon(bb, hit.close, "close", 27)
end

return Header
