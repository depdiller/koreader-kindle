local Constants = require("koassistant_constants")
local logger = require("logger")
local Text = require("koassistant.reading.context.text")
local Pages = require("koassistant.reading.context.pages")

local ProgressText = {}

--- Get book text up to current reading position.
-- @param options table { max_chars = 1000000, max_pages = 500 }
-- @return table { text, truncated, char_count, disabled, coverage_start, coverage_end }
--   coverage_start/coverage_end are percentages (0-100) when truncated, nil otherwise
function ProgressText:getBookText(options)
    options = options or {}
    local max_chars = options.max_chars or self.settings.max_book_text_chars or Constants.EXTRACTION_DEFAULTS.MAX_BOOK_TEXT_CHARS
    local max_pages = options.max_pages or self.settings.max_pdf_pages or Constants.EXTRACTION_DEFAULTS.MAX_PDF_PAGES

    logger.info("ContextExtractor:getBookText called, enable_book_text_extraction=",
               self.settings.enable_book_text_extraction and "true" or "false/nil")

    local result = {
        text = "",
        truncated = false,
        char_count = 0,
        disabled = false,
        coverage_start = nil,  -- Percentage where extracted text starts (when truncated)
        coverage_end = nil,    -- Percentage where extracted text ends (current progress)
    }

    -- Check global gate - if disabled, return empty
    if not self:isBookTextExtractionEnabled() then
        logger.info("ContextExtractor:getBookText - extraction disabled by setting, returning empty")
        result.disabled = true
        return result
    end

    if not self:isAvailable() then
        return result
    end

    local book_text = ""

    -- Get progress BEFORE navigation (EPUB extraction temporarily moves position)
    local saved_progress = self:getReadingProgress()

    if not self.ui.document.info.has_pages then
        -- EPUB/flowing document: use XPointers
        local document = self.ui.document
        local total_pages = document.info.number_of_pages or 0

        if document.hasHiddenFlows and document:hasHiddenFlows() and total_pages > 0 then
            -- Flow-aware path: extract only visible (flow 0) pages
            local success, text = pcall(function()
                local current_xp = document:getXPointer()
                if not current_xp then return "" end
                local current_page = document:getPageFromXPointer(current_xp) or total_pages
                return self.getReflowablePageRangeText(document, 1, current_page)
            end)
            if success then
                book_text = text
            else
                logger.warn("ContextExtractor: Failed to extract flow-aware EPUB text:", text)
            end
        else
            -- Standard path: extract from beginning to current position
            local success, text = pcall(function()
                local current_xp = self.ui.document:getXPointer()
                if not current_xp then
                    return ""
                end
                -- Jump to beginning to get start position
                self.ui.document:gotoPos(0)
                local start_xp = self.ui.document:getXPointer()
                -- Return to current position
                self.ui.document:gotoXPointer(current_xp)
                -- Extract text between start and current
                return self.ui.document:getTextFromXPointers(start_xp, current_xp) or ""
            end)
            if success then
                book_text = text
            else
                logger.warn("ContextExtractor: Failed to extract EPUB text:", text)
            end
        end
    else
        -- PDF/page-based document: extract page by page
        local success, text = pcall(Pages.recent, self.ui, max_pages)
        if success then
            book_text = text
        else
            logger.warn("ContextExtractor: Failed to extract PDF text:", text)
        end
    end
    return Text.finish(result, book_text, max_chars, 0, saved_progress.decimal,
        "[Book text covers ~%d%%-%d%%. Earlier content truncated due to extraction limit.]")
end

--- Get book text between two progress positions (for incremental cache updates).
-- Used to extract only the "delta" of new content since a cached position.
-- @param from_progress number Start position as decimal (0.0-1.0)
-- @param to_progress number End position as decimal (0.0-1.0)
-- @param options table { max_chars = 1000000, max_pages = 500 }
-- @return table { text, truncated, char_count, disabled, coverage_start, coverage_end }
--   coverage_start/coverage_end are percentages (0-100) when truncated, nil otherwise
function ProgressText:getBookTextRange(from_progress, to_progress, options)
    options = options or {}
    local max_chars = options.max_chars or self.settings.max_book_text_chars or Constants.EXTRACTION_DEFAULTS.MAX_BOOK_TEXT_CHARS
    local max_pages = options.max_pages or self.settings.max_pdf_pages or Constants.EXTRACTION_DEFAULTS.MAX_PDF_PAGES

    logger.info("ContextExtractor:getBookTextRange called, from=", from_progress, "to=", to_progress)

    local result = {
        text = "",
        truncated = false,
        char_count = 0,
        disabled = false,
        coverage_start = nil,  -- Percentage where extracted text starts (when truncated)
        coverage_end = nil,    -- Percentage where extracted text ends
    }

    -- Validate inputs
    if not from_progress or not to_progress or from_progress >= to_progress then
        logger.warn("ContextExtractor:getBookTextRange - invalid range:", from_progress, "to", to_progress)
        return result
    end

    -- Check global gate
    if not self:isBookTextExtractionEnabled() then
        logger.info("ContextExtractor:getBookTextRange - extraction disabled by setting")
        result.disabled = true
        return result
    end

    if not self:isAvailable() then
        return result
    end

    local total_pages = self.ui.document.info and self.ui.document.info.number_of_pages
    if not total_pages or total_pages <= 0 then
        logger.warn("ContextExtractor:getBookTextRange - cannot determine total pages")
        return result
    end

    local book_text = ""

    if not self.ui.document.info.has_pages then
        -- EPUB/flowing document: use XPointers
        local document = self.ui.document
        local from_page = math.max(1, math.floor(from_progress * total_pages))
        local to_page = math.min(total_pages, math.ceil(to_progress * total_pages))

        if document.hasHiddenFlows and document:hasHiddenFlows() then
            -- Flow-aware path: extract only visible (flow 0) pages in range
            local success, text = pcall(function()
                return self.getReflowablePageRangeText(document, from_page, to_page)
            end)
            if success then
                book_text = text
            else
                logger.warn("ContextExtractor: Failed to extract flow-aware EPUB range text:", text)
            end
        else
            -- Standard path: navigate to get XPointers
            local success, text = pcall(function()
                local current_xp = document:getXPointer()

                document:gotoPage(from_page)
                local start_xp = document:getXPointer()

                document:gotoPage(to_page)
                local end_xp = document:getXPointer()

                if current_xp then
                    document:gotoXPointer(current_xp)
                end

                return document:getTextFromXPointers(start_xp, end_xp) or ""
            end)
            if success then
                book_text = text
            else
                logger.warn("ContextExtractor: Failed to extract EPUB range text:", text)
            end
        end
    else
        -- PDF/page-based document: extract page by page
        local success, text = pcall(Pages.interval, self.ui.document, total_pages, from_progress, to_progress, max_pages)
        if success then
            book_text = text
        else
            logger.warn("ContextExtractor: Failed to extract PDF range text:", text)
        end
    end
    Text.finish(result, book_text, max_chars, from_progress, to_progress,
        "[New content covers ~%d%%-%d%%. Earlier portion truncated due to extraction limit.]")
    logger.info("ContextExtractor:getBookTextRange - extracted", result.char_count, "chars")
    return result
end

return ProgressText
