-- Helper to extract <think> tags from content (used by inference providers hosting R1)
local function extractThinkTags(content)
    if not content or type(content) ~= "string" then
        return content, nil
    end
    -- Match <think>...</think> tags (case insensitive, handles newlines)
    local thinking = content:match("<[Tt]hink>(.-)</[Tt]hink>")
    if thinking then
        -- Remove the tags from the content
        local clean = content:gsub("<[Tt]hink>.-</[Tt]hink>", "")
        -- Clean up leading/trailing whitespace
        clean = clean:gsub("^%s+", ""):gsub("%s+$", "")
        return clean, thinking
    end
    return content, nil
end

-- Format Perplexity citations as clickable footnotes
-- @param citations table: Array of URL strings from Perplexity response
-- @return string: Formatted sources section (or empty string if no citations)
local function formatCitations(citations)
    if not citations or type(citations) ~= "table" or #citations == 0 then
        return ""
    end
    local parts = {}
    for i, url in ipairs(citations) do
        if type(url) == "string" and url ~= "" then
            -- Sanitize URL: strip whitespace (API artifacts break markdown links)
            url = url:gsub("%s", "")
            -- Extract domain for readable link text
            local domain = url:match("^https?://([^/]+)") or url
            -- Remove www. prefix for cleaner display
            domain = domain:gsub("^www%.", "")
            table.insert(parts, string.format("- [%d] [%s](%s)", i, domain, url))
        end
    end
    if #parts == 0 then
        return ""
    end
    -- Markdown list items are block-level — guaranteed separate lines in any renderer
    return "\n\n---\n**Sources:**\n\n" .. table.concat(parts, "\n")
end

return { extractThinkTags = extractThinkTags, formatCitations = formatCitations }
