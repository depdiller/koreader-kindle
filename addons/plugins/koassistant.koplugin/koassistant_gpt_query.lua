local api_key = nil
local CONFIGURATION = nil
local Defaults = require("koassistant_api.defaults")
local ConfigHelper = require("koassistant_config_helper")
local handleNonStreamingBackground = require("koassistant.transport.background_request")
local Registry = require("koassistant.transport.provider_registry")

-- Attempt to load the configuration module first
local success, result = pcall(function() return require("configuration") end)
if success then
    CONFIGURATION = result
else
    print("configuration.lua not found, attempting legacy api_key.lua...")
    -- Try legacy api_key as fallback
    success, result = pcall(function() return require("api_key") end)
    if success then
        api_key = result.key
        -- Create configuration from legacy api_key using defaults
        local provider = "anthropic" -- Default provider
        CONFIGURATION = Defaults.ProviderDefaults[provider]
        CONFIGURATION.api_key = api_key
    else
        print("No configuration found. Please set up configuration.lua")
    end
end

local handlers = Registry.load()

--- Marker returned when streaming is in progress
local STREAMING_IN_PROGRESS = { _streaming = true }

--- Check if a result indicates streaming is in progress
--- @param result any: The result from queryChatGPT
--- @return boolean
local function isStreamingInProgress(result)
    return type(result) == "table" and result._streaming == true
end

local function fail(err, on_complete)
    if on_complete then
        on_complete(false, nil, err)
        return STREAMING_IN_PROGRESS
    end
    return "Error: " .. err
end

local function requestedReasoning(result)
    if result._reasoning_requested then
        return { _requested = true, effort = result._reasoning_effort }
    end
end

local function showStream(stream_fn, provider, config, on_complete, stream_reasoning_requested)
    -- Handler returned a background request function for streaming
    -- Import StreamHandler and process the stream
    local StreamHandler = require("stream_handler")
    local stream_handler = StreamHandler:new()

    -- Get streaming settings
    local stream_settings = {
        stream_auto_scroll = config.features and config.features.stream_auto_scroll ~= false,
        stream_page_scroll = config.features and config.features.stream_page_scroll ~= false,
        large_stream_dialog = config.features and config.features.large_stream_dialog ~= false,
        response_font_size = config.features and config.features.markdown_font_size or 20,
        poll_interval_ms = config.features and config.features.stream_poll_interval or 125,
        display_interval_ms = config.features and config.features.stream_display_interval or 250,
        enable_emoji_icons = config.features and config.features.enable_emoji_icons == true,
        debug = config.features and config.features.debug,
    }

    -- Streaming is async - show dialog and call on_complete when done
    stream_handler:showStreamDialog(
        stream_fn,
        provider,
        config.model,
        stream_settings,
        function(stream_success, content, err, reasoning_content, stream_web_search_used, partial, stopped)
            if not stream_success then
                if on_complete then
                    on_complete(false, nil, err or "Unknown streaming error", nil, nil, partial, stopped)
                end
                return
            end

            -- Determine reasoning to pass:
            -- 1. If reasoning_content is a string → captured reasoning (Anthropic, DeepSeek, Gemini)
            -- 2. If stream_reasoning_requested → OpenAI format { _requested = true, effort = "..." }
            -- 3. Otherwise → nil
            local reasoning_info = reasoning_content or stream_reasoning_requested

            if on_complete then on_complete(true, content, nil, reasoning_info, stream_web_search_used) end
        end
    )
    return STREAMING_IN_PROGRESS
end

local function immediate(result, on_complete)
    -- Non-streaming response - handle both string and structured result (with reasoning/web_search)
    local content = result
    local reasoning = nil
    local web_search_used = nil

    -- Check if result is a structured response with metadata
    if type(result) == "table" then
        if result._has_reasoning then
            -- Confirmed reasoning (Anthropic, DeepSeek, Gemini): actual reasoning content returned
            content = result.content
            reasoning = result.reasoning
        elseif result._reasoning_requested then
            -- Requested reasoning (OpenAI): we sent the param but API doesn't expose content
            content = result.content
            -- Pass special marker to indicate reasoning was requested (not confirmed)
            reasoning = requestedReasoning(result)
        end
        -- Check for web search used
        if result.web_search_used then
            web_search_used = true
            content = result.content or content
        end
    end

    if on_complete then
        -- Pass reasoning as 4th argument, web_search_used as 5th when available
        on_complete(true, content, nil, reasoning, web_search_used)
    end
    return result
end

--- Query the AI with message history
--- @param message_history table: List of messages
--- @param temp_config table: Configuration settings
--- @param on_complete function: Optional callback for async streaming mode - receives (success, content, error)
--- @param settings LuaSettings: Optional settings object for GUI API keys
--- @return string|table|nil response, string|nil error
--- When streaming is enabled and on_complete is provided, returns STREAMING_IN_PROGRESS marker
--- and calls on_complete(success, content, error, reasoning, web_search_used, partial, stopped) when stream finishes
local function queryChatGPT(message_history, temp_config, on_complete, settings)
    -- Merge config with defaults
    local config = ConfigHelper:mergeWithDefaults(temp_config or CONFIGURATION)

    -- Validate configuration
    local valid, error = ConfigHelper:validate(config)
    if not valid then return fail(error, on_complete) end

    local provider = config.provider
    local handler, err = Registry.resolve(handlers, config, settings)
    if not handler then return fail(err, on_complete) end

    local success, result = pcall(function()
        return handler:query(message_history, config)
    end)
    if not success then return fail(tostring(result), on_complete) end

    if type(result) == "function" then
        return showStream(result, provider, config, on_complete)
    end
    if type(result) == "table" then
        if result._stream_fn then
            return showStream(result._stream_fn, provider, config, on_complete, requestedReasoning(result))
        end
        if result._background_fn and result._non_streaming then
            handleNonStreamingBackground(result._background_fn, provider, function(ok, content, err, reasoning, search)
                if on_complete then on_complete(ok, content, err, reasoning, search) end
            end, result._response_parser, config)
            return STREAMING_IN_PROGRESS
        end
    end
    return immediate(result, on_complete)
end

return {
    query = queryChatGPT,
    isStreamingInProgress = isStreamingInProgress,
}
