local Titles = {}

-- Get a title suggestion based on the first user message
function Titles:getSuggestedTitle()
    -- Truncate and clean text for title use
    local function truncate(text, max)
        max = max or 40
        local clean = text:sub(1, max):gsub("\n", " "):gsub("^%s*(.-)%s*$", "%1")
        return #text > max and (clean .. "...") or clean
    end

    -- Build action prefix (e.g. "Explain - ")
    local action_prefix = ""
    if self.prompt_action then
        action_prefix = self.prompt_action .. " - "
    end

    -- Priority 1: Use stored source data (set at chat creation time)
    -- This avoids fragile regex extraction from message content, which breaks
    -- when templates embed {highlighted_text} directly (no "Selected text:" label)
    if self.prompt_action then
        -- Action chats: highlight is most identifying, then user's additional input
        if self.source_highlight and self.source_highlight ~= "" then
            return action_prefix .. truncate(self.source_highlight)
        end
        if self.source_input and self.source_input ~= "" then
            return action_prefix .. truncate(self.source_input)
        end
    else
        -- Send chats (no action): user question is most identifying, then highlight
        if self.source_input and self.source_input ~= "" then
            return truncate(self.source_input)
        end
        if self.source_highlight and self.source_highlight ~= "" then
            return truncate(self.source_highlight)
        end
    end

    -- Priority 2: Regex extraction from message content (legacy/continued chats)
    local highlighted_text = nil

    for _, msg in ipairs(self.messages) do
        if msg.role == self.ROLES.USER then
            -- Check if this is a consolidated message with sections
            if msg.content:match("%[Context%]") or msg.content:match("Highlighted text:") then
                local highlight_match = msg.content:match("Highlighted text:%s*\n?\"([^\"]+)\"")
                if not highlight_match then
                    highlight_match = msg.content:match("Selected text:%s*\n?\"([^\"]+)\"")
                end
                if highlight_match then
                    highlighted_text = highlight_match
                end
            end

            -- If we still don't have highlighted text, check for [Request] section
            if not highlighted_text and not msg.is_context then
                local request_match = msg.content:match("%[Request%]%s*\n([^\n]+)")
                if request_match then
                    return action_prefix .. truncate(request_match)
                end
            end
        end
    end

    if highlighted_text then
        return action_prefix .. truncate(highlighted_text)
    end

    -- Priority 3: First actual user message/question
    for _, msg in ipairs(self.messages) do
        if msg.role == self.ROLES.USER and not msg.is_context then
            local content = msg.content
            local user_part = content:match("%[User Question%]%s*\n([^\n]+)") or
                            content:match("%[Additional user input%]%s*\n([^\n]+)") or
                            content

            local first_words = truncate(user_part)

            -- Don't return generic phrases
            if first_words ~= "I have a question for you." and first_words ~= "" then
                return action_prefix .. first_words
            end
        end
    end

    -- Ultimate fallback: just the action name (e.g. "Discussion Questions"), or "Chat"
    return self.prompt_action or "Chat"
end

--- Suggest a name for pinning the last AI response as an artifact.
--- Tries the first meaningful line of the response (better for pin naming),
--- then falls back to getSuggestedTitle().
function Titles:getPinTitle()
    -- Try first meaningful line from last AI response
    for i = #self.messages, 1, -1 do
        if self.messages[i].role == self.ROLES.ASSISTANT then
            local content = self.messages[i].content or ""
            -- Find first non-empty line, strip markdown heading markers
            for line in content:gmatch("[^\n]+") do
                local clean = line:gsub("^#+%s*", ""):gsub("^%s+", ""):gsub("%s+$", "")
                -- Skip empty, very short, or markdown-only lines (e.g., "---", "***")
                if #clean > 3 and not clean:match("^[-*_=]+$") then
                    local max = 50
                    local action_prefix = self.prompt_action and (self.prompt_action .. " - ") or ""
                    if #clean > max then
                        clean = clean:sub(1, max) .. "..."
                    end
                    return action_prefix .. clean
                end
            end
            break
        end
    end
    return self:getSuggestedTitle()
end

return Titles
