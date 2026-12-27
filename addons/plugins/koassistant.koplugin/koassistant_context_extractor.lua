--[[--
Context extractor for KOAssistant.

This module extracts reading context data from KOReader documents:
- Book text (EPUB via XPointers, PDF via page extraction)
- Highlights and annotations
- Reading progress and statistics
- Chapter information

@module koassistant_context_extractor
]]

local Flows = require("koassistant.reading.context.flows")
local ProgressText = require("koassistant.reading.context.progress")
local DocumentText = require("koassistant.reading.context.document")
local Stats = require("koassistant.reading.context.stats")
local Passages = require("koassistant.reading.context.passages")
local Cache = require("koassistant.reading.context.cache")
local Action = require("koassistant.reading.context.action")

local Sharing = require("koassistant.reading.context.sharing")

local ContextExtractor = {}
ContextExtractor.__index = ContextExtractor

--- Create a new ContextExtractor instance.
-- @param ui KOReader UI instance (ReaderUI)
-- @param settings Settings table with extraction limits
-- @return ContextExtractor instance
function ContextExtractor:new(ui, settings)
    local instance = setmetatable({}, self)
    instance.ui = ui
    instance.settings = settings or {}
    return instance
end

--- Check if extraction is available (document is open).
-- @return boolean
function ContextExtractor:isAvailable()
    return self.ui and self.ui.document ~= nil
end

--- Check if current provider is trusted (bypasses privacy settings).
-- @return boolean
function ContextExtractor:isProviderTrusted()
    return Sharing.trusted(self.settings)
end

--- Get reading progress as percentage.
-- Always calculates fresh from current position for accuracy.
-- @return table { percent = 42, formatted = "42%", decimal = 0.42 }
function ContextExtractor:getReadingProgress()
    local result = {
        percent = 0,
        formatted = "0%",
        decimal = 0,
    }

    if not self:isAvailable() then
        return result
    end

    local percent_finished = 0

    -- Always calculate fresh from current position when document is open
    -- (doc_settings:readSetting("percent_finished") can be stale until autosave)
    if self.ui.document then
        local total_pages = self.ui.document.info and self.ui.document.info.number_of_pages
        if total_pages and total_pages > 0 then
            local current_page
            if self.ui.document.info.has_pages then
                -- Page-based document (PDF)
                current_page = self.ui.view and self.ui.view.state and self.ui.view.state.page or 1
            else
                -- Flowing document (EPUB) - get page from current position
                local current_xp = self.ui.document:getXPointer()
                if current_xp then
                    current_page = self.ui.document:getPageFromXPointer(current_xp) or 1
                else
                    current_page = 1
                end
            end
            -- Flow-aware progress: count only visible pages when hidden flows active
            if self.ui.document.hasHiddenFlows
                    and self.ui.document:hasHiddenFlows() then
                local visible_at_or_before = 0
                local total_visible = 0
                for page = 1, total_pages do
                    if self.ui.document:getPageFlow(page) == 0 then
                        total_visible = total_visible + 1
                        if page <= current_page then
                            visible_at_or_before = visible_at_or_before + 1
                        end
                    end
                end
                if total_visible > 0 then
                    percent_finished = visible_at_or_before / total_visible
                else
                    percent_finished = current_page / total_pages
                end
            else
                percent_finished = current_page / total_pages
            end

            result.current_page = current_page
            result.total_pages = total_pages
        end
    end

    -- Fallback to saved setting only if live calculation failed
    if percent_finished == 0 and self.ui.doc_settings then
        percent_finished = self.ui.doc_settings:readSetting("percent_finished") or 0
    end

    result.decimal = percent_finished
    result.percent = math.floor(percent_finished * 100 + 0.5)
    result.formatted = tostring(result.percent) .. "%"

    return result
end

--- Check if book text extraction is enabled globally.
-- @return boolean
function ContextExtractor:isBookTextExtractionEnabled()
    -- Default to false if not explicitly enabled
    return self.settings.enable_book_text_extraction == true
end

ContextExtractor.getVisiblePageRanges = Flows.getVisiblePageRanges
ContextExtractor.getFlowFingerprint = Flows.getFlowFingerprint
ContextExtractor.getReflowablePageRangeText = Flows.getReflowablePageRangeText
ContextExtractor.getBookText = ProgressText.getBookText
ContextExtractor.getBookTextRange = ProgressText.getBookTextRange
ContextExtractor.getFullDocumentText = DocumentText.getFullDocumentText
ContextExtractor.getPageRangeText = DocumentText.getPageRangeText
ContextExtractor.getReadingStats = Stats.getReadingStats
ContextExtractor.getHighlights = Passages.getHighlights
ContextExtractor.getAnnotations = Passages.getAnnotations
ContextExtractor.getXrayCache = Cache.getXrayCache
ContextExtractor.getAnalyzeCache = Cache.getAnalyzeCache
ContextExtractor.getSummaryCache = Cache.getSummaryCache
ContextExtractor.getNotebookContent = Cache.getNotebookContent
ContextExtractor.extractForAction = Action.extractForAction

return ContextExtractor
