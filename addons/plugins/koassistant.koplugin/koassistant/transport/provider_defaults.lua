--[[
Provider API Defaults

These are the base defaults for each provider. They define:
- Base API URLs
- Default models (via getDefaultModel from koassistant_model_lists.lua)
- Default temperature (0.7 for most providers)
- Default max_tokens (16384 for all providers)

IMPORTANT: Per-action temperature/token tuning is in prompts/actions.lua
Don't consolidate those here - they're intentional action-specific overrides.

Examples of per-action tuning:
- Dictionary: temperature = 0.3, max_tokens = 1024 (short responses)
- X-Ray Analysis: max_tokens = 16384 (long-form response)

Each action can override these defaults based on its specific needs.
]]
return function(getDefaultModel)
    return {
        anthropic = {
            provider = "anthropic",
            model = getDefaultModel("anthropic"),
            base_url = "https://api.anthropic.com/v1/messages",
            additional_parameters = {
                anthropic_version = "2023-06-01",
                max_tokens = 16384,
                temperature = 0.7,  -- Added: Anthropic defaults to 1.0 without this
            }
        },
        openai = {
            provider = "openai",
            model = getDefaultModel("openai"),
            base_url = "https://api.openai.com/v1/chat/completions",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        },
        deepseek = {
            provider = "deepseek",
            model = getDefaultModel("deepseek"),
            base_url = "https://api.deepseek.com/v1/chat/completions",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        },
        ollama = {
            provider = "ollama",
            model = getDefaultModel("ollama"),
            base_url = "http://localhost:11434/api/chat",
            additional_parameters = {
                temperature = 0.7
            }
        },
        gemini = {
            provider = "gemini",
            model = getDefaultModel("gemini"),
            -- Base URL without model - model is inserted dynamically by the handler
            base_url = "https://generativelanguage.googleapis.com/v1beta/models",
            additional_parameters = {
                temperature = 0.7
            }
        },
        -- New providers (OpenAI-compatible)
        groq = {
            provider = "groq",
            model = getDefaultModel("groq"),
            base_url = "https://api.groq.com/openai/v1/chat/completions",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        },
        mistral = {
            provider = "mistral",
            model = getDefaultModel("mistral"),
            base_url = "https://api.mistral.ai/v1/chat/completions",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        },
        xai = {
            provider = "xai",
            model = getDefaultModel("xai"),
            base_url = "https://api.x.ai/v1/chat/completions",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        },
        openrouter = {
            provider = "openrouter",
            model = getDefaultModel("openrouter"),
            base_url = "https://openrouter.ai/api/v1/chat/completions",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        },
        qwen = {
            provider = "qwen",
            model = getDefaultModel("qwen"),
            base_url = "https://dashscope-intl.aliyuncs.com/compatible-mode/v1/chat/completions",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        },
        kimi = {
            provider = "kimi",
            model = getDefaultModel("kimi"),
            base_url = "https://api.moonshot.cn/v1/chat/completions",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        },
        together = {
            provider = "together",
            model = getDefaultModel("together"),
            base_url = "https://api.together.xyz/v1/chat/completions",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        },
        fireworks = {
            provider = "fireworks",
            model = getDefaultModel("fireworks"),
            base_url = "https://api.fireworks.ai/inference/v1/chat/completions",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        },
        sambanova = {
            provider = "sambanova",
            model = getDefaultModel("sambanova"),
            base_url = "https://api.sambanova.ai/v1/chat/completions",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        },
        cohere = {
            provider = "cohere",
            model = getDefaultModel("cohere"),
            base_url = "https://api.cohere.com/v2/chat",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        },
        doubao = {
            provider = "doubao",
            model = getDefaultModel("doubao"),
            base_url = "https://ark.cn-beijing.volces.com/api/v3/chat/completions",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        },
        zai = {
            provider = "zai",
            model = getDefaultModel("zai"),
            base_url = "https://api.z.ai/api/paas/v4/chat/completions",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        },
        perplexity = {
            provider = "perplexity",
            model = getDefaultModel("perplexity"),
            base_url = "https://api.perplexity.ai/chat/completions",
            additional_parameters = {
                temperature = 0.7,
                max_tokens = 16384
            }
        }
    }
end
