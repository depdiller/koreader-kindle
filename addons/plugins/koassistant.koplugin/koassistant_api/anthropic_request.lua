-- Anthropic-specific request builder with caching support
-- This module creates properly structured requests for Claude API
-- including system array, prompt caching, and extended thinking
--
-- Usage:
--   local AnthropicRequest = require("koassistant_api.anthropic_request")
--   local request, adjustments = AnthropicRequest:build(config)
--   local headers = AnthropicRequest:getHeaders(config)

local Defaults = require("koassistant_api.defaults")
local ModelConstraints = require("model_constraints")
local Usage = require("koassistant.transport.usage")
local Blocks = require("koassistant.transport.anthropic_blocks")
local hasContent = require("koassistant.transport.message_content")
local applyOptions = require("koassistant.transport.anthropic_options")

local AnthropicRequest = {}

-- Beta header required for prompt caching
AnthropicRequest.CACHE_BETA = "prompt-caching-2024-07-31"

-- Default API parameters
AnthropicRequest.DEFAULT_PARAMS = {
    max_tokens = 16384,
    temperature = 0.7,
}

-- Build request body for Anthropic API
-- @param config: {
--   model: Model ID (optional, uses default)
--   messages: Message history array (user/assistant messages only)
--   system: System content array (from ActionService.buildAnthropicSystem)
--   api_params: { temperature, max_tokens, thinking } (optional)
--   stream: Enable streaming (optional)
-- }
-- @return table: Request body ready for JSON encoding
function AnthropicRequest:build(config)
    config = config or {}
    local defaults = Defaults.ProviderDefaults.anthropic

    local request_body = {
        model = config.model or defaults.model,
    }

    request_body.system = Blocks.system(config.system)

    -- Add messages (user/assistant only, no system role)
    if config.messages then
        request_body.messages = self:filterMessages(config.messages)
    else
        request_body.messages = {}
    end

    local adjustments
    request_body, adjustments = applyOptions(request_body, config, defaults, AnthropicRequest.DEFAULT_PARAMS)

    -- Add streaming if requested
    if config.stream then
        request_body.stream = true
    end

    return request_body, adjustments
end

-- Filter messages to remove system role and empty content
-- @param messages: Array of message objects
-- @return table: Filtered messages
function AnthropicRequest:filterMessages(messages)
    local filtered = {}

    for _, msg in ipairs(messages) do
        -- Skip system messages (they go in system array)
        if msg.role ~= "system" and self:hasContent(msg) then
            table.insert(filtered, {
                role = msg.role == "assistant" and "assistant" or "user",
                content = msg.content,
            })
        end
    end

    return filtered
end

-- Check if message has non-empty content
function AnthropicRequest:hasContent(msg)
    return hasContent(msg)
end

-- Get headers for Anthropic API request
-- @param config: { api_key, enable_caching }
-- @param content_length: Length of request body
-- @return table: HTTP headers
function AnthropicRequest:getHeaders(config, content_length)
    local defaults = Defaults.ProviderDefaults.anthropic

    local headers = {
        ["Content-Type"] = "application/json",
        ["x-api-key"] = config.api_key,
        ["anthropic-version"] = defaults.additional_parameters.anthropic_version,
    }

    -- Add caching beta header (always enabled for this module)
    headers["anthropic-beta"] = AnthropicRequest.CACHE_BETA

    -- Add content length if provided
    if content_length then
        headers["Content-Length"] = tostring(content_length)
    end

    return headers
end

-- Get streaming headers
-- @param config: Same as getHeaders
-- @param content_length: Length of request body
-- @return table: HTTP headers for SSE streaming
function AnthropicRequest:getStreamHeaders(config, content_length)
    local headers = self:getHeaders(config, content_length)
    headers["Accept"] = "text/event-stream"
    return headers
end

AnthropicRequest.buildSystemFromLegacy = Blocks.buildSystemFromLegacy
AnthropicRequest.createCachedBlock = Blocks.createCachedBlock
AnthropicRequest.createBlock = Blocks.createBlock

-- Build extended thinking configuration
-- @param budget_tokens: Token budget for thinking (minimum 1024)
-- @return table: Thinking configuration
function AnthropicRequest:buildThinkingConfig(budget_tokens)
    local defaults = ModelConstraints.reasoning_defaults.anthropic
    budget_tokens = math.max(budget_tokens or defaults.budget, defaults.budget_min)

    return {
        type = "enabled",
        budget_tokens = budget_tokens,
    }
end

AnthropicRequest.parseCacheUsage = Usage.parseCacheUsage
AnthropicRequest.formatCacheUsage = Usage.formatCacheUsage

return AnthropicRequest
