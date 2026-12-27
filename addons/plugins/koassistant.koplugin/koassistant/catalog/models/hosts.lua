-- Local runtimes, inference services and model routers.
-- The first model is the provider's default in the picker.
return function(lists)
    lists.ollama = {
        -- Llama 3.x (Meta) - most popular open models
        "llama3.3",                     -- latest Llama 3 (default)
        "llama3.3:70b",
        "llama3.2",
        "llama3.2:3b",
        "llama3.2:1b",                  -- ultrafast
        "llama3.1",
        "llama3.1:70b",
        -- Qwen (Alibaba) - excellent multilingual
        "qwen3",
        "qwen3:8b",
        "qwen3:32b",
        "qwen2.5",
        "qwen2.5:0.5b",                 -- tiny, good for testing
        "qwen2.5:7b",
        "qwen2.5:32b",
        "qwen2.5:72b",
        -- DeepSeek
        "deepseek-r1",                  -- reasoning
        "deepseek-r1:8b",
        "deepseek-r1:70b",
        "deepseek-v3",
        -- Gemma (Google)
        "gemma3",
        "gemma3:4b",
        "gemma3:27b",
        "gemma2",
        "gemma2:9b",
        "gemma2:27b",
        -- Mistral
        "mistral",
        "mistral-nemo",                 -- Apache 2.0, 12B
        -- Phi (Microsoft) - small but capable
        "phi4",
        "phi3",
        -- Tiny models
        "tinyllama",                    -- ~637MB, good for testing
    }

    lists.groq = {
        -- Production models (FREE tier with rate limits)
        "llama-3.3-70b-versatile",                      -- flagship (default)
        "llama-3.1-8b-instant",                         -- ultrafast
        "openai/gpt-oss-120b",                          -- OpenAI open-weight
        "openai/gpt-oss-20b",                           -- OpenAI open-weight (fast)
        -- Preview models
        "meta-llama/llama-4-maverick-17b-128e-instruct",
        "meta-llama/llama-4-scout-17b-16e-instruct",
        "qwen/qwen3-32b",
        "moonshotai/kimi-k2-instruct-0905",             -- 256K context
        -- Compound AI (agentic)
        "groq/compound",                                -- web search + code exec
        "groq/compound-mini",
    }

    lists.openrouter = {
        -- OpenRouter model naming differs from direct provider APIs
        -- Format: provider/model-name (no "-latest" suffixes, periods not dashes)

        -- Anthropic
        "anthropic/claude-sonnet-4.6",  -- default (flagship)
        "anthropic/claude-opus-4.6",
        "anthropic/claude-haiku-4.5",
        "anthropic/claude-sonnet-4.5",
        "anthropic/claude-opus-4.5",

        -- OpenAI
        "openai/gpt-5.4",
        "openai/gpt-5.4-pro",
        "openai/gpt-5.2",
        "openai/gpt-5.1",
        "openai/gpt-5",
        "openai/gpt-5-mini",
        "openai/gpt-4o",
        "openai/gpt-4o-mini",
        "openai/o3",
        "openai/o3-mini",
        "openai/o4-mini",

        -- Google
        "google/gemini-2.5-pro",
        "google/gemini-2.5-flash",
        "google/gemini-3.1-pro-preview",
        "google/gemini-3-flash-preview",
        "google/gemini-3.1-flash-lite-preview",
        "google/gemma-3-27b-it",
        "google/gemma-3-27b-it:free",

        -- Meta Llama
        "meta-llama/llama-4-maverick",
        "meta-llama/llama-4-scout",
        "meta-llama/llama-3.3-70b-instruct",
        "meta-llama/llama-3.1-405b-instruct",
        "meta-llama/llama-3.1-405b-instruct:free",

        -- DeepSeek
        "deepseek/deepseek-r1",
        "deepseek/deepseek-r1-0528",
        "deepseek/deepseek-r1-0528:free",
        "deepseek/deepseek-v3.2",
        "deepseek/deepseek-chat",

        -- Mistral
        "mistralai/mistral-large",
        "mistralai/mistral-large-2512",
        "mistralai/mistral-medium-3.1",
        "mistralai/codestral-2508",
        "mistralai/pixtral-large-2411",

        -- xAI Grok
        "x-ai/grok-4",
        "x-ai/grok-4-fast",
        "x-ai/grok-4.1-fast",
        "x-ai/grok-3",
        "x-ai/grok-3-mini",

        -- Qwen
        "qwen/qwen3-max",
        "qwen/qwen3-235b-a22b",
        "qwen/qwen3-coder-plus",
        "qwen/qwen-max",
        "qwen/qwq-32b",

        -- Perplexity (has built-in web search)
        "perplexity/sonar-pro",
        "perplexity/sonar-pro-search",
        "perplexity/sonar-reasoning-pro",
        "perplexity/sonar-deep-research",
        "perplexity/sonar",

        -- Cohere
        "cohere/command-a",
        "cohere/command-r-plus-08-2024",

        -- Other notable models
        "nvidia/llama-3.1-nemotron-ultra-253b-v1",
        "moonshotai/kimi-k2-thinking",
        "nousresearch/hermes-4-405b",
        "minimax/minimax-m2.1",
    }

    lists.together = {
        -- Llama 4
        "meta-llama/Llama-4-Maverick-17B-128E-Instruct-FP8",  -- flagship
        "meta-llama/Llama-4-Scout-17B-16E-Instruct",
        -- Llama 3.3
        "meta-llama/Llama-3.3-70B-Instruct-Turbo",           -- standard
        -- Qwen 3
        "Qwen/Qwen3-235B-A22B-fp8",
        "Qwen/Qwen3-32B",
        -- DeepSeek
        "deepseek-ai/DeepSeek-R1",                           -- reasoning
        "deepseek-ai/DeepSeek-R1-Distill-Llama-70B",
        -- Mistral
        "mistralai/Mistral-Large-2411",
    }

    lists.fireworks = {
        -- Llama 4
        "accounts/fireworks/models/llama4-maverick-instruct-basic",  -- flagship
        "accounts/fireworks/models/llama4-scout-instruct-basic",
        -- Llama 3.3
        "accounts/fireworks/models/llama-v3p3-70b-instruct",         -- standard
        -- Qwen 3
        "accounts/fireworks/models/qwen3-235b-a22b",
        -- DeepSeek
        "accounts/fireworks/models/deepseek-r1",                     -- reasoning
        -- Mixtral
        "accounts/fireworks/models/mixtral-8x22b-instruct",
    }

    lists.sambanova = {
        -- Llama 4
        "Meta-Llama-4-Maverick-17B-128E-Instruct",           -- flagship
        "Meta-Llama-4-Scout-17B-16E-Instruct",
        -- Llama 3.x
        "Meta-Llama-3.3-70B-Instruct",                       -- standard
        "Meta-Llama-3.1-405B-Instruct",
        "Meta-Llama-3.1-70B-Instruct",
        "Meta-Llama-3.1-8B-Instruct",                        -- ultrafast
        -- DeepSeek
        "DeepSeek-R1",                                       -- reasoning
        "DeepSeek-R1-Distill-Llama-70B",
        -- Qwen
        "Qwen3-32B",
    }
end
