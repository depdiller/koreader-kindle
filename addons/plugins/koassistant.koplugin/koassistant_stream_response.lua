local Response = {}

function Response.providerError(event, encode)
    if type(event) ~= "table" then return end
    local err = event.error
    if type(err) == "table" then
        return tostring(err.message or err.type or err.code or encode(err))
    end
    if type(err) == "string" or type(err) == "number" then return tostring(err) end
end

function Response.partial(raw_result, interrupted, has_answer)
    if raw_result ~= "" and (interrupted or has_answer) then return raw_result end
end

function Response.new()
    -- State for <think> tag parsing (R1-style models: groq, together, fireworks, sambanova, ollama, perplexity)
    local think_tag_active = false   -- Currently inside <think> block
    local think_tag_checked = false  -- Already determined if response starts with <think>
    local think_tag_partial = ""     -- Buffer for a tag split across provider messages

    --- Process streamed content through <think> tag state machine.
    --- R1-style models (groq, together, fireworks, sambanova, ollama, perplexity)
    --- wrap reasoning in <think>...</think> inline in content. This splits
    --- that into separate reasoning and content streams.
    --- @param content string: Raw streamed content chunk
    --- @param reasoning string|nil: Reasoning already extracted by extractContentFromSSE
    --- @return string|nil content, string|nil reasoning
    local function processThinkTags(content, reasoning)
        -- Skip if provider already returned native reasoning (DeepSeek, Anthropic, Gemini, Z.AI)
        if reasoning then return content, reasoning end
        if type(content) ~= "string" or content == "" then return content, nil end

        if not think_tag_checked then
            -- Accumulate start of response to detect <think> prefix
            think_tag_partial = think_tag_partial .. content
            local trimmed = think_tag_partial:gsub("^%s+", "")
            if trimmed:match("^<[Tt]hink>") then
                -- Response starts with <think> — enter thinking mode
                think_tag_active = true
                think_tag_checked = true
                content = trimmed:gsub("^<[Tt]hink>", "")
                think_tag_partial = ""
            elseif ("<think>"):sub(1, #trimmed) ~= trimmed:gsub("^<T", "<t") then
                -- The initial text cannot be a partial opening tag.
                think_tag_checked = true
                content = think_tag_partial
                think_tag_partial = ""
                return content, nil  -- Normal content
            else
                -- Still accumulating (e.g., just "<" or "<th")
                return nil, nil
            end
        end

        if think_tag_active then
            content = think_tag_partial .. content
            think_tag_partial = ""
            local s, e = content:find("</[Tt]hink>")
            if s then
                think_tag_active = false
                local think_part = content:sub(1, s - 1)
                local content_part = content:sub(e + 1):gsub("^%s*\n?", "")
                return content_part, think_part
            end

            local closing_tag = "</think>"
            for length = math.min(#content, #closing_tag - 1), 1, -1 do
                local suffix = content:sub(-length)
                if suffix:gsub("^</T", "</t") == closing_tag:sub(1, length) then
                    think_tag_partial = suffix
                    return nil, content:sub(1, #content - length)
                end
            end
            return nil, content
        end

        return content, nil
    end

    local function flush(answers, reasoning, has_answer)
        if think_tag_partial ~= "" then
            if think_tag_active then
                table.insert(reasoning, think_tag_partial)
            else
                table.insert(answers, think_tag_partial)
                has_answer = has_answer or think_tag_partial:find("%S") ~= nil
            end
        end
        return table.concat(answers), has_answer
    end

    return { parse = processThinkTags, flush = flush }
end

return Response
