return function(_, T, getModelList)
    return {
        -- Always-on reasoning: effort level controls (not gated by master toggle)
        -- These models always reason — controls below adjust effort depth only
        {
            type = "info",
            text = _("Always-on reasoning (effort level):"),
        },
        -- OpenAI always-on effort (o3, gpt-5 family)
        {
            id = "openai_always_on_effort",
            type = "radio",
            text_func = function(plugin)
                local f = plugin.settings:readSetting("features") or {}
                local effort = f.openai_always_on_effort or "medium"
                local labels = { low = _("Low"), medium = _("Medium"), high = _("High") }
                return T(_("OpenAI (o3, GPT-5): %1"), labels[effort] or effort)
            end,
            help_text = _("Reasoning effort for always-on OpenAI models (o3, o3-mini, o4-mini, GPT-5, GPT-5-mini, GPT-5-nano).\n\nThese models always reason — this controls depth, not on/off.\nDefault matches factory setting (medium)."),
            path = "features.openai_always_on_effort",
            default = "medium",
            separator = true,
            options = {
                { value = "low", text = _("Low (faster)") },
                { value = "medium", text = _("Medium (default)") },
                { value = "high", text = _("High (thorough)") },
            },
        },
        -- xAI Reasoning Effort
        {
            id = "xai_effort",
            type = "radio",
            text_func = function(plugin)
                local f = plugin.settings:readSetting("features") or {}
                local effort = f.xai_effort or "high"
                local labels = { low = _("Low"), high = _("High") }
                return T(_("xAI (Grok-3-mini): %1"), labels[effort] or effort)
            end,
            help_text = _("Reasoning effort for Grok-3-mini.\n\nThis model always reasons — this controls depth, not on/off."),
            path = "features.xai_effort",
            default = "high",
            separator = true,
            options = {
                { value = "low", text = _("Low (faster)") },
                { value = "high", text = _("High (default)") },
            },
        },
        -- Perplexity Reasoning Effort
        {
            id = "perplexity_effort",
            type = "radio",
            text_func = function(plugin)
                local f = plugin.settings:readSetting("features") or {}
                local effort = f.perplexity_effort or "high"
                local labels = { low = _("Low"), medium = _("Medium"), high = _("High") }
                return T(_("Perplexity: %1"), labels[effort] or effort)
            end,
            help_text = _("Reasoning effort for Perplexity Sonar reasoning models.\n\nThese models always reason — this controls depth, not on/off."),
            path = "features.perplexity_effort",
            default = "high",
            separator = true,
            options = {
                { value = "low", text = _("Low (faster)") },
                { value = "medium", text = _("Medium") },
                { value = "high", text = _("High (default)") },
            },
        },
        -- Groq Reasoning Effort
        {
            id = "groq_effort",
            type = "radio",
            text_func = function(plugin)
                local f = plugin.settings:readSetting("features") or {}
                local effort = f.groq_effort or "high"
                local labels = { low = _("Low"), medium = _("Medium"), high = _("High") }
                return T(_("Groq: %1"), labels[effort] or effort)
            end,
            help_text = _("Supported models:\n") .. getModelList("groq", "reasoning") .. _("\n\nReasoning effort for Groq-hosted reasoning models.\nThese models always reason — this controls depth, not on/off."),
            path = "features.groq_effort",
            default = "high",
            separator = true,
            options = {
                { value = "low", text = _("Low (faster)") },
                { value = "medium", text = _("Medium") },
                { value = "high", text = _("High (default)") },
            },
        },
        -- Together Reasoning Effort
        {
            id = "together_effort",
            type = "radio",
            text_func = function(plugin)
                local f = plugin.settings:readSetting("features") or {}
                local effort = f.together_effort or "high"
                local labels = { low = _("Low"), medium = _("Medium"), high = _("High") }
                return T(_("Together: %1"), labels[effort] or effort)
            end,
            help_text = _("Supported models:\n") .. getModelList("together", "reasoning") .. _("\n\nReasoning effort for Together-hosted reasoning models.\nThese models always reason — this controls depth, not on/off."),
            path = "features.together_effort",
            default = "high",
            separator = true,
            options = {
                { value = "low", text = _("Low (faster)") },
                { value = "medium", text = _("Medium") },
                { value = "high", text = _("High (default)") },
            },
        },
        -- Fireworks Reasoning Effort
        {
            id = "fireworks_effort",
            type = "radio",
            text_func = function(plugin)
                local f = plugin.settings:readSetting("features") or {}
                local effort = f.fireworks_effort or "high"
                local labels = { low = _("Low"), medium = _("Medium"), high = _("High") }
                return T(_("Fireworks: %1"), labels[effort] or effort)
            end,
            help_text = _("Supported models:\n") .. getModelList("fireworks", "reasoning") .. _("\n\nReasoning effort for Fireworks-hosted reasoning models.\nThese models always reason — this controls depth, not on/off."),
            path = "features.fireworks_effort",
            default = "high",
            separator = true,
            options = {
                { value = "low", text = _("Low (faster)") },
                { value = "medium", text = _("Medium") },
                { value = "high", text = _("High (default)") },
            },
        },
    }
end
