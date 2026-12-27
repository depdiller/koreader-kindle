local Sharing = require("koassistant.reading.context.sharing")

local Action = {}

local function readText(self, action, data)
    -- Text extraction: flag is permission gate, placeholders trigger extraction
    -- Flag "use_book_text" renamed to "Allow text extraction" in UI
    -- Also gated by enable_book_text_extraction setting (checked in extraction methods)
    if action.use_book_text then
        local prompt = action.prompt or ""
        local options = {}
        if action.max_book_text_chars then
            options.max_chars = action.max_book_text_chars
        end

        -- {book_text} / {book_text_section} → extract to current position
        if prompt:find("{book_text", 1, true) then
            local book_text_result = self:getBookText(options)
            data.book_text = book_text_result.text
            -- Pass truncation metadata for UI notifications
            if book_text_result.truncated then
                data.book_text_truncated = true
                data.book_text_coverage_start = book_text_result.coverage_start
                data.book_text_coverage_end = book_text_result.coverage_end
            end
        end

        -- {full_document} / {full_document_section} / {document_context_section} → extract entire document (or section scope)
        -- {document_context_section} resolves to full_document when source_mode is "full_text"
        if prompt:find("{full_document", 1, true) or prompt:find("{document_context_section}", 1, true) then
            local full_doc_result
            if action._section_scope then
                -- Section scope: extract only the scoped page range
                local scope = action._section_scope
                full_doc_result = self:getPageRangeText(scope.start_page, scope.end_page, options)
            else
                full_doc_result = self:getFullDocumentText(options)
            end
            data.full_document = full_doc_result.text
            -- Pass truncation metadata for UI notifications
            if full_doc_result.truncated then
                data.full_document_truncated = true
                data.full_document_coverage_start = full_doc_result.coverage_start
                data.full_document_coverage_end = full_doc_result.coverage_end
            end
        end
    end
end

local function readCache(self, action, data, allowed, text_extraction_allowed)
    -- {xray_cache} / {xray_cache_section} → cached X-Ray
    if action.use_xray_cache then
        local xray = self:getXrayCache()
        if Sharing.includeXray(xray, action, allowed, text_extraction_allowed) then
            data.xray_cache = xray.text
            data.xray_cache_progress = xray.progress_formatted
        end
    end

    -- {analyze_cache} / {analyze_cache_section} → cached document analysis
    if action.use_analyze_cache then
        local analyze = self:getAnalyzeCache()
        local requires_text = analyze.used_book_text ~= false
        if not requires_text or text_extraction_allowed then
            data.analyze_cache = analyze.text
        end
    end

    -- {summary_cache} / {summary_cache_section} → cached document summary
    -- When executing a section action with source=summary, find matching section summary
    -- by position (not name) with fallback: exact match > containing match > main summary
    if action.use_summary_cache then
        local summary
        if action._section_scope and self.ui and self.ui.document then
            local ActionCache = require("koassistant_action_cache")
            local file = self.ui.document.file
            local scope = action._section_scope
            local match = ActionCache.findBestSectionForScope(
                file, self.ui.document, ActionCache.SECTION_PREFIXES.summary,
                scope.start_page, scope.end_page)
            if match then
                summary = { text = match.data.result or "", used_book_text = match.data.used_book_text }
            end
        end
        if not summary then
            summary = self:getSummaryCache()
        end
        local requires_text = summary.used_book_text ~= false
        if not requires_text or text_extraction_allowed then
            data.summary_cache = summary.text
        end
    end
end

-- =============================================================================
-- Unified Extraction for Actions
-- =============================================================================

-- Data extraction respects privacy settings (enable_*_sharing).
-- Trusted providers bypass privacy settings entirely.
-- When a data type is disabled, returns empty string (section placeholders handle gracefully).
-- Book text extraction also requires the use_book_text flag (because it's slow/expensive).
-- @param action table with optional use_book_text flag
-- @return table with all available data
function Action:extractForAction(action)
    action = action or {}
    local data = {}

    -- Check if current provider is trusted (bypasses all privacy settings)
    local provider_trusted = self:isProviderTrusted()
    local allowed = Sharing.permissions(self.settings, provider_trusted)
    -- Reading progress - check privacy setting (default: enabled)
    if provider_trusted or self.settings.enable_progress_sharing ~= false then
        local progress = self:getReadingProgress()
        data.reading_progress = progress.formatted
        data.progress_decimal = tostring(progress.decimal)
        data.progress_page = progress.current_page
    else
        data.reading_progress = ""
        data.progress_decimal = ""
    end
    if allowed.highlights and action.use_highlights then
        data.highlights = self:getHighlights().formatted
    else
        data.highlights = ""
    end
    if action.use_annotations and allowed.annotations then
        -- Both gates pass: full annotations (highlighted text + user notes)
        data.annotations = self:getAnnotations().formatted or ""
        data._annotations_degraded = false
    elseif allowed.highlights and (action.use_highlights or action.use_annotations) then
        -- Annotations blocked at either gate, but highlights available: degrade
        data.annotations = self:getHighlights().formatted or ""
        data._annotations_degraded = true
    else
        data.annotations = ""
    end

    -- Reading stats - check privacy setting (default: enabled)
    if provider_trusted or self.settings.enable_stats_sharing ~= false then
        local stats = self:getReadingStats()
        data.chapter_title = stats.chapter_title
        data.chapters_read = stats.chapters_read
        data.time_since_last_read = stats.time_since_last_read
    else
        data.chapter_title = ""
        data.chapters_read = ""
        data.time_since_last_read = ""
    end
    readText(self, action, data)
    local text_allowed = provider_trusted or self:isBookTextExtractionEnabled()
    readCache(self, action, data, allowed, text_allowed)
    if action.use_notebook and allowed.notebook then
        local notebook = self:getNotebookContent()
        data.notebook_content = notebook.content
    elseif action.use_notebook and not allowed.notebook then
        -- Explicitly set empty when gated off (for section placeholder to disappear)
        data.notebook_content = ""
    end
    data._unavailable_data = Sharing.unavailable(data, action, allowed, text_allowed)
    return data
end

return Action
