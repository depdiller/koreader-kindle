local MD = require("apps/filemanager/lib/md")
local preprocessMarkdownTables = require("koassistant.viewer.tables")
local protectMarkdownCode = require("koassistant.viewer.code")

-- Auto-linkify plain URLs that aren't already part of markdown links
-- Converts https://example.com to [https://example.com](https://example.com)
-- Also handles www.example.com (adds https://)
local function autoLinkUrls(text)
    if not text then return text end

    -- Step 1: Protect existing markdown links by storing them
    local links = {}
    local link_count = 0
    local result = text:gsub("%[([^%]]+)%]%(([^%)]+)%)", function(link_text, url)
        link_count = link_count + 1
        local placeholder = "XURLLINKX" .. link_count .. "XURLLINKX"
        links[link_count] = "[" .. link_text .. "](" .. url .. ")"
        return placeholder
    end)

    -- Step 2: Convert http:// and https:// URLs to markdown links
    result = result:gsub("(https?://[%w%-%./_~:?#@!$&'*+,;=%%]+)", function(url)
        -- Clean trailing punctuation
        local clean_url = url:gsub("[.,;:!?)]+$", "")
        local trailing = url:sub(#clean_url + 1)
        return "[" .. clean_url .. "](" .. clean_url .. ")" .. trailing
    end)

    -- Step 3: Convert www. URLs (need to check they're not already converted)
    -- Only match www. that isn't preceded by :// (to avoid matching https://www.)
    result = result:gsub("([^/])(www%.[%w%-%./_~:?#@!$&'*+,;=%%]+)", function(prefix, url)
        local clean_url = url:gsub("[.,;:!?)]+$", "")
        local trailing = url:sub(#clean_url + 1)
        return prefix .. "[" .. clean_url .. "](https://" .. clean_url .. ")" .. trailing
    end)
    -- Handle www. at very start of text
    if result:match("^www%.") then
        result = result:gsub("^(www%.[%w%-%./_~:?#@!$&'*+,;=%%]+)", function(url)
            local clean_url = url:gsub("[.,;:!?)]+$", "")
            local trailing = url:sub(#clean_url + 1)
            return "[" .. clean_url .. "](https://" .. clean_url .. ")" .. trailing
        end)
    end

    -- Step 4: Restore the protected markdown links
    for i = 1, link_count do
        local placeholder = "XURLLINKX" .. i .. "XURLLINKX"
        result = result:gsub(placeholder, function() return links[i] end)
    end

    return result
end

-- Pre-process brackets to prevent them being rendered as links
-- Square brackets in markdown can be interpreted as link references
local function preprocessBrackets(text)
    if not text then return text end

    -- Strategy: Preserve real markdown links [text](url) but escape other brackets
    -- Real links have the pattern: [text](url) where url starts with http/https/mailto/# or is a relative path

    -- First, temporarily replace real markdown links with placeholders
    local links = {}
    local link_count = 0

    -- Match [text](url) pattern - url can be http, https, mailto, #anchor, or relative path
    local protected_text = text:gsub("%[([^%]]+)%]%(([^%)]+)%)", function(link_text, url)
        link_count = link_count + 1
        local placeholder = "XMDLINKX" .. link_count .. "XMDLINKX"
        links[link_count] = "[" .. link_text .. "](" .. url .. ")"
        return placeholder
    end)

    -- Now escape all remaining square brackets to HTML entities
    protected_text = protected_text:gsub("%[", "&#91;")
    protected_text = protected_text:gsub("%]", "&#93;")

    -- Restore the real links from placeholders
    for i = 1, link_count do
        local placeholder = "XMDLINKX" .. i .. "XMDLINKX"
        protected_text = protected_text:gsub(placeholder, function() return links[i] end)
    end

    return protected_text
end

local function renderMarkdown(text)
    local protected, restore_code = protectMarkdownCode(text or "", function(code, fence, marker)
        local escaped = code:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;")
        return escaped, fence and ("~~~" .. marker .. "~~~") or ("`" .. marker .. "`")
    end)
    local preprocessed = preprocessMarkdownTables(preprocessBrackets(autoLinkUrls(protected)))
    -- luamd emits code bodies as raw HTML. Restore escaped, unmodified code only
    -- after parsing, with block boundaries and indentation left to the HTML widget.
    preprocessed = preprocessed:gsub("~~~(KOASSISTANTCODEPLACEHOLDERX*%d+KOASSISTANTCODEPLACEHOLDERX*)~~~",
        "```\n%1\n```")
    local html, err = MD(preprocessed, {})
    return html and restore_code(html), err
end

return renderMarkdown
