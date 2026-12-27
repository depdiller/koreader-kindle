local Search = require("koassistant.transport.web_search")
-- Provider event shapes, independent of the UI and transport framing.
local StreamHandler = {}

--- Check if an SSE event indicates the response was truncated (max tokens)
--- @param event table: Parsed JSON event
--- @return boolean truncated
function StreamHandler:checkIfTruncated(event)
    -- OpenAI/DeepSeek format: finish_reason = "length"
    local choice = event.choices and event.choices[1]
    if choice and choice.finish_reason == "length" then
        return true
    end

    -- Anthropic format: message_stop event with stop_reason = "max_tokens"
    if event.type == "message_stop" or event.type == "message_delta" then
        if event.delta and event.delta.stop_reason == "max_tokens" then
            return true
        end
    end

    -- Gemini format: finishReason = "MAX_TOKENS"
    local gemini_candidate = event.candidates and event.candidates[1]
    if gemini_candidate and gemini_candidate.finishReason == "MAX_TOKENS" then
        return true
    end

    return false
end

local function choiceDelta(delta)
    if Search.isSearchDelta(delta) then return "__WEB_SEARCH_START__", nil end

    -- DeepSeek/OpenRouter: reasoning_content or reasoning comes alongside regular content
    local reasoning = delta.reasoning_content or delta.reasoning
    local content = delta.content

    -- Handle structured content blocks (Mistral Magistral)
    if type(content) == "table" then
        local text_parts, think_parts = {}, {}
        for _idx, block in ipairs(content) do
            if type(block) == "table" then
                if block.type == "thinking" and block.thinking then
                    for _j, t in ipairs(block.thinking) do
                        if t.text then table.insert(think_parts, t.text) end
                    end
                elseif block.type == "text" and block.text then
                    table.insert(text_parts, block.text)
                elseif block.text then
                    table.insert(text_parts, block.text)
                end
            end
        end
        content = #text_parts > 0 and table.concat(text_parts) or nil
        local think = #think_parts > 0 and table.concat(think_parts) or nil
        if content or think then return content, think end
    end

    if reasoning or content then
        return content, reasoning
    end
end

local function geminiParts(gemini_candidate)
    local parts = gemini_candidate.content and gemini_candidate.content.parts

    if Search.waitingForResults(gemini_candidate, parts) then
        return "__WEB_SEARCH_START__", nil
    end

    if parts then
        local content_text = nil
        local reasoning_text = nil

        for _idx, part in ipairs(parts) do
            if part.text then
                if part.thought then
                    -- Thinking/reasoning part
                    reasoning_text = (reasoning_text or "") .. part.text
                else
                    -- Regular content part
                    content_text = (content_text or "") .. part.text
                end
            end
        end

        if content_text or reasoning_text then
            return content_text, reasoning_text
        end
    end
end

--- Extract content from SSE event based on provider format
--- @param event table: Parsed JSON event
--- @return string|nil content, string|nil reasoning_content
--- Returns: (content, nil) for regular content
---          (nil, reasoning) for reasoning-only chunks
---          (content, reasoning) if both present in same event
function StreamHandler:extractContentFromSSE(event)
    -- OpenAI/DeepSeek/xAI format: choices[0].delta.content
    local choice = event.choices and event.choices[1]
    if choice then
        -- Check for actual stop reasons (not just truthy - JSON null can be truthy in some parsers)
        local finish = choice.finish_reason
        if finish and type(finish) == "string" and finish ~= "" then
            return nil, nil
        end
        local delta = choice.delta
        if delta then
            local content, reasoning = choiceDelta(delta)
            if content or reasoning then return content, reasoning end
        end
    end

    -- Anthropic format: Check for thinking block start (no content yet, just marker)
    if event.type == "content_block_start" and event.content_block then
        if event.content_block.type == "thinking" then
            -- Initial thinking text might be in the block
            local text = event.content_block.thinking
            return nil, text  -- May be nil, that's okay
        end
        -- Web search tool use indicator
        -- Note: Anthropic uses "server_tool_use" for built-in tools like web_search,
        -- and "tool_use" for user-defined tools
        local block_type = event.content_block.type
        if block_type == "tool_use" or block_type == "server_tool_use" then
            if event.content_block.name == "web_search" then
                return "__WEB_SEARCH_START__", nil
            end
        end
    end

    -- Anthropic format: delta.text or delta.thinking
    local anthropic_delta = event.delta
    if anthropic_delta then
        if anthropic_delta.thinking then
            -- This is thinking/reasoning content
            return nil, anthropic_delta.thinking
        end
        if anthropic_delta.text then
            return anthropic_delta.text, nil
        end
    end

    -- Anthropic message event: content[0].text or content[0].thinking
    local anthropic_content = event.content and event.content[1]
    if anthropic_content then
        if anthropic_content.type == "thinking" and anthropic_content.thinking then
            return nil, anthropic_content.thinking
        end
        if anthropic_content.text then
            return anthropic_content.text, nil
        end
    end

    -- Gemini format: candidates[0].content.parts[0].text
    -- Parts with thought=true are thinking/reasoning
    local gemini_candidate = event.candidates and event.candidates[1]
    if gemini_candidate then
        local content, reasoning = geminiParts(gemini_candidate)
        if content or reasoning then return content, reasoning end
    end

    -- Ollama format: message.content (NDJSON streaming)
    local ollama_message = event.message
    if ollama_message and ollama_message.content then
        return ollama_message.content, nil
    end

    return nil, nil
end

return StreamHandler
