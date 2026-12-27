local appendDebug = require("koassistant.storage.messages.debug")

local Display = {}

function Display:createResultText(highlightedText, config)
    local result = {}

    -- Show cache notice if this response was generated from cached data
    -- This must be first so it appears at the top and persists through debug toggle
    if self.used_cache and self.cached_progress then
        table.insert(result, string.format("*Updated from %s cache*\n\n---\n\n", self.cached_progress))
    end

    -- Show book text truncation notice if extraction was limited
    -- Helps user understand why AI might not know about earlier content
    if self.book_text_truncated then
        local start_pct = self.book_text_coverage_start or 0
        local end_pct = self.book_text_coverage_end or 0
        table.insert(result, string.format(
            "*Book text truncated (~%d%%–%d%% coverage). Increase limit in Advanced Settings → Book Text Extraction. You can also use Hidden Flows to exclude irrelevant content, or focus on a specific section.*\n\n---\n\n",
            start_pct, end_pct))
    end

    -- Show unavailable data notice if action requested data but didn't receive it
    if self.unavailable_data and #self.unavailable_data > 0 then
        local items = table.concat(self.unavailable_data, ", ")
        table.insert(result, string.format(
            "*Response generated without: %s*\n\n---\n\n", items))
    end

    -- Show launch context header if this is a general chat launched from a book
    if self.launch_context and self.launch_context.title then
        local launch_note = "[Launched from: " .. self.launch_context.title
        if self.launch_context.author then
            launch_note = launch_note .. " by " .. self.launch_context.author
        end
        launch_note = launch_note .. "]\n\n"
        table.insert(result, launch_note)
    end

    -- Check if we should show the highlighted text
    local should_hide = config and config.features and (
        config.features._assistant_passage_preview or config.features.hide_highlighted_text or
        (config.features.hide_long_highlights and highlightedText and
         string.len(highlightedText) > (config.features.long_highlight_threshold or 280))
    )

    if not should_hide and highlightedText and highlightedText ~= "" then
        -- Check context type and use appropriate label
        local is_book = config and config.features and config.features.is_book_context
        local is_multi = config and config.features and config.features.is_multi_book_context
        -- Detect book context from content when flag isn't set (e.g., continued from history)
        if not is_book and not is_multi and (highlightedText:match("^Title:") or highlightedText:match("^Book:")) then
            is_book = true
        end
        if is_book then
            -- Book context: self-describing string (Title: ... Author: ...)
            table.insert(result, highlightedText .. "\n\n")
        elseif is_multi then
            -- Multiple books selected
            table.insert(result, "Selected books:\n" .. highlightedText .. "\n\n")
        else
            -- Default: highlighted text from reader
            table.insert(result, "Highlighted text: \"" .. highlightedText .. "\"\n\n")
        end
    end

    -- Debug display: show messages sent to AI (controlled by show_debug_in_chat, independent of console debug)
    if config and config.features and config.features.show_debug_in_chat then
        appendDebug(result, self, config)
    end

    -- Check if reasoning indicator should be shown in chat
    -- Controlled by show_reasoning_indicator setting (default: true)
    local show_reasoning_indicator = config and config.features and config.features.show_reasoning_indicator
    if show_reasoning_indicator == nil then show_reasoning_indicator = true end  -- Default to showing indicator

    -- Check if web search indicator should be shown in chat
    -- Controlled by show_web_search_indicator setting (default: true)
    local show_web_search_indicator = config and config.features and config.features.show_web_search_indicator
    if show_web_search_indicator == nil then show_web_search_indicator = true end  -- Default to showing indicator

    -- Show conversation (non-context messages)
    -- In compact mode (dictionary lookups), hide prefixes for cleaner display
    local hide_prefixes = config and config.features and (config.features.compact_view or config.features.dictionary_view)
    local added_first_message = false
    for i = 2, #self.messages do
        if not self.messages[i].is_context then
            local msg = self.messages[i]

            -- Add separator between messages (renders as <hr> in markdown, --- in plain text)
            if added_first_message then
                table.insert(result, "---\n\n")
            end
            added_first_message = true

            local prefix = ""
            if not hide_prefixes then
                -- Paragraph break after label (works in both markdown and plain text)
                prefix = msg.role == self.ROLES.USER and "▶ User:\n\n" or "◉ KOAssistant:\n\n"
            end

            -- If this is an assistant message with reasoning, show indicator
            -- msg.reasoning can be:
            --   string: actual reasoning content (Anthropic, DeepSeek, Gemini - non-streaming)
            --   true: reasoning detected but not captured (streaming mode)
            --   { _requested = true, effort = "..." }: requested but API doesn't expose (OpenAI)
            -- Note: Full reasoning content is viewable via "Show Reasoning" button in ChatGPTViewer
            if show_reasoning_indicator and msg.role == self.ROLES.ASSISTANT and msg.reasoning then
                if type(msg.reasoning) == "table" and msg.reasoning._requested then
                    -- OpenAI: reasoning was requested but API doesn't expose content
                    local effort = msg.reasoning.effort and (" (" .. msg.reasoning.effort .. ")") or ""
                    table.insert(result, "*[Reasoning requested" .. effort .. "]*\n\n")
                else
                    -- Reasoning confirmed (content may or may not be captured)
                    table.insert(result, "*[Reasoning/Thinking was used]*\n\n")
                end
            end

            -- If this is an assistant message with web search used, show indicator
            if show_web_search_indicator and msg.role == self.ROLES.ASSISTANT and msg.web_search_used then
                table.insert(result, "*[Web search was used]*\n\n")
            end

            table.insert(result, prefix .. (msg.display_content or msg.content) .. "\n\n")
        end
    end

    return table.concat(result)
end

--- Create formatted text for translate view
-- Shows original text and translation with minimal markers (▶ and ◉)
-- @param highlighted_text string The original highlighted text
-- @param hide_quote boolean Whether to hide the original text
-- @return string Formatted text for display
function Display:createTranslateViewText(highlighted_text, hide_quote)
    local result = {}

    -- Show original with User marker (unless hidden)
    if not hide_quote and highlighted_text and highlighted_text ~= "" then
        table.insert(result, "▶ " .. highlighted_text .. "\n\n")
        table.insert(result, "---\n\n")
    end

    -- Show translation with KOAssistant marker
    for _idx, msg in ipairs(self.messages) do
        if msg.role == self.ROLES.ASSISTANT then
            table.insert(result, "◉ " .. msg.content .. "\n\n")
        end
    end

    return table.concat(result)
end

return Display
