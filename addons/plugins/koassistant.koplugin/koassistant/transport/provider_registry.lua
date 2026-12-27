local function getApiKey(provider, settings)
    -- 1. Check GUI-entered keys first (highest priority)
    if settings then
        local features = settings:readSetting("features") or {}
        local gui_keys = features.api_keys or {}
        if gui_keys[provider] and gui_keys[provider] ~= "" then
            return gui_keys[provider]
        end
    end

    -- 2. Fall back to apikeys.lua file
    local success, apikeys = pcall(function() return require("apikeys") end)
    if success and apikeys and apikeys[provider] then
        return apikeys[provider]
    end
    return nil
end

-- A missing optional provider must not prevent use of any other provider.
local function loadHandlers()
    local handlers = {}
    local function loadHandler(name, module)
        local success, handler = pcall(require, module)
        if success then
            handlers[name] = handler
        else
            print("Failed to load " .. name .. " handler: " .. tostring(handler))
        end
    end

    loadHandler("anthropic", "koassistant_api.anthropic")
    loadHandler("openai", "koassistant_api.openai")
    loadHandler("deepseek", "koassistant_api.deepseek")
    loadHandler("ollama", "koassistant_api.ollama")
    loadHandler("gemini", "koassistant_api.gemini")
    -- New providers
    loadHandler("groq", "koassistant_api.groq")
    loadHandler("mistral", "koassistant_api.mistral")
    loadHandler("xai", "koassistant_api.xai")
    loadHandler("openrouter", "koassistant_api.openrouter")
    loadHandler("qwen", "koassistant_api.qwen")
    loadHandler("kimi", "koassistant_api.kimi")
    loadHandler("together", "koassistant_api.together")
    loadHandler("fireworks", "koassistant_api.fireworks")
    loadHandler("sambanova", "koassistant_api.sambanova")
    loadHandler("cohere", "koassistant_api.cohere")
    loadHandler("doubao", "koassistant_api.doubao")
    loadHandler("zai", "koassistant_api.zai")
    loadHandler("perplexity", "koassistant_api.perplexity")
    -- Generic handler for custom OpenAI-compatible providers
    loadHandler("custom_openai", "koassistant_api.custom_openai")
    return handlers
end

local function resolve(handlers, config, settings)
    local provider = config.provider
    local handler = handlers[provider]
    local key_required = provider ~= "ollama"
    if not handler and settings then
        local features = settings:readSetting("features") or {}
        for _, custom in ipairs(features.custom_providers or {}) do
            if custom.id == provider then
                handler = handlers.custom_openai
                config.base_url = custom.base_url
                key_required = key_required and custom.api_key_required ~= false
                break
            end
        end
    end
    if not handler then
        return nil, string.format("Provider '%s' not found", provider)
    end
    config.api_key = getApiKey(provider, settings)
    if not config.api_key and key_required then
        return nil, string.format("No API key found for provider %s. Set it in Settings → API Keys or apikeys.lua", provider)
    end
    return handler
end

return { load = loadHandlers, resolve = resolve }
