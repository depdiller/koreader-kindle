local Defaults = require("koassistant_api.defaults")
local ModelConstraints = require("model_constraints")
local hasContent = require("koassistant.transport.message_content")

--- Build the request body, headers, and URL without making the API call.
--- Used by test inspector to see exactly what would be sent.
--- @param message_history table Array of message objects
--- @param config table Unified config from buildUnifiedRequestConfig
--- @return table { body = table, headers = table, url = string, model = string, provider = string }
return function(self, message_history, config)
    local defaults = Defaults.ProviderDefaults[self:getProviderKey()] or {}
    local model = config.model or defaults.model or "default"

    local request_body = {
        model = model,
        messages = {},
    }

    -- Add system message from unified config
    if config.system and config.system.text and config.system.text ~= "" then
        table.insert(request_body.messages, {
            role = "system",
            content = config.system.text,
        })
    end

    -- Add conversation messages (filter out system role and empty content)
    for _, msg in ipairs(message_history) do
        if msg.role ~= "system" and hasContent(msg) then
            table.insert(request_body.messages, {
                role = msg.role == "assistant" and "assistant" or "user",
                content = msg.content,
            })
        end
    end

    -- Apply API parameters from unified config
    local api_params = config.api_params or {}
    local default_params = defaults.additional_parameters or {}

    request_body.temperature = api_params.temperature or default_params.temperature or 0.7
    request_body.max_tokens = api_params.max_tokens or default_params.max_tokens or 16384
    request_body.max_tokens = ModelConstraints.clampMaxTokens(self:getProviderKey(), model, request_body.max_tokens)

    -- Hook: Allow child classes to customize request body
    request_body = self:customizeRequestBody(request_body, config)

    -- Build headers
    local headers = {
        ["Content-Type"] = "application/json",
        ["Authorization"] = "Bearer " .. (config.api_key or ""),
    }

    -- Hook: Allow child classes to customize headers
    headers = self:customizeHeaders(headers, config)

    -- Determine URL
    local url = config.base_url or defaults.base_url or ""

    -- Hook: Allow child classes to customize URL
    url = self:customizeUrl(url, config)

    return {
        body = request_body,
        headers = headers,
        url = url,
        model = model,
        provider = self:getProviderKey(),
    }
end
