local replace_placeholder = require("koassistant.transport.placeholder")

-- Preview uses immediate substitution. During a request the caller tracks
-- provenance and defers book text so it cannot expand other placeholders.
local function documentSections(user_prompt, data, insertSource, Templates, logger, preview)
    local book_text_section = ""
    if data.book_text and data.book_text ~= "" then
        book_text_section = "Book content so far:\n" .. data.book_text
    end
    if logger then
        logger.info("MessageBuilder: book_text_section len=", #book_text_section)
    end
    user_prompt = insertSource(user_prompt, "{book_text_section}", book_text_section, "book",
            data.book_text)

    -- {highlights_section} - includes "My highlights so far:\n" label
    local highlights_section = ""
    if data.highlights and data.highlights ~= "" then
        highlights_section = "My highlights so far:\n" .. data.highlights
    end
    if logger then
        logger.info("MessageBuilder: highlights_section len=", #highlights_section)
    end
    user_prompt = insertSource(user_prompt, "{highlights_section}", highlights_section, "highlights", data.highlights)

    -- {annotations_section} - adaptive label based on degradation state
    -- Full annotations: "My annotations:" / Degraded to highlights: "My highlights so far:"
    local annotation_source = not preview and data._annotations_degraded and "highlights" or "annotations"
    local annotations_section = ""
    if data.annotations and data.annotations ~= "" then
        if not preview and data._annotations_degraded then
            annotations_section = "My highlights so far:\n" .. data.annotations
        else
            annotations_section = "My annotations:\n" .. data.annotations
        end
    end
    user_prompt = insertSource(user_prompt, "{annotations_section}", annotations_section, annotation_source, data.annotations)

    -- {notebook_section} - includes "My notebook entries:\n" label
    local notebook_section = ""
    if data.notebook_content and data.notebook_content ~= "" then
        notebook_section = "My notebook entries:\n" .. data.notebook_content
    end
    user_prompt = replace_placeholder(user_prompt, "{notebook_section}", notebook_section)

    -- {full_document_section} - includes "Full document:\n" label
    local full_document_section = ""
    if data.full_document and data.full_document ~= "" then
        full_document_section = "Full document:\n" .. data.full_document
    end
    user_prompt = insertSource(user_prompt, "{full_document_section}", full_document_section, "book",
            data.full_document)
    -- {document_context_section} - unified placeholder that resolves based on _source_mode
    -- Replaces separate {full_document_section} / {summary_cache_section} in unified actions
    local document_context_section = ""
    local source_mode = data._source_mode
    if source_mode == "full_text" and data.full_document and data.full_document ~= "" then
        document_context_section = "Full document:\n" .. data.full_document
    elseif source_mode == "summary" and data.summary_cache and data.summary_cache ~= "" then
        document_context_section = "Document summary:\n" .. data.summary_cache
            .. "\n\nNote: The summary may be in a different language than your response language. Translate or adapt as needed."
    end
    -- "ai_knowledge" or missing data: remains empty (text_fallback_nudge will fill in)
    local uses_summary = source_mode == "summary" and data.summary_cache and data.summary_cache ~= ""
    if uses_summary then
        user_prompt = insertSource(user_prompt, "{document_context_section}", document_context_section, "summary", data.summary_cache)
    else
        user_prompt = insertSource(user_prompt, "{document_context_section}", document_context_section, "book",
            source_mode == "full_text" and data.full_document or nil)
    end

    if not preview then
        -- {text_fallback_nudge} - conditional: appears only when document text is empty
        -- Helps actions degrade gracefully by telling AI to use training knowledge
        local has_document_text = (book_text_section ~= "") or (full_document_section ~= "") or (document_context_section ~= "")
        local text_fallback_nudge = ""
        if not has_document_text and Templates and Templates.TEXT_FALLBACK_NUDGE then
            text_fallback_nudge = Templates.TEXT_FALLBACK_NUDGE
        end
        user_prompt = replace_placeholder(user_prompt, "{text_fallback_nudge}", text_fallback_nudge)

        -- {highlight_analysis_nudge} - conditional: appears only when highlights are provided
        -- Adds reader_engagement section instruction to X-Ray prompts
        local highlight_analysis_nudge = ""
        if highlights_section ~= "" and Templates and Templates.HIGHLIGHT_ANALYSIS_NUDGE then
            highlight_analysis_nudge = Templates.HIGHLIGHT_ANALYSIS_NUDGE
        end
        user_prompt = replace_placeholder(user_prompt, "{highlight_analysis_nudge}", highlight_analysis_nudge)

        -- {context_section} - includes label (for dictionary actions)
        -- Resolves to labeled context when present, empty string when not
        -- Each action's prompt structure determines how context is used
        local context_section = ""
        if data.context and data.context ~= "" and data.dictionary_context_mode ~= "none" then
            context_section = "Word appears in this context: " .. data.context
        end
        user_prompt = insertSource(user_prompt, "{context_section}", context_section, "nearby",
                context_section ~= "" and data.context or nil)
    end
    return user_prompt, annotation_source
end

local function nearby(user_prompt, data, insertSource)
    local surrounding_context_section = ""
    if data.surrounding_context and data.surrounding_context ~= "" then
        surrounding_context_section = "Surrounding text:\n" .. data.surrounding_context
    end
    user_prompt = insertSource(user_prompt, "{surrounding_context_section}", surrounding_context_section, "nearby",
            data.surrounding_context)
    -- Raw placeholder
    if data.surrounding_context then
        user_prompt = insertSource(user_prompt, "{surrounding_context}", data.surrounding_context, "nearby", data.surrounding_context)
    end

    return user_prompt
end

local function readingData(user_prompt, data, insertSource, annotation_source)
    -- Raw placeholders (for custom prompts that want their own labels)
    if data.highlights ~= nil then
        user_prompt = insertSource(user_prompt, "{highlights}", data.highlights, "highlights", data.highlights)
    end
    if data.annotations ~= nil then
        user_prompt = insertSource(user_prompt, "{annotations}", data.annotations, annotation_source, data.annotations)
    end
    if data.book_text then
        user_prompt = insertSource(user_prompt, "{book_text}", data.book_text, "book", data.book_text)
    end
    if data.chapter_title then
        user_prompt = replace_placeholder(user_prompt, "{chapter_title}", data.chapter_title)
    end
    if data.chapters_read then
        user_prompt = replace_placeholder(user_prompt, "{chapters_read}", data.chapters_read)
    end
    if data.time_since_last_read then
        user_prompt = replace_placeholder(user_prompt, "{time_since_last_read}", data.time_since_last_read)
    end
    if data.notebook_content ~= nil then
        user_prompt = replace_placeholder(user_prompt, "{notebook}", data.notebook_content)
    end
    if data.full_document then
        user_prompt = insertSource(user_prompt, "{full_document}", data.full_document, "book", data.full_document)
    end

    return user_prompt
end

return function(user_prompt, data, insertSource, templates, logger, preview)
    local expanded, source = documentSections(user_prompt, data, insertSource, templates, logger, preview)
    expanded = nearby(expanded, data, insertSource)
    return readingData(expanded, data, insertSource, source)
end
