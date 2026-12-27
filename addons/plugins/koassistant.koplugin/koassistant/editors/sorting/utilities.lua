local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local InfoMessage = require("ui/widget/infomessage")
local Constants = require("koassistant_constants")
local Sorting = require("koassistant.editors.sorting.navigation")

local Utilities = {}

function Utilities:_buildQaUtilitiesItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local order = self.plugin.action_service:getQaUtilitiesOrder()
    local enabled_count = 0
    local menu_items = {}

    table.insert(menu_items, {
        text = _("✓ = visible | Tap = toggle | Hold = move | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })

    for pos, util_id in ipairs(order) do
        local enabled = features["qa_show_" .. util_id]
        if enabled == nil then
            for _i, u in ipairs(Constants.QUICK_ACTION_UTILITIES) do
                if u.id == util_id then enabled = u.default; break end
            end
        end
        if enabled then enabled_count = enabled_count + 1 end

        local prefix = enabled and "✓ " or "  "
        local position = string.format("[%d] ", pos)
        local display_text = Constants.getQuickActionUtilityText(util_id, _) or util_id

        table.insert(menu_items, {
            text = prefix .. position .. display_text,
            util_id = util_id,
            position = pos,
            enabled = enabled,
            bold = (util_id == bold_id),
            callback = function()
                local f = self.plugin.settings:readSetting("features") or {}
                f["qa_show_" .. util_id] = not enabled
                self.plugin.settings:saveSetting("features", f)
                self.plugin.settings:flush()
                UIManager:nextTick(function() self:_refreshQaUtilitiesMenu() end)
            end,
        })
    end
    return menu_items, enabled_count
end

function Utilities:_refreshQaUtilitiesMenu(bold_id)
    if not self.qa_utilities_menu then return end
    local menu_items, enabled_count = self:_buildQaUtilitiesItems(bold_id)
    self.qa_utilities_menu:switchItemTable(
        T(_("QA Panel Utilities (%1 visible)"), enabled_count), menu_items, -1)
end

function Utilities:showQaUtilitiesManager(restore_page, on_close_callback)
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{ text = _("Action service not available.") })
        return
    end

    local menu_items, enabled_count = self:_buildQaUtilitiesItems()
    local self_ref = self
    self.qa_utilities_menu = Menu:new{
        title = T(_("QA Panel Utilities (%1 visible)"), enabled_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "qa_utilities_menu"
            local buttons = {
                self_ref:_makeNavButton(_("QA Panel Actions"), from, function() self_ref:showQuickActionsManager() end),
                self_ref:_makeNavButton(_("QS Panel Items"), from, function() self_ref:showQsItemsManager() end),
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset QA panel utilities to defaults?\n\nThis restores the default order and visibility of utility buttons."),
                        function() self_ref.plugin:resetQaUtilities() end,
                        from, function() self_ref:showQaUtilitiesManager(nil, on_close_callback) end)
                end }},
            }
            self_ref:_showAnchoredMenu(self_ref.qa_utilities_menu, buttons)
        end,
        item_table = menu_items,
        width = self.width,
        height = self.height,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.util_id then
                self_ref:_refreshQaUtilitiesMenu(menu_item.util_id)
                local move_fn = function(id, dir) self_ref.plugin.action_service:moveQaUtility(id, dir) end
                local function reshow(moved_id)
                    self_ref:_refreshQaUtilitiesMenu(moved_id)
                    local new_order = self_ref.plugin.action_service:getQaUtilitiesOrder()
                    for i, id in ipairs(new_order) do
                        if id == moved_id then
                            self_ref:showOrderItemOptions(moved_id, i, #new_order,
                                move_fn, reshow, function() self_ref:_refreshQaUtilitiesMenu() end)
                            break
                        end
                    end
                end
                local cur_order = self_ref.plugin.action_service:getQaUtilitiesOrder()
                self_ref:showOrderItemOptions(
                    menu_item.util_id, menu_item.position, #cur_order,
                    move_fn, reshow, function() self_ref:_refreshQaUtilitiesMenu() end)
            end
        end,
        close_callback = on_close_callback,
    }
    self.qa_utilities_menu.onMenuSelect = Sorting.select
    UIManager:show(self.qa_utilities_menu)
    if restore_page and restore_page > 1 then
        self.qa_utilities_menu:onGotoPage(restore_page)
    end
end

return Utilities
