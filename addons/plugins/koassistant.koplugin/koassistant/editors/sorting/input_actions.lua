local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local InfoMessage = require("ui/widget/infomessage")
local ConfirmBox = require("ui/widget/confirmbox")
local ActionRows = require("koassistant.editors.sorting.action_rows")
local Sorting = require("koassistant.editors.sorting.navigation")

local InputActions = {}

local INPUT_CONTEXT_TITLES = {
    general = _("General Input Actions"),
    book = _("Book Input Actions"),
    book_filebrowser = _("File Browser Input Actions"),
    highlight = _("Highlight Input Actions"),
    xray_chat = _("X-Ray Chat Actions"),
}

function InputActions:_buildInputActionsItems(ctx_name, bold_id)
    local features = self.plugin.settings:readSetting("features") or {}
    local as = self.plugin.action_service
    local is_general = ctx_name == "general"
    local all_actions
    if is_general then
        -- General context uses dedicated general menu API
        local raw = as:getAllGeneralActionsWithMenuState()
        all_actions = {}
        for _idx, item in ipairs(raw) do
            table.insert(all_actions, {
                action = item.action,
                in_input = item.in_menu,
                input_position = item.menu_position,
            })
        end
    else
        all_actions = as:getAllActionsWithInputState(ctx_name)
    end
    return ActionRows.build(all_actions, features, bold_id, {
        flag = "in_input",
        position = "input_position",
        hint = _("✓ = shown | Tap = toggle | Hold = move | ☰ = menu"),
    }, function(id)
        if is_general then
            as:toggleGeneralMenuAction(id)
        else
            as:toggleInputAction(ctx_name, id)
        end
        UIManager:nextTick(function() self:_refreshInputActionsMenu(ctx_name) end)
    end)
end

function InputActions:_refreshInputActionsMenu(ctx_name, bold_id)
    if not self.input_actions_menu then return end
    local menu_items, input_count = self:_buildInputActionsItems(ctx_name, bold_id)
    local title = INPUT_CONTEXT_TITLES[ctx_name] or _("Input Actions")
    self.input_actions_menu:switchItemTable(
        T(_("%1 (%2 shown)"), title, input_count), menu_items, -1)
end

function InputActions:showInputActionsManager(ctx_name, on_close_callback)
    if not self.plugin or not self.plugin.action_service then
        UIManager:show(InfoMessage:new{
            text = _("Action service not available."),
            timeout = 2,
        })
        return
    end

    local is_general = ctx_name == "general"
    local menu_items, input_count = self:_buildInputActionsItems(ctx_name)
    local self_ref = self
    local title = INPUT_CONTEXT_TITLES[ctx_name] or _("Input Actions")
    local as = self.plugin.action_service

    -- Reset handler differs for general (clears dismissed list) vs other (resetInputActions)
    local reset_callback = function()
        if is_general then
            self_ref.plugin.settings:delSetting("general_menu_actions")
            self_ref.plugin.settings:delSetting("_dismissed_general_menu_actions")
            self_ref.plugin.settings:flush()
        else
            as:resetInputActions(ctx_name)
        end
        self_ref:_refreshInputActionsMenu(ctx_name)
    end

    self.input_actions_menu = Menu:new{
        title = T(_("%1 (%2 shown)"), title, input_count),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            local buttons = {
                {{ text = _("Reset to defaults"), align = "left", callback = function()
                    if self_ref._anchored_menu then UIManager:close(self_ref._anchored_menu) end
                    UIManager:show(ConfirmBox:new{
                        text = _("Reset input actions to defaults?\n\nThis restores the default ordering and selection."),
                        ok_callback = reset_callback,
                    })
                end }},
            }
            self_ref:_showAnchoredMenu(self_ref.input_actions_menu, buttons)
        end,
        item_table = menu_items,
        width = self.width,
        height = self.height,
        covers_fullscreen = true,
        is_borderless = true,
        is_popout = false,
        close_callback = on_close_callback,
        onMenuHold = function(_menu_widget, menu_item)
            ActionRows.hold(self_ref, menu_item, {
                flag = "in_input",
                position = "input_position",
                fixed = is_general,
                description = "%s\n\nSource: %s\n\nTap to toggle.",
                list = function()
                    return as:getAllActionsWithInputState(ctx_name)
                end,
                move = function(id, dir)
                    as:moveInputAction(ctx_name, id, dir)
                end,
                refresh = function(id)
                    self_ref:_refreshInputActionsMenu(ctx_name, id)
                end,
            })
        end,
    }
    self.input_actions_menu.onMenuSelect = Sorting.select
    UIManager:show(self.input_actions_menu)
end

return InputActions
