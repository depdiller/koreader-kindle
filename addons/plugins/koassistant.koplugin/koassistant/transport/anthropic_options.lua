local ModelConstraints = require("model_constraints")

local function parameters(config, defaults, fallback)
    -- Merge API parameters: defaults -> config additional_params -> action params
    local params = {}

    -- Start with defaults
    for k, v in pairs(fallback) do
        params[k] = v
    end

    -- Add defaults from provider config
    if defaults.additional_parameters then
        for k, v in pairs(defaults.additional_parameters) do
            if k ~= "anthropic_version" then  -- Skip header-only params
                params[k] = v
            end
        end
    end

    -- Override with config additional_parameters
    if config.additional_parameters then
        for k, v in pairs(config.additional_parameters) do
            params[k] = v
        end
    end

    -- Override with action-specific params
    if config.api_params then
        for k, v in pairs(config.api_params) do
            params[k] = v
        end
    end
    return params
end

local function enableSearch(request_body, config)
    -- Add web search tool if enabled
    -- Logic: per-action override > global setting
    local enable_web_search = false
    if config.enable_web_search ~= nil then
        -- Per-action override (true = force on, false = force off)
        enable_web_search = config.enable_web_search
    elseif config.features and config.features.enable_web_search then
        -- Global setting
        enable_web_search = true
    end

    if enable_web_search then
        -- Get max_uses from settings (default 5)
        local max_uses = 5
        if config.features and config.features.web_search_max_uses then
            max_uses = config.features.web_search_max_uses
        end
        request_body.tools = {
            {
                type = "web_search_20250305",
                name = "web_search",
                max_uses = max_uses,
            },
        }
    end
end

local function adaptive(request_body, params, model, adjustments)
    -- Adaptive thinking (4.6+ models)
    local supports_adaptive = ModelConstraints.supportsCapability("anthropic", model, "adaptive_thinking")

    if supports_adaptive then
        request_body.thinking = { type = "adaptive" }
        -- Pass through output_config (effort level) if provided
        if params.output_config then
            request_body.output_config = params.output_config
            -- Clamp "max" effort to "high" for non-Opus models
            if request_body.output_config.effort == "max" and not model:match("opus") then
                adjustments.effort = {
                    from = "max",
                    to = "high",
                    reason = "max effort is Opus 4.6 only"
                }
                request_body.output_config.effort = "high"
            end
        end
        -- Adaptive thinking requires temperature=1.0
        if request_body.temperature ~= 1.0 then
            adjustments.temperature = {
                from = request_body.temperature,
                to = 1.0,
                reason = "adaptive thinking requires temp=1.0"
            }
            request_body.temperature = 1.0
        end
        -- No budget_tokens/max_tokens validation needed for adaptive mode
    else
        -- Model doesn't support adaptive thinking - skip it
        adjustments.thinking_skipped = {
            reason = "model " .. model .. " does not support adaptive thinking"
        }
    end
end

local function extended(request_body, params, model, adjustments)
    -- Manual/extended thinking (type = "enabled" with budget_tokens)
    local supports_thinking = ModelConstraints.supportsCapability("anthropic", model, "extended_thinking")

    if supports_thinking then
        request_body.thinking = params.thinking
        -- Extended thinking has specific requirements:
        -- - budget_tokens must be >= 1024
        -- - max_tokens MUST be > budget_tokens
        -- - temperature MUST be exactly 1.0 (API rejects any other value)
        if request_body.temperature ~= 1.0 then
            adjustments.temperature = {
                from = request_body.temperature,
                to = 1.0,
                reason = "extended thinking requires temp=1.0"
            }
            request_body.temperature = 1.0
        end

        -- Ensure max_tokens > budget_tokens (API requirement)
        local default_budget = ModelConstraints.reasoning_defaults.anthropic.budget
        local budget = params.thinking.budget_tokens or default_budget
        if request_body.max_tokens <= budget then
            local old_max = request_body.max_tokens
            request_body.max_tokens = budget + default_budget
            adjustments.max_tokens = {
                from = old_max,
                to = request_body.max_tokens,
                reason = "must be > thinking budget"
            }
        end
    else
        -- Model doesn't support extended thinking - skip it
        adjustments.thinking_skipped = {
            reason = "model " .. model .. " does not support extended thinking"
        }
    end
end

return function(request_body, config, defaults, fallback)
    local params = parameters(config, defaults, fallback)
    -- Apply parameters to request
    request_body.max_tokens = params.max_tokens or fallback.max_tokens
    request_body.max_tokens = ModelConstraints.clampMaxTokens("anthropic", request_body.model, request_body.max_tokens)
    request_body.temperature = params.temperature or fallback.temperature
    enableSearch(request_body, config)
    -- Get model for constraints and capability checking
    local model = config.model or defaults.model

    -- Apply model constraints (Anthropic max temperature is 1.0)
    local adjustments
    request_body, adjustments = ModelConstraints.apply("anthropic", model, request_body)

    if params.thinking then
        if params.thinking.type == "adaptive" then
            adaptive(request_body, params, model, adjustments)
        else
            extended(request_body, params, model, adjustments)
        end
    end

    return request_body, adjustments
end
