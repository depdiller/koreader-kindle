local UIManager = require("ui/uimanager")
local ConfirmBox = require("ui/widget/confirmbox")
local ActionMenu = require("koassistant_ui.action_menu")
local ButtonDialog = require("ui/widget/buttondialog")
local ActionGrid = require("koassistant_ui.action_grid")
local Size = require("ui/size")

local Navigation = {}

-- Sorting menus should NOT auto-close on item tap.
-- KOReader's Menu:onMenuSelect() calls close_callback after each tap,
-- which is wrong for multi-toggle sorting managers. Override to skip that.
function Navigation.select(this, item)
    if item.sub_item_table == nil then
        if item.select_enabled == false then return true end
        if item.select_enabled_func and not item.select_enabled_func() then return true end
        this:onMenuChoice(item)
    else
        item.table.title = this.title
        table.insert(this.item_table_stack, this.item_table)
        this:switchItemTable(item.text, item.sub_item_table)
    end
    return true
end

-- Show an anchored dropdown menu at the hamburger button of the given menu widget
function Navigation:_showAnchoredMenu(menu_widget, buttons)
    if self._anchored_menu then UIManager:close(self._anchored_menu) end
    self._anchored_menu = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
    }
    ActionMenu.showTitleMenu(menu_widget, self._anchored_menu, self, "_anchored_menu")
end

-- Smooth cross-navigation: close anchored menu + current window, open target in nextTick
function Navigation:_navigateToManager(from_field, show_fn)
    if self._anchored_menu then UIManager:close(self._anchored_menu) end
    local menu_to_close = self[from_field]
    self[from_field] = nil
    UIManager:nextTick(function()
        if menu_to_close then UIManager:close(menu_to_close) end
        show_fn()
    end)
end

-- Build a single navigation button row for an anchored menu
function Navigation:_makeNavButton(text, from_field, show_fn)
    return {
        { text = text, align = "left", callback = function()
            self:_navigateToManager(from_field, show_fn)
        end },
    }
end

-- Confirm and execute a reset action, then reopen the manager via nextTick
function Navigation:_confirmAndReset(confirm_text, reset_fn, menu_field, reshow_fn)
    if self._anchored_menu then UIManager:close(self._anchored_menu) end
    UIManager:show(ConfirmBox:new{
        text = confirm_text,
        ok_callback = function()
            reset_fn()
            local menu_to_close = self[menu_field]
            self[menu_field] = nil
            UIManager:nextTick(function()
                if menu_to_close then UIManager:close(menu_to_close) end
                reshow_fn()
            end)
        end,
    })
end

-- Shared hold options for ordered items — persistent ↑/↓ arrows.
-- A compact two-button panel. Tap outside to dismiss (calls dismiss_fn).
-- reshow_fn(item_id): refreshes parent menu in-place and re-shows this dialog.
-- dismiss_fn: called when user taps outside to close (e.g. unbold item).
function Navigation:showOrderItemOptions(item_id, index, total, move_fn, reshow_fn, dismiss_fn)
    if total <= 1 then return end

    local at_top = index <= 1
    local at_bottom = index >= total
    local height = ActionGrid.buttonHeight()
    local cell_width = ActionGrid.target()
    self.order_options_dialog = ButtonDialog:new{
        width = 2 * (cell_width + Size.border.window + Size.padding.button) + Size.line.medium,
        buttons = { {
            {
                text = "\u{2191}",
                enabled = not at_top,
                height = height,
                callback = function()
                    move_fn(item_id, "up")
                    UIManager:close(self.order_options_dialog)
                    reshow_fn(item_id)
                end,
            },
            {
                text = "\u{2193}",
                enabled = not at_bottom,
                height = height,
                callback = function()
                    move_fn(item_id, "down")
                    UIManager:close(self.order_options_dialog)
                    reshow_fn(item_id)
                end,
            },
        } },
        tap_close_callback = dismiss_fn,
    }
    UIManager:show(self.order_options_dialog)
end

return Navigation
