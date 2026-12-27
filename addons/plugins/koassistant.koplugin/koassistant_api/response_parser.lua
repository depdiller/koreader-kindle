local Text = require("koassistant.transport.response_text")
local nativeResponses = require("koassistant.transport.native_responses")
local compatibleResponses = require("koassistant.transport.compatible_responses")

local ResponseParser = {}

-- Truncation notice appended to responses that hit max tokens
-- This marker is checked by caching logic to avoid caching incomplete responses
ResponseParser.TRUNCATION_NOTICE = "\n\n---\n⚠ *Response truncated: output token limit reached*"

local RESPONSE_TRANSFORMERS = nativeResponses(ResponseParser)
for provider, transform in pairs(compatibleResponses(ResponseParser)) do
    RESPONSE_TRANSFORMERS[provider] = transform
end

--- Parse a response from an AI provider
--- @param response table: The raw response from the provider
--- @param provider string: The provider name (e.g., "anthropic", "openai")
--- @return boolean: Success flag
--- @return string: Content (main response text) or error message
--- @return string|nil: Reasoning content (thinking/reasoning if available, nil otherwise)
--- @return boolean|nil: Web search used (true if web search was used, nil otherwise)
function ResponseParser:parseResponse(response, provider)
    local transform = RESPONSE_TRANSFORMERS[provider]
    if not transform then
        return false, "No response transformer found for provider: " .. tostring(provider)
    end

    -- Transform returns: success, content, reasoning, web_search_used (reasoning and web_search are optional)
    local success, result, reasoning, web_search_used = transform(response)
    if not success and result == "Unexpected response format" then
        -- Provide more details about what was received (show full response for debugging)
        local json = require("json")
        local response_str = "Unable to encode response"
        pcall(function() response_str = json.encode(response) end)
        return false, string.format("Unexpected response format from %s. Response: %s",
                                   provider, response_str)
    end

    return success, result, reasoning, web_search_used
end

-- Expose citation formatter for stream handler
ResponseParser.formatCitations = Text.formatCitations

return ResponseParser
