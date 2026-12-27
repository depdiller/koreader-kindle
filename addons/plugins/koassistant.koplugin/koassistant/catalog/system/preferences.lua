-- Fallback behavior text (used if no behaviors can be loaded)
local FALLBACK_BEHAVIOR = "You are a helpful assistant."

return function(SystemPrompts, getBuiltinBehaviors)
    -- Helper function to get behavior prompt by variant name
    -- Falls back to first available built-in if variant not found
    -- @param variant: behavior ID (e.g., "mini", "standard", "full"), "custom", or nil
    -- @param custom_text: Custom behavior text (used when variant is "custom")
    -- @return string: Behavior prompt text
    function SystemPrompts.getBehavior(variant, custom_text)
        local builtin = getBuiltinBehaviors()
        -- Default to mini if no variant specified
        if not variant then
            return (builtin.mini and builtin.mini.text) or FALLBACK_BEHAVIOR
        end
        if variant == "custom" then
            return custom_text or (builtin.mini and builtin.mini.text) or FALLBACK_BEHAVIOR
        end
        if builtin[variant] then
            return builtin[variant].text
        end
        return (builtin.mini and builtin.mini.text) or FALLBACK_BEHAVIOR
    end

    -- Resolve behavior for an action
    -- Handles priority: override > variant > global setting
    -- @param config: {
    --   behavior_override: custom behavior text (highest priority),
    --   behavior_variant: "minimal", "full", "custom", "none", or any behavior ID,
    --   global_variant: global setting fallback (features.selected_behavior),
    --   custom_ai_behavior: user's custom behavior text (used when variant is "custom") - DEPRECATED
    --   custom_behaviors: array of UI-created behaviors from settings (NEW)
    -- }
    -- @return behavior_text (string or nil), source (string)
    --   behavior_text: The resolved behavior text, or nil if disabled
    --   source: "override", "variant", "none", or "global"
    function SystemPrompts.resolveBehavior(config)
        config = config or {}
        local builtin = getBuiltinBehaviors()

        -- Priority 1: Custom override text (per-action)
        if config.behavior_override and config.behavior_override ~= "" then
            return config.behavior_override, "override"
        end

        -- Priority 2: Named variant (including "none", "custom", or any behavior ID)
        if config.behavior_variant then
            if config.behavior_variant == "none" then
                return nil, "none"  -- Behavior disabled
            end
            -- Legacy "custom" variant support
            if config.behavior_variant == "custom" then
                return config.custom_ai_behavior or (builtin.mini and builtin.mini.text) or FALLBACK_BEHAVIOR, "variant"
            end
            -- Check built-in first
            if builtin[config.behavior_variant] then
                return builtin[config.behavior_variant].text, "variant"
            end
            -- Check all sources (folder, UI) for custom behavior ID
            local behavior = SystemPrompts.getBehaviorById(config.behavior_variant, config.custom_behaviors)
            if behavior then
                return behavior.text, "variant"
            end
            -- Unknown variant, fall through to global
        end

        -- Priority 3: Global setting (supports behavior ID or legacy values)
        local global_variant = config.global_variant or "standard"
        if global_variant == "none" then
            return nil, "none"
        end
        -- Legacy "custom" support
        if global_variant == "custom" then
            return config.custom_ai_behavior or (builtin.mini and builtin.mini.text) or FALLBACK_BEHAVIOR, "global"
        end
        -- Check built-in first
        if builtin[global_variant] then
            return builtin[global_variant].text, "global"
        end
        -- Check all sources for behavior ID
        local behavior = SystemPrompts.getBehaviorById(global_variant, config.custom_behaviors)
        if behavior then
            return behavior.text, "global"
        end
        -- Final fallback to "full" built-in or FALLBACK
        return (builtin.full and builtin.full.text) or FALLBACK_BEHAVIOR, "global"
    end
end
