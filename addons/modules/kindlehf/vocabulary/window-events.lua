local logger = require("logger")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local BD = require("ui/bidi")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")

local function bindPages(vbw, Words)
    -- Pagination overrides (mode-aware)
    local orig_nextPage = vbw.nextPage
    function vbw:nextPage()
        if self._view_mode == "list" then
            if self._list_pages > 1 then
                self._list_page = Words.step(self._list_page, self._list_pages, 1)
                self:_populateItems()
            end
        elseif orig_nextPage then
            orig_nextPage(self)
        end
    end

    local orig_prevPage = vbw.prevPage
    function vbw:prevPage()
        if self._view_mode == "list" then
            if self._list_pages > 1 then
                self._list_page = Words.step(self._list_page, self._list_pages, -1)
                self:_populateItems()
            end
        elseif orig_prevPage then
            orig_prevPage(self)
        end
    end

    local orig_goToPage = vbw.goToPage
    function vbw:goToPage(page)
        if self._view_mode == "list" then
            self._list_page = math.max(1, math.min(page, self._list_pages))
            self:_populateItems()
        elseif orig_goToPage then
            orig_goToPage(self, page)
        end
    end
end

local function bindGestures(vbw, Words)
    -- Re-register Swipe gesture with current dimen
    -- Detach nested state as well. A failed initial render restores the original map.
    local events = {}
    for key, value in pairs(vbw.ges_events) do events[key] = value end
    vbw.ges_events = events
    events.Swipe = {
        GestureRange:new{
            ges = "swipe",
            range = function() return vbw.dimen end,
        }
    }

    local orig_onSwipe = vbw.onSwipe
    local function navigate(self, direction, arg, gesture)
        local action = Words.navigation(self._view_mode, direction)
        if action == "system" then return orig_onSwipe(self, arg, gesture)
        elseif action == "next" then self:nextPage()
        elseif action == "previous" then self:prevPage()
        elseif action == "close" then self:onClose()
        elseif action == "words" then self:_backToWords() end
        return true
    end

    function vbw:onSwipe(arg, gesture)
        return navigate(self, BD.flipDirectionIfMirroredUILayout(gesture.direction), arg, gesture)
    end

    function vbw:onBack()
        return navigate(self, "back")
    end
end

return function(vbw, Words)
    bindPages(vbw, Words)
    bindGestures(vbw, Words)
    -- Close the window and refresh the exposed screen.
    local orig_onClose = vbw.onClose
    local orig_onCloseWidget = vbw.onCloseWidget
    function vbw:onCloseWidget()
        if orig_onCloseWidget then orig_onCloseWidget(self) end
        self._review:clear()
    end
    function vbw:onClose()
        if orig_onClose then
            local ok, err = pcall(orig_onClose, self)
            if not ok then
                logger.warn("Vocab anki: orig onClose error:", err)
                pcall(UIManager.close, UIManager, self)
            end
        end
        UIManager:setDirty("all", function()
            return "ui", Geom:new{ w = Screen:getWidth(), h = Screen:getHeight(), x = 0, y = 0 }
        end)
    end
end
