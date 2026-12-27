local ConfigHelper = require("koassistant_config_helper")
local logger = require("logger")

return function(request, answer, cache_answer, is_truncated, book_text_was_provided, unavailable_text, sent_book_sources, reasoning, web_search_used)
    local action, prompt = request.action, request.prompt
    local config, temp_config = request.config, request.temp_config
    local cache_enabled, cache_file = request.cache_enabled, request.cache_file
    local using_cache, message_data = request.using_cache, request.message_data
    local original_action_id, source_mode = request.original_action_id, request.source_mode
    -- Save to response cache if enabled (for incremental updates)
    -- Skip caching if response was truncated or was an error response (cache_answer set to nil)
    -- For progress actions: require progress_decimal (extraction must succeed)
    -- For non-progress actions (book_info, etc.): save with default 1.0 even without extraction
    if cache_enabled and original_action_id
            and (message_data.progress_decimal or not (prompt and prompt.use_reading_progress))
            and not is_truncated and cache_answer then
        local ActionCache = require("koassistant_action_cache")
        -- Track highlights for response cache (e.g., Recap uses highlights)
        local highlights_were_provided = (message_data.highlights and message_data.highlights ~= "")
        if using_cache and message_data.cached_used_highlights == true then
            highlights_were_provided = true
        end
        -- Position-irrelevant actions (no use_reading_progress) store 1.0
        -- so the popup correctly shows "Redo" instead of misleading "Update to X%"
        local save_progress = prompt and prompt.use_reading_progress
            and (tonumber(message_data.progress_decimal) or 0)
            or 1.0
        local save_success = ActionCache.set(
            cache_file,
            original_action_id,
            cache_answer,
            save_progress,
            { model = ConfigHelper:getModelInfo(temp_config), used_book_text = book_text_was_provided,
              used_highlights = highlights_were_provided,
              used_reasoning = (reasoning ~= nil and reasoning ~= ""),
              web_search_used = web_search_used or false,
              previous_progress_decimal = message_data.cached_progress_decimal,
              flow_visible_pages = message_data.flow_visible_pages,
              progress_page = message_data.progress_page,
              full_document = config.features and config.features._full_document_xray or nil,
              source_mode = source_mode,
              sent_book_sources = sent_book_sources,
              unavailable_data_text = unavailable_text }
        )
        if save_success then
            logger.info("KOAssistant: Saved response to cache for", original_action_id, "at", save_progress, "used_book_text=", book_text_was_provided, "used_highlights=", highlights_were_provided)
        end
    elseif is_truncated and cache_enabled then
        logger.info("KOAssistant: Skipping cache for", original_action_id, "- response was truncated")
    end

    -- Save to document caches if action has cache_as_* flags (for reuse by other actions)
    -- Always cache regardless of text extraction — tracks used_book_text for dynamic permission gating
    if not is_truncated and cache_file then
        local ActionCache = require("koassistant_action_cache")
        local progress = tonumber(message_data.progress_decimal) or 0
        local model_name = ConfigHelper:getModelInfo(temp_config)

        if action.cache_as_xray then
            -- Track what data was used when building this cache
            -- Reading the cache will only require permissions for data that was actually used
            local used_highlights = (message_data.highlights and message_data.highlights ~= "")
            -- Sticky-true: if previous cache used highlights, keep it true even if this update didn't
            -- Legacy compat: old caches used used_annotations to mean highlights
            if using_cache and (message_data.cached_used_highlights == true
                or (message_data.cached_used_highlights == nil and message_data.cached_used_annotations == true)) then
                used_highlights = true
            end
            local xray_metadata = {
                model = model_name,
                used_highlights = used_highlights,
                used_book_text = book_text_was_provided,
                used_reasoning = (reasoning ~= nil and reasoning ~= ""),
                web_search_used = web_search_used or false,
                previous_progress_decimal = message_data.cached_progress_decimal,
                flow_visible_pages = message_data.flow_visible_pages,
                progress_page = message_data.progress_page,
                full_document = config.features and config.features._full_document_xray or nil,
                sent_book_sources = sent_book_sources,
                unavailable_data_text = unavailable_text,
            }
            local xray_success = ActionCache.setXrayCache(cache_file, cache_answer, progress, xray_metadata)
            if xray_success then
                logger.info("KOAssistant: Saved X-Ray to reusable cache at", progress, "used_highlights=", used_highlights, "used_book_text=", book_text_was_provided)
            end
        end

        -- Section scope: save to section-specific cache key (any action type)
        -- Transient flag: _section_scope for generic sections, _section_xray for legacy X-Ray path
        local section_scope = config.features and (config.features._section_scope or config.features._section_xray)
        if section_scope and cache_answer then
            local section_metadata = {
                model = model_name,
                used_book_text = book_text_was_provided,
                used_highlights = (message_data.highlights and message_data.highlights ~= "") or false,
                used_reasoning = (reasoning ~= nil and reasoning ~= ""),
                web_search_used = web_search_used or false,
                full_document = true,
                source_mode = source_mode,
                scope_label = section_scope.label,
                scope_start_page = section_scope.start_page,
                scope_end_page = section_scope.end_page,
                scope_start_xpointer = section_scope.start_xpointer,
                scope_end_xpointer = section_scope.end_xpointer,
                scope_page_summary = section_scope.page_summary,
                sent_book_sources = sent_book_sources,
                unavailable_data_text = unavailable_text,
            }
            local section_success = ActionCache.set(cache_file, section_scope.cache_key, cache_answer, 1.0, section_metadata)
            if section_success then
                logger.info("KOAssistant: Saved section artifact to", section_scope.cache_key)
            end
        end

        if action.cache_as_analyze then
            local analyze_metadata = {
                model = model_name,
                used_book_text = book_text_was_provided,
                used_reasoning = (reasoning ~= nil and reasoning ~= ""),
                web_search_used = web_search_used or false,
                flow_visible_pages = message_data.flow_visible_pages,
                sent_book_sources = sent_book_sources,
                unavailable_data_text = unavailable_text,
            }
            local analyze_success = ActionCache.setAnalyzeCache(cache_file, answer, 1.0, analyze_metadata)
            if analyze_success then
                logger.info("KOAssistant: Saved document analysis to reusable cache, used_book_text=", book_text_was_provided)
            end
        end

        if action.cache_as_summary then
            -- Include language in metadata for cache viewer awareness
            local summary_metadata = {
                model = model_name,
                language = temp_config.features and temp_config.features.translation_language or "English",
                used_book_text = book_text_was_provided,
                used_reasoning = (reasoning ~= nil and reasoning ~= ""),
                web_search_used = web_search_used or false,
                flow_visible_pages = message_data.flow_visible_pages,
                sent_book_sources = sent_book_sources,
                unavailable_data_text = unavailable_text,
            }
            local summary_success = ActionCache.setSummaryCache(cache_file, answer, 1.0, summary_metadata)
            if summary_success then
                logger.info("KOAssistant: Saved document summary to reusable cache with language:", summary_metadata.language, "used_book_text=", book_text_was_provided)
            end
        end
    end
end
