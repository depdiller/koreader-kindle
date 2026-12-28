-- A canceled drag must hand the very same selection object back to the
-- article. Vocabulary and Translation both check its identity.
local Mark = {}

function Mark.capture(highlight, session, state)
    local previous = highlight.selected_text
    if not previous or previous ~= session.selection or not highlight.hold_pos then return end
    return {
        selection = previous, word = highlight.is_word_selection,
        position = highlight.hold_pos, screen = highlight.hold_screen_pos,
        start = highlight.selected_text_start_xpointer, link = highlight.selected_link,
        movement = state.moved, view = session.view,
    }
end

function Mark.restore(highlight, state, mark)
    if not mark or highlight.selected_text or highlight.highlight_dialog or state.closing
            or state.moved ~= mark.movement then return end
    local reader = highlight.ui
    if reader._kindle_pin_reading ~= state then return end
    local _, session = state.current()
    if not session or session.view ~= mark.view or session.selection ~= mark.selection then return end
    Mark.apply(highlight, mark)
end

function Mark.apply(highlight, mark)
    local reader = highlight.ui
    local selection = mark.selection
    if reader.paging then
        highlight.view.highlight.temp[mark.position.page] = selection.sboxes
    else
        reader.document:getTextFromXPointers(selection.pos0, selection.pos1, true)
    end
    highlight.hold_pos = mark.position
    highlight.released_hold_pos = mark.position
    highlight.hold_screen_pos = mark.screen
    highlight.selected_link = mark.link
    highlight.is_word_selection = mark.word
    highlight.selected_text_start_xpointer = mark.start
    highlight.selected_text = selection
    local box = Mark.bounds(highlight)
    require("ui/uimanager"):setDirty(highlight.dialog, "ui", box)
end

function Mark.afterDismiss(highlight, state, mark)
    local menu = highlight.highlight_dialog
    if not menu or not mark then return end
    local close = menu.onCloseWidget
    function menu:onCloseWidget(...)
        -- selection/session.lua detaches the menu before handing a range
        -- to an action. A direct dismissal still owns the menu on entry.
        local dismissed = highlight.highlight_dialog == self
        self.onCloseWidget = close
        local handled = close(self, ...)
        if dismissed then Mark.restore(highlight, state, mark) end
        return handled
    end
end

function Mark.bounds(highlight)
    local selection = highlight.selected_text
    if not selection or not selection.sboxes or #selection.sboxes == 0 then return end
    local box = require("ui/geometry").boundingBox(selection.sboxes)
    if highlight.ui.paging and highlight.hold_pos then
        return highlight.view:pageToScreenTransform(highlight.hold_pos.page, box)
    end
    return box
end

-- Keep ReaderHighlight's native invalidation when no exact box is known.
function Mark.clear(refresh, native, highlight, ...)
    local box = highlight.is_word_selection and not highlight.restore_page_mode_func and Mark.bounds(highlight)
    if not box then return native(highlight, ...) end
    return refresh.word(native, highlight, box, ...)
end

return Mark
