local Geom = require("ui/geometry")
local BB = require("ffi/blitbuffer")
local Screen = require("device").screen
local Layout = require("kindle_action_layout")
local _ = require("gettext")
local load = ...
local Symbols = load("symbols")
local Geometry = load("geometry")

local Header = {}

-- Keep the ordinary title bar, including its close, menu and hold actions.
-- TitleBar may recreate its title widget on a source/font change.
function Header.ordinary(view)
    local bar = view.dict_title or view.titlebar
    if not bar or not bar.right_button or bar._pin_painter then return end
    local paint = bar.paintTo
    bar._pin_painter = true
    function bar:paintTo(bb, x, y)
        if view._pin_disabled then return paint(self, bb, x, y) end
        local side = Layout.target()
        local inset = side + Screen:scaleByDPI(8)
        local offset = self.width - inset - side
        local box = Geom:new{ x = x + offset, y = y, w = side, h = side }
        view._pin_button = box
        local title = self.title_widget
        if not title._pin_fitted then
            local normal = title.paintTo
            title._pin_fitted = true
            function title:paintTo(buffer, tx, ty)
                if not view._pin_button then return normal(self, buffer, tx, ty) end
                local width = view._pin_button.x - tx
                if self:getSize().w <= width then return normal(self, buffer, tx, ty) end
                local area = { x = tx, y = ty, w = width, h = self:getSize().h }
                Symbols.text(buffer, area, self.text, 18, 0, true)
            end
        end
        paint(self, bb, x, y)
        local cx, cy = Symbols.center(box)
        -- TitleBar's padded button and its actual glyph have different centers.
        local image = self.right_button.image
        local glyph = image and image.dimen
        if glyph and glyph.y and glyph.h and glyph.h > 0 then
            cy = glyph.y + math.floor(glyph.h / 2)
            local frame = view.dict_frame or view.frame
            local area = frame and frame.dimen
            local top = area and area.y or y
            box.y = math.max(top, cy - math.floor(side / 2))
            if area and area.h and area.h >= side then
                box.y = math.min(box.y, top + area.h - side)
            end
        end
        Symbols.pin(bb, cx, cy, false)
    end
end

local function caption(session, bb, box)
    local view = session.view
    local dict = session.channel == "dict"
    if session.empty then
        local label = dict and _("Dictionary") or _("Translate")
        return Symbols.text(bb, box, label, 20, 0, true)
    end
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

function Header.paint(session, bb, area, config)
    local view, channel = session.view, session.channel
    local side, gap = Layout.target(), Screen:scaleByDPI(8)
    local text = config.switchStyle == "text"
    local hit = Geometry.header(area.w, area.y, side, gap, config.channels == "both", text)
    view._pin_buttons = hit
    view._vocabulary_status_hit = nil
    local border = Screen:scaleByDPI(1)
    bb:paintRect(0, area.y, area.w, border, BB.COLOR_BLACK)
    bb:paintRect(0, area.y + side - border, area.w, border, BB.COLOR_GRAY_6)
    if not session.empty then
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
    else
        hit.title.w = hit.title.w + hit.title.x - gap
        hit.title.x = gap
        hit.menu = nil
    end
    caption(session, bb, hit.title)
    if hit.switch then
        if text then
            local label = channel == "dict" and _("Translate") or _("Dictionary")
            Symbols.text(bb, hit.switch, label, 16, 0, false, true)
        else
            Symbols.icon(bb, hit.switch, channel == "dict" and "hl.translate" or "hl.dict", 34)
        end
    end
    local cx, cy = Symbols.center(hit.pin)
    Symbols.pin(bb, cx, cy, true)
    Symbols.icon(bb, hit.size, "chevron.up", 31, session.expanded and 180 or 0)
    Symbols.icon(bb, hit.close, "close", 27)
end

return Header
