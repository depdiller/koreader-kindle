local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local InfoMessage = require("ui/widget/infomessage")
local ActionRows = require("koassistant.editors.sorting.action_rows")

local DictionaryPopup = {}

function DictionaryPopup:_buildDictionaryPopupItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local all_actions = self.plugin.action_service:getAllHighlightActionsWithPopupState()
    return ActionRows.build(all_actions, features, bold_id, {
        flag = "in_popup",
        position = "popup_position",
        hint = _("✓ = in popup | Tap = toggle | Hold = move | ☰ = navigate"),
    }, function(id)
        self.plugin.action_service:toggleDictionaryPopupAction(id)
        UIManager:nextTick(function() self:_refreshDictionaryPopupMenu() end)
    end)
end

function DictionaryPopup:_refreshDictionaryPopupMenu(bold_id)
    if not self.dictionary_popup_menu then return end
    local menu_items, popup_count = self:_buildDictionaryPopupItems(bold_id)
    self.dictionary_popup_menu:switchItemTable(
        T(_("Dictionary Popup (%1 enabled)"), popup_count), menu_items, -1)
end

function DictionaryPopup:showDictionaryPopupManager()
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local all_actions = self.plugin.action_service:getAllHighlightActionsWithPopupState()
    if #all_actions == 0 then
        UIManager:show(InfoMessage:new{ text = _("No highlight actions available.") })
        return
    end

    local menu_items, popup_count = self:_buildDictionaryPopupItems()
    local self_ref = self
    self.dictionary_popup_menu = Menu:new{
        title = T(_("Dictionary Popup (%1 enabled)"), popup_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "dictionary_popup_menu"
            local buttons = {
                self_ref:_makeNavButton(_("Manage Actions"), from, function() self_ref:showPromptsMenu() end),
                self_ref:_makeNavButton(_("Highlight Menu"), from, function() self_ref:showHighlightMenuManager() end),
                self_ref:_makeNavButton(_("Quick Actions"), from, function() self_ref:showQuickActionsManager() end),
                self_ref:_makeNavButton(_("File Browser Actions"), from, function() self_ref:showFileBrowserActionsManager() end),
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset dictionary popup actions to defaults?\n\nThis restores the default ordering and selection.\n\nYour actions (custom and built-in) are preserved."),
                        function() self_ref.plugin:resetDictionaryPopupActions() end,
                        from, function() self_ref:showDictionaryPopupManager() end)
                end }},
            }
            self_ref:_showAnchoredMenu(self_ref.dictionary_popup_menu, buttons)
        end,
        item_table = menu_items,
        width = self.width,
        height = self.height,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            ActionRows.hold(self_ref, menu_item, {
                flag = "in_popup",
                position = "popup_position",
                description = "%s\n\nSource: %s\n\nTap to add to dictionary popup.",
                list = function()
                    return self.plugin.action_service:getAllHighlightActionsWithPopupState()
                end,
                move = function(id, dir) self_ref.plugin.action_service:moveDictionaryPopupAction(id, dir) end,
                refresh = function(id)
                    self_ref:_refreshDictionaryPopupMenu(id)
                end,
            })
        end,
    }
    UIManager:show(self.dictionary_popup_menu)
end

return DictionaryPopup
