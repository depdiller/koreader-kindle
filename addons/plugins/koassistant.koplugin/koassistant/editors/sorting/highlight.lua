local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local ButtonDialog = require("ui/widget/buttondialog")
local ActionRows = require("koassistant.editors.sorting.action_rows")

local Highlight = {}

function Highlight:_buildHighlightMenuItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local all_actions = self.plugin.action_service:getAllHighlightActionsWithMenuState()
    return ActionRows.build(all_actions, features, bold_id, {
        flag = "in_menu",
        position = "menu_position",
        hint = _("✓ = in menu | Tap = toggle | Hold = move | ☰ = navigate"),
    }, function(id)
        self.plugin.action_service:toggleHighlightMenuAction(id)
        UIManager:nextTick(function() self:_refreshHighlightMenu() end)
    end)
end

function Highlight:_refreshHighlightMenu(bold_id)
    if not self.highlight_menu_manager then return end
    local menu_items, menu_count = self:_buildHighlightMenuItems(bold_id)
    self.highlight_menu_manager:switchItemTable(
        T(_("Highlight Menu (%1 enabled)"), menu_count), menu_items, -1)
end

function Highlight:showHighlightMenuManager()
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local all_actions = self.plugin.action_service:getAllHighlightActionsWithMenuState()
    if #all_actions == 0 then
        UIManager:show(InfoMessage:new{ text = _("No highlight actions available.") })
        return
    end

    local menu_items, menu_count = self:_buildHighlightMenuItems()
    local self_ref = self
    self.highlight_menu_manager = Menu:new{
        title = T(_("Highlight Menu (%1 enabled)"), menu_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "highlight_menu_manager"
            local buttons = {
                self_ref:_makeNavButton(_("Manage Actions"), from, function() self_ref:showPromptsMenu() end),
                self_ref:_makeNavButton(_("Dictionary Popup"), from, function() self_ref:showDictionaryPopupManager() end),
                self_ref:_makeNavButton(_("Quick Actions"), from, function() self_ref:showQuickActionsManager() end),
                self_ref:_makeNavButton(_("File Browser Actions"), from, function() self_ref:showFileBrowserActionsManager() end),
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset highlight menu actions to defaults?\n\nThis restores the default ordering and selection.\n\nYour actions (custom and built-in) are preserved."),
                        function() self_ref.plugin:resetHighlightMenuActions() end,
                        from, function() self_ref:showHighlightMenuManager() end)
                end }},
            }
            self_ref:_showAnchoredMenu(self_ref.highlight_menu_manager, buttons)
        end,
        item_table = menu_items,
        width = self.width,
        height = self.height,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            ActionRows.hold(self_ref, menu_item, {
                flag = "in_menu",
                position = "menu_position",
                description = "%s\n\nSource: %s\n\nTap to add to highlight menu.",
                list = function()
                    return self.plugin.action_service:getAllHighlightActionsWithMenuState()
                end,
                move = function(id, dir) self_ref.plugin.action_service:moveHighlightMenuAction(id, dir) end,
                refresh = function(id)
                    self_ref:_refreshHighlightMenu(id)
                end,
            })
        end,
    }
    UIManager:show(self.highlight_menu_manager)
end

-- Show options for a highlight menu action (move up/down, remove)
function Highlight:showHighlightMenuActionOptions(action, index, total)
    local buttons = {}

    if index > 1 then
        table.insert(buttons, {
            {
                text = _("↑ Move Up"),
                callback = function()
                    self.plugin.action_service:moveHighlightMenuAction(action.id, "up")
                    UIManager:close(self.options_dialog)
                    UIManager:close(self.highlight_menu)
                    UIManager:show(Notification:new{
                        text = _("Changes require restart to take effect"),
                        timeout = 2,
                    })
                    self:showHighlightMenuManager()
                end,
            },
        })
    end

    if index < total then
        table.insert(buttons, {
            {
                text = _("↓ Move Down"),
                callback = function()
                    self.plugin.action_service:moveHighlightMenuAction(action.id, "down")
                    UIManager:close(self.options_dialog)
                    UIManager:close(self.highlight_menu)
                    UIManager:show(Notification:new{
                        text = _("Changes require restart to take effect"),
                        timeout = 2,
                    })
                    self:showHighlightMenuManager()
                end,
            },
        })
    end

    table.insert(buttons, {
        {
            text = _("Remove from Menu"),
            callback = function()
                self.plugin.action_service:removeFromHighlightMenu(action.id)
                UIManager:close(self.options_dialog)
                UIManager:close(self.highlight_menu)
                UIManager:show(Notification:new{
                    text = _("Changes require restart to take effect"),
                    timeout = 2,
                })
                self:showHighlightMenuManager()
            end,
        },
    })

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.options_dialog)
            end,
        },
    })

    self.options_dialog = ButtonDialog:new{
        title = action.text or action.id,
        info_text = _("Position: ") .. index .. "/" .. total,
        buttons = buttons,
    }
    UIManager:show(self.options_dialog)
end

return Highlight
