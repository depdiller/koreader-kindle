-- Keep optional reasoning separate from models which always reason.
return function(_, T, getModelList)
    -- Reasoning / Thinking submenu (per-provider toggles)
    local menu = {
        id = "reasoning_submenu",
        type = "submenu",
        text = _("Reasoning"),
        items = {
            -- Hint about long-press for model info
            {
                type = "info",
                text = _("Long-press provider for supported models"),
                separator = true,
            },
            -- Master reasoning toggle
            {
                id = "enable_reasoning",
                type = "toggle",
                text = _("Enable Reasoning"),
                help_text = _("Controls reasoning/thinking for providers that support configurable reasoning.\n\nWhen ON, all sub-toggles below are enabled by default. You can selectively disable individual providers.\n\n• Anthropic: Adaptive thinking (4.6+) / Extended thinking\n• Gemini: Thinking budget (2.5) / Thinking depth (3)\n• OpenAI: Reasoning for GPT-5.1+ models\n• DeepSeek: Thinking for V3.2+ models\n• Z.AI: Thinking for GLM-4.5+ models\n• OpenRouter: Reasoning effort (translates to backend)\n• SambaNova: Thinking toggle (R1, Qwen3)\n\nWhen OFF, models keep their natural behavior (e.g. Gemini 2.5 and DeepSeek Reasoner still think by default).\n\nAlways-on models (o3, GPT-5, Grok-3-mini, Magistral, etc.) are not affected by this toggle. Effort controls for always-on providers are in a separate section below."),
                path = "features.enable_reasoning",
                default = false,
                separator = true,
            },
        },
    }

    local function append(group)
        for _, item in ipairs(group) do table.insert(menu.items, item) end
    end
    append(require("koassistant.catalog.settings.thinking_budget")(_, T, getModelList))
    append(require("koassistant.catalog.settings.reasoning_switches")(_, T, getModelList))
    append(require("koassistant.catalog.settings.reasoning_effort")(_, T, getModelList))
    return menu
end
