local util = require("util")
local Names = {}

--- Sanitize a string for use in filenames
-- @param str string Input string
-- @param max_len number Maximum length (default 30)
-- @return string Sanitized string safe for filenames
local function sanitizeForFilename(str, max_len)
    max_len = max_len or 30
    if not str or str == "" then
        return ""
    end

    -- Remove/replace problematic characters for filenames
    local safe = str:gsub("[/\\:*?\"<>|]", "_")
    -- Replace spaces with underscores
    safe = safe:gsub("%s+", "_")
    -- Collapse multiple consecutive underscores
    safe = safe:gsub("_+", "_")
    -- Remove leading/trailing underscores
    safe = safe:gsub("^_+", ""):gsub("_+$", "")

    -- Truncate if too long, try to break at underscore
    if #safe > max_len then
        safe = util.fixUtf8(safe:sub(1, max_len), "")
        -- Remove partial word if we cut mid-word
        local last_underscore = safe:match(".*()_")
        if last_underscore and last_underscore > (max_len / 2) then
            safe = safe:sub(1, last_underscore - 1)
        end
        -- Remove trailing underscores after truncation
        safe = safe:gsub("_+$", "")
    end

    return safe
end

--- Generate a safe filename from book title, chat title, and timestamp
-- @param book_title string|nil Book title (optional)
-- @param chat_title string|nil Chat display name (optional, e.g. "Explain", or user-renamed "My Analysis")
-- @param chat_timestamp number|nil Unix timestamp of chat (optional, uses current time if nil)
-- @param extension string File extension ("md" or "txt")
-- @param skip_book_title boolean|nil If true, omit book title from filename (for saving alongside book)
-- @return string Safe filename
-- Format: [book]_[chat_title]_[YYYYMMDD_HHMMSS].[ext]
-- Example: "The_Clear_Quran_Explain_20260131_123559.md"
-- Example (skip_book_title): "Explain_20260131_123559.md"
function Names.getFilename(book_title, chat_title, chat_timestamp, extension, skip_book_title)
    extension = extension or "md"
    local timestamp = os.date("%Y%m%d_%H%M%S", chat_timestamp)

    local safe_chat = sanitizeForFilename(chat_title, 25)

    -- Build filename parts
    local parts = {}
    -- Only include book title if not skipped (skip when saving alongside book)
    if not skip_book_title then
        local safe_book = sanitizeForFilename(book_title, 30)
        if safe_book ~= "" then
            table.insert(parts, safe_book)
        end
    end
    if safe_chat ~= "" then
        table.insert(parts, safe_chat)
    end
    table.insert(parts, timestamp)

    return table.concat(parts, "_") .. "." .. extension
end

--- Generate filename for cache export
-- @param book_title string|nil Book title
-- @param cache_type string Cache type: "xray", "summary", "analyze"
-- @param cache_timestamp number|nil Unix timestamp (optional, uses current time if nil)
-- @return string Safe filename with timestamp
function Names.getCacheFilename(book_title, cache_type, cache_timestamp)
    -- Cache type display names for filename
    local type_names = {
        xray = "X-Ray",
        section_xray = "Section-X-Ray",
        summary = "Summary",
        analyze = "Analysis",
        pinned = "Pinned Artifact",
    }
    local type_name = type_names[cache_type] or cache_type or "Cache"

    -- Sanitize book title (reuse existing logic)
    local safe_title = ""
    if book_title and book_title ~= "" then
        -- Remove/replace problematic characters for filenames
        safe_title = book_title:gsub('[<>:"/\\|?*]', "_")
        safe_title = safe_title:gsub("%s+", "_")
        -- Limit length
        if #safe_title > 30 then
            safe_title = safe_title:sub(1, 30)
        end
        safe_title = safe_title .. "_"
    end

    -- Timestamp
    local timestamp = os.date("%Y%m%d_%H%M%S", cache_timestamp)

    return safe_title .. type_name .. "_" .. timestamp .. ".md"
end

return Names
