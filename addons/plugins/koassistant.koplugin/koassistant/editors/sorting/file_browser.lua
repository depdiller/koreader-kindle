local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local InfoMessage = require("ui/widget/infomessage")
local ActionRows = require("koassistant.editors.sorting.action_rows")

local FileBrowser = {}

function FileBrowser:_buildFileBrowserItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local all_actions = self.plugin.action_service:getAllBookActionsWithFileBrowserState()
    return ActionRows.build(all_actions, features, bold_id, {
        flag = "in_file_browser",
        position = "file_browser_position",
        hint = _("✓ = pinned | Tap = toggle | Hold = move | ☰ = navigate"),
    }, function(id)
        self.plugin.action_service:toggleFileBrowserAction(id)
        UIManager:nextTick(function() self:_refreshFileBrowserMenu() end)
    end)
end

function FileBrowser:_refreshFileBrowserMenu(bold_id)
    if not self.file_browser_menu then return end
    local menu_items, fb_count = self:_buildFileBrowserItems(bold_id)
    self.file_browser_menu:switchItemTable(
        T(_("File Browser Actions (%1 pinned)"), fb_count), menu_items, -1)
end

function FileBrowser:showFileBrowserActionsManager()
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local all_actions = self.plugin.action_service:getAllBookActionsWithFileBrowserState()
    if #all_actions == 0 then
        UIManager:show(InfoMessage:new{ text = _("No eligible book actions available.") })
        return
    end

    local menu_items, fb_count = self:_buildFileBrowserItems()
    local self_ref = self
    self.file_browser_menu = Menu:new{
        title = T(_("File Browser Actions (%1 pinned)"), fb_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "file_browser_menu"
            local buttons = {
                self_ref:_makeNavButton(_("Manage Actions"), from, function() self_ref:showPromptsMenu() end),
                self_ref:_makeNavButton(_("Highlight Menu"), from, function() self_ref:showHighlightMenuManager() end),
                self_ref:_makeNavButton(_("Dictionary Popup"), from, function() self_ref:showDictionaryPopupManager() end),
                self_ref:_makeNavButton(_("Quick Actions"), from, function() self_ref:showQuickActionsManager() end),
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset file browser actions to defaults?\n\nThis restores the default actions pinned to the file browser.\n\nYour actions (custom and built-in) are preserved."),
                        function() self_ref.plugin:resetFileBrowserActions() end,
                        from, function() self_ref:showFileBrowserActionsManager() end)
                end }},
            }
            self_ref:_showAnchoredMenu(self_ref.file_browser_menu, buttons)
        end,
        item_table = menu_items,
        width = self.width,
        height = self.height,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            ActionRows.hold(self_ref, menu_item, {
                flag = "in_file_browser",
                position = "file_browser_position",
                description = "%s\n\nSource: %s\n\nTap to pin to file browser.",
                list = function()
                    return self.plugin.action_service:getAllBookActionsWithFileBrowserState()
                end,
                move = function(id, dir) self_ref.plugin.action_service:moveFileBrowserAction(id, dir) end,
                refresh = function(id)
                    self_ref:_refreshFileBrowserMenu(id)
                end,
            })
        end,
    }
    UIManager:show(self.file_browser_menu)
end

return FileBrowser
