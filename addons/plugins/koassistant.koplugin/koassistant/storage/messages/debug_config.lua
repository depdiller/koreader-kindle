local ModelConstraints = require("model_constraints")

return function(result, self, config)
    -- Find stored debug info from the last assistant message (what was USED)
    local stored_debug = nil
    for i = #self.messages, 1, -1 do
        if self.messages[i].role == self.ROLES.ASSISTANT and self.messages[i]._debug_info then
            stored_debug = self.messages[i]._debug_info
            break
        end
    end

    -- Use stored debug info if available, otherwise fall back to current config
    local provider, model, temp, behavior, domain, reasoning_info

    if stored_debug then
        -- Use what was ACTUALLY used for this chat
        provider = stored_debug.provider or "unknown"
        model = stored_debug.model or "default"
        temp = stored_debug.temperature or 0.7
        behavior = stored_debug.behavior or "standard"
        domain = stored_debug.domain or "none"

        -- Build reasoning info from stored data
        reasoning_info = ""
        if stored_debug.reasoning then
            local r = stored_debug.reasoning
            if r.type == "anthropic" and r.budget then
                reasoning_info = string.format(", thinking=%d", r.budget)
            elseif r.type == "openai" and r.effort then
                reasoning_info = string.format(", reasoning=%s", r.effort)
            elseif r.type == "gemini" and r.level then
                reasoning_info = string.format(", thinking=%s", r.level:lower())
            elseif r.type == "deepseek" then
                reasoning_info = ", reasoning=auto"
            end
        end
    else
        -- Fall back to current config (for chats created before debug storage)
        provider = config.provider or config.default_provider or "unknown"
        behavior = config.features.selected_behavior or "standard"
        domain = config.features.selected_domain or "none"

        -- Get actual model from provider settings if available
        model = config.model
        if (not model or model == "default") and config.provider_settings and config.provider_settings[provider] then
            model = config.provider_settings[provider].model
        end
        model = model or "default"

        temp = config.additional_parameters and config.additional_parameters.temperature or 0.7
        if config.api_params and config.api_params.temperature then
            temp = config.api_params.temperature
        end

        -- Build reasoning info from current settings
        reasoning_info = ""
        local features = config.features or {}
        local full_model = config.model or model

        if provider == "anthropic" then
            if features.anthropic_adaptive and ModelConstraints.supportsCapability("anthropic", full_model, "adaptive_thinking") then
                local effort = features.anthropic_effort or "high"
                reasoning_info = string.format(", adaptive(%s)", effort)
            elseif features.anthropic_reasoning and ModelConstraints.supportsCapability("anthropic", full_model, "extended_thinking") then
                local budget = features.reasoning_budget or 32000
                reasoning_info = string.format(", thinking=%d", budget)
            end
        elseif provider == "openai" then
            if features.openai_reasoning and ModelConstraints.supportsCapability("openai", full_model, "reasoning_gated") then
                local effort = features.reasoning_effort or "medium"
                reasoning_info = string.format(", reasoning=%s", effort)
            end
        elseif provider == "gemini" and features.gemini_reasoning then
            if ModelConstraints.supportsCapability("gemini", full_model, "thinking") then
                local depth = features.reasoning_depth or "high"
                reasoning_info = string.format(", thinking=%s", depth:lower())
            end
        elseif provider == "deepseek" then
            if ModelConstraints.supportsCapability("deepseek", full_model, "reasoning") then
                reasoning_info = ", reasoning=auto"
            end
        end
    end

    -- Truncate long model names (e.g., "claude-sonnet-4-5-20250929" -> "claude-sonnet-4-5")
    if #model > 25 then
        model = model:sub(1, 22) .. "..."
    end

    -- Format temperature display (simple for stored, with constraints check for fallback)
    local temp_display = string.format("%.1f", temp)

    table.insert(result, string.format("● Config: provider=%s, behavior=%s, domain=%s\n", provider, behavior, domain))
    table.insert(result, string.format("  model=%s, temp=%s%s\n\n", model, temp_display, reasoning_info))
end
