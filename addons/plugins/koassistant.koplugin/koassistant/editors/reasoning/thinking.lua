local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local ModelConstraints = require("model_constraints")

local Thinking = {}

-- Extended thinking selector dialog
-- @param state: Action state being edited
-- @param refresh_callback: Optional callback to refresh the parent dialog (for builtin actions)
function Thinking:showThinkingSelector(state, refresh_callback)
    -- Determine refresh behavior
    local function refreshParent()
        if refresh_callback then
            refresh_callback()
        elseif state.prompt and state.prompt.source then
            -- Builtin action: has prompt reference with source field
            UIManager:close(self.builtin_settings_dialog)
            self:showBuiltinSettingsDialog(state)
        else
            -- Custom action wizard: refresh step 4
            UIManager:close(self.advanced_dialog)
            self:showStep4_Advanced(state)
        end
    end

    local buttons = {
        {
            {
                text = _("Use global setting"),
                callback = function()
                    state.reasoning_config = nil  -- Use per-provider global settings
                    UIManager:close(self.thinking_dialog)
                    refreshParent()
                end,
            },
        },
        {
            {
                text = _("Force OFF for all providers"),
                callback = function()
                    state.reasoning_config = "off"  -- Disable for all
                    UIManager:close(self.thinking_dialog)
                    refreshParent()
                end,
            },
        },
        {
            {
                text = _("Configure per-provider..."),
                callback = function()
                    UIManager:close(self.thinking_dialog)
                    self:showPerProviderReasoningMenu(state, refresh_callback)
                end,
            },
        },
        {
            {
                text = _("Cancel"),
                callback = function()
                    UIManager:close(self.thinking_dialog)
                end,
            },
        },
    }

    self.thinking_dialog = ButtonDialog:new{
        title = _("Reasoning/Thinking"),
        info_text = _([[Reasoning enables complex thinking for supported models.

• Global: Follow per-provider settings in Settings menu
• Force OFF: Never use thinking for this action
• Configure: Set per-provider reasoning (Anthropic budget, OpenAI effort, Gemini level)

May force temperature to 1.0 for some models.]]),
        buttons = buttons,
    }

    UIManager:show(self.thinking_dialog)
end

-- Legacy: Thinking budget selector (for backward compatibility)
function Thinking:showThinkingBudgetSelector(state)
    local SpinWidget = require("ui/widget/spinwidget")
    local defaults = ModelConstraints.reasoning_defaults.anthropic

    local current_budget = state.thinking_budget or defaults.budget

    local spin_widget = SpinWidget:new{
        title_text = _("Thinking Budget"),
        info_text = T(_("Token budget for reasoning (Anthropic).\nHigher = more complex reasoning.\nRange: %1 - %2"),
            defaults.budget_min, defaults.budget_max),
        value = current_budget,
        value_min = defaults.budget_min,
        value_max = defaults.budget_max,
        value_step = defaults.budget_step,
        default_value = defaults.budget,
        ok_always_enabled = true,
        callback = function(spin)
            -- Convert to new format
            state.reasoning_config = {
                anthropic = { budget = spin.value },
            }
            UIManager:close(self.advanced_dialog)
            self:showStep4_Advanced(state)
        end,
    }

    UIManager:show(spin_widget)
end

return Thinking
