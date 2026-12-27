local Constants = require("koassistant_constants")
local logger = require("logger")
local Text = require("koassistant.reading.context.text")
local Pages = require("koassistant.reading.context.pages")

local DocumentText = {}

--- Get full document text (entire document, ignores reading position).
-- Used for short content analysis (papers, articles) where AI should see everything.
-- @param options table { max_chars = 1000000, max_pages = 500 }
-- @return table { text, truncated, char_count, disabled, coverage_start, coverage_end }
function DocumentText:getFullDocumentText(options)
    options = options or {}
    local max_chars = options.max_chars or self.settings.max_book_text_chars or Constants.EXTRACTION_DEFAULTS.MAX_BOOK_TEXT_CHARS
    local max_pages = options.max_pages or self.settings.max_pdf_pages or Constants.EXTRACTION_DEFAULTS.MAX_PDF_PAGES

    logger.info("ContextExtractor:getFullDocumentText called")

    local result = {
        text = "",
        truncated = false,
        char_count = 0,
        disabled = false,
        coverage_start = nil,
        coverage_end = nil,
    }

    -- Check global gate
    if not self:isBookTextExtractionEnabled() then
        logger.info("ContextExtractor:getFullDocumentText - extraction disabled")
        result.disabled = true
        return result
    end

    if not self:isAvailable() then
        return result
    end

    local total_pages = self.ui.document.info and self.ui.document.info.number_of_pages
    if not total_pages or total_pages <= 0 then
        return result
    end

    local book_text = ""

    if not self.ui.document.info.has_pages then
        local success, text = pcall(self.getReflowablePageRangeText,
            self.ui.document, 1, total_pages)
        if success then
            book_text = text
        else
            logger.warn("ContextExtractor: Failed to extract full EPUB text:", text)
        end
    else
        -- PDF: extract ALL pages
        local success, text = pcall(Pages.full, self.ui.document, total_pages, max_pages)
        if success then
            book_text = text
        else
            logger.warn("ContextExtractor: Failed to extract full PDF text:", text)
        end
    end
    Text.finish(result, book_text, max_chars, 0, 1,
        "[Document text covers ~%d%%-%d%%. Earlier content truncated due to extraction limit.]")
    logger.info("ContextExtractor:getFullDocumentText - extracted", result.char_count, "chars")
    return result
end

--- Get text for a specific page range (used for Section X-Ray extraction).
-- Extracts text bounded to [start_page, end_page], respecting hidden flows.
-- @param start_page number Start page (inclusive)
-- @param end_page number End page (inclusive)
-- @param options table { max_chars = 1000000 }
-- @return table { text, truncated, char_count, disabled }
function DocumentText:getPageRangeText(start_page, end_page, options)
    options = options or {}
    local max_chars = options.max_chars or self.settings.max_book_text_chars or Constants.EXTRACTION_DEFAULTS.MAX_BOOK_TEXT_CHARS

    logger.info("ContextExtractor:getPageRangeText called, pages", start_page, "-", end_page)

    local result = {
        text = "",
        truncated = false,
        char_count = 0,
        disabled = false,
    }

    if not self:isBookTextExtractionEnabled() then
        result.disabled = true
        return result
    end

    if not self:isAvailable() then
        return result
    end

    local total_pages = self.ui.document.info and self.ui.document.info.number_of_pages
    if not total_pages or total_pages <= 0 then
        return result
    end

    -- Clamp to valid range
    start_page = math.max(1, math.min(start_page, total_pages))
    end_page = math.max(start_page, math.min(end_page, total_pages))

    local book_text = ""

    if not self.ui.document.info.has_pages then
        local success, text = pcall(self.getReflowablePageRangeText,
            self.ui.document, start_page, end_page)
        if success then
            book_text = text
        else
            logger.warn("ContextExtractor: Failed page range EPUB extraction:", text)
        end
    else
        -- PDF: extract specified page range
        local success, text = pcall(Pages.pdf, self.ui.document, start_page, end_page)
        if success then
            book_text = text
        else
            logger.warn("ContextExtractor: Failed page range PDF extraction:", text)
        end
    end

    -- Truncate if needed (keep end content)
    if #book_text > max_chars then
        result.truncated = true
        local notice = string.format(
            "[Section text truncated due to extraction limit. Showing last %d characters.]",
            max_chars)
        book_text = notice .. "\n\n" .. book_text:sub(-max_chars)
    end

    result.text = book_text
    result.char_count = #book_text

    logger.info("ContextExtractor:getPageRangeText - extracted", result.char_count, "chars from pages", start_page, "-", end_page)
    return result
end

return DocumentText
