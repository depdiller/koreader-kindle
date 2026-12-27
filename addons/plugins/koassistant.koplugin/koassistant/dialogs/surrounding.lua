-- Extract surrounding context for dictionary lookups
-- Uses KOReader's highlight API to get text before/after selection
-- @param ui: KOReader UI instance with highlight module
-- @param highlighted_text: The selected text
-- @param mode: "sentence" (default), "paragraph", or "characters"
-- @param char_count: Number of characters for "characters" mode (default 100)
-- @return string: Formatted context or empty string if unavailable
--
-- Hard cap: 2000 chars maximum to prevent use as book text extraction bypass.
-- This is context for disambiguation, not document extraction.
local SURROUNDING_CONTEXT_MAX_CHARS = 2000

-- string.sub operates on bytes, splitting multibyte UTF-8 chars
local UTF8_CHAR_PATTERN = '[%z\1-\127\194-\253][\128-\191]*'

local function utf8_first(str, n)
    local count = 0
    local byte_end = 0
    for uchar in str:gmatch(UTF8_CHAR_PATTERN) do
        count = count + 1
        if count > n then
            return str:sub(1, byte_end), true
        end
        byte_end = byte_end + #uchar
    end
    return str:sub(1, byte_end), false
end

local function utf8_last(str, n)
    local offsets = {}
    local count = 0
    local pos = 1
    for uchar in str:gmatch(UTF8_CHAR_PATTERN) do
        count = count + 1
        offsets[count] = pos
        pos = pos + #uchar
    end
    if count <= n then
        return str, false
    end
    return str:sub(offsets[count - n + 1]), true
end

local function extractSurroundingContext(ui, highlighted_text, mode, char_count)
    mode = mode or "sentence"

    -- "none" mode: don't extract any context, just return empty string
    if mode == "none" then
        return ""
    end

    char_count = char_count or 100
    -- Enforce hard cap: char_count per side, so halve the max for characters mode
    local max_per_side = math.floor(SURROUNDING_CONTEXT_MAX_CHARS / 2)
    if char_count > max_per_side then
        char_count = max_per_side
    end

    local prev_context, next_context = nil, nil

    -- Try to get context from KOReader's highlight module
    -- Note: This works for text that was selected (hold-select), but NOT for
    -- single word taps (dictionary popup). For word taps, no selection exists.
    if ui and ui.highlight and ui.highlight.getSelectedWordContext then
        -- Get plenty of words to cover our needs (50 words should be enough)
        prev_context, next_context = ui.highlight:getSelectedWordContext(50)
    end

    if not prev_context and not next_context then
        return ""  -- No context available
    end

    prev_context = prev_context or ""
    next_context = next_context or ""

    -- Mark the highlighted word with >>> <<< markers
    local word_marker = ">>>" .. (highlighted_text or "") .. "<<<"

    if mode == "characters" then
        -- Return fixed character count before/after
        local before, before_truncated = utf8_last(prev_context, char_count)
        local after, after_truncated = utf8_first(next_context, char_count)
        -- Add ellipsis if text was truncated
        if before_truncated then
            before = "..." .. before
        end
        if after_truncated then
            after = after .. "..."
        end
        return before .. " " .. word_marker .. " " .. after

    elseif mode == "paragraph" then
        -- Return full context with word marked, but enforce hard cap
        local before = prev_context
        local after = next_context
        -- Truncate each side to half the max
        before = utf8_last(before, max_per_side)
        after = utf8_first(after, max_per_side)
        -- Add ellipsis to indicate this is an excerpt
        if #before > 0 then
            before = "..." .. before
        end
        if #after > 0 then
            after = after .. "..."
        end
        return before .. " " .. word_marker .. " " .. after

    else  -- "sentence" mode (default)
        -- Try to find sentence boundaries
        -- Look for sentence-ending punctuation followed by space or end of string
        local function findSentenceStart(text)
            -- Search backwards for sentence end (.!?) followed by space
            local last_end = text:match(".*[%.!%?]%s+()") or 1
            return text:sub(last_end)
        end

        local function findSentenceEnd(text)
            -- Search forwards for sentence end (.!?)
            local end_pos = text:find("[%.!%?]%s") or text:find("[%.!%?]$")
            if end_pos then
                return text:sub(1, end_pos)
            end
            return text
        end

        local sentence_before = findSentenceStart(prev_context)
        local sentence_after = findSentenceEnd(next_context)

        -- If sentence parsing results in very little text, fall back to characters mode
        local result = sentence_before .. " " .. word_marker .. " " .. sentence_after
        if #result < 30 then  -- Adjusted threshold to account for marker
            -- Fall back to characters mode
            return extractSurroundingContext(ui, highlighted_text, "characters", char_count)
        end

        -- Add leading ellipsis if we trimmed the start
        if #sentence_before < #prev_context then
            result = "..." .. result
        end
        -- Add trailing ellipsis if we trimmed the end
        if #sentence_after < #next_context then
            result = result .. "..."
        end

        -- Enforce hard cap on sentence mode result
        local _truncated
        result, _truncated = utf8_first(result, SURROUNDING_CONTEXT_MAX_CHARS)
        if _truncated then
            result = result .. "..."
        end

        return result
    end
end

return extractSurroundingContext
