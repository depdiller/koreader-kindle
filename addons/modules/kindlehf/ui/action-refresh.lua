local UIManager = require("ui/uimanager")
local Refresh = {}

-- PDF transforms, text anchors and scrolled lists can land between pixel rows. Blitbuffer floors the
-- refresh origin but rounds a border up. Keep the fractional hit boxes intact.
local function fractionalRows(box)
    if not box or box.y == math.floor(box.y) then return end
    local region = box:copy()
    region.y = math.floor(box.y)
    region.h = math.ceil(box.y + box.h) - region.y
    return region
end

local function coverButtonRows(feedback)
    return function(button, ...)
        local result = feedback(button, ...)
        local region = fractionalRows(button[1].dimen)
        if region then UIManager:setDirty(nil, "fast", region) end
        return result
    end
end

function Refresh.buttons(dialog)
    -- Text button feedback paints a rounded frame and flushes before the action.
    for _, row in ipairs(dialog.buttontable.buttons_layout) do
        for _, button in ipairs(row) do
            if button.text and button._doFeedbackHighlight and button._undoFeedbackHighlight then
                button._doFeedbackHighlight = coverButtonRows(button._doFeedbackHighlight)
                button._undoFeedbackHighlight = coverButtonRows(button._undoFeedbackHighlight)
            end
        end
    end
end

-- A selection panel owns its [ui] request. Supply the covered region directly
-- so the panel can keep the no-merge mode and its original hit-test bounds.
function Refresh.menu(dialog)
    function dialog:getRefreshRegion()
        local box = self:getContentSize()
        return fractionalRows(box) or box
    end
    Refresh.buttons(dialog)
end

function Refresh.shown(dialog)
    local function refreshFrame()
        local region = fractionalRows(dialog:getContentSize())
        if region then return "ui", region end
    end
    -- The native dialog has already queued its own onShow callback. UIManager
    -- merges this rectangle with that request and retains its refresh mode.
    UIManager:setDirty(nil, refreshFrame)
    local close = dialog.onCloseWidget
    function dialog:onCloseWidget(...)
        local result = close(self, ...)
        UIManager:setDirty(nil, refreshFrame)
        return result
    end
    Refresh.buttons(dialog)
end

return Refresh
