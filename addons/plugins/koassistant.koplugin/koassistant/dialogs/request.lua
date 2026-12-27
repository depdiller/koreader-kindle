local Defaults = require("koassistant_api.defaults")
local ModelConstraints = require("model_constraints")
local applyReasoning = require("koassistant.dialogs.reasoning")

-- Build unified request config for ALL providers (v0.5.2+)
--
-- All providers receive the same config structure:
--   config.system = { text, enable_caching, components }
--   config.api_params = { temperature, max_tokens, thinking }
--
-- Each handler then adapts to its native API format
--
-- Note: Reasoning indicator only shows when actual reasoning content is returned
-- in the API response. For streaming mode, reasoning content isn't captured,
-- so indicator won't show. This is intentional - we only indicate when
-- reasoning was actually USED, not just when it was requested.

-- @param config: Configuration to modify (modified in-place)
-- @param domain_context: Optional domain context string
-- @param action: Optional action definition with behavior/api_params
-- @param plugin: Plugin instance
-- @return boolean: true if config was successfully built
local function buildUnifiedRequestConfig(config, domain_context, action, plugin)
    if not config then return false end

    local features = config.features or {}
    local SystemPrompts = require("prompts.system_prompts")

    -- Build unified system prompt (works for all providers)
    local system_options = {
        -- Behavior resolution (priority: action override > action variant > global)
        behavior_variant = action and action.behavior_variant,
        behavior_override = action and action.behavior_override,
        global_variant = features.selected_behavior or "standard",
        custom_ai_behavior = features.custom_ai_behavior,  -- Legacy support (for migrated users)
        custom_behaviors = features.custom_behaviors,       -- NEW: array of UI-created behaviors
        -- Domain context
        domain_context = domain_context,
        -- Caching (only effective for Anthropic)
        enable_caching = (config.provider or config.default_provider) == "anthropic",
        -- Language settings (interaction_languages is new array format, user_languages is old string format)
        interaction_languages = features.interaction_languages,
        user_languages = features.user_languages or "",
        primary_language = features.primary_language,
        response_language = features.response_language,
        skip_language_instruction = action and action.skip_language_instruction,
        skip_format_instruction = action and action.skip_format_instruction,
        -- Research mode: DOI triggers academic nudge in system prompt
        book_metadata = features.book_metadata,
        -- Output format (markdown or plain_text)
        output_format = features.output_format,
    }

    config._system_options = system_options
    config.system = SystemPrompts.buildUnifiedSystem(system_options)

    -- Build api_params (works for all providers, handlers use what they support)
    config.api_params = {}

    -- Start with action-specific API params if available
    if action and action.api_params then
        for k, v in pairs(action.api_params) do
            config.api_params[k] = v
        end
    end

    -- Apply per-action temperature override, or fall back to global
    if action and action.temperature then
        config.api_params.temperature = action.temperature
    elseif not config.api_params.temperature and features.default_temperature then
        config.api_params.temperature = features.default_temperature
    end

    applyReasoning(config, features, action, ModelConstraints, Defaults)

    -- Web search support (per-action override)
    -- Global setting is in features.enable_web_search, per-action is action.enable_web_search
    -- nil = follow global, true = force on, false = force off
    if action and action.enable_web_search ~= nil then
        config.enable_web_search = action.enable_web_search
    end

    -- Set action name for loading dialog display (used by non-streaming loading dialog)
    if action and action.text then
        config.features = config.features or {}
        config.features.loading_action_name = action.text
    end

    return true
end

return buildUnifiedRequestConfig
