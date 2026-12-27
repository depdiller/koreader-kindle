local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local ModelConstraints = require("model_constraints")

local Anthropic = {}

-- Anthropic reasoning config
function Anthropic:showAnthropicReasoningConfig(state)
    local buttons = {
        {
            {
                text = _("Use global setting"),
                callback = function()
                    state.reasoning_config.anthropic = nil
                    UIManager:close(self.anthropic_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("OFF"),
                callback = function()
                    state.reasoning_config.anthropic = false
                    UIManager:close(self.anthropic_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
        {
            {
                text = _("Adaptive (set effort)..."),
                callback = function()
                    UIManager:close(self.anthropic_dialog)
                    self:showAnthropicEffortSelector(state)
                end,
            },
        },
        {
            {
                text = _("Extended (set budget)..."),
                callback = function()
                    UIManager:close(self.anthropic_dialog)
                    self:showAnthropicBudgetSelector(state)
                end,
            },
        },
        {
            {
                text = _("Cancel"),
                callback = function()
                    UIManager:close(self.anthropic_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
    }

    self.anthropic_dialog = ButtonDialog:new{
        title = _("Anthropic Reasoning"),
        info_text = _("Adaptive thinking (4.6): Claude decides when to think.\nExtended thinking (4.5): Manual budget mode.\n\nBoth can coexist: effort for 4.6, budget for 4.5 models."),
        buttons = buttons,
    }

    UIManager:show(self.anthropic_dialog)
end

-- Anthropic budget selector
function Anthropic:showAnthropicBudgetSelector(state)
    local SpinWidget = require("ui/widget/spinwidget")
    local defaults = ModelConstraints.reasoning_defaults.anthropic

    local current = state.reasoning_config.anthropic
    local current_budget = (type(current) == "table" and current.budget) or defaults.budget

    local spin_widget = SpinWidget:new{
        title_text = _("Thinking Budget"),
        info_text = T(_("Token budget for extended thinking.\nHigher = more complex reasoning.\nRange: %1 - %2"),
            defaults.budget_min, defaults.budget_max),
        value = current_budget,
        value_min = defaults.budget_min,
        value_max = defaults.budget_max,
        value_step = defaults.budget_step,
        default_value = defaults.budget,
        ok_always_enabled = true,
        callback = function(spin)
            -- Preserve existing effort if set
            local existing = state.reasoning_config.anthropic
            local new_config = { budget = spin.value }
            if type(existing) == "table" and existing.effort then
                new_config.effort = existing.effort
            end
            state.reasoning_config.anthropic = new_config
            self:showPerProviderReasoningMenu(state)
        end,
    }

    UIManager:show(spin_widget)
end

-- Anthropic effort selector (adaptive thinking 4.6)
function Anthropic:showAnthropicEffortSelector(state)
    local defaults = ModelConstraints.reasoning_defaults.anthropic_adaptive

    local current = state.reasoning_config.anthropic
    local current_effort = (type(current) == "table" and current.effort) or defaults.effort

    local buttons = {
        {
            {
                text = _("Use global setting"),
                callback = function()
                    -- Remove effort from config, preserve budget if set
                    local existing = state.reasoning_config.anthropic
                    if type(existing) == "table" and existing.budget then
                        existing.effort = nil
                        -- If only budget remains, keep it
                    else
                        state.reasoning_config.anthropic = nil
                    end
                    UIManager:close(self.anthropic_effort_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        },
    }

    -- Build effort option buttons
    -- Use opus options (includes "max") — the handler validates model support
    for _idx, effort in ipairs(defaults.effort_options_opus) do
        local label = effort:sub(1,1):upper() .. effort:sub(2)
        if effort == defaults.effort then
            label = label .. _(" (default)")
        elseif effort == "max" then
            label = label .. _(" (Opus 4.6 only)")
        end
        local is_current = (effort == current_effort)
        if is_current then
            label = label .. " *"
        end
        table.insert(buttons, {
            {
                text = label,
                callback = function()
                    -- Preserve existing budget if set
                    local existing = state.reasoning_config.anthropic
                    local new_config = { effort = effort }
                    if type(existing) == "table" and existing.budget then
                        new_config.budget = existing.budget
                    end
                    state.reasoning_config.anthropic = new_config
                    UIManager:close(self.anthropic_effort_dialog)
                    self:showPerProviderReasoningMenu(state)
                end,
            },
        })
    end

    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.anthropic_effort_dialog)
                self:showPerProviderReasoningMenu(state)
            end,
        },
    })

    self.anthropic_effort_dialog = ButtonDialog:new{
        title = _("Adaptive Thinking Effort"),
        info_text = _("For Claude 4.6 models. Claude decides when and how much to think.\n\nLow = may skip thinking\nMedium = balanced\nHigh = almost always thinks\nMax = deepest thinking (Opus 4.6 only)"),
        buttons = buttons,
    }

    UIManager:show(self.anthropic_effort_dialog)
end

return Anthropic
