-- Provider lists, tier mappings and update references as of 2026-03-10.
local ModelLists = {}
require("koassistant.catalog.models.publishers")(ModelLists)
require("koassistant.catalog.models.hosts")(ModelLists)
require("koassistant.catalog.models.tiers")(ModelLists)
ModelLists._docs = require("koassistant.catalog.models.documentation")()

-- Get sorted list of all provider names
function ModelLists.getAllProviders()
    local providers = {}
    for provider, _ in pairs(ModelLists) do
        -- Skip internal tables (start with _) and functions
        if type(ModelLists[provider]) == "table" and not provider:match("^_") then
            table.insert(providers, provider)
        end
    end
    table.sort(providers)
    return providers
end

-- Get sorted list of all providers including custom ones
-- @param custom_providers table - Array of custom provider objects {id, name, base_url, ...}
-- @return table, table - Array of provider IDs, table mapping ID -> is_custom
function ModelLists.getAllProvidersWithCustom(custom_providers)
    local providers = ModelLists.getAllProviders()
    local is_custom = {}

    -- Add custom providers
    if custom_providers and type(custom_providers) == "table" then
        for _, cp in ipairs(custom_providers) do
            if cp.id then
                table.insert(providers, cp.id)
                is_custom[cp.id] = true
            end
        end
    end

    table.sort(providers)
    return providers, is_custom
end

-- Check if a provider ID is a built-in provider
-- @param provider_id string - Provider ID to check
-- @return boolean
function ModelLists.isBuiltInProvider(provider_id)
    return ModelLists[provider_id] ~= nil and type(ModelLists[provider_id]) == "table"
end

-- Get model for a specific tier and provider (with fallback)
-- @param provider string - Provider name
-- @param tier string - Tier name (reasoning/flagship/standard/fast/ultrafast)
-- @param fallback boolean - If true, falls back to next tier (default: true)
-- @return string|nil - Model ID or nil
function ModelLists.getModelForTier(provider, tier, fallback)
    if fallback == nil then fallback = true end

    local tier_order = {"reasoning", "flagship", "standard", "fast", "ultrafast"}

    -- Direct lookup
    local tier_map = ModelLists._tiers[tier]
    if tier_map and tier_map[provider] then
        return tier_map[provider]
    end

    -- Fallback to next tier
    if fallback then
        local start_idx = 1
        for i, t in ipairs(tier_order) do
            if t == tier then
                start_idx = i + 1
                break
            end
        end

        for i = start_idx, #tier_order do
            local fallback_tier = tier_order[i]
            local fallback_map = ModelLists._tiers[fallback_tier]
            if fallback_map and fallback_map[provider] then
                return fallback_map[provider]
            end
        end
    end

    return nil
end

-- Get the tier for a given model
-- @param provider string - Provider name
-- @param model_id string - Model ID
-- @return string - Tier name (defaults to "standard")
function ModelLists.getTierForModel(provider, model_id)
    for tier_name, tier_map in pairs(ModelLists._tiers) do
        if tier_map[provider] == model_id then
            return tier_name
        end
    end
    return "standard"
end

-- Check if provider has a reasoning model
-- @param provider string - Provider name
-- @return boolean
function ModelLists.hasReasoningModel(provider)
    return ModelLists._tiers.reasoning[provider] ~= nil
end

-- Get tier info (description and typical use)
-- @param tier string - Tier name
-- @return table|nil - {description, typical_use}
function ModelLists.getTierInfo(tier)
    return ModelLists._tier_info[tier]
end

-- Get documentation URLs for a provider
-- @param provider string - Provider name
-- @return table|nil - {api_list, docs, curl, ...}
function ModelLists.getDocs(provider)
    return ModelLists._docs[provider]
end

return ModelLists
