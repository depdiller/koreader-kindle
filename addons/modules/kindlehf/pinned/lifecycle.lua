local Device = require("device")
local UIManager = require("ui/uimanager")
local Windows = require("kindle_dialog_ownership")
local load = ...
local Header = load("header")
local Input = load("input")
local Panel = load("panel")
local Scroll = load("scroll")
local Refresh = load("refresh")
local Messages = load("messages")
local Requests = load("requests")

local Ports = {
    capture = Requests.capture, reopen = Requests.reopen, request = Requests.request,
    missing = Messages.missing,
    render = Panel.render, restore = Panel.restore,
    visible = Windows.isActive,
}

function Ports.settings()
    local layouts = package.loaded.kindle_button_layouts
    local reading = package.loaded.kindle_pin_reading
    if layouts and layouts.get and reading and reading.attach and reading.detach and Device:isTouchDevice() then
        return layouts.get()
    end
end

function Ports.attach(reader)
    return package.loaded.kindle_pin_reading.attach(reader)
end

function Ports.detach(reader)
    package.loaded.kindle_pin_reading.detach(reader)
end

local function clearOwned(view)
    local origin = view._pin_origin
    local highlight = origin.reader.highlight
    if origin.selection and highlight and highlight.selected_text == origin.selection then
        highlight:clear()
    end
end

function Ports.retire(view, preserve)
    if not UIManager:isWidgetShown(view) or Windows.isClosing(view) then return end
    -- Still retire the parent if a child failed. The ownership hook
    -- retries any remaining children when the native window is closed.
    local ok, err = pcall(Windows.closeChildren, view)
    if view.dict_frame then
        Refresh.close(view.onClose, view, preserve)
    else
        if not preserve then clearOwned(view) end
        Windows.close(view)
    end
    if not ok then error(err, 0) end
end

local function refresh(view)
    local session = view._pin_session
    if not session or session.view ~= view then return end
    Panel.render(session)
end

local function translation(view)
    local init, update = view.init, view.updateDock
    function view:init(...)
        init(self, ...)
        Header.ordinary(self)
        if self._pin_session then
            self._pin_normal = nil
            refresh(self)
        end
    end
    function view:updateDock()
        local old = self[1]
        update(self)
        if self._pin_session and self[1] == old then
            if old.dock_area.h == self.button_table:getSize().h then
                old.dock, old[#old] = self.button_table, self.button_table
                self.frame.dimen = old.dimen:copy()
                self.movable.dimen = old.dimen:copy()
            else
                refresh(self)
            end
        end
    end
end

function Ports.bind(view, pin)
    Header.ordinary(view)
    Input.attach(view, pin)
    if view.scroll_text_w then translation(view) elseif view.update then Scroll.bind(view) end

    local show, close = view.onShow, view.onCloseWidget
    function view:onShow(...)
        local session = self._pin_session
        if not session then
            if show then return show(self, ...) end
            return
        end
        UIManager:setDirty(self, "ui", session.area:copy())
        return true
    end
    function view:onCloseWidget(...)
        if self._pin_session then
            pin.detach(self)
            if self.context then clearOwned(self) end
        end
        if close then return close(self, ...) end
    end
end

return Ports
