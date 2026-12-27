local Prompts = {}

-- Get the behavior variant setting
function Prompts:getBehaviorVariant()
    local features = self.settings:readSetting("features") or {}
    return features.selected_behavior or "standard"
end

-- Build user message for an action
-- @param action: Action definition
-- @param context_type: "highlight", "book", "multi_book", "general"
-- @param data: Context data for variable substitution
-- @return string: Rendered user message
function Prompts:buildUserMessage(action, context_type, data)
    -- Custom actions have prompt directly
    local prompt_text = action.prompt
    if prompt_text then
        if self.Templates then
            local variables = self.Templates.buildVariables(context_type, data)
            return self.Templates.substitute(prompt_text, variables)
        else
            return prompt_text
        end
    end

    -- Built-in actions use template reference
    if action.template and self.Templates then
        return self.Templates.renderForAction(action, context_type, data)
    end

    return ""
end

local function systemOptions(service, config)
    config = config or {}
    local action = config.action or {}
    local variant = service:getBehaviorVariant()
    local features = service.settings:readSetting("features") or {}
    return {
        behavior_variant = action.behavior_variant,
        behavior_override = action.behavior_override,
        global_variant = variant,
        domain_context = config.domain_context,
        interaction_languages = features.interaction_languages,
        user_languages = features.user_languages or "",
        primary_language = features.primary_language,
        custom_ai_behavior = features.custom_ai_behavior,
        output_format = features.output_format,
    }
end

function Prompts:buildAnthropicSystem(config)
    if not self.SystemPrompts then
        return { { type = "text", text = "You are a helpful assistant." } }
    end
    local options = systemOptions(self, config)
    options.enable_caching = true
    return self.SystemPrompts.buildAnthropicSystemArray(options)
end

function Prompts:buildFlattenedSystem(config)
    if not self.SystemPrompts then return "You are a helpful assistant." end
    return self.SystemPrompts.buildFlattenedPrompt(systemOptions(self, config))
end

-- Get API parameters for an action
-- @param action: Action definition
-- @param defaults: Default parameters from config
-- @return table: Merged API parameters
function Prompts:getApiParams(action, defaults)
    defaults = defaults or {}
    local params = {}

    -- Start with defaults
    for k, v in pairs(defaults) do
        params[k] = v
    end

    -- Override with action-specific params
    if action and action.api_params then
        for k, v in pairs(action.api_params) do
            params[k] = v
        end
    end

    return params
end

-- Check if action requirements are met
function Prompts:checkRequirements(action, metadata)
    if self.Actions then
        return self.Actions.checkRequirements(action, metadata)
    end

    -- Fallback: no requirements to check
    return true
end

-- Get template text for a template ID
function Prompts:getTemplateText(template_id)
    if self.Templates and self.Templates.get then
        return self.Templates.get(template_id)
    end
    return nil
end

return Prompts
