local _ = require("koassistant_gettext")
local json = require("json")
local Response = require("koassistant_stream_response")

local function getProviderError(event)
    return Response.providerError(event, json.encode)
end

-- Deliver the original callback tuple, including partial answers on stop.
return function(state, self, settings, provider_name, on_complete, stream_error)
    local raw_result
    raw_result, state.has_answer_content = state.response.flush(state.result_buffer, state.reasoning_buffer, state.has_answer_content)
    if self.user_interrupted then
        stream_error = _("Request cancelled by user.")
    end
    if stream_error then
        local partial = Response.partial(raw_result, self.user_interrupted, state.has_answer_content)
        if on_complete then on_complete(false, nil, stream_error, nil, nil, partial, self.user_interrupted) end
        return
    end

    local result = raw_result:match("^%s*(.-)%s*$") or "" -- trim
    if state.non200 then
        -- Try to parse error from JSON in result
        -- The opening '{' may have been consumed by the NDJSON branch
        -- (it tries json.decode("{") which fails, silently dropping the line),
        -- so try prepending '{' if result doesn't start with it
        local json_candidate = result
        if result:sub(1, 1) ~= '{' then
            json_candidate = '{' .. result
        end

        local endPos = json_candidate:reverse():find("}")
        if endPos and endPos > 0 then
            local ok, j = pcall(json.decode, json_candidate:sub(1, #json_candidate - endPos + 1))
            if ok then
                local err = getProviderError(j) or (type(j) == "table" and j.message)
                if type(err) == "string" and err ~= "" then
                    if on_complete then on_complete(false, nil, err) end
                    return
                end
            end
        end

        -- Pattern match fallback: extract "message" value from raw text
        local msg = result:match('"message"%s*:%s*"([^"]+)"')
        if msg then
            if on_complete then on_complete(false, nil, msg) end
            return
        end

        if on_complete then on_complete(false, nil, result) end
        return
    end

    -- Check for empty result - this can happen if the stream state.completed
    -- but no content was received (e.g., API returned empty response or error)
    if result == "" then
        if on_complete then on_complete(false, nil, _("No response received from AI")) end
        return
    end

    -- Append truncation notice if response was cut short
    if state.was_truncated then
        local ResponseParser = require("koassistant_api.response_parser")
        result = result .. ResponseParser.TRUNCATION_NOTICE
    end

    -- Append Perplexity citation footnotes (captured during streaming)
    if state.perplexity_citations then
        local ResponseParser = require("koassistant_api.response_parser")
        result = result .. ResponseParser.formatCitations(state.perplexity_citations)
    end

    -- Debug: Print token usage from accumulated SSE events
    if settings and settings.debug and state.usage_data then
        local DebugUtils = require("koassistant_debug_utils")
        print(string.format("[%s] Token usage: %s", provider_name or "Stream",
            DebugUtils.formatUsage(state.usage_data)))
    end

    -- Pass reasoning content as 4th arg (string if captured, nil otherwise)
    -- Pass state.web_search_used as 5th arg (true if search was used, nil otherwise)
    local reasoning_content = #state.reasoning_buffer > 0 and table.concat(state.reasoning_buffer) or nil
    local search_used = state.web_search_used and true or nil
    if on_complete then on_complete(true, result, nil, reasoning_content, search_used) end

end
