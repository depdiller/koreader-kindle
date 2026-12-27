local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local InfoMessage = require("ui/widget/infomessage")
local ConfirmBox = require("ui/widget/confirmbox")
local ActionMenu = require("koassistant_ui.action_menu")
local ButtonDialog = require("ui/widget/buttondialog")
local SystemPrompts = require("prompts/system_prompts")

local BehaviorMenu = {}

function BehaviorMenu:showBehaviorMenu()
    local menu_items = {}
    local selected_id = self:getSelectedBehavior()
    local custom_behaviors = self:getCustomBehaviors()

    -- Add help text at the top
    table.insert(menu_items, {
        text = _("Tap to select • Hold for details"),
        dim = true,
        enabled = false,
    })

    -- Add "Create New" button
    table.insert(menu_items, {
        text = _("+ Create New Behavior"),
        callback = function()
            self:showBehaviorEditor(nil)
        end,
    })

    -- Get all behaviors sorted
    local all_behaviors = SystemPrompts.getSortedBehaviors(custom_behaviors)

    -- Group: regular built-in → folder → UI → specialized (at end)
    local current_source = nil
    local in_specialized = false

    for _idx, behavior in ipairs(all_behaviors) do
        -- Check if entering specialized section (at the very end)
        if behavior.specialized and not in_specialized then
            in_specialized = true
            current_source = nil  -- Reset so we don't show source headers within specialized
            table.insert(menu_items, {
                text = "▶ " .. _("SPECIALIZED"),
                enabled = false,
                dim = false,
                bold = true,
            })
        -- Add section header when source changes (only for non-specialized)
        elseif not behavior.specialized and behavior.source ~= current_source then
            current_source = behavior.source
            local header_text
            if current_source == "builtin" then
                header_text = _("BUILT-IN")
            elseif current_source == "folder" then
                header_text = _("FROM BEHAVIORS/ FOLDER")
            elseif current_source == "ui" then
                header_text = _("CUSTOM (UI-CREATED)")
            end
            if header_text then
                table.insert(menu_items, {
                    text = "▶ " .. header_text,
                    enabled = false,
                    dim = false,
                    bold = true,
                })
            end
        end

        -- Build item text
        local is_selected = (behavior.id == selected_id)
        local radio = is_selected and "●" or "○"
        local item_text = radio .. "  " .. behavior.display_name

        table.insert(menu_items, {
            text = item_text,
            behavior = behavior,
            callback = function()
                self:setSelectedBehavior(behavior.id)
                self:refreshMenu()
                UIManager:show(InfoMessage:new{
                    text = T(_("Selected: %1"), behavior.display_name),
                    timeout = 1,
                })
            end,
            hold_callback = function()
                self:showBehaviorDetails(behavior)
            end,
        })
    end

    local self_ref = self
    self.behavior_menu = Menu:new{
        title = _("Manage Behaviors"),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            self_ref:_showMenuOptions()
        end,
        item_table = menu_items,
        width = self.width,
        height = self.height,
        is_borderless = true,
        is_popout = false,
        onMenuSelect = function(_, item)
            if item and item.callback then
                item.callback()
            end
        end,
        onMenuHold = function(_, item)
            if item and item.hold_callback then
                item.hold_callback()
            end
        end,
        close_callback = function()
            UIManager:close(self.behavior_menu)
        end,
    }

    UIManager:show(self.behavior_menu)
end

function BehaviorMenu:_showMenuOptions()
    local self_ref = self
    if self._anchored_menu then UIManager:close(self._anchored_menu) end
    self._anchored_menu = ButtonDialog:new{
        buttons = {
            {{ text = _("Manage Domains"), align = "left", callback = function()
                UIManager:close(self_ref._anchored_menu)
                local menu_to_close = self_ref.behavior_menu
                self_ref.behavior_menu = nil
                UIManager:nextTick(function()
                    if menu_to_close then UIManager:close(menu_to_close) end
                    local DomainManager = require("koassistant_ui.domain_manager")
                    local dm = DomainManager:new(self_ref.plugin)
                    dm:show()
                end)
            end }},
            {{ text = _("Restore defaults"), align = "left", callback = function()
                UIManager:close(self_ref._anchored_menu)
                UIManager:show(ConfirmBox:new{
                    text = _("This will delete all custom behaviors and reset selection to Standard. Continue?"),
                    ok_callback = function()
                        self_ref:saveCustomBehaviors({})
                        self_ref:setSelectedBehavior("standard")
                        self_ref:refreshMenu()
                    end,
                })
            end }},
        },
        shrink_unneeded_width = true,
    }
    ActionMenu.showTitleMenu(self.behavior_menu, self._anchored_menu, self, "_anchored_menu")
end

function BehaviorMenu:refreshMenu()
    if self.behavior_menu then
        local current_page = self.behavior_menu.page
        UIManager:close(self.behavior_menu)
        UIManager:nextTick(function()
            self:show()
            if self.behavior_menu and current_page and current_page > 1 then
                self.behavior_menu:onGotoPage(current_page)
            end
        end)
    end
end

return BehaviorMenu
