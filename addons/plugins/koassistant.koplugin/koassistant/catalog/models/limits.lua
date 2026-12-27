return function()
    local ModelConstraints = {
        openai = {
            -- Models requiring temperature=1.0 (reject other values)
            -- Discovered via: lua tests/run_tests.lua --models openai
            ["gpt-5"] = { temperature = 1.0 },
            ["gpt-5-mini"] = { temperature = 1.0 },
            ["gpt-5-nano"] = { temperature = 1.0 },
            ["o3"] = { temperature = 1.0 },
            ["o3-mini"] = { temperature = 1.0 },
            ["o3-pro"] = { temperature = 1.0 },
            ["o4-mini"] = { temperature = 1.0 },
        },
        anthropic = {
            -- Max temperature is 1.0 for all Anthropic models (vs 2.0 for others)
            _provider_max_temperature = 1.0,
            -- Extended thinking also requires temp=1.0, handled separately in handler
        },
        -- Add more providers/models as discovered
    }

    -- Maximum output token limits per model
    -- Used by handlers to clamp max_tokens before sending requests
    -- Models with known output token ceilings (prevents API 400 errors)
    ModelConstraints._max_output_tokens = {
        anthropic = {
            ["claude-opus-4-6"] = 128000,    -- 128K max output
            ["claude-sonnet-4-6"] = 64000,
            ["claude-sonnet-4-5"] = 64000,
            ["claude-opus-4-5"] = 64000,
            ["claude-haiku-4-5"] = 64000,
        },
        deepseek = {
            ["deepseek-chat"] = 8192,
            -- deepseek-reasoner: no cap needed (64K limit)
        },
        groq = {
            ["groq/compound"] = 8192,
            ["groq/compound-mini"] = 8192,
            ["meta-llama/llama-4-maverick"] = 8192,
            ["meta-llama/llama-4-scout"] = 8192,
        },
        perplexity = {
            ["sonar-pro"] = 8192,
        },
    }

    return ModelConstraints
end
