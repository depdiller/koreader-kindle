local replace_placeholder = require("koassistant.transport.placeholder")

local function renderXray(cache_text)
    local XrayParser = require("koassistant_xray_parser")
    if XrayParser.isJSON(cache_text) then
        local parsed = XrayParser.parse(cache_text)
        if parsed then
            cache_text = XrayParser.renderToMarkdown(parsed, "", "")
        end
    end
    return cache_text
end

return function(user_prompt, data, insertSource, preview)
    -- Cache-related placeholders (for X-Ray/Recap incremental updates)
    -- {cached_result} - the previous AI response
    if data.cached_result then
        user_prompt = replace_placeholder(user_prompt, "{cached_result}", data.cached_result)
    end
    -- {cached_progress} - formatted progress when cached (e.g., "30%")
    if data.cached_progress then
        user_prompt = replace_placeholder(user_prompt, "{cached_progress}", data.cached_progress)
    end
    -- {incremental_book_text_section} - text from cached position to current, with label
    local incremental_section = ""
    if data.incremental_book_text and data.incremental_book_text ~= "" then
        incremental_section = "New content since your last analysis:\n" .. data.incremental_book_text
    end
    user_prompt = insertSource(user_prompt, "{incremental_book_text_section}", incremental_section, "book",
            data.incremental_book_text)
    -- Raw placeholder (for custom prompts that want their own labels)
    if data.incremental_book_text then
        user_prompt = insertSource(user_prompt, "{incremental_book_text}", data.incremental_book_text, "book", data.incremental_book_text)
    end
    -- {entity_index} - compact listing of existing entity names for merge-based updates
    local entity_index_section = ""
    if data.entity_index and data.entity_index ~= "" then
        entity_index_section = "Existing entities in previous analysis:\n" .. data.entity_index
    end
    user_prompt = replace_placeholder(user_prompt, "{entity_index}", entity_index_section)

    -- Document cache placeholders (cached AI responses from previous X-Ray/Summary)
    -- {xray_cache_section} - previous X-Ray with progress label
    -- If the cache is structured JSON, render to markdown so other actions receive readable text
    local xray_cache_section = ""
    if data.xray_cache and data.xray_cache ~= "" then
        local cache_text = preview and data.xray_cache or renderXray(data.xray_cache)
        local label = "Previous X-Ray"
        if data.xray_cache_progress then
            label = label .. " (as of " .. data.xray_cache_progress .. ")"
        end
        xray_cache_section = label .. ":\n" .. cache_text
    end
    user_prompt = replace_placeholder(user_prompt, "{xray_cache_section}", xray_cache_section)
    -- Raw placeholder (preserves original format - JSON or markdown)
    if data.xray_cache then
        user_prompt = replace_placeholder(user_prompt, "{xray_cache}", data.xray_cache)
    end

    -- {analyze_cache_section} - previous full document analysis
    local analyze_cache_section = ""
    if data.analyze_cache and data.analyze_cache ~= "" then
        analyze_cache_section = "Document analysis:\n" .. data.analyze_cache
    end
    user_prompt = replace_placeholder(user_prompt, "{analyze_cache_section}", analyze_cache_section)
    -- Raw placeholder
    if data.analyze_cache then
        user_prompt = replace_placeholder(user_prompt, "{analyze_cache}", data.analyze_cache)
    end

    -- {summary_cache_section} - previous full document summary
    local summary_cache_section = ""
    if data.summary_cache and data.summary_cache ~= "" then
        summary_cache_section = "Document summary:\n" .. data.summary_cache
    end
    user_prompt = insertSource(user_prompt, "{summary_cache_section}", summary_cache_section, "summary", data.summary_cache)
    -- Raw placeholder
    if data.summary_cache then
        user_prompt = insertSource(user_prompt, "{summary_cache}", data.summary_cache, "summary", data.summary_cache)
    end

    return user_prompt
end
