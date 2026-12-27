local ActionGrid = require("koassistant_ui.action_grid")
local Button = require("ui/widget/button")
local ActionMenu = require("koassistant_ui.action_menu")
local ButtonDialog = require("ui/widget/buttondialog")
local Screen = require("device").screen
local Size = require("ui/size")
local UIManager = require("ui/uimanager")

return function(ArtifactBrowser)
    function ArtifactBrowser:newPicker(title, buttons, named_entries)
        local height = ActionGrid.buttonHeight()
        for _, row in ipairs(buttons) do
            row[1].height = height
        end

        local layout = named_entries and package.loaded.kindle_action_layout
        local width
        local dialog
        if layout then
            width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
            local content_width = width - 2 * (Size.border.window + Size.padding.button)
            for _, row in ipairs(buttons) do
                local button = row[1]
                button.align = "left"
                button.font_size = Button.text_font_size
                button.font_bold = false
                if layout.measure(button, layout.target()) > content_width then
                    button.width = content_width
                    if layout.wrapLabel(button, 3) then
                        button.hold_callback = function()
                            local TextViewer = require("ui/widget/textviewer")
                            local full_title = TextViewer:new{ title = title, text = button.text }
                            local ownership = package.loaded.kindle_dialog_ownership
                            if ownership then
                                ownership.show(dialog, full_title, "_artifact_title")
                            else
                                UIManager:show(full_title)
                            end
                        end
                    end
                    height = math.max(height, button.height)
                end
            end
            -- ButtonDialog scrolls by full rows of equal height.
            for _, row in ipairs(buttons) do row[1].height = height end
        end

        local options = { title = title, buttons = buttons, width = width }
        if layout then
            options.use_info_style = false
            dialog = ButtonDialog:new(options)
            layout.installWrappedLabels(dialog)
            layout.dismissOnViewportChange(dialog)
        else
            dialog = ActionMenu.titledDialog(options)
        end
        return dialog
    end

    function ArtifactBrowser:_showPicker(slot, title, buttons, named_entries)
        if self[slot] then UIManager:close(self[slot]) end
        local dialog = self:newPicker(title, buttons, named_entries)
        local on_close = dialog.onCloseWidget
        dialog.onCloseWidget = function(closing)
            if self[slot] == closing then self[slot] = nil end
            return on_close(closing)
        end
        self[slot] = dialog
        UIManager:show(dialog)
    end
end
