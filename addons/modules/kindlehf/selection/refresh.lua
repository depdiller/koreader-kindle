local UIManager = require("ui/uimanager")
local SelectionRefresh = {}

-- PDF page transforms can land between pixel rows. Blitbuffer floors the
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

local function coverButtons(dialog)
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
function SelectionRefresh.menu(dialog)
    function dialog:getRefreshRegion()
        local box = self:getContentSize()
        return fractionalRows(box) or box
    end
    coverButtons(dialog)
end

local function coverEditor(dialog)
    local function refreshFrame()
        local region = fractionalRows(dialog:getContentSize())
        if region then return "ui", region end
    end
    -- The native editor has already queued its own onShow callback. UIManager
    -- merges this rectangle with that request and retains its refresh mode.
    UIManager:setDirty(nil, refreshFrame)
    local close = dialog.onCloseWidget
    function dialog:onCloseWidget(...)
        local result = close(self, ...)
        UIManager:setDirty(nil, refreshFrame)
        return result
    end
    coverButtons(dialog)
end

-- Attach only to the dialog just created by this invocation. The native
-- chooser scrolls text rows to fractional offsets even in reflowable books.
function SelectionRefresh.install(ReaderHighlight)
    local showEditor = ReaderHighlight.showHighlightDialog
    function ReaderHighlight:showHighlightDialog(index)
        if not self.ui.paging or not self.document.is_pdf then return showEditor(self, index) end
        local previous = UIManager:getTopmostVisibleWidget()
        local result = showEditor(self, index)
        local editor = UIManager:getTopmostVisibleWidget()
        if editor and editor ~= previous and editor.name == "edit_highlight_dialog" then
            coverEditor(editor)
        end
        return result
    end

    local choose = ReaderHighlight.showChooseHighlightDialog
    function ReaderHighlight:showChooseHighlightDialog(indices)
        if #indices < 2 then return choose(self, indices) end
        local previous = UIManager:getTopmostVisibleWidget()
        local result = choose(self, indices)
        local dialog = UIManager:getTopmostVisibleWidget()
        if dialog and dialog ~= previous and dialog.cropping_widget and dialog.buttontable then
            coverButtons(dialog)
        end
        return result
    end
end

return SelectionRefresh
