local Text = require("koassistant.reading.context.text")
local Terms = require("koassistant.reading.chapters.terms")
local Chapters = require("koassistant.reading.browser.chapters")

local ChapterText = {}

--- Extract text between page boundaries
--- @param ui table KOReader UI instance
--- @param chapter table {start_page, end_page}
--- @param max_chars number Optional cap (default 5000000)
--- @return string text
local function extractChapterText(ui, chapter, max_chars)
    max_chars = max_chars or 5000000
    local text = ""

    if ui.document.info.has_pages then
        -- PDF: iterate pages
        local document = ui.document
        local has_hidden = document.hasHiddenFlows and document:hasHiddenFlows()
        local parts = {}
        local char_count = 0
        local end_page = math.min(chapter.end_page, chapter.start_page + 50)  -- Cap pages too
        for page = chapter.start_page, end_page do
            if not has_hidden or document:getPageFlow(page) == 0 then
                local ok, page_text = pcall(document.getPageText, document, page)
                if ok and page_text then
                    char_count = char_count + Text.appendChapterPage(parts, page_text)
                    if char_count >= max_chars then break end
                end
            end
        end
        text = table.concat(parts, " ")
    else
        local ContextExtractor = require("koassistant_context_extractor")
        local ok, result = pcall(ContextExtractor.getReflowablePageRangeText,
            ui.document, chapter.start_page, chapter.end_page)
        if ok and result then
            text = result
        end
    end

    -- Cap length
    if #text > max_chars then
        text = text:sub(1, max_chars)
    end

    return text
end

--- Extract text for the current chapter from the open document
--- @param ui table KOReader UI instance
--- @param target_depth number|nil TOC depth filter (nil = deepest match)
--- @param browser table|nil XrayBrowser instance (uses _text_cache when provided)
--- @return string chapter_text The extracted text, or empty string
--- @return string chapter_title The chapter title, or empty string
--- @return table|nil toc_info TOC metadata for depth selector
function ChapterText.current(ui, target_depth, browser)
    if not ui or not ui.document then return "", "", nil end

    local total_pages = ui.document.info and ui.document.info.number_of_pages or 0
    if total_pages == 0 then return "", "", nil end

    local chapter, toc_info = Chapters.current(ui, target_depth)
    if not chapter then
        chapter, toc_info = Chapters.range(ui)
    end
    if not chapter then return "", "", nil end

    local text
    if browser then
        text = browser:_getChapterText(chapter)
    else
        text = extractChapterText(ui, chapter)
    end
    return text, chapter.title or "", toc_info
end

--- Get chapter text with per-session caching (raw + lowered).
--- First call extracts via extractChapterText(); subsequent calls return cached.
--- @param chapter table {start_page, end_page}
--- @return string raw Raw extracted text
--- @return string lower Lowercased text (for countItemOccurrences)
function ChapterText:_getChapterText(chapter)
    self._text_cache = self._text_cache or {}
    local key = chapter.start_page .. ":" .. chapter.end_page
    local cached = self._text_cache[key]
    if cached then
        return cached.raw, cached.lower
    end
    local raw = extractChapterText(self.ui, chapter)
    local lower = Terms.normalize(raw)
    self._text_cache[key] = { raw = raw, lower = lower }
    return raw, lower
end

return ChapterText
