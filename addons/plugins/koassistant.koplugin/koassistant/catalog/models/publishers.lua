-- Providers offering their own models.
-- The first model is the provider's default in the picker.
return function(lists)
    lists.anthropic = {
        -- Claude 4.6 (latest generation)
        "claude-sonnet-4-6",            -- flagship (default)
        "claude-opus-4-6",              -- reasoning
        "claude-haiku-4-5-20251001",    -- fast
        -- Claude 4.5 (still active through late 2026)
        "claude-sonnet-4-5-20250929",
        "claude-opus-4-5-20251101",
    }

    lists.openai = {
        -- GPT-5.4 (latest flagship, Mar 2026)
        "gpt-5.4",                      -- flagship (default)
        "gpt-5.4-pro",                  -- premium (Pro/Enterprise)
        -- GPT-5.2 (Dec 2025)
        "gpt-5.2",
        "gpt-5.1",
        -- GPT-5 family (Aug 2025)
        "gpt-5",
        "gpt-5-mini",                   -- standard
        "gpt-5-nano",                   -- fast
        -- GPT-4.1 family
        "gpt-4.1",
        "gpt-4.1-mini",
        "gpt-4.1-nano",                 -- ultrafast
        -- Reasoning models (o-series)
        "o3",                           -- reasoning
        "o3-pro",
        "o3-mini",
        "o4-mini",
        -- Legacy
        "gpt-4o",
        "gpt-4o-mini",
    }

    lists.deepseek = {
        -- These are the only two official API model IDs
        "deepseek-chat",                -- flagship (default) - non-thinking
        "deepseek-reasoner",            -- reasoning - always thinks
    }

    lists.gemini = {
        -- Gemini 2.5 (stable, recommended)
        "gemini-2.5-flash",             -- standard (default), free quota
        "gemini-2.5-pro",               -- flagship, reasoning
        "gemini-2.5-flash-lite",        -- ultrafast
        -- Gemini 3 (preview)
        "gemini-3-flash-preview",       -- FREE tier available
        "gemini-3.1-pro-preview",       -- replaces gemini-3-pro-preview (shutdown Mar 9, 2026)
        "gemini-3.1-flash-lite-preview", -- cost-efficient, fastest TTFT
    }

    lists.mistral = {
        -- Flagship
        "mistral-large-latest",         -- flagship (default)
        -- Medium
        "mistral-medium-latest",        -- standard
        -- Coding
        "codestral-latest",
        "devstral-latest",              -- code agents
        -- Vision
        "pixtral-large-latest",
        "pixtral-12b",
        -- Reasoning
        "magistral-medium-latest",
        "magistral-small-latest",       -- open-weight (Apache 2.0)
        -- Small/Fast
        "mistral-small-latest",         -- fast (open-weight)
        "ministral-8b-latest",
        "ministral-3b-latest",          -- ultrafast
        "open-mistral-nemo",            -- open-weight (Apache 2.0)
    }

    lists.xai = {
        -- Grok 4.1 (latest, 2M context)
        "grok-4-1-fast-non-reasoning",  -- flagship (default) - best quality, no forced reasoning
        "grok-4-1-fast-reasoning",      -- reasoning tier - explicit CoT + tool calling
        -- Grok 4.x
        "grok-4",
        "grok-4-fast",
        -- Grok 3 (stable)
        "grok-3",                       -- standard
        "grok-3-fast",                  -- fast
        "grok-3-mini",
        "grok-3-mini-fast",             -- ultrafast
        -- Specialized
        "grok-code-fast-1",             -- coding (256K context)
        "grok-2-vision-1212",           -- vision
    }

    lists.qwen = {
        -- Qwen3 (latest)
        "qwen3-max",                    -- flagship (default)
        "qwen3-max-2025-09-23",
        -- Qwen Max
        "qwen-max",
        "qwen-max-2025-01-25",
        -- Qwen Plus
        "qwen-plus",                    -- standard
        "qwen-plus-latest",
        -- Turbo (fast)
        "qwen-turbo",                   -- fast
        -- Coding
        "qwen3-coder-flash",
        -- Math
        "qwen-math-plus",
    }

    lists.kimi = {
        -- K2 (latest, 256K context)
        "kimi-k2-0905-preview",         -- flagship (default) - Sep 2025
        "kimi-k2-turbo-preview",        -- fast (100 tok/s)
        "kimi-k2-thinking",             -- reasoning
        "kimi-k2-thinking-turbo",       -- reasoning (faster)
        -- Legacy K2
        "kimi-k2-0711-preview",         -- July 2025
        -- Moonshot v1 (legacy)
        "moonshot-v1-8k",
        "moonshot-v1-32k",
        "moonshot-v1-128k",
    }

    lists.cohere = {
        -- Command A (latest, strongest)
        "command-a-03-2025",            -- flagship (default)
        -- Command R+
        "command-r-plus-08-2024",       -- standard
        -- Command R
        "command-r-08-2024",            -- fast
        -- Smaller
        "command-r7b-12-2024",          -- ultrafast
    }

    lists.doubao = {
        -- Doubao 1.8 (latest, Dec 2025)
        "doubao-1.8-pro-32k",           -- flagship (default)
        "doubao-1.8-pro-256k",
        -- Doubao 1.6 (tool-calling)
        "doubao-1.6-vision-pro-32k",    -- vision with tool-calling
        -- Doubao 1.5
        "doubao-1.5-pro-32k",           -- standard
        "doubao-1.5-pro-256k",
        -- Seed models
        "doubao-seed-1.6-flash",        -- fast
        "doubao-seed-code",             -- coding (SWE-Bench SOTA)
        -- Lite (fast/cheap)
        "doubao-lite-32k",              -- ultrafast
    }

    lists.perplexity = {
        -- All Sonar models include built-in web search with citations
        "sonar-pro",                    -- flagship (default, advanced search)
        "sonar-reasoning-pro",          -- reasoning + search
        "sonar-deep-research",          -- deep research
        "sonar",                        -- fast search (lightweight)
    }

    lists.zai = {
        -- GLM-5 (flagship, 200K context)
        "glm-5",                        -- flagship
        -- GLM-4.7 (128K context)
        "glm-4.7",                      -- reasoning
        "glm-4.7-flashx",              -- fast (paid)
        "glm-4.7-flash",              -- free tier (default)
        -- GLM-4.6 (128K context)
        "glm-4.6",                      -- standard
        -- GLM-4.5 (96K context)
        "glm-4.5",
        "glm-4.5-flash",              -- free tier
    }
end
