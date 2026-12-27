-- Recommended model and description for each level of service.
return function(lists)
    lists._tiers = {
        -- Models with explicit thinking/reasoning traces
        reasoning = {
            anthropic = "claude-opus-4-6",
            openai = "o3",
            deepseek = "deepseek-reasoner",
            gemini = "gemini-2.5-pro",
            groq = "openai/gpt-oss-120b",            -- OpenAI open-weight
            mistral = "magistral-medium-latest",
            xai = "grok-4-1-fast-reasoning",
            cohere = nil,  -- No reasoning model
            ollama = "deepseek-r1",
            openrouter = "deepseek/deepseek-r1",
            together = "deepseek-ai/DeepSeek-R1",
            fireworks = "accounts/fireworks/models/deepseek-r1",
            sambanova = "DeepSeek-R1",
            qwen = "qwen3-max",
            kimi = "kimi-k2-thinking",
            doubao = "doubao-1.8-pro-256k",
            zai = "glm-4.7",
            perplexity = "sonar-reasoning-pro",
        },

        -- Provider's most capable general-purpose model
        flagship = {
            anthropic = "claude-sonnet-4-6",
            openai = "gpt-5.4",
            deepseek = "deepseek-chat",
            gemini = "gemini-2.5-pro",
            groq = "llama-3.3-70b-versatile",
            mistral = "mistral-large-latest",
            xai = "grok-4-1-fast-non-reasoning",
            cohere = "command-a-03-2025",
            ollama = "llama3.3",
            openrouter = "anthropic/claude-sonnet-4.6",
            together = "meta-llama/Llama-4-Maverick-17B-128E-Instruct-FP8",
            fireworks = "accounts/fireworks/models/llama4-maverick-instruct-basic",
            sambanova = "Meta-Llama-4-Maverick-17B-128E-Instruct",
            qwen = "qwen3-max",
            kimi = "kimi-k2-0905-preview",
            doubao = "doubao-1.8-pro-32k",
            zai = "glm-5",
            perplexity = "sonar-pro",
        },

        -- Balanced performance and cost
        standard = {
            anthropic = "claude-sonnet-4-5-20250929",  -- still excellent, lower cost alternative
            openai = "gpt-5-mini",
            deepseek = "deepseek-chat",
            gemini = "gemini-2.5-flash",
            groq = "llama-3.3-70b-versatile",
            mistral = "mistral-medium-latest",
            xai = "grok-3",
            cohere = "command-r-plus-08-2024",
            ollama = "llama3.3:70b",
            openrouter = "google/gemini-2.5-pro",
            together = "meta-llama/Llama-3.3-70B-Instruct-Turbo",
            fireworks = "accounts/fireworks/models/llama-v3p3-70b-instruct",
            sambanova = "Meta-Llama-3.3-70B-Instruct",
            qwen = "qwen-plus",
            kimi = "kimi-k2-0905-preview",
            doubao = "doubao-1.5-pro-32k",
            zai = "glm-4.6",
            perplexity = "sonar",
        },

        -- Optimized for speed and lower cost
        fast = {
            anthropic = "claude-haiku-4-5-20251001",
            openai = "gpt-5-nano",
            deepseek = "deepseek-chat",
            gemini = "gemini-2.5-flash",
            groq = "llama-3.1-8b-instant",
            mistral = "mistral-small-latest",
            xai = "grok-3-fast",
            cohere = "command-r-08-2024",
            ollama = "llama3.2:3b",
            openrouter = "google/gemini-2.5-flash",
            together = "Qwen/Qwen3-32B",
            fireworks = "accounts/fireworks/models/llama-v3p3-70b-instruct",
            sambanova = "Meta-Llama-3.1-8B-Instruct",
            qwen = "qwen-turbo",
            kimi = "kimi-k2-turbo-preview",
            doubao = "doubao-seed-1.6-flash",
            zai = "glm-4.7-flashx",
            perplexity = "sonar",
        },

        -- Smallest/cheapest models for basic tasks
        ultrafast = {
            anthropic = "claude-haiku-4-5-20251001",
            openai = "gpt-4.1-nano",
            deepseek = "deepseek-chat",
            gemini = "gemini-2.5-flash-lite",
            groq = "llama-3.1-8b-instant",
            mistral = "ministral-3b-latest",
            xai = "grok-3-mini-fast",
            cohere = "command-r7b-12-2024",
            ollama = "qwen2.5:0.5b",
            openrouter = "google/gemini-3-flash-preview",   -- FREE tier
            together = "Qwen/Qwen3-32B",
            fireworks = "accounts/fireworks/models/llama-v3p3-70b-instruct",
            sambanova = "Meta-Llama-3.1-8B-Instruct",
            qwen = "qwen-turbo",
            kimi = "kimi-k2-turbo-preview",
            doubao = "doubao-lite-32k",
            zai = "glm-4.7-flash",
            perplexity = "sonar",
        },
    }

    lists._tier_info = {
        reasoning = {
            description = "Models with explicit thinking/reasoning traces",
            typical_use = "Complex analysis, multi-step reasoning, scholarly work, math",
        },
        flagship = {
            description = "Provider's most capable general-purpose model",
            typical_use = "Quality-critical tasks, comprehensive assistance",
        },
        standard = {
            description = "Balanced performance and cost",
            typical_use = "Daily reading assistance, general queries",
        },
        fast = {
            description = "Optimized for speed and lower cost",
            typical_use = "Quick lookups, simple explanations, definitions",
        },
        ultrafast = {
            description = "Smallest/cheapest models for basic tasks",
            typical_use = "Vocabulary, definitions, very basic tasks",
        },
    }
end
