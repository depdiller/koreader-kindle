local Text = require("koassistant.transport.response_text")
local extractThinkTags = Text.extractThinkTags
local formatCitations = Text.formatCitations

local function tagged(response)
    if response.error then
        return false, response.error.message or response.error.type or "Unknown error"
    end
    if response.choices and response.choices[1] and response.choices[1].message then
        local content = response.choices[1].message.content
        -- Extract <think> tags from R1 models
        local clean_content, reasoning = extractThinkTags(content)
        return true, clean_content, reasoning
    end
    return false, "Unexpected response format"
end

local function reasoningField(response)
    if response.error then
        return false, response.error.message or response.error.type or "Unknown error"
    end
    if response.choices and response.choices[1] and response.choices[1].message then
        local message = response.choices[1].message
        -- Passive extraction: Qwen thinking models return reasoning_content
        local reasoning = message.reasoning_content
        return true, message.content, reasoning
    end
    return false, "Unexpected response format"
end

return function(ResponseParser)
    return {
        groq = tagged,
        together = tagged,
        fireworks = tagged,
        sambanova = tagged,
        qwen = reasoningField,
        kimi = reasoningField,
        doubao = reasoningField,
        deepseek = function(response)
            -- Check for error response
            if response.error then
                return false, response.error.message or response.error.type or "Unknown error"
            end

            if response.choices and response.choices[1] and response.choices[1].message then
                local message = response.choices[1].message
                local content = message.content
                local reasoning = message.reasoning_content  -- DeepSeek reasoner returns this
                -- Check for truncation
                local finish_reason = response.choices[1].finish_reason
                if content and content ~= "" and finish_reason == "length" then
                    content = content .. ResponseParser.TRUNCATION_NOTICE
                end
                return true, content, reasoning
            end
            return false, "Unexpected response format"
        end,

        mistral = function(response)
            if response.error then
                return false, response.error.message or response.error.type or "Unknown error"
            end
            if response.choices and response.choices[1] and response.choices[1].message then
                local message = response.choices[1].message
                local content = message.content
                -- Magistral models return structured content blocks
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
                            end
                        end
                    end
                    local text = table.concat(text_parts, "\n")
                    local thinking = #think_parts > 0 and table.concat(think_parts, "\n") or nil
                    return true, text, thinking
                end
                return true, content  -- Non-Magistral models return string
            end
            return false, "Unexpected response format"
        end,

        xai = function(response)
            if response.error then
                return false, response.error.message or response.error.type or "Unknown error"
            end
            if response.choices and response.choices[1] and response.choices[1].message then
                local message = response.choices[1].message
                local content = message.content

                -- Check for live_search tool usage in tool_calls (xAI's web search)
                local web_search_used = nil
                if message.tool_calls then
                    for _, tool_call in ipairs(message.tool_calls) do
                        -- xAI uses "live_search" type (not "web_search")
                        if tool_call.type == "live_search" or tool_call.type == "web_search" or
                           (tool_call["function"] and tool_call["function"].name == "live_search") then
                            web_search_used = true
                            break
                        end
                    end
                end

                -- xAI returns reasoning_content for grok-3-mini
                local reasoning = message.reasoning_content
                return true, content, reasoning, web_search_used
            end
            return false, "Unexpected response format"
        end,

        openrouter = function(response)
            if response.error then
                return false, response.error.message or response.error.type or "Unknown error"
            end
            if response.choices and response.choices[1] and response.choices[1].message then
                local message = response.choices[1].message
                local content = message.content

                -- Check for web search usage via annotations (OpenRouter uses Exa search)
                -- When :online suffix is used, response includes annotations with url_citation type
                local web_search_used = nil
                if message.annotations then
                    for _, annotation in ipairs(message.annotations) do
                        if annotation.type == "url_citation" then
                            web_search_used = true
                            break
                        end
                    end
                end

                -- OpenRouter normalizes reasoning to message.reasoning field
                local reasoning = message.reasoning
                return true, content, reasoning, web_search_used
            end
            return false, "Unexpected response format"
        end,

        zai = function(response)
            if response.error then
                return false, response.error.message or response.error.type or "Unknown error"
            end
            if response.choices and response.choices[1] and response.choices[1].message then
                local message = response.choices[1].message
                local content = message.content
                local reasoning = message.reasoning_content  -- GLM-4.5+ returns this
                -- Check for truncation
                local finish_reason = response.choices[1].finish_reason
                if content and content ~= "" and finish_reason == "length" then
                    content = content .. ResponseParser.TRUNCATION_NOTICE
                end
                -- Check for web search usage (top-level array in Z.AI responses)
                local web_search_used = nil
                if response.web_search and #response.web_search > 0 then
                    web_search_used = true
                end
                return true, content, reasoning, web_search_used
            end
            return false, "Unexpected response format"
        end,

        perplexity = function(response)
            if response.error then
                return false, response.error.message or response.error.type or "Unknown error"
            end
            if response.choices and response.choices[1] and response.choices[1].message then
                local content = response.choices[1].message.content
                -- Extract <think> tags from reasoning models (sonar-reasoning-pro)
                local reasoning = nil
                if content then
                    content, reasoning = extractThinkTags(content)
                end
                -- Check for truncation
                local finish_reason = response.choices[1].finish_reason
                if content and content ~= "" and finish_reason == "length" then
                    content = content .. ResponseParser.TRUNCATION_NOTICE
                end
                -- Append citation footnotes (Perplexity returns citations as top-level array)
                if content and response.citations then
                    content = content .. formatCitations(response.citations)
                end
                -- Perplexity always searches the web — every response is web-grounded
                return true, content, reasoning, true
            end
            return false, "Unexpected response format"
        end
    }
end
