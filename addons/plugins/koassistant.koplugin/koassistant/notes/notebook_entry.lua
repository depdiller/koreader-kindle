local Entry = {}

-- Helper to extract just the user's additional input (follow-up question)
-- Returns nil if no additional input was provided
-- Handles both predefined actions ([Additional user input]) and Ask action ([User Question])
-- @param content string Raw user message content
-- @return string|nil The additional input text, or nil if none
local function extractAdditionalInput(content)
    if not content then return nil end
    -- Try both label formats:
    -- - [Additional user input] - used by predefined actions (ELI5, Explain, etc.)
    -- - [User Question] - used by Ask action
    local labels = {"%[Additional user input%]", "%[User Question%]"}
    for _idx, label in ipairs(labels) do
        local label_start, label_end = content:find(label)
        if label_start then
            local after_label = content:sub(label_end + 1)
            -- Trim leading/trailing whitespace (including newlines)
            local trimmed = after_label:match("^%s*(.-)%s*$")
            if trimmed and trimmed ~= "" then
                return trimmed
            end
        end
    end
    return nil
end

-- Helper to extract selected text from context message
-- Handles format: Selected text:\n"the actual text"
-- @param content string Raw context message content
-- @return string|nil The selected text, or nil if not found
local function extractSelectedText(content)
    if not content then return nil end
    -- Look for 'Selected text:' followed by quoted text on next line
    -- Pattern: Selected text:\n"..."
    local start_pos = content:find("Selected text:")
    if start_pos then
        local after_label = content:sub(start_pos + 14)  -- 14 = length of "Selected text:"
        -- Look for quoted text (handles both single line and multi-line)
        local quoted = after_label:match('^%s*"(.-)"')
        if quoted and quoted ~= "" then
            return quoted
        end
    end
    return nil
end

-- Select the original question and the most recent response.
function Entry.fromMessages(messages, highlighted_text, action_name, model_name)
    local context_user_message, response = nil, nil

    for _idx, msg in ipairs(messages) do
        if msg.role == "user" then
            -- Get the FIRST user message (context one) which contains [Additional user input]
            if not context_user_message then
                context_user_message = msg.content
            end
        elseif msg.role == "assistant" then
            -- Get the last assistant response
            response = msg.content
        end
    end
    local selected = highlighted_text
    if selected and (selected:match('^Book:%s*"') or selected:match('^From%s*"')) then
        selected = extractSelectedText(context_user_message)
    end
    return {
        follow_up = extractAdditionalInput(context_user_message),
        response = response or "",
        action_name = action_name,
        highlighted_text = selected,
        model_name = model_name,
    }
end

--- Content tiers:
---   - response: Just the AI response
---   - qa: Highlighted text + user input (if any) + response
---   - full_qa: Same as qa (no book info - notebooks are book-specific)
---
--- @param data table Entry data: action_name, highlighted_text, follow_up, response, model_name
--- @param page_info table Page info from getPageInfo()
--- @param content_format string "response" | "qa" | "full_qa" (default: "qa")
--- @return string entry The formatted markdown entry
function Entry.format(data, page_info, content_format)
    content_format = content_format or "qa"
    local parts = {}

    -- Line 1: Date and time (bold)
    table.insert(parts, "**[" .. page_info.timestamp .. "]**")
    table.insert(parts, "")  -- Blank line for markdown paragraph break

    -- Line 2: Page info and chapter (if available)
    local location_parts = {}
    if page_info.page then
        local page_str = "Page " .. page_info.page
        if page_info.progress then
            page_str = page_str .. " (" .. page_info.progress .. "%)"
        end
        table.insert(location_parts, page_str)
    end
    if page_info.chapter then
        table.insert(location_parts, page_info.chapter)
    end
    if #location_parts > 0 then
        table.insert(parts, table.concat(location_parts, " • "))
        table.insert(parts, "")  -- Blank line for markdown paragraph break
    end

    -- Line 3: Action name (bold) with optional model name
    local action_line = "**" .. (data.action_name or "KOAssistant Chat") .. "**"
    if data.model_name and data.model_name ~= "" then
        action_line = action_line .. " • " .. data.model_name
    end
    table.insert(parts, action_line)
    table.insert(parts, "")  -- Blank line before content

    -- Highlighted text as blockquote (qa and full_qa only)
    if content_format ~= "response" and data.highlighted_text and data.highlighted_text ~= "" then
        table.insert(parts, "**Highlighted:**")
        -- Convert newlines in highlighted text to blockquote continuation
        local quoted_text = "> " .. data.highlighted_text:gsub("\n", "\n> ")
        table.insert(parts, quoted_text)
        table.insert(parts, "")
    end

    -- User's additional input (only if provided)
    if content_format ~= "response" and data.follow_up and data.follow_up ~= "" then
        table.insert(parts, "**User:** " .. data.follow_up)
        table.insert(parts, "")
    end

    -- AI Response with label
    if data.response and data.response ~= "" then
        table.insert(parts, "**KOAssistant:**")
        table.insert(parts, data.response)
        table.insert(parts, "")
    end

    -- Entry separator
    table.insert(parts, "---")
    table.insert(parts, "")

    return table.concat(parts, "\n")
end

return Entry
