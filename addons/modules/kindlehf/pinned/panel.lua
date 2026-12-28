local BB = require("ffi/blitbuffer")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local Layout = require("kindle_action_layout")
local Screen = require("device").screen
local load = ...
local Scroll = load("scroll")
local Geometry = load("geometry")
local Header = load("header")
local Messages = load("messages")

local Panel = {}

local function center(child, bb, area)
    local size = child:getSize()
    local x = area.x + math.floor((area.w - size.w) / 2)
    local y = area.y + math.floor((area.h - size.h) / 2)
    child:paintTo(bb, x, y)
end

local function paint(self, bb)
    local session, area = self.session, self.dimen
    if not session.view then return end
    bb:paintRect(area.x, area.y, area.w, area.h, BB.COLOR_WHITE)
    if session.folded then return Header.paint(session, bb, area, self.config) end
    if self.extra then center(self.extra, bb, self.extra_area) end
    if self.body then
        center(self.body, bb, self.body_area)
    else
        Messages.paint(session, bb, self.body_area)
    end
    if self.dock then center(self.dock, bb, self.dock_area) end
    -- The native article may erase the first pixel above its own bounds.
    Header.paint(session, bb, area, self.config)
end

local function region(top, height)
    return Geom:new{ x = 0, y = top, w = Screen:getWidth(), h = height }
end

local function remember(view)
    local scroll = view.scroll_text_w or view.text_widget
    local bar = view.dict_title or view.titlebar
    local left = bar and bar.left_button
    view._pin_normal = {
        root = view[1], height = scroll and scroll.height,
        row = view.dict_frame and view.dict_frame[1][3].dimen,
        title = bar and bar.dimen, menu = left and left.dimen,
        icon = left and left.image.dimen,
    }
    view._pin_button = nil
    if view.context then view.context.pinned = true end
end

function Panel.restore(view)
    local normal = view._pin_normal
    view[1] = normal.root
    view._pin_normal, view._pin_buttons = nil, nil
    local bar = view.dict_title or view.titlebar
    bar.dimen = normal.title
    if bar.left_button then
        bar.left_button.dimen = normal.menu
        bar.left_button.image.dimen = normal.icon
    end
    local frame = view.dict_frame or view.frame
    frame.dimen, view.movable.dimen = nil, nil
    if view.dict_frame then
        view.dict_frame[1][3].dimen = normal.row
        view._vocabulary_status_hit = nil
    end
    if view.context then view.context.pinned = nil end
    Scroll.resize(view, normal.height)
    Header.ordinary(view)
    UIManager:setDirty("all", "ui")
end

local function extraRow(session, room)
    if session.empty or not session.expanded then return end
    local view = session.view
    if view.dict_frame then
        -- Upstream uses a fixed CenterContainer. The bundled dictionary
        -- override uses a FrameContainer with no dimen until its first paint.
        local row = view._pin_normal.row
        view.dict_frame[1][3].dimen = row and row:copy()
    end
    local row = view.dict_frame and view.dict_frame[1][3] or view.original_preview
    if row and row:getSize().h <= room then return row end
end

local function makePanel(session, config)
    local view = session.view
    local special = session.empty or Messages.missing(view)
    local dock
    if special then dock = Messages.dock(session) else dock = view.button_table end
    local dock_h = dock and dock:getSize().h or 0
    local target = Layout.target()
    local minimum = Screen:scaleByDPI(64)
    local compact, expanded = Geometry.height(Screen:getHeight(), target, dock_h, minimum)
    local height = session.expanded and not session.empty and expanded or compact
    if session.folded then height = target end
    local area = region(Screen:getHeight() - height, height)
    local panel = WidgetContainer:new{
        dimen = area, paintTo = paint, session = session, config = config, dock = dock,
    }
    local top = area.y + target
    local bottom = Screen:getHeight() - dock_h
    local extra = not special and extraRow(session, bottom - top - minimum)
    if extra then
        panel.extra, panel[#panel + 1] = extra, extra
        panel.extra_area = region(top, extra:getSize().h)
        top = top + panel.extra_area.h
    end
    panel.body_area = region(top, bottom - top)
    if not special then
        local body = view.definition_widget or view.textw
        local inset = view.textw and 2 * (view.text_margin + view.text_padding) or 0
        Scroll.resize(view, math.max(1, bottom - top - inset))
        panel.body, panel[#panel + 1] = body, body
        if not extra and view.original_preview then view.original_preview.dimen = nil end
    end
    if dock then
        panel[#panel + 1] = dock
        panel.dock_area = region(bottom, dock_h)
    end
    if session.folded then return panel, target end
    -- A wrapped toolbar in another source can need a taller compact panel.
    -- Do not move the book behind the expanded overlay to accommodate it.
    if session.expanded and not session.empty and session.reserve then
        return panel, session.reserve
    end
    return panel, compact
end

function Panel.render(session)
    local view = session.view
    local previous = session.area
    local fresh = not view._pin_normal
    if fresh then remember(view) end
    session.folded = session.empty and not session.expanded
    local config = package.loaded.kindle_button_layouts.get()
    local panel, reserve = makePanel(session, config)
    session.area, session.height = panel.dimen, panel.dimen.h
    view[1], view._pin_buttons = panel, nil
    local frame = view.dict_frame or view.frame
    if frame then
        if view.dict_frame and panel.extra and panel.extra.dimen then
            local row = panel.extra.dimen
            row.x, row.y = math.floor((Screen:getWidth() - row.w) / 2), panel.extra_area.y
        end
        frame.dimen = panel.dimen:copy()
        view.movable.dimen = panel.dimen:copy()
        -- Patch 21 invalidates the word row when the card count changes.
        if view.dict_frame and not panel.extra then
            view.dict_frame[1][3].dimen = region(panel.dimen.y, Layout.target())
        end
    end
    if UIManager:isWidgetShown(view) then
        if fresh then
            UIManager:setDirty("all", "ui")
        else
            local top = math.min(previous.y, panel.dimen.y)
            UIManager:setDirty("all", "ui", region(top, Screen:getHeight() - top))
        end
    end
    return reserve
end

return Panel
