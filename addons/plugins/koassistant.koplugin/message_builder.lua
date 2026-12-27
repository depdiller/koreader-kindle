--[[--
Shared message builder for KOAssistant.

This module is used by both the plugin (dialogs.lua) and the test framework (inspect.lua)
to ensure consistent message formatting.

@module message_builder
]]

local Constants = require("koassistant_constants")
local replace_placeholder = require("koassistant.transport.placeholder")
local newSources = require("koassistant.transport.message_sources")
local preparePrompt = require("koassistant.transport.message_prompt")
local addSections = require("koassistant.transport.message_sections")
local addCache = require("koassistant.transport.message_cache")
local appendContext = require("koassistant.transport.message_context")

local MessageBuilder = {}

-- Try to load logger, but make it optional for standalone testing
local logger
pcall(function()
    logger = require("logger")
end)

-- Try to load Templates for utility placeholder constants
local Templates
pcall(function()
    Templates = require("prompts/templates")
end)

local function log_warn(msg)
    if logger then
        logger.warn(msg)
    end
end

--- Build the complete user message from action prompt and context data.
-- @param params table with fields:
--   prompt: action object with prompt/template field
--   context: string ("highlight", "book", "general", "multi_book", etc.)
--   data: table with context data (highlighted_text, book_title, book_author, etc.)
--   system_prompt: string (only used when using_new_format is false)
--   domain_context: string (only used when using_new_format is false)
--   using_new_format: boolean (true = system/domain go in system array, not message)
--   templates_getter: function(template_name) returns template string (optional)
-- @return string the consolidated message
-- @return table verbatim book text included in the message
function MessageBuilder.build(params)
    local context = params.context or "general"
    local data = params.data or {}
    local system_prompt = params.system_prompt
    local domain_context = params.domain_context
    local using_new_format = params.using_new_format

    -- Validate context against known context types
    if context and not Constants.isValidContext(context) then
        log_warn("MessageBuilder: Invalid context '" .. tostring(context) .. "', using 'general' as fallback")
        context = "general"
    end

    if logger then
        logger.info("MessageBuilder.build: context=", context, "data.highlighted_text=", data.highlighted_text and #data.highlighted_text or "nil/empty")
        logger.info("MessageBuilder.build: data.book_metadata=", data.book_metadata and "present" or "nil", "data.book_title=", data.book_title or "nil")
        if data.book_metadata then
            logger.info("MessageBuilder.build: book_metadata.title=", data.book_metadata.title or "nil", "author=", data.book_metadata.author or "nil")
        end
    end

    local parts = {}

    -- Add domain context if provided (background knowledge about the topic area)
    -- Skip if using new format - domain will go in system array instead
    if not using_new_format and domain_context and domain_context ~= "" then
        table.insert(parts, "[Domain Context]")
        table.insert(parts, domain_context)
        table.insert(parts, "")
    end

    -- Add system prompt if provided
    -- Skip if using new format - system prompt will go in system array instead
    if not using_new_format and system_prompt then
        table.insert(parts, "[Instructions]")
        table.insert(parts, system_prompt)
        table.insert(parts, "")
    end

    local sources = newSources()
    local user_prompt = preparePrompt(params, data, Templates, log_warn, sources.insert)
    user_prompt = addSections(user_prompt, data, sources.insert, Templates, logger)
    user_prompt = addCache(user_prompt, data, sources.insert)
    appendContext(parts, context, user_prompt, data, sources, logger)

    return table.concat(parts, "\n"), sources.values
end

--- Substitute template variables in a prompt string.
-- Uses replace_placeholder (find+sub) to avoid gsub escaping issues
-- @param prompt_text string the prompt with placeholders
-- @param data table with values for substitution
-- @return string the prompt with placeholders replaced
function MessageBuilder.substituteVariables(prompt_text, data)
    local result = prompt_text

    -- Utility placeholders (conciseness/hallucination nudges)
    if Templates then
        result = replace_placeholder(result, "{conciseness_nudge}", Templates.CONCISENESS_NUDGE or "")
        local hallucination_text = (data.web_search_active and Templates.HALLUCINATION_NUDGE_WEB)
            or Templates.HALLUCINATION_NUDGE or ""
        result = replace_placeholder(result, "{hallucination_nudge}", hallucination_text)
        -- Text fallback nudge (always empty in preview since we don't have extraction data)
        result = replace_placeholder(result, "{text_fallback_nudge}", "")
        -- Highlight analysis nudge (always empty in preview since we don't have extraction data)
        result = replace_placeholder(result, "{highlight_analysis_nudge}", "")
        -- Document context (always empty in preview since we don't have extraction/source data)
        result = replace_placeholder(result, "{document_context_section}", "")
    end

    -- Common substitutions
    if data.translation_language then
        result = replace_placeholder(result, "{translation_language}", data.translation_language)
    end
    if data.dictionary_language then
        result = replace_placeholder(result, "{dictionary_language}", data.dictionary_language)
    end
    if data.context then
        result = replace_placeholder(result, "{context}", data.context)
    end
    if data.title then
        result = replace_placeholder(result, "{title}", data.title)
    end
    if data.author then
        result = replace_placeholder(result, "{author}", data.author)
    end
    if data.author_clause then
        result = replace_placeholder(result, "{author_clause}", data.author_clause)
    end
    if data.doi_clause then
        result = replace_placeholder(result, "{doi_clause}", data.doi_clause)
    end
    if data.highlighted_text then
        result = replace_placeholder(result, "{highlighted_text}", data.highlighted_text)
    end
    if data.count then
        result = replace_placeholder(result, "{count}", tostring(data.count))
    end
    if data.books_list then
        result = replace_placeholder(result, "{books_list}", data.books_list)
    end

    -- Context extraction placeholders (from koassistant_context_extractor)
    if data.reading_progress then
        result = replace_placeholder(result, "{reading_progress}", data.reading_progress)
    end
    if data.progress_decimal then
        result = replace_placeholder(result, "{progress_decimal}", data.progress_decimal)
    end

    result = addSections(result, data, replace_placeholder, Templates, nil, true)
    return addCache(result, data, replace_placeholder, true)
end

return MessageBuilder
