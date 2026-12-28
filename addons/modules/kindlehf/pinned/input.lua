local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Layout = require("kindle_action_layout")
local time = require("ui/time")
local _ = require("gettext")
local load = ...
local Geometry = load("geometry")
local Messages = load("messages")
local contains = Geometry.contains
local Input = {}

local function header(pin, session, gesture)
    local view, reader = session.view, session.reader
    local hit, point = view._pin_buttons, gesture.pos
    local hold = gesture.ges == "hold"
    if not hit or not (hold or gesture.ges == "tap") then return end
    if contains(hit.switch, point) then
        if not hold then return pin.switch(reader) end
        local tip = session.channel == "dict" and _("Switch to Translate") or _("Switch to Dictionary")
        UIManager:show(InfoMessage:new{ text = tip, timeout = 2 })
    elseif contains(hit.close, point) then
        if hold and view.onHoldClose then return view:onHoldClose() end
        pin.close(reader)
    elseif contains(hit.pin, point) then
        if not hold then pin.toggle(view) end
    elseif contains(hit.size, point) then
        if hold then return end
        if session.expanded and not session.at_top then
            session.guard = { box = hit.size, until_time = time.now() + time.ms(500) }
        end
        pin.setExpanded(reader, not session.expanded)
    elseif contains(hit.menu, point) then
        if session.channel == "trans" then return view:onShowMenu() end
        if hold then return view:showResultsAltMenu() end
        view:onShowResultsMenu()
    elseif contains(hit.title, point) then
        if session.channel == "trans" then return view:showOriginal() end
        if hold or Messages.missing(view) then return Messages.edit(session) end
        -- Includes patch 21's Vocabulary hit area and TogglePreferredDict.
        view:onTap(nil, gesture)
    end
end

local function route(pin, session, view, event, gesture, native)
    local kind, point = gesture.ges, gesture.pos
    -- Route the entire drag by its origin, even across a panel edge.
    if kind == "pan" or kind == "pan_release" then
        point = gesture.start_pos or session.pan or point
        session.pan = kind == "pan" and point or nil
    else
        session.pan = nil
    end
    if kind == "swipe" or kind == "pan" or kind == "hold" then session.guard = nil end
    if kind == "tap" and session.guard then
        local guard = session.guard
        session.guard = nil
        if time.now() <= guard.until_time and contains(guard.box, point) then return true end
    end
    -- A hold belongs to its starting surface until release. In particular
    -- a drag out of the book must never press a newly exposed panel button.
    local inside = contains(session.area, point)
    -- A new deliberate action supersedes a pending response, including a
    -- translation whose Wi-Fi prompt was dismissed without a callback.
    if kind == "hold" or inside and (kind == "tap" or kind == "swipe") then
        pin.cancel(session.reader, session.pending)
    end
    local in_header = inside and point.y < session.area.y + Layout.target()
    if kind == "hold" then
        session.hold = in_header and "header" or inside and "panel" or "book"
    end
    if kind == "hold_pan" or kind == "hold_release" then
        local source = session.hold
        if kind == "hold_release" then session.hold = nil end
        if source == "header" then return true end
        if source == "book" and inside then
            local reading = package.loaded.kindle_pin_reading
            if reading and reading.cancel then reading.cancel(session.reader) end
            return true
        end
        if source == "panel" and not inside then return true end
    end
    if not inside then
        session.reader:handleEvent(event)
    elseif in_header then
        if kind == "swipe" and (gesture.direction == "north" or gesture.direction == "south") then
            pin.place(session.reader, gesture.direction == "north")
        else
            header(pin, session, gesture)
        end
    elseif Messages.missing(view) then
        if view[1].dock then view[1].dock:handleEvent(event) end
    elseif kind == "swipe" and not contains(view[1].body_area, point) then
        return true
    elseif kind ~= "spread" then
        native(view, event)
    end
    return true
end

function Input.attach(view, pin)
    local native = view.handleEvent
    function view:handleEvent(event)
        if event.handler == "onCloseWidget" and self._pin_normal then
            -- Deliver CloseWidget once to the complete native tree, including
            -- the title, movable buffer and a hidden "no result" ScrollWidget.
            local root = self._pin_normal.root
            if root then
                if self[1].dock and self[1].dock ~= self.button_table then self[1].dock:free() end
                self[1], self._pin_normal = root, nil
            end
        end
        local gesture = event.handler == "onGesture" and event.args[1]
        local session = self._pin_session
        if gesture and gesture.pos and not UIManager._input_gestures_disabled then
            if session then return route(pin, session, self, event, gesture, native) end
            if contains(self._pin_button, gesture.pos) then
                if gesture.ges == "tap" then pin.toggle(self) end
                return true
            end
        end
        return native(self, event)
    end
    -- Article children already handled vertical scrolling. The stock
    -- fallback moves the (detached) window or flashes the entire screen.
    local swipe = view.onSwipe
    if swipe then
        function view:onSwipe(arg, gesture)
            if self._pin_session then
                local body = self.definition_widget or self.textw
                local direction = gesture.direction
                if direction ~= "east" and direction ~= "west"
                        or not body or not contains(body.dimen, gesture.pos) then return true end
            end
            return swipe(self, arg, gesture)
        end
    end
    -- Native dialogs are movable. Only detach their drag forwarding while
    -- pinned; children still receive all ordinary text/selection gestures.
    for _, key in ipairs{
        "onForwardingTouch", "onForwardingPan", "onForwardingPanRelease",
        "onHoldStartText", "onHoldPanText", "onHoldReleaseText",
    } do
        local original = view[key]
        if original then
            view[key] = function(self, ...)
                if self._pin_session then return true end
                return original(self, ...)
            end
        end
    end
end

return Input
