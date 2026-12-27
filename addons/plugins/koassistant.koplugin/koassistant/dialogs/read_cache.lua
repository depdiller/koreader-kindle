local logger = require("logger")

return function(prompt, config, message_data, ui, source_mode)
    -- Response caching: check for cached response and switch to update prompt if applicable
    -- Cache when: action supports it and file is known (open book or file browser metadata fallback)
    local using_cache = false
    local cached_progress_display = nil
    local cache_file = (ui and ui.document and ui.document.file)
        or (config.features and config.features.book_metadata and config.features.book_metadata.file)
    local cache_enabled = prompt and prompt.use_response_caching and cache_file

    if cache_enabled and not (config.features and config.features._full_document_xray) then
        local ActionCache = require("koassistant_action_cache")
        local cached_entry = ActionCache.get(cache_file, prompt.id)

        if cached_entry and message_data.progress_decimal then
            local current_progress = tonumber(message_data.progress_decimal) or 0
            local cached_progress = cached_entry.progress_decimal or 0

            -- For X-Ray: skip incremental update if cache is legacy markdown (not JSON)
            -- Force a full regeneration to produce structured JSON output
            local XrayParser = require("koassistant_xray_parser")
            local skip_legacy = prompt.id == "xray" and not XrayParser.isJSON(cached_entry.result)
            if skip_legacy then
                logger.info("KOAssistant: Legacy markdown X-Ray cache detected, forcing full regeneration for JSON output")
            end

            -- AI-knowledge source: skip incremental update_prompt (it expects {incremental_book_text_section})
            -- Use fresh prompt with updated {reading_progress} instead (pseudo-update like X-Ray Simple)
            local skip_incremental = source_mode == "ai_knowledge" and prompt.update_prompt

            -- Use cache if we've progressed by at least 1% since last time
            if not skip_legacy and not skip_incremental
                    and current_progress > cached_progress + 0.01 and prompt.update_prompt then
                using_cache = true
                cached_progress_display = math.floor(cached_progress * 100) .. "%"
                logger.info("KOAssistant: Using cached response from", cached_progress_display, "for", prompt.id)

                -- Switch to update prompt (create a shallow copy to avoid modifying original)
                local original_prompt = prompt
                prompt = {}
                for k, v in pairs(original_prompt) do
                    prompt[k] = v
                end
                prompt.prompt = original_prompt.update_prompt

                -- Add cache data for placeholder substitution
                message_data.cached_result = cached_entry.result
                message_data.cached_progress = cached_progress_display
                message_data.cached_progress_decimal = cached_progress
                -- Stash previous cache's metadata for sticky-true inheritance
                message_data.cached_used_book_text = cached_entry.used_book_text
                message_data.cached_used_highlights = cached_entry.used_highlights
                message_data.cached_used_annotations = cached_entry.used_annotations

                -- For X-Ray: parse cached result and build entity index for merge-based updates
                if prompt.id == "xray" and XrayParser.isJSON(cached_entry.result) then
                    local parsed_cache = XrayParser.parse(cached_entry.result)
                    if parsed_cache and not parsed_cache.error then
                        message_data.entity_index = XrayParser.buildEntityIndex(parsed_cache)
                        message_data._parsed_old_xray = parsed_cache
                    end
                end

                -- Get incremental book text (from cached to current position)
                -- If text extraction is disabled, getBookTextRange returns empty — AI updates from training knowledge
                local extraction_success, ContextExtractor = pcall(require, "koassistant_context_extractor")
                if extraction_success and ContextExtractor then
                    local extractor = ContextExtractor:new(ui, {
                        enable_book_text_extraction = config.features and config.features.enable_book_text_extraction,
                        max_book_text_chars = prompt.max_book_text_chars or (config.features and config.features.max_book_text_chars),
                        max_pdf_pages = config.features and config.features.max_pdf_pages,
                    })
                    -- Use raw page numbers for extraction range
                    -- (flow-aware progress * total_pages gives wrong pages when hidden flows active)
                    local total_pages = ui.document.info and ui.document.info.number_of_pages or 0
                    local from_page = cached_entry.progress_page
                        or math.floor(cached_progress * total_pages)
                    local to_page = tonumber(message_data.progress_page)
                        or math.floor(current_progress * total_pages)
                    local from_raw = total_pages > 0 and from_page / total_pages or cached_progress
                    local to_raw = total_pages > 0 and to_page / total_pages or current_progress
                    local range_result = extractor:getBookTextRange(from_raw, to_raw)
                    message_data.incremental_book_text = range_result.text
                    logger.info("KOAssistant: Extracted incremental book text:", range_result.char_count, "chars")

                    -- Store truncation metadata for pre-send warning dialog
                    if range_result.truncated and not range_result.disabled then
                        message_data.incremental_book_text_truncated = true
                        message_data.incremental_coverage_start = range_result.coverage_start
                        message_data.incremental_coverage_end = range_result.coverage_end
                    end
                end
            end
        end
    end
    return prompt, using_cache, cached_progress_display, cache_file, cache_enabled
end
