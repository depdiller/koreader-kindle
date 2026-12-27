-- Load model lists to get default models dynamically
local ModelLists = require("koassistant_model_lists")

-- Helper function to get the default model for a provider (first in the list)
-- Uses ModelLists as the primary source of truth, with fallbacks as a safety net
local function getDefaultModel(provider)
    local models = ModelLists[provider]
    if models and #models > 0 then
        return models[1]  -- Primary source: koassistant_model_lists.lua
    end
    -- Fallback models - ONLY used if ModelLists module fails to load
    -- This is intentional duplication for reliability (don't remove!)
    -- Primary source of truth remains: koassistant_model_lists.lua
    local fallbacks = {
        anthropic = "claude-sonnet-4-5-20250929",
        openai = "gpt-4.1",
        deepseek = "deepseek-chat",
        gemini = "gemini-2.5-pro",
        ollama = "llama3",
        -- New providers
        groq = "llama-3.3-70b-versatile",
        mistral = "mistral-large-latest",
        xai = "grok-3",  -- Grok 4.x doesn't exist yet (Jan 2025)
        openrouter = "anthropic/claude-sonnet-4-5",
        qwen = "qwen-max",
        kimi = "moonshot-v1-auto",
        together = "meta-llama/Llama-3.3-70B-Instruct-Turbo",
        fireworks = "accounts/fireworks/models/llama-v3p3-70b-instruct",
        sambanova = "Meta-Llama-3.3-70B-Instruct",
        cohere = "command-r-plus-08-2024",
        doubao = "doubao-1.5-pro-32k",
        zai = "glm-4.7-flash",
        perplexity = "sonar-pro",
    }
    return fallbacks[provider] or "unknown"
end

local buildDefaults = require("koassistant.transport.provider_defaults")
local ProviderDefaults = buildDefaults(getDefaultModel)

--- Build defaults for a custom provider
--- @param custom_provider table: Custom provider config {id, name, base_url, default_model, api_key_required}
--- @return table: Provider defaults compatible with ProviderDefaults format
local function buildCustomProviderDefaults(custom_provider)
    return {
        provider = custom_provider.id,
        model = custom_provider.default_model or "default",
        base_url = custom_provider.base_url or "",
        is_custom = true,
        api_key_required = custom_provider.api_key_required ~= false,  -- default true
        additional_parameters = {
            temperature = 0.7,
            max_tokens = 16384
        }
    }
end

--- Get defaults for a provider (built-in or custom)
--- @param provider_id string: Provider ID
--- @param custom_providers table: Array of custom provider configs (optional)
--- @return table|nil: Provider defaults or nil if not found
local function getProviderDefaults(provider_id, custom_providers)
    -- Check built-in first
    if ProviderDefaults[provider_id] then
        return ProviderDefaults[provider_id]
    end

    -- Check custom providers
    if custom_providers then
        for _, cp in ipairs(custom_providers) do
            if cp.id == provider_id then
                return buildCustomProviderDefaults(cp)
            end
        end
    end

    return nil
end

return {
    ProviderDefaults = ProviderDefaults,
    getDefaultModel = getDefaultModel,
    getProviderDefaults = getProviderDefaults,
    buildCustomProviderDefaults = buildCustomProviderDefaults,
}
