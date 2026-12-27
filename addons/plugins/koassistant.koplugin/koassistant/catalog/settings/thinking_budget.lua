return function(_, T, getModelList)
    return {
        -- Anthropic Adaptive Thinking (4.6+)
        {
            id = "anthropic_adaptive",
            type = "toggle",
            text = _("Anthropic Adaptive Thinking (4.6+)"),
            help_text = _("Supported models:\n") .. getModelList("anthropic", "adaptive_thinking") .. _("\n\nClaude decides when and how much to think based on the task.\nRecommended for 4.6 models. Takes priority over Extended Thinking when the model supports both."),
            path = "features.anthropic_adaptive",
            default = true,
            depends_on = { id = "enable_reasoning", value = true },
        },
        {
            id = "anthropic_effort",
            type = "radio",
            text_func = function(plugin)
                local f = plugin.settings:readSetting("features") or {}
                local effort = f.anthropic_effort or "high"
                local labels = { low = _("Low"), medium = _("Medium"), high = _("High"), max = _("Max") }
                return T(_("Effort: %1"), labels[effort] or effort)
            end,
            help_text = _("Low = may skip thinking for simple tasks\nMedium = balanced\nHigh = almost always thinks\nMax = deepest thinking (Opus 4.6 only)"),
            path = "features.anthropic_effort",
            default = "high",
            depends_on = {
                { id = "enable_reasoning", value = true },
                { id = "anthropic_adaptive", value = true },
            },
            separator = true,
            options = {
                { value = "low", text = _("Low (may skip thinking)") },
                { value = "medium", text = _("Medium") },
                { value = "high", text = _("High (default)") },
                { value = "max", text = _("Max (Opus 4.6 only)") },
            },
        },
        -- Anthropic Extended Thinking (4.5)
        {
            id = "anthropic_reasoning",
            type = "toggle",
            text = _("Anthropic Extended Thinking"),
            help_text = _("Supported models:\n") .. getModelList("anthropic", "extended_thinking") .. _("\n\nManual thinking budget mode. Works on all thinking-capable models.\nOn 4.6 models, Adaptive Thinking takes priority if both are enabled."),
            path = "features.anthropic_reasoning",
            default = true,
            depends_on = { id = "enable_reasoning", value = true },
        },
        {
            id = "reasoning_budget",
            type = "spinner",
            text = _("Thinking Budget (tokens)"),
            help_text = _("Maximum tokens for extended thinking (1024-32000).\nThis is a cap - Claude uses what it needs up to this limit."),
            path = "features.reasoning_budget",
            default = 32000,
            min = 1024,
            max = 32000,
            step = 1024,
            precision = "%d",
            depends_on = {
                { id = "enable_reasoning", value = true },
                { id = "anthropic_reasoning", value = true },
            },
            separator = true,
        },
        -- Gemini Thinking
        {
            id = "gemini_reasoning",
            type = "toggle",
            text = _("Gemini Thinking"),
            help_text = _("Supported models:\n") .. getModelList("gemini", "thinking") .. "\n" .. getModelList("gemini", "thinking_budget") .. _("\n\nControl thinking for Gemini models.\n\nGemini 3: Configurable thinking depth (level).\nGemini 2.5: Configurable thinking budget.\n\nGemini 2.5 models think by default — when the master toggle is off, their natural behavior is preserved."),
            path = "features.gemini_reasoning",
            default = true,
            depends_on = { id = "enable_reasoning", value = true },
        },
        {
            id = "reasoning_depth",
            type = "radio",
            text_func = function(plugin)
                local f = plugin.settings:readSetting("features") or {}
                local depth = f.reasoning_depth or "high"
                local labels = { minimal = _("Minimal"), low = _("Low"), medium = _("Medium"), high = _("High") }
                return T(_("Thinking Depth: %1"), labels[depth] or depth)
            end,
            help_text = _("Thinking depth for Gemini 3 models.\n\nMinimal = fastest\nLow/Medium = balanced\nHigh = deepest thinking"),
            path = "features.reasoning_depth",
            default = "high",
            depends_on = {
                { id = "enable_reasoning", value = true },
                { id = "gemini_reasoning", value = true },
            },
            options = {
                { value = "minimal", text = _("Minimal (fastest)") },
                { value = "low", text = _("Low") },
                { value = "medium", text = _("Medium") },
                { value = "high", text = _("High (default)") },
            },
        },
        {
            id = "gemini_thinking_budget",
            type = "radio",
            text_func = function(plugin)
                local f = plugin.settings:readSetting("features") or {}
                local budget = f.gemini_thinking_budget or "dynamic"
                local labels = {
                    dynamic = _("Dynamic"),
                    low = _("Low"),
                    medium = _("Medium"),
                    high = _("High"),
                    max = _("Max"),
                }
                return T(_("Thinking Budget: %1"), labels[budget] or budget)
            end,
            help_text = _("Token budget for Gemini 2.5 thinking.\n\nDynamic = model decides how much to think\nLow = minimal thinking (fastest)\nMedium = balanced\nHigh = deep thinking\nMax = maximum thinking budget"),
            path = "features.gemini_thinking_budget",
            default = "dynamic",
            depends_on = {
                { id = "enable_reasoning", value = true },
                { id = "gemini_reasoning", value = true },
            },
            separator = true,
            options = {
                { value = "dynamic", text = _("Dynamic (model decides)") },
                { value = "low", text = _("Low (1,024 tokens)") },
                { value = "medium", text = _("Medium (8,192 tokens)") },
                { value = "high", text = _("High (16,384 tokens)") },
                { value = "max", text = _("Max (24,576 tokens)") },
            },
        },
    }
end
