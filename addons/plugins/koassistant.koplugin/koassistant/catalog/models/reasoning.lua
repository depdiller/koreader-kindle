return function(ModelConstraints)
    -- Model capabilities (reasoning/thinking support)
    -- Used to determine if a model supports specific features
    -- NOTE: Use base model names (without dates) to enable prefix matching
    -- e.g., "claude-sonnet-4-5" matches "claude-sonnet-4-5-20250929", "claude-sonnet-4-5-latest", etc.
    ModelConstraints.capabilities = {
        anthropic = {
            -- Models that support adaptive thinking (4.6+)
            -- New mode: thinking = {type = "adaptive"}, output_config = {effort = "..."}
            adaptive_thinking = {
                "claude-sonnet-4-6",      -- 4.6 Sonnet
                "claude-opus-4-6",        -- 4.6 Opus
            },
            -- Models that support extended thinking (manual budget mode)
            -- Still works on 4.6 but deprecated in favor of adaptive
            extended_thinking = {
                "claude-sonnet-4-6",      -- 4.6 Sonnet
                "claude-opus-4-6",        -- 4.6 Opus
                "claude-sonnet-4-5",      -- 4.5 Sonnet
                "claude-haiku-4-5",       -- 4.5 Haiku
                "claude-opus-4-5",        -- 4.5 Opus
                "claude-opus-4-1",        -- 4.1 Opus
                "claude-sonnet-4",        -- 4 Sonnet (not 4.5)
                "claude-opus-4",          -- 4 Opus (not 4.1 or 4.5)
                "claude-3-7-sonnet",      -- 3.7 Sonnet
            },
        },
        openai = {
            -- Models that support reasoning.effort parameter
            reasoning = {
                "o3", "o3-mini", "o3-pro", "o4-mini",
                "gpt-5", "gpt-5-mini", "gpt-5-nano", "gpt-5.1", "gpt-5.2",
            },
            -- Models where reasoning is opt-in (default=none from OpenAI)
            -- Gated by master reasoning toggle + openai_reasoning sub-toggle
            -- Other reasoning models (o3, gpt-5, etc.) always reason at factory defaults
            reasoning_gated = {
                "gpt-5.1", "gpt-5.2", "gpt-5.4",
            },
            -- Note: OpenAI Chat Completions API does NOT have native web search.
            -- Web search requires Responses API or function calling with external tools.
        },
        deepseek = {
            -- V3.2+: both models support thinking toggle (type: enabled/disabled)
            -- deepseek-reasoner defaults ON, deepseek-chat defaults OFF
            thinking = { "deepseek-chat", "deepseek-reasoner" },
            -- Keep reasoning list for tier system (which models are "reasoning-class")
            reasoning = { "deepseek-reasoner" },
        },
        gemini = {
            -- Gemini 3 preview models support thinkingLevel
            thinking = { "gemini-3.1-pro-preview", "gemini-3-flash-preview", "gemini-3.1-flash-lite-preview" },
            -- Gemini 2.5 models support thinkingBudget (0=off, -1=dynamic, 128-24576)
            -- Flash-Lite excluded (thinking disabled by default, no budget control)
            thinking_budget = { "gemini-2.5-pro", "gemini-2.5-flash" },
            -- Google Search grounding (most Gemini 2.x+ models)
            google_search = {
                "gemini-2.5-pro", "gemini-2.5-flash",
                "gemini-3.1-pro-preview", "gemini-3-flash-preview", "gemini-3.1-flash-lite-preview",
            },
        },
        -- Note: xAI web search requires Responses API (/v1/responses) which is
        -- not compatible with Chat Completions. Deprecated Feb 20, 2026 (410 Gone).
        -- Note: Z.AI web search only works via a separate endpoint (/api/paas/v4/tools),
        -- NOT via the chat completions tools parameter (silently ignored).
        zai = {
            -- GLM-4.5+ models support toggleable thinking (type: enabled/disabled)
            -- Returns reasoning_content field in responses (like DeepSeek)
            thinking = {
                "glm-5", "glm-4.7", "glm-4.7-flashx", "glm-4.7-flash",
                "glm-4.6", "glm-4.5", "glm-4.5-flash",
            },
        },
        openrouter = {
            -- Unified reasoning object works for all backend models
            -- OpenRouter auto-translates effort to each provider's native format
            -- No model list needed — controlled by whether reasoning param is sent
        },
        groq = {
            -- Models with reasoning_effort support
            reasoning = {
                "openai/gpt-oss-120b", "openai/gpt-oss-20b",
                "qwen/qwen3-32b",
            },
        },
        together = {
            -- Models with reasoning_effort support
            reasoning = {
                "deepseek-ai/DeepSeek-R1",
                "Qwen/Qwen3-235B-A22B", "Qwen/Qwen3-32B",
            },
        },
        fireworks = {
            -- Models with reasoning_effort support
            reasoning = {
                "accounts/fireworks/models/deepseek-r1",
                "accounts/fireworks/models/qwen3-235b-a22b",
            },
        },
        sambanova = {
            -- Models with thinking toggle (chat_template_kwargs.enable_thinking)
            thinking = { "DeepSeek-R1", "Qwen3-32B" },
        },
        xai = {
            -- Only grok-3-mini supports reasoning_effort (low/high)
            -- Other Grok models reason internally but don't expose content via Chat Completions
            reasoning = { "grok-3-mini" },
        },
        perplexity = {
            -- Reasoning models (always-on, but effort is controllable)
            -- sonar-reasoning-pro uses <think> tags, sonar-deep-research also supports effort
            reasoning = { "sonar-reasoning-pro", "sonar-reasoning", "sonar-deep-research" },
        },
        mistral = {
            -- Magistral models always think (no toggle, extraction only)
            -- Returns structured content blocks with type: "thinking"
            thinking = { "magistral-medium", "magistral-small" },
        },
    }

    -- Default values for reasoning/thinking settings
    -- Use these instead of hardcoding values throughout the codebase
    ModelConstraints.reasoning_defaults = {
        -- Anthropic adaptive thinking (4.6+)
        anthropic_adaptive = {
            effort = "high",     -- Default effort level
            effort_options = { "low", "medium", "high" },  -- Common options
            effort_options_opus = { "low", "medium", "high", "max" },  -- Opus 4.6 only
        },
        -- Anthropic extended thinking (manual budget mode)
        anthropic = {
            budget = 32000,      -- Default budget_tokens (max cap, model uses what it needs)
            budget_min = 1024,   -- Minimum allowed
            budget_max = 32000,  -- Maximum allowed
            budget_step = 1024,  -- SpinWidget step
        },
        -- OpenAI reasoning effort (for gated models: 5.1+)
        openai = {
            effort = "medium",   -- Default effort level
            effort_options = { "low", "medium", "high", "xhigh" },
        },
        -- Gemini thinking level (Gemini 3)
        gemini = {
            level = "high",      -- Default thinking level
            level_options = { "low", "medium", "high" },  -- Common options
            level_options_flash = { "minimal", "low", "medium", "high" },  -- Flash-specific
            -- Gemini 2.5 thinking budget (named levels -> numeric values)
            budget = "dynamic",  -- Default budget setting
            budget_map = {
                dynamic = -1,    -- Model decides how much to think
                low = 1024,
                medium = 8192,
                high = 16384,
                max = 24576,
            },
        },
        -- Effort-based providers
        openrouter = {
            effort = "high",
            effort_options = { "low", "medium", "high" },
        },
        groq = {
            effort = "high",
            effort_options = { "low", "medium", "high" },
        },
        together = {
            effort = "high",
            effort_options = { "low", "medium", "high" },
        },
        fireworks = {
            effort = "high",
            effort_options = { "low", "medium", "high" },
        },
        xai = {
            effort = "high",
            effort_options = { "low", "high" },
        },
        perplexity = {
            effort = "high",
            effort_options = { "low", "medium", "high" },
        },
    }
end
