local Refresh = {}

-- Blitbuffer floors the origin but rounds a border up. Only fractional
-- origins need a supplemental request beyond the native widget's refresh.
function Refresh.pixelRows(y, height)
    local top = math.floor(y)
    if top ~= y then return top, math.ceil(y + height) - top end
end

local function fractionalRows(box)
    if not box then return end
    local top, height = Refresh.pixelRows(box.y, box.h)
    if not top then return end
    local region = box:copy()
    region.y, region.h = top, height
    return region
end

local function coverButtonRows(manager, feedback)
    return function(button, ...)
        local result = feedback(button, ...)
        local region = fractionalRows(button[1].dimen)
        if region then manager:setDirty(nil, "fast", region) end
        return result
    end
end

local function watchFrame(manager, dialog)
    local function refreshFrame()
        local region = fractionalRows(dialog:getContentSize())
        if region then return "ui", region end
    end
    -- The native onShow callback is already queued. UIManager merges
    -- the extra rectangle with that request and retains its mode.
    manager:setDirty(nil, refreshFrame)
    local close = dialog.onCloseWidget
    function dialog:onCloseWidget(...)
        local result = close(self, ...)
        manager:setDirty(nil, refreshFrame)
        return result
    end
end

function Refresh.dialogHooks(manager)
    local hooks = {}

    function hooks.buttons(dialog)
        for _, row in ipairs(dialog.buttontable.buttons_layout) do
            for _, button in ipairs(row) do
                if button.text and button._doFeedbackHighlight and button._undoFeedbackHighlight then
                    button._doFeedbackHighlight = coverButtonRows(manager, button._doFeedbackHighlight)
                    button._undoFeedbackHighlight = coverButtonRows(manager, button._undoFeedbackHighlight)
                end
            end
        end
    end

    -- Selection panels own a no-merge [ui] request. Cover the button
    -- borders without moving the fractional hit boxes.
    function hooks.menu(dialog)
        function dialog:getRefreshRegion()
            local box = self:getContentSize()
            return fractionalRows(box) or box
        end
        hooks.buttons(dialog)
    end

    function hooks.shown(dialog)
        watchFrame(manager, dialog)
        hooks.buttons(dialog)
    end

    return hooks
end

function Refresh.backdrop(manager, dialog, color)
    -- A viewport with no clear placement can show the menu on its own surface.
    local paint, show, close = dialog.paintTo, dialog.onShow, dialog.onCloseWidget
    dialog.covers_fullscreen = true
    function dialog:paintTo(bb, x, y)
        bb:fill(color)
        paint(self, bb, x, y)
    end
    function dialog:onShow()
        if show then show(self) end
        manager:setDirty(self, "ui")
    end
    function dialog:onCloseWidget()
        if close then close(self) end
        manager:setDirty(nil, "ui")
    end
    if manager:isWidgetShown(dialog) then manager:setDirty(dialog, "ui") end
end

return Refresh
