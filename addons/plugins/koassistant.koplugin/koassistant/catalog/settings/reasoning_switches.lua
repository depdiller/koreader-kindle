return function(_, T, getModelList)
    return {
        -- OpenAI Reasoning (5.1+)
        {
            id = "openai_reasoning",
            type = "toggle",
            text = _("OpenAI Reasoning (5.1+)"),
            help_text = _("Supported models:\n") .. getModelList("openai", "reasoning_gated") .. _("\n\nEnables reasoning for models where it is off by default.\n\nOther OpenAI reasoning models (o3, GPT-5) always reason at their factory defaults and are not affected by this toggle."),
            path = "features.openai_reasoning",
            default = true,
            depends_on = { id = "enable_reasoning", value = true },
        },
        {
            id = "reasoning_effort",
            type = "radio",
            text_func = function(plugin)
                local f = plugin.settings:readSetting("features") or {}
                local effort = f.reasoning_effort or "medium"
                local labels = { low = _("Low"), medium = _("Medium"), high = _("High"), xhigh = _("Extra High") }
                return T(_("Effort: %1"), labels[effort] or effort)
            end,
            help_text = _("Low = faster, less reasoning\nMedium = balanced (recommended)\nHigh = thorough reasoning\nExtra High = maximum reasoning (GPT-5.2+ only)"),
            path = "features.reasoning_effort",
            default = "medium",
            depends_on = {
                { id = "enable_reasoning", value = true },
                { id = "openai_reasoning", value = true },
            },
            separator = true,
            options = {
                { value = "low", text = _("Low (faster)") },
                { value = "medium", text = _("Medium (default)") },
                { value = "high", text = _("High (thorough)") },
                { value = "xhigh", text = _("Extra High (5.2+ only)") },
            },
        },
        -- Z.AI Thinking
        {
            id = "zai_reasoning",
            type = "toggle",
            text = _("Z.AI Thinking"),
            help_text = _("Supported models:\n") .. getModelList("zai", "thinking") .. _("\n\nToggle thinking for GLM models. Returns reasoning traces viewable via 'Show Reasoning' button.\n\nGLM-4.5+ models think by default — when the master toggle is off, their natural behavior is preserved."),
            path = "features.zai_reasoning",
            default = true,
            depends_on = { id = "enable_reasoning", value = true },
            separator = true,
        },
        -- DeepSeek Thinking
        {
            id = "deepseek_reasoning",
            type = "toggle",
            text = _("DeepSeek Thinking"),
            help_text = _("Supported models:\n") .. getModelList("deepseek", "thinking") .. _("\n\nToggle thinking for DeepSeek V3.2+ models.\n\nWhen the master toggle is off, models keep their natural behavior (deepseek-reasoner thinks by default, deepseek-chat does not)."),
            path = "features.deepseek_reasoning",
            default = true,
            depends_on = { id = "enable_reasoning", value = true },
            separator = true,
        },
        -- OpenRouter Reasoning
        {
            id = "openrouter_reasoning",
            type = "toggle",
            text = _("OpenRouter Reasoning"),
            help_text = _("Enable reasoning for models accessed via OpenRouter.\n\nOpenRouter translates the effort level to each backend provider's native format automatically."),
            path = "features.openrouter_reasoning",
            default = true,
            depends_on = { id = "enable_reasoning", value = true },
        },
        {
            id = "openrouter_effort",
            type = "radio",
            text_func = function(plugin)
                local f = plugin.settings:readSetting("features") or {}
                local effort = f.openrouter_effort or "high"
                local labels = { low = _("Low"), medium = _("Medium"), high = _("High") }
                return T(_("Effort: %1"), labels[effort] or effort)
            end,
            help_text = _("Reasoning effort level.\n\nLow = faster, less reasoning\nMedium = balanced\nHigh = thorough reasoning"),
            path = "features.openrouter_effort",
            default = "high",
            depends_on = {
                { id = "enable_reasoning", value = true },
                { id = "openrouter_reasoning", value = true },
            },
            separator = true,
            options = {
                { value = "low", text = _("Low (faster)") },
                { value = "medium", text = _("Medium") },
                { value = "high", text = _("High (default)") },
            },
        },
        -- SambaNova Thinking
        {
            id = "sambanova_reasoning",
            type = "toggle",
            text = _("SambaNova Thinking"),
            help_text = _("Supported models:\n") .. getModelList("sambanova", "thinking") .. _("\n\nToggle thinking for SambaNova-hosted reasoning models (DeepSeek-R1, Qwen3)."),
            path = "features.sambanova_reasoning",
            default = true,
            depends_on = { id = "enable_reasoning", value = true },
            separator = true,
        },
        -- Indicator in chat (separate from "Show Reasoning" button)
        {
            id = "show_reasoning_indicator",
            type = "toggle",
            text = _("Show Indicator in Chat"),
            help_text = _("Show '*[Reasoning was used]*' indicator in chat when reasoning is requested or used.\n\nFull reasoning content is always viewable via 'Show Reasoning' button."),
            path = "features.show_reasoning_indicator",
            default = true,
            separator = true,
        },
    }
end
