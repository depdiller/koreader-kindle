local Cache = {}

--- Get cached X-Ray (partial document analysis to reading position).
-- @return table { text, progress, progress_formatted, used_annotations }
--   used_annotations: Whether annotations were included when building this cache.
--   Use this to determine if annotation permission is required to read the cache.
function Cache:getXrayCache()
    local result = { text = "", progress = nil, progress_formatted = nil, used_annotations = nil, used_book_text = nil }

    if not self:isAvailable() or not self.ui.document or not self.ui.document.file then
        return result
    end

    local ActionCache = require("koassistant_action_cache")
    local entry = ActionCache.getXrayCache(self.ui.document.file)

    if entry then
        result.text = entry.result or ""
        result.progress = entry.progress_decimal
        result.used_annotations = entry.used_annotations
        result.used_book_text = entry.used_book_text
        if entry.progress_decimal then
            result.progress_formatted = tostring(math.floor(entry.progress_decimal * 100 + 0.5)) .. "%"
        end
    end

    return result
end

--- Get cached document analysis (full document deep analysis).
-- @return table { text, used_book_text }
function Cache:getAnalyzeCache()
    local result = { text = "", used_book_text = nil }

    if not self:isAvailable() or not self.ui.document or not self.ui.document.file then
        return result
    end

    local ActionCache = require("koassistant_action_cache")
    local entry = ActionCache.getAnalyzeCache(self.ui.document.file)

    if entry then
        result.text = entry.result or ""
        result.used_book_text = entry.used_book_text
    end

    return result
end

--- Get cached document summary (full document summary).
-- @return table { text, used_book_text }
function Cache:getSummaryCache()
    local result = { text = "", used_book_text = nil }

    if not self:isAvailable() or not self.ui.document or not self.ui.document.file then
        return result
    end

    local ActionCache = require("koassistant_action_cache")
    local entry = ActionCache.getSummaryCache(self.ui.document.file)

    if entry then
        result.text = entry.result or ""
        result.used_book_text = entry.used_book_text
    end

    return result
end

--- Get notebook content for the current document.
-- @return table with notebook content { content = string }
function Cache:getNotebookContent()
    local result = { content = "" }

    if not self.ui or not self.ui.document or not self.ui.document.file then
        return result
    end

    local Notebook = require("koassistant_notebook")
    local content = Notebook.read(self.ui.document.file)
    if content and content ~= "" then
        result.content = content
    end

    return result
end

return Cache
