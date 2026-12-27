-- nil inherits the provider setting. An explicit false must survive global defaults.
local function override(action, provider)
    if not action then return end
    local rules = action.reasoning_config
    if not rules then
        if action.reasoning == "off" or action.extended_thinking == "off" then return false end
        if action.reasoning == "on" or action.extended_thinking == "on" then
            return true, {
                budget = provider == "anthropic" and action.thinking_budget,
                effort = provider == "openai" and action.reasoning_effort,
                level = action.reasoning_depth,
            }, true
        end
        return
    end
    if rules == "off" then return false end
    if type(rules) ~= "table" then return end
    local rule = rules[provider]
    if rule == nil then return end
    if rule == "off" or rule == false then return false end
    local options = type(rule) == "table" and rule or {}
    if provider == "anthropic" then
        -- Manual budgets and adaptive thinking have independent overrides.
        return options.budget and true or nil, options, options.effort and true or nil
    elseif provider == "openai" and not options.effort then
        return
    elseif provider == "gemini" and not (options.level or options.budget) then
        return
    end
    return true, options
end

local always_on = { groq = true, together = true, fireworks = true, xai = true, perplexity = true }

return function(config, features, action, constraints, defaults)
    local provider = config.provider or config.default_provider or "anthropic"
    local params = config.api_params
    local rd = constraints.reasoning_defaults
    local master = features.enable_reasoning
    local forced, options, adaptive = override(action, provider)
    options = options or {}
    local enabled = forced
    if enabled == nil then enabled = master and features[provider .. "_reasoning"] ~= false end
    local function supports(capability)
        local model = config.model or defaults.ProviderDefaults[provider].model
        return constraints.supportsCapability(provider, model, capability)
    end

    if provider == "anthropic" then
        if forced == false then adaptive = false end
        if adaptive == nil then adaptive = master and features.anthropic_adaptive ~= false end
        if supports("adaptive_thinking") and adaptive then
            local effort = options.effort or features.anthropic_effort or rd.anthropic_adaptive.effort
            params.thinking = { type = "adaptive" }
            params.output_config = { effort = effort }
        elseif not params.thinking and enabled then
            local budget = options.budget or features.reasoning_budget or rd.anthropic.budget
            params.thinking = { type = "enabled", budget_tokens = math.max(budget, 1024) }
        end
    elseif provider == "openai" then
        local gated = supports("reasoning_gated")
        local effort = options.effort or features.reasoning_effort or rd.openai.effort
        if forced ~= nil then
            if forced and supports("reasoning") then params.reasoning = { effort = effort } end
        elseif gated then
            if enabled then params.reasoning = { effort = effort } end
        elseif supports("reasoning") then
            params.reasoning = { effort = features.openai_always_on_effort or "medium" }
        end
    elseif provider == "gemini" then
        if enabled then
            if supports("thinking") then
                local depth = options.level or features.reasoning_depth or rd.gemini.level
                params.thinking_level = depth:upper()
            end
            if supports("thinking_budget") then
                local budget = options.budget or features.gemini_thinking_budget or rd.gemini.budget
                params.thinking_budget = rd.gemini.budget_map[budget] or -1
            end
        elseif (forced == false or master) and supports("thinking_budget") then
            params.thinking_budget = 0
        end
    elseif provider == "zai" or provider == "deepseek" then
        if supports("thinking") and (enabled or forced == false or master) then
            params[provider .. "_thinking"] = { type = enabled and "enabled" or "disabled" }
        end
    elseif provider == "sambanova" then
        if supports("thinking") and enabled then params.sambanova_thinking = true end
    elseif provider == "openrouter" or always_on[provider] then
        if always_on[provider] then enabled = supports("reasoning") and forced ~= false end
        if enabled then
            local effort = options.effort or features[provider .. "_effort"] or rd[provider].effort
            params[provider .. "_reasoning"] = { effort = effort }
        end
    end
end
