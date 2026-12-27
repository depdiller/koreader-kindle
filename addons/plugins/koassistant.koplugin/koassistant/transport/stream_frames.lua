local Search = require("koassistant.transport.web_search")
local logger = require("logger")
local json = require("json")
local Response = require("koassistant_stream_response")

local PROTOCOL_NON_200 = "X-NON-200-STATUS:"
local usage_fields = { "input_tokens", "output_tokens", "total_tokens", "cache_read", "cache_creation" }

local function trackUsage(state, handler, event)
    if handler:checkIfTruncated(event) then state.was_truncated = true end
    local DebugUtils = require("koassistant_debug_utils")
    local usage = DebugUtils.extractUsage(event)
    if not usage then return end
    state.usage_data = state.usage_data or {}
    for _, key in ipairs(usage_fields) do
        if usage[key] then state.usage_data[key] = usage[key] end
    end
end

local function trackSearch(state, event, sse)
    local gm = event.candidates and event.candidates[1] and event.candidates[1].groundingMetadata
    if gm and (not sse or Search.hasGrounding(gm)) then
        state.web_search_used = true
    end
    if sse and type(event.citations) == "table" and #event.citations > 0 then
        state.perplexity_citations = event.citations
        state.web_search_used = true
    end
end

-- Returns a per-request consumer. A true result stops the current pipe read.
return function(state, handler, settings, append, finish)
    local partial = ""

    local function parseEvent(raw, sse)
        if sse and raw == "[DONE]" then
            finish()
            return
        end
        local ok, event = pcall(json.decode, raw)
        if not ok or type(event) ~= "table" then
            logger.warn(sse and "Failed to parse JSON from SSE data:" or "Failed to parse NDJSON line:", raw)
            return
        end
        if sse and settings and settings.debug and not state.first_content_received then
            local preview = raw:sub(1, 200)
            if #raw > 200 then preview = preview .. "..." end
            print("SSE event:", preview)
        end
        if not sse then trackUsage(state, handler, event) end
        local err = Response.providerError(event, json.encode)
        if err then
            if sse then logger.warn("SSE error event received:", err) end
            finish(err)
            return
        end
        if sse then trackUsage(state, handler, event) end
        local content, reasoning = handler:extractContentFromSSE(event)
        content, reasoning = state.response.parse(content, reasoning)
        trackSearch(state, event, sse)
        append(content, reasoning, sse)
        if not sse and event.done == true then finish() end
    end

    local function parseLine(line)
        if line:sub(1, 5) == "data:" then
            parseEvent(line:sub(6):match("^%s*(.-)%s*$"), true)
        elseif line:sub(1, 7) == "event: " or line:sub(1, 1) == ":" then
            return
        elseif line:sub(1, 1) == "{" then
            parseEvent(line, false)
        elseif line:sub(1, #PROTOCOL_NON_200) == PROTOCOL_NON_200 then
            local status = line:sub(#PROTOCOL_NON_200 + 1)
            if state.has_answer_content then
                finish(status)
            else
                state.non200 = true
                table.insert(state.result_buffer, "\n\n" .. status)
                finish()
            end
        elseif line:find("%S") then
            table.insert(state.result_buffer, line)
            logger.warn("Unrecognized line format:", line)
        end
    end

    return function(chunk)
        partial = partial .. chunk
        while not state.completed do
            local boundary = partial:find("[\r\n]")
            if not boundary then return false end
            local line = partial:sub(1, boundary - 1)
            local length = partial:sub(boundary, boundary + 1) == "\r\n" and 2 or 1
            partial = partial:sub(boundary + length)
            parseLine(line)
        end
        return true
    end
end
