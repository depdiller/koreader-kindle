local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local ConfirmBox = require("ui/widget/confirmbox")
local ButtonDialog = require("ui/widget/buttondialog")

local MenuOptions = {}

-- Hamburger menu options for Manage Actions
function MenuOptions:showMenuOptions()
    local self_ref = self
    local from = "prompts_menu"
    local buttons = {
        self:_makeNavButton(_("Highlight Menu"), from, function() self_ref:showHighlightMenuManager() end),
        self:_makeNavButton(_("Dictionary Popup"), from, function() self_ref:showDictionaryPopupManager() end),
        self:_makeNavButton(_("Quick Actions"), from, function() self_ref:showQuickActionsManager() end),
        self:_makeNavButton(_("File Browser Actions"), from, function() self_ref:showFileBrowserActionsManager() end),
        {{ text = _("Reset custom actions"), align = "left", callback = function()
            if self_ref._anchored_menu then UIManager:close(self_ref._anchored_menu) end
            UIManager:show(ConfirmBox:new{
                text = _("Delete all custom actions?\n\nThis removes actions you created.\n\nBuilt-in actions and their edits are preserved."),
                ok_callback = function()
                    self_ref.plugin:resetCustomActions()
                    self_ref.plugin.action_service:loadActions()
                    self_ref:refreshMenu()
                end,
            })
        end }},
        {{ text = _("Reset action edits"), align = "left", callback = function()
            if self_ref._anchored_menu then UIManager:close(self_ref._anchored_menu) end
            UIManager:show(ConfirmBox:new{
                text = _("Reset all action edits?\n\nThis reverts any changes you made to built-in actions and re-enables disabled actions.\n\nCustom actions are preserved."),
                ok_callback = function()
                    self_ref.plugin:resetActionEdits()
                    self_ref.plugin.action_service:loadActions()
                    self_ref:refreshMenu()
                end,
            })
        end }},
        {{ text = _("Reset action menus…"), align = "left", callback = function()
            if self_ref._anchored_menu then UIManager:close(self_ref._anchored_menu) end
            self_ref:showResetMenusDialog()
        end }},
    }
    self:_showAnchoredMenu(self.prompts_menu, buttons)
end

-- Sub-popup for resetting individual action menus
function MenuOptions:showResetMenusDialog()
    local self_ref = self
    local dialog
    dialog = ButtonDialog:new{
        title = _("Reset Action Menus"),
        buttons = {
            {{ text = _("Reset Highlight Menu"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset highlight menu actions to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetHighlightMenuActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset Dictionary Popup"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset dictionary popup actions to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetDictionaryPopupActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset Quick Actions"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset Quick Actions panel to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetQuickActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset File Browser Actions"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset file browser actions to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetFileBrowserActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset QA Utilities"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset QA panel utilities to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetQaUtilities()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset QS Panel Items"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset QS panel items to defaults?"),
                    ok_callback = function()
                        self_ref.plugin:resetQsItems()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset Input Dialog Actions"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset input dialog actions to defaults for all contexts (book, file browser, highlight, X-Ray chat)?"),
                    ok_callback = function()
                        self_ref.plugin:resetInputDialogActions()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Reset All Menus"), callback = function()
                UIManager:close(dialog)
                UIManager:show(ConfirmBox:new{
                    text = _("Reset ALL action menu configurations?\n\nThis resets ordering and selection in all menus back to defaults.\n\nYour actions (custom and built-in) are preserved."),
                    ok_callback = function()
                        self_ref.plugin:resetActionMenus()
                        self_ref.plugin:resetQaUtilities()
                        self_ref.plugin:resetQsItems()
                        self_ref:refreshMenu()
                    end,
                })
            end }},
        },
    }
    UIManager:show(dialog)
end

function MenuOptions:refreshMenu()
    -- Full reload: re-read prompts from action service and refresh in-place
    if self.prompts_menu then
        self:loadPrompts()
        local menu_items = self:_buildActionManagerItems()
        self.prompts_menu:switchItemTable(_("Manage Actions"), menu_items, -1)
    end
end

return MenuOptions
