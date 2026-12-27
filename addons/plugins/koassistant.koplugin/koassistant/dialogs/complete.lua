local ConfigHelper = require("koassistant_config_helper")
local _ = require("koassistant_gettext")
local logger = require("logger")
local persistAnswer = require("koassistant.dialogs.write_cache")

return function(request, on_complete)
    local action = request.action
    local config, temp_config = request.config, request.temp_config
    local cache_enabled, cache_file = request.cache_enabled, request.cache_file
    local using_cache, message_data = request.using_cache, request.message_data
    local history, plugin = request.history, request.plugin
    local original_action_id = request.original_action_id
    local cached_progress_display = request.cached_progress_display
    local additional_input = request.additional_input
    local has_additional_input = additional_input and additional_input ~= ""
    -- Get response from AI with callback for async streaming
    return function(success, answer, err, reasoning, web_search_used, partial, stopped)
        if success and answer and answer ~= "" then
            -- For X-Ray: parse structured JSON response and prepare display/cache versions
            -- display_answer = rendered markdown for chat history (human-readable)
            -- cache_answer = raw response for cache storage (JSON for structured browsing)
            local display_answer = answer
            local cache_answer = answer
            if action.cache_as_xray then
                local XrayParser = require("koassistant_xray_parser")
                local parsed = XrayParser.parse(answer)
                if parsed and parsed.error then
                    -- AI returned error (e.g., "I don't recognize this work") — show as plain text, skip caching
                    display_answer = parsed.error
                    cache_answer = nil  -- Signal to skip caching below
                    logger.info("KOAssistant: X-Ray returned error response, skipping cache:", parsed.error)
                elseif parsed then
                    -- Merge partial update into existing data when available
                    if using_cache and message_data._parsed_old_xray then
                        -- To debug X-Ray merge: uncomment koassistant_debug_utils.dumpXrayMerge() below
                        parsed = XrayParser.merge(message_data._parsed_old_xray, parsed)
                        logger.info("KOAssistant: Merged incremental X-Ray update into existing data")
                    end
                    local book_meta = message_data.book_metadata or {}
                    local display_progress = message_data.reading_progress or ""
                    if config.features and config.features._full_document_xray then
                        display_progress = "Complete"
                    end
                    display_answer = XrayParser.renderToMarkdown(
                        parsed,
                        book_meta.title or "",
                        display_progress
                    )
                    -- Pretty-print cached JSON so future updates receive readable structured data
                    local json_mod = require("json")
                    cache_answer = json_mod.encode(parsed, { pretty = true, indent = true })
                    logger.info("KOAssistant: X-Ray JSON parsed successfully, rendered to markdown for display")
                else
                    logger.info("KOAssistant: X-Ray response is not valid JSON, using as-is")
                end
            end

            -- If user typed additional input, add it as a visible message before the response
            if has_additional_input then
                history:addUserMessage(additional_input, false)
            end
            history:addAssistantMessage(display_answer, ConfigHelper:getModelInfo(temp_config), reasoning, ConfigHelper:buildDebugInfo(temp_config), web_search_used)

            -- Determine if book text was provided (for cache metadata tracking)
            -- Includes incremental text for update scenarios
            local ResponseParser = require("koassistant_api.response_parser")
            local is_truncated = answer:find(ResponseParser.TRUNCATION_NOTICE, 1, true) ~= nil
            local book_text_was_provided = (message_data.book_text and message_data.book_text ~= "")
                or (message_data.full_document and message_data.full_document ~= "")
                or (message_data.incremental_book_text and message_data.incremental_book_text ~= "")
                or false
            -- Sticky-true: if previous cache used text, keep it true even if this update didn't
            if using_cache and message_data.cached_used_book_text == true then
                book_text_was_provided = true
            end

            -- Pre-format unavailable data for cache metadata (artifact viewers use this)
            local unavailable_text
            if message_data._unavailable_data and #message_data._unavailable_data > 0 then
                unavailable_text = table.concat(message_data._unavailable_data, ", ")
            end

            -- Keep a bounded preview in artifacts that do not retain the original request.
            local sent_book_sources
            if cache_enabled or (cache_file and (action.cache_as_xray or action.cache_as_analyze
                    or action.cache_as_summary or (config.features and
                        (config.features._section_scope or config.features._section_xray)))) then
                sent_book_sources = history:getBookSources()
            end

            persistAnswer(request, answer, cache_answer, is_truncated,
                book_text_was_provided, unavailable_text, sent_book_sources, reasoning, web_search_used)
            -- Invalidate file browser row cache so new artifacts appear immediately
            if plugin and plugin._file_dialog_row_cache then
                plugin._file_dialog_row_cache = { file = nil, rows = nil }
            end

            -- Store cache info in history for viewer to display notice
            if using_cache then
                history.used_cache = true
                history.cached_progress = cached_progress_display
                history.cache_action_id = original_action_id
            end

            -- Store book text truncation info in history for viewer to display notice
            if message_data.book_text_truncated then
                history.book_text_truncated = true
                history.book_text_coverage_start = message_data.book_text_coverage_start
                history.book_text_coverage_end = message_data.book_text_coverage_end
            end

            -- Store unavailable data info for viewer to display notice
            -- Shows when action requested data (book text, annotations, notebook) but didn't receive it
            if message_data._unavailable_data and #message_data._unavailable_data > 0 then
                history.unavailable_data = message_data._unavailable_data
            end

            if on_complete then
                on_complete(history, temp_config)
            end
        else
            -- Treat empty answer as error
            if success and (not answer or answer == "") then
                err = _("No response received from AI")
            end
            if on_complete then
                on_complete(nil, err or "Unknown error", partial, stopped)
            end
        end
    end
end
