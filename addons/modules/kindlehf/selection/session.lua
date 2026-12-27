-- A session hands the live selection to a command, or defers a replacement
-- until the previous window and all its children have actually closed.
local Session = {}
Session.__index = Session

function Session.new(lifecycle, windows, isShown)
    return setmetatable({ lifecycle = lifecycle, windows = windows, isShown = isShown }, Session)
end

-- Returns true if another transition owns the selection.
function Session:closeForAction(highlight)
    if highlight._closing_selection_menu then return true end
    local dialog = highlight.highlight_dialog
    if not dialog then return end
    -- Suppress onCloseWidget's clear while handing the selection to an action.
    highlight.highlight_dialog = nil
    local closing = {}
    highlight._closing_selection_menu = closing
    local ok, err = pcall(self.windows.close, dialog)
    highlight._closing_selection_menu = nil
    if not ok then
        -- A child may have failed before UIManager removed the parent from the stack.
        highlight.highlight_dialog = self.lifecycle.afterCloseFailure(
            highlight.highlight_dialog, dialog, self.isShown(dialog))
        error(err, 0)
    end
    -- Only install a successor after the old stack has closed successfully.
    if closing.reopen then
        highlight:onShowHighlightMenu(closing.index)
        return true
    end
end

function Session:show(highlight, index, present)
    if not highlight.selected_text then return end
    local closing = highlight._closing_selection_menu
    if closing then
        closing.reopen, closing.index = true, index
        return
    end
    if self:closeForAction(highlight) then return end
    if index then highlight.selected_link = nil end
    present(highlight, index)
end

function Session:runAI(highlight, callback)
    local panel = highlight.highlight_dialog
    self.windows.closeChildren(panel)
    if highlight.highlight_dialog ~= panel or not self.windows.isActive(panel) then return end
    local ok, err = pcall(callback)
    if highlight.highlight_dialog == panel then highlight:onClose() end
    if not ok then error(err, 0) end
end

return Session
