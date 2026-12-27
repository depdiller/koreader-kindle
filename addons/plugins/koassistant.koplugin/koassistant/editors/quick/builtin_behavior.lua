local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InputDialog = require("ui/widget/inputdialog")
local ButtonDialog = require("ui/widget/buttondialog")
local Behaviors = require("koassistant.editors.prompts.behaviors")

local BuiltinBehavior = {}

-- Behavior selector for builtin actions
function BuiltinBehavior:showBuiltinBehaviorSelector(state)
    -- Determine current selection
    local current_selection = "global"
    if state.behavior_override and state.behavior_override ~= "" then
        current_selection = "custom"
    elseif state.behavior_variant == "none" then
        current_selection = "none"
    elseif Behaviors.isBuiltin(state.behavior_variant) then
        current_selection = state.behavior_variant
    end

    -- Build behavior options dynamically from built-in behaviors
    local behavior_options = {
        { id = "global", text = _("Use global setting") },
    }

    -- Add all built-in behaviors
    local builtin_options = Behaviors.options()
    for _idx,opt in ipairs(builtin_options) do
        table.insert(behavior_options, { id = opt.id, text = opt.text .. " (" .. opt.desc .. ")" })
    end

    -- Add none and custom options
    table.insert(behavior_options, { id = "none", text = _("None (no behavior)") })
    table.insert(behavior_options, { id = "custom", text = _("Custom...") })

    local buttons = {}
    for _idx,option in ipairs(behavior_options) do
        local prefix = (current_selection == option.id) and "● " or "○ "
        table.insert(buttons, {
            {
                text = prefix .. option.text,
                callback = function()
                    UIManager:close(self.builtin_behavior_dialog)
                    if option.id == "custom" then
                        self:showBuiltinCustomBehaviorInput(state)
                    else
                        if option.id == "global" then
                            state.behavior_variant = nil
                            state.behavior_override = ""
                        elseif option.id == "none" then
                            state.behavior_variant = "none"
                            state.behavior_override = ""
                        else
                            state.behavior_variant = option.id
                            state.behavior_override = ""
                        end
                        self:showBuiltinSettingsDialog(state)
                    end
                end,
            },
        })
    end

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.builtin_behavior_dialog)
                self:showBuiltinSettingsDialog(state)
            end,
        },
    })

    self.builtin_behavior_dialog = ButtonDialog:new{
        title = _("AI Behavior"),
        buttons = buttons,
    }

    UIManager:show(self.builtin_behavior_dialog)
end

-- Custom behavior input for builtin actions
function BuiltinBehavior:showBuiltinCustomBehaviorInput(state)
    local dialog
    dialog = InputDialog:new{
        title = _("Custom Behavior"),
        input = state.behavior_override or "",
        input_hint = _("Describe how the AI should behave"),
        fullscreen = true,
        allow_newline = true,
        buttons = {
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                        self:showBuiltinBehaviorSelector(state)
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
                        self:showBuiltinSettingsDialog(state)
                    end,
                },
            },
        },
    }

    UIManager:show(dialog)
    dialog:onShowKeyboard()
end

-- Temperature selector for builtin actions
function BuiltinBehavior:showBuiltinTemperatureSelector(state)
    local SpinWidget = require("ui/widget/spinwidget")

    local current_temp = state.temperature or 0.7

    local value_table = {}
    for i = 0, 20 do
        table.insert(value_table, i / 10)
    end

    local value_index = math.floor(current_temp * 10) + 1
    if value_index < 1 then value_index = 1 end
    if value_index > 21 then value_index = 21 end

    local spin_widget = SpinWidget:new{
        title_text = _("Temperature"),
        info_text = _("Range: 0.0-2.0 (Anthropic max 1.0)\nLower = focused\nHigher = creative"),
        value_table = value_table,
        value_index = value_index,
        default_value = 8,
        extra_text = _("Use global"),
        extra_callback = function()
            state.temperature = nil
            UIManager:close(self.builtin_settings_dialog)
            self:showBuiltinSettingsDialog(state)
        end,
        callback = function(spin)
            state.temperature = spin.value
            UIManager:close(self.builtin_settings_dialog)
            self:showBuiltinSettingsDialog(state)
        end,
    }

    UIManager:show(spin_widget)
end

return BuiltinBehavior
