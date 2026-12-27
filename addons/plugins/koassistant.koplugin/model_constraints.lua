local ModelConstraints = require("koassistant.catalog.models.limits")()
require("koassistant.catalog.models.reasoning")(ModelConstraints)

--- Check if a model supports a specific capability
--- @param provider string: Provider name (e.g., "anthropic", "openai")
--- @param model string: Model name (e.g., "claude-sonnet-4-5-20250929")
--- @param capability string: Capability name (e.g., "extended_thinking", "reasoning")
--- @return boolean: true if model supports the capability
function ModelConstraints.supportsCapability(provider, model, capability)
    local caps = ModelConstraints.capabilities[provider]
    if not caps or not caps[capability] then
        return false
    end

    for _, supported in ipairs(caps[capability]) do
        -- Exact match or prefix match (for versioned models)
        if model == supported or model:match("^" .. supported:gsub("%-", "%%-")) then
            return true
        end
    end

    return false
end

--- Get all capabilities for a provider
--- @param provider string: Provider name
--- @return table: Map of capability name -> list of supported models
function ModelConstraints.getProviderCapabilities(provider)
    return ModelConstraints.capabilities[provider] or {}
end

--- Apply model constraints to request parameters
--- @param provider string: Provider name (e.g., "openai", "anthropic")
--- @param model string: Model name (e.g., "gpt-5-mini")
--- @param params table: Request parameters (temperature, max_tokens, etc.)
--- @return table: Modified params
--- @return table: Adjustments made { param = { from = old, to = new, reason = optional } }
function ModelConstraints.apply(provider, model, params)
    local adjustments = {}

    -- Check provider-level constraints
    local provider_constraints = ModelConstraints[provider]
    if not provider_constraints then
        return params, adjustments
    end

    -- Check model-specific constraints (prefix match for versioned models)
    -- e.g., "o3-mini" matches "o3-mini", "o3-mini-high", "o3-mini-2025-01-31"
    local model_constraints = nil
    for constraint_model, constraints in pairs(provider_constraints) do
        -- Skip special keys starting with _
        if type(constraint_model) == "string" and not constraint_model:match("^_") then
            -- Check for exact match or prefix match
            if model == constraint_model or model:match("^" .. constraint_model:gsub("%-", "%%-")) then
                model_constraints = constraints
                break
            end
        end
    end

    if model_constraints then
        for param, required_value in pairs(model_constraints) do
            if params[param] ~= nil and params[param] ~= required_value then
                adjustments[param] = { from = params[param], to = required_value }
                params[param] = required_value
            end
        end
    end

    -- Check provider-level max temperature (e.g., Anthropic max 1.0)
    local max_temp = provider_constraints._provider_max_temperature
    if max_temp and params.temperature and params.temperature > max_temp then
        adjustments.temperature = {
            from = params.temperature,
            to = max_temp,
            reason = "provider max"
        }
        params.temperature = max_temp
    end

    return params, adjustments
end

--- Print debug output for applied constraints
--- @param provider string: Provider name for log prefix
--- @param adjustments table: Adjustments from apply()
function ModelConstraints.logAdjustments(provider, adjustments)
    if not adjustments or not next(adjustments) then
        return
    end

    print(string.format("%s: Model constraints applied:", provider))
    for param, adj in pairs(adjustments) do
        local reason_str = adj.reason and (" (" .. adj.reason .. ")") or ""
        print(string.format("  %s: %s -> %s%s",
            param,
            tostring(adj.from),
            tostring(adj.to),
            reason_str))
    end
end

--- Clamp max_tokens to model-specific ceiling (if any)
--- Acts as a ceiling: values below the cap pass through unchanged.
--- @param provider string: Provider name (e.g., "deepseek", "groq")
--- @param model string: Model name (e.g., "deepseek-chat")
--- @param value number|nil: The max_tokens value to clamp
--- @return number|nil: Clamped value, or original if no cap applies
function ModelConstraints.clampMaxTokens(provider, model, value)
    if not value then return value end
    local provider_caps = ModelConstraints._max_output_tokens[provider]
    if not provider_caps then return value end

    for cap_model, max_val in pairs(provider_caps) do
        -- Prefix match (e.g., "deepseek-chat" matches "deepseek-chat-v2")
        if model == cap_model or model:match("^" .. cap_model:gsub("%-", "%%-")) then
            return math.min(value, max_val)
        end
    end

    return value
end

return ModelConstraints
