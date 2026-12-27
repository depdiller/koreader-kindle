local UIManager = require("ui/uimanager")

-- Attach only to the dialog just created by this invocation. The native
-- chooser scrolls text rows to fractional offsets even in reflowable books.
return function(ReaderHighlight, Refresh)
    local showEditor = ReaderHighlight.showHighlightDialog
    function ReaderHighlight:showHighlightDialog(index)
        if not self.ui.paging or not self.document.is_pdf then return showEditor(self, index) end
        local previous = UIManager:getTopmostVisibleWidget()
        local result = showEditor(self, index)
        local editor = UIManager:getTopmostVisibleWidget()
        if editor and editor ~= previous and editor.name == "edit_highlight_dialog" then
            Refresh.shown(editor)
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
            Refresh.buttons(dialog)
        end
        return result
    end
end
