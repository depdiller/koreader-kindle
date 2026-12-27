local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local InfoMessage = require("ui/widget/infomessage")
local ConfirmBox = require("ui/widget/confirmbox")
local Actions = require("prompts/actions")
local ActionService = require("action_service")

local ActionList = {}

function ActionList:_buildActionManagerItems()
    local menu_items = {}

    -- Add help text at the top
    table.insert(menu_items, {
        text = _("Tap to toggle • Hold for details • ★ = custom • ⚙ = modified • [gesture] = in gesture menu"),
        dim = true,
        enabled = false,
    })

    -- Add "Add New Prompt" item
    table.insert(menu_items, {
        text = _("+ Add Action"),
        callback = function()
            UIManager:close(self.prompts_menu)
            self:showPromptEditor(nil)  -- nil = new prompt
        end,
    })

    -- Group prompts by context
    local contexts = {
        { id = "highlight", text = _("Highlight Context") },
        { id = "book", text = _("Book Context") },
        { id = "multi_book", text = _("Multi-Book Context") },
        { id = "general", text = _("General Context") },
        { id = "both", text = _("Highlight & Book") },
        { id = "highlight+general", text = _("Highlight & General") },
        { id = "book+general", text = _("Book & General") },
        { id = "both+general", text = _("Highlight, Book & General") },
    }

    local features = self.plugin.settings:readSetting("features") or {}

    for _idx,context_info in ipairs(contexts) do
        local context_prompts = {}
        for _j,prompt in ipairs(self.prompts) do
            if prompt.context == context_info.id then
                table.insert(context_prompts, prompt)
            end
        end

        if #context_prompts > 0 then
            -- Add context header with spacing
            table.insert(menu_items, {
                text = "▶ " .. context_info.text:upper(),
                enabled = false,
                dim = false,
                bold = true,
            })

            -- Add prompts for this context
            for _k,prompt in ipairs(context_prompts) do
                local item_text = ActionService.getActionDisplayText(prompt, features)

                -- Add source indicator
                if prompt.source == "ui" then
                    item_text = "★ " .. item_text
                elseif prompt.source == "config" then
                    item_text = "★ " .. item_text .. " (file)"
                elseif prompt.source == "builtin" and prompt.has_override then
                    item_text = "⚙ " .. item_text
                end

                -- Add open book indicator
                if prompt.context ~= "highlight" and Actions.requiresOpenBook(prompt) then
                    item_text = item_text .. " [reading]"
                end

                -- Add gesture indicator
                if self:isGestureEnabled(prompt) then
                    item_text = item_text .. " [gesture]"
                end

                -- Add checkbox with better spacing
                local checkbox = prompt.enabled and "☑" or "☐"
                item_text = checkbox .. "  " .. item_text

                table.insert(menu_items, {
                    text = item_text,
                    prompt = prompt,  -- Store reference to prompt
                    callback = function()
                        -- Toggle enabled state and flip local copy for instant refresh
                        self:setPromptEnabled(prompt.id, prompt.context, not prompt.enabled)
                        prompt.enabled = not prompt.enabled
                        self:_refreshActionManagerMenu()
                    end,
                    hold_callback = function()
                        self:showPromptDetails(prompt)
                    end,
                })
            end
        end
    end

    return menu_items
end

function ActionList:_refreshActionManagerMenu()
    if not self.prompts_menu then return end
    local menu_items = self:_buildActionManagerItems()
    self.prompts_menu:switchItemTable(_("Manage Actions"), menu_items, -1)
end

function ActionList:showPromptsMenu()
    if not self.prompts then
        self:loadPrompts()
    end
    local menu_items = self:_buildActionManagerItems()

    -- Create footer buttons
    local buttons = {
        {
            {
                text = _("Import"),
                enabled = false,
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = _("Import feature coming soon..."),
                    })
                end,
            },
            {
                text = _("Export"),
                enabled = false,
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = _("Export feature coming soon..."),
                    })
                end,
            },
            {
                text = _("Restore Defaults"),
                callback = function()
                    UIManager:show(ConfirmBox:new{
                        text = _("This will remove all custom actions and reset all action settings. Continue?"),
                        ok_callback = function()
                            if self.plugin.restoreDefaultPrompts then
                                self.plugin:restoreDefaultPrompts()
                            end
                            self:refreshMenu()
                        end,
                    })
                end,
            },
        },
    }

    local self_ref = self
    self.prompts_menu = Menu:new{
        title = _("Manage Actions"),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            self_ref:showMenuOptions()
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
            UIManager:close(self.prompts_menu)
        end,
        buttons_table = buttons,
    }

    UIManager:show(self.prompts_menu)
end

return ActionList
