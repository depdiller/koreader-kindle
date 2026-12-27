return function(prompt, config, message_data)
    -- DOI detected: swap to academic prompt track (if available)
    -- Must happen BEFORE full-document swap so doi_complete_prompt is available
    local doi_metadata = config.features and config.features.book_metadata
    if doi_metadata and doi_metadata.doi and prompt and prompt.doi_prompt then
        local original_prompt = prompt
        prompt = {}
        for k, v in pairs(original_prompt) do prompt[k] = v end
        prompt.prompt = original_prompt.doi_prompt
        if original_prompt.doi_complete_prompt then
            prompt.complete_prompt = original_prompt.doi_complete_prompt
        end
        if original_prompt.doi_update_prompt then
            prompt.update_prompt = original_prompt.doi_update_prompt
        end
    end

    -- Full-document X-Ray: use complete_prompt (different schema, no spoiler restrictions)
    -- Must happen BEFORE extractForAction() so placeholder detection picks {full_document_section}
    if config.features and config.features._full_document_xray and prompt and prompt.complete_prompt then
        local original_prompt = prompt
        prompt = {}
        for k, v in pairs(original_prompt) do
            prompt[k] = v
        end
        prompt.prompt = original_prompt.complete_prompt
    end

    -- Source mode: skip expensive text extraction when user chose summary or AI knowledge
    -- Also propagate _source_mode to message_data for {document_context_section} resolution
    -- Capture and clear transient flags to prevent leaking across invocations
    local source_mode = config.features and config.features._source_mode
    local highlight_section = config.features and config.features._highlight_section_scope
    if config.features then
        config.features._source_mode = nil
        config.features._highlight_section_scope = nil
    end

    -- Source mode: skip extraction for non-selected sources
    -- Also propagate _source_mode to message_data for {document_context_section} resolution
    if source_mode then
        message_data._source_mode = source_mode
        if source_mode ~= "full_text" then
            -- Summary or AI knowledge: skip text extraction
            if not prompt._is_copy then
                local original_prompt = prompt
                prompt = {}
                for k, v in pairs(original_prompt) do
                    prompt[k] = v
                end
                prompt._is_copy = true
            end
            prompt.use_book_text = false
        end
        if source_mode ~= "summary" then
            -- Full text or AI knowledge: skip summary cache loading
            if not prompt._is_copy then
                local original_prompt = prompt
                prompt = {}
                for k, v in pairs(original_prompt) do
                    prompt[k] = v
                end
                prompt._is_copy = true
            end
            prompt.use_summary_cache = false
        end
        -- AI knowledge only: allow web search to follow global setting
        -- (these actions have enable_web_search = false, but without document text
        -- web search becomes useful for verification)
        if source_mode == "ai_knowledge" and prompt.enable_web_search == false then
            prompt.enable_web_search = nil
        end
    end

    -- DOI web search override: academic papers benefit from web enrichment
    -- Actions with doi_web_override=true have their enable_web_search=false lifted to nil
    -- (follow global setting) when a DOI is detected in document metadata
    local doi_metadata = config.features and config.features.book_metadata
    if doi_metadata and doi_metadata.doi
            and prompt.doi_web_override and prompt.enable_web_search == false then
        prompt.enable_web_search = nil
    end

    -- Highlight section scope: limit text extraction to a specific section's page range.
    -- Set by unified action popup when highlight actions are scoped to a section.
    -- Only affects text extraction (book_text, full_document) — not cache saving.
    if highlight_section then
        if not prompt._is_copy then
            local original_prompt = prompt
            prompt = {}
            for k, v in pairs(original_prompt) do
                prompt[k] = v
            end
            prompt._is_copy = true
        end
        prompt._section_scope = highlight_section
    end
    return prompt, source_mode
end
