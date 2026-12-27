local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InputDialog = require("ui/widget/inputdialog")
local ButtonDialog = require("ui/widget/buttondialog")
local Behaviors = require("koassistant.editors.prompts.behaviors")

local CustomBehavior = {}

-- Name editor for custom quick settings
function CustomBehavior:showCustomNameEditor(state)
    local dialog
    dialog = InputDialog:new{
        title = _("Action Name"),
        input = state.name,
        input_hint = _("Enter action name"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                        self:showCustomQuickSettingsDialog(state)
                    end,
                },
                {
                    text = _("OK"),
                    callback = function()
                        local name = dialog:getInputText()
                        if name and name ~= "" then
                            state.name = name
                        end
                        UIManager:close(dialog)
                        self:showCustomQuickSettingsDialog(state)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Behavior selector for custom quick settings (reuses builtin behavior logic)
function CustomBehavior:showCustomBehaviorQuickSelector(state)
    -- Reuse the builtin behavior selector, just change the return path
    local current_selection = "global"
    if state.behavior_override and state.behavior_override ~= "" then
        current_selection = "custom"
    elseif state.behavior_variant == "none" then
        current_selection = "none"
    elseif Behaviors.isBuiltin(state.behavior_variant) then
        current_selection = state.behavior_variant
    end

    local buttons = {}

    -- Global option
    table.insert(buttons, {
        {
            text = (current_selection == "global" and "● " or "○ ") .. _("Global (use setting)"),
            callback = function()
                state.behavior_variant = nil
                state.behavior_override = ""
                UIManager:close(self.custom_behavior_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        },
    })

    -- None option
    table.insert(buttons, {
        {
            text = (current_selection == "none" and "● " or "○ ") .. _("None (no behavior)"),
            callback = function()
                state.behavior_variant = "none"
                state.behavior_override = ""
                UIManager:close(self.custom_behavior_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        },
    })

    -- Built-in behaviors
    local builtin_options = Behaviors.options()
    for _idx, opt in ipairs(builtin_options) do
        local is_selected = current_selection == opt.id
        table.insert(buttons, {
            {
                text = (is_selected and "● " or "○ ") .. opt.text .. " (" .. opt.desc .. ")",
                callback = function()
                    state.behavior_variant = opt.id
                    state.behavior_override = ""
                    UIManager:close(self.custom_behavior_dialog)
                    self:showCustomQuickSettingsDialog(state)
                end,
            },
        })
    end

    -- Custom option
    table.insert(buttons, {
        {
            text = (current_selection == "custom" and "● " or "○ ") .. _("Custom behavior..."),
            callback = function()
                UIManager:close(self.custom_behavior_dialog)
                self:showCustomBehaviorQuickInput(state)
            end,
        },
    })

    -- Cancel
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.custom_behavior_dialog)
                self:showCustomQuickSettingsDialog(state)
            end,
        },
    })

    self.custom_behavior_dialog = ButtonDialog:new{
        title = _("Select AI Behavior"),
        buttons = buttons,
    }
    UIManager:show(self.custom_behavior_dialog)
end

-- Custom behavior input for custom quick settings
function CustomBehavior:showCustomBehaviorQuickInput(state)
    local dialog
    dialog = InputDialog:new{
        title = _("Custom AI Behavior"),
        input = state.behavior_override or "",
        input_hint = _("Enter custom behavior instructions..."),
        input_type = "text",
        allow_newline = true,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(dialog)
                        self:showCustomBehaviorQuickSelector(state)
                    end,
                },
                {
                    text = _("OK"),
                    callback = function()
                        local text = dialog:getInputText()
                        if text and text ~= "" then
                            state.behavior_override = text
                            state.behavior_variant = nil
                        end
                        UIManager:close(dialog)
                        self:showCustomQuickSettingsDialog(state)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

return CustomBehavior
