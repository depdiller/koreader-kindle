local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local InfoMessage = require("ui/widget/infomessage")
local ActionRows = require("koassistant.editors.sorting.action_rows")
local Sorting = require("koassistant.editors.sorting.navigation")

local QuickActions = {}

function QuickActions:_buildQuickActionsItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local all_actions = self.plugin.action_service:getAllBookActionsWithQuickActionsState()
    return ActionRows.build(all_actions, features, bold_id, {
        flag = "in_quick_actions",
        position = "quick_actions_position",
        hint = _("✓ = in panel | Tap = toggle | Hold = move | ☰ = navigate"),
    }, function(id)
        self.plugin.action_service:toggleQuickAction(id)
        UIManager:nextTick(function() self:_refreshQuickActionsMenu() end)
    end)
end

function QuickActions:_refreshQuickActionsMenu(bold_id)
    if not self.quick_actions_menu then return end
    local menu_items, quick_count = self:_buildQuickActionsItems(bold_id)
    self.quick_actions_menu:switchItemTable(
        T(_("Quick Actions (%1 enabled)"), quick_count), menu_items, -1)
end

function QuickActions:showQuickActionsManager(on_close_callback)
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local all_actions = self.plugin.action_service:getAllBookActionsWithQuickActionsState()
    if #all_actions == 0 then
        UIManager:show(InfoMessage:new{ text = _("No book actions available.") })
        return
    end

    local menu_items, quick_count = self:_buildQuickActionsItems()
    local self_ref = self
    self.quick_actions_menu = Menu:new{
        title = T(_("Quick Actions (%1 enabled)"), quick_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "quick_actions_menu"
            local buttons = {
                self_ref:_makeNavButton(_("Manage Actions"), from, function() self_ref:showPromptsMenu() end),
                self_ref:_makeNavButton(_("Highlight Menu"), from, function() self_ref:showHighlightMenuManager() end),
                self_ref:_makeNavButton(_("Dictionary Popup"), from, function() self_ref:showDictionaryPopupManager() end),
                self_ref:_makeNavButton(_("File Browser Actions"), from, function() self_ref:showFileBrowserActionsManager() end),
                self_ref:_makeNavButton(_("QA Panel Utilities"), from, function() self_ref:showQaUtilitiesManager() end),
                self_ref:_makeNavButton(_("QS Panel Items"), from, function() self_ref:showQsItemsManager() end),
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset Quick Actions panel?\n\nThis restores the default actions shown in the Quick Actions menu.\n\nYour actions (custom and built-in) are preserved."),
                        function() self_ref.plugin:resetQuickActions() end,
                        from, function() self_ref:showQuickActionsManager(on_close_callback) end)
                end }},
            }
            self_ref:_showAnchoredMenu(self_ref.quick_actions_menu, buttons)
        end,
        item_table = menu_items,
        width = self.width,
        height = self.height,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            ActionRows.hold(self_ref, menu_item, {
                flag = "in_quick_actions",
                position = "quick_actions_position",
                description = "%s\n\nSource: %s\n\nTap to add to Quick Actions panel.",
                list = function()
                    return self.plugin.action_service:getAllBookActionsWithQuickActionsState()
                end,
                move = function(id, dir) self_ref.plugin.action_service:moveQuickAction(id, dir) end,
                refresh = function(id)
                    self_ref:_refreshQuickActionsMenu(id)
                end,
            })
        end,
        close_callback = on_close_callback,
    }
    self.quick_actions_menu.onMenuSelect = Sorting.select
    UIManager:show(self.quick_actions_menu)
end

return QuickActions
