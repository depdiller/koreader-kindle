local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local InfoMessage = require("ui/widget/infomessage")
local Constants = require("koassistant_constants")
local Sorting = require("koassistant.editors.sorting.navigation")

local QuickSettings = {}

-- Build the item table for QS Items Manager.
-- bold_id: optional item_id to render bold (currently being moved).
function QuickSettings:_buildQsMenuItems(bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local order = self.plugin.action_service:getQsItemsOrder()

    local enabled_count = 0
    local menu_items = {}

    -- Help text item
    table.insert(menu_items, {
        text = _("✓ = visible | Tap = toggle | Hold = move | ☰ = navigate"),
        dim = true,
        callback = function() end,
    })

    for pos, item_id in ipairs(order) do
        local enabled = features["qs_show_" .. item_id]
        if enabled == nil then enabled = true end
        if enabled then enabled_count = enabled_count + 1 end

        local prefix = enabled and "✓ " or "  "
        local position = string.format("[%d] ", pos)
        local display_text = Constants.getQsItemText(item_id, _)
        local dynamic = Constants.QS_DYNAMIC_ITEMS[item_id]
        if dynamic then
            display_text = display_text .. " " .. _("(dynamic)")
        end

        table.insert(menu_items, {
            text = prefix .. position .. display_text,
            item_id = item_id,
            position = pos,
            enabled = enabled,
            bold = (item_id == bold_id),
            callback = function()
                -- Toggle visibility
                local f = self.plugin.settings:readSetting("features") or {}
                f["qs_show_" .. item_id] = not enabled
                self.plugin.settings:saveSetting("features", f)
                self.plugin.settings:flush()
                -- Defer: switchItemTable from within a MenuItem tap handler
                -- destroys the MenuItem while it's still processing the event.
                UIManager:nextTick(function()
                    self:_refreshQsItemsMenu()
                end)
            end,
        })
    end

    return menu_items, enabled_count
end

-- Refresh the QS Items menu in-place (no close/reopen).
-- bold_id: optional item_id to render bold.
function QuickSettings:_refreshQsItemsMenu(bold_id)
    if not self.qs_items_menu then return end
    local menu_items, enabled_count = self:_buildQsMenuItems(bold_id)
    -- itemnumber=-1 preserves current page (bypasses page-setting logic)
    self.qs_items_menu:switchItemTable(
        T(_("QS Panel Items (%1 visible)"), enabled_count),
        menu_items, -1)
end

function QuickSettings:showQsItemsManager(restore_page, on_close_callback)
    if not self.plugin.action_service then
        UIManager:show(InfoMessage:new{
            text = _("Action service not available."),
        })
        return
    end

    local menu_items, enabled_count = self:_buildQsMenuItems()

    local self_ref = self
    self.qs_items_menu = Menu:new{
        title = T(_("QS Panel Items (%1 visible)"), enabled_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local from = "qs_items_menu"
            local buttons = {
                self_ref:_makeNavButton(_("QA Panel Actions"), from, function() self_ref:showQuickActionsManager() end),
                self_ref:_makeNavButton(_("QA Panel Utilities"), from, function() self_ref:showQaUtilitiesManager() end),
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    self_ref:_confirmAndReset(
                        _("Reset QS panel items to defaults?\n\nThis restores the default order and visibility of Quick Settings items."),
                        function() self_ref.plugin:resetQsItems() end,
                        from, function() self_ref:showQsItemsManager(nil, on_close_callback) end)
                end }},
            }
            self_ref:_showAnchoredMenu(self_ref.qs_items_menu, buttons)
        end,
        item_table = menu_items,
        width = self.width,
        height = self.height,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        onMenuHold = function(_menu_widget, menu_item)
            if menu_item and menu_item.item_id then
                -- Bold the held item immediately
                self_ref:_refreshQsItemsMenu(menu_item.item_id)
                local current_order = self_ref.plugin.action_service:getQsItemsOrder()
                local move_fn = function(id, direction) self_ref.plugin.action_service:moveQsItem(id, direction) end
                local function reshow(moved_id)
                    self_ref:_refreshQsItemsMenu(moved_id)
                    local new_order = self_ref.plugin.action_service:getQsItemsOrder()
                    for i, id in ipairs(new_order) do
                        if id == moved_id then
                            self_ref:showOrderItemOptions(moved_id, i, #new_order,
                                move_fn, reshow, function() self_ref:_refreshQsItemsMenu() end)
                            break
                        end
                    end
                end
                local dismiss_fn = function() self_ref:_refreshQsItemsMenu() end
                self_ref:showOrderItemOptions(
                    menu_item.item_id, menu_item.position, #current_order,
                    move_fn, reshow, dismiss_fn)
            end
        end,
        close_callback = on_close_callback,
    }
    self.qs_items_menu.onMenuSelect = Sorting.select
    UIManager:show(self.qs_items_menu)
    if restore_page and restore_page > 1 then
        self.qs_items_menu:onGotoPage(restore_page)
    end
end

return QuickSettings
