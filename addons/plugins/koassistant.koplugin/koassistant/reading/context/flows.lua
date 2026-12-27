local Flows = {}

--- Get contiguous ranges of visible (flow 0) pages within a page range.
--- Short-circuits when no hidden flows active.
--- @param document table KOReader document object
--- @param from_page number Start page (inclusive, actual page number)
--- @param to_page number End page (inclusive, actual page number)
--- @return table ranges Array of {start_page, end_page}
function Flows.getVisiblePageRanges(document, from_page, to_page)
    if not document.hasHiddenFlows or not document:hasHiddenFlows() then
        return {{ start_page = from_page, end_page = to_page }}
    end
    local ranges = {}
    local range_start = nil
    for page = from_page, to_page do
        if document:getPageFlow(page) == 0 then
            if not range_start then range_start = page end
        else
            if range_start then
                table.insert(ranges, { start_page = range_start, end_page = page - 1 })
                range_start = nil
            end
        end
    end
    if range_start then
        table.insert(ranges, { start_page = range_start, end_page = to_page })
    end
    return ranges
end

--- Compute flow fingerprint: count of visible (flow 0) pages.
--- Returns nil when no hidden flows active (no fingerprint needed).
--- @param document table KOReader document object
--- @return number|nil visible_page_count
function Flows.getFlowFingerprint(document)
    if not document.hasHiddenFlows or not document:hasHiddenFlows() then
        return nil
    end
    local total_pages = document.info and document.info.number_of_pages or 0
    local visible = 0
    for page = 1, total_pages do
        if document:getPageFlow(page) == 0 then
            visible = visible + 1
        end
    end
    return visible
end

-- Page XPointers mark the start of a page. For the last page there is
-- no following page, so advance through its visible text to the end of the document.
local function extractPageRangeText(document, start_page, end_page, total_pages)
    local start_xp = document:getPageXPointer(start_page)
    if not start_xp or start_xp == "" then return "" end

    local end_xp = document:getPageXPointer(math.min(end_page + 1, total_pages))
    if end_page >= total_pages then
        local next_xp = end_xp and end_xp ~= "" and document:getNextVisibleChar(end_xp)
        while next_xp and next_xp ~= end_xp do
            end_xp = next_xp
            next_xp = document:getNextVisibleChar(end_xp)
        end
    end
    if not end_xp or end_xp == "" or start_xp == end_xp then return "" end
    return document:getTextFromXPointers(start_xp, end_xp) or ""
end

-- Extract an inclusive range of pages, respecting hidden flows.
function Flows.getReflowablePageRangeText(document, start_page, end_page)
    local total_pages = document.info.number_of_pages or 0
    end_page = math.min(end_page, total_pages)
    if start_page > end_page then return "" end
    if not document.hasHiddenFlows or not document:hasHiddenFlows() then
        return extractPageRangeText(document, start_page, end_page, total_pages)
    end
    local parts = {}
    local ranges = Flows.getVisiblePageRanges(document, start_page, end_page)
    for _, range in ipairs(ranges) do
        local text = extractPageRangeText(document, range.start_page, range.end_page, total_pages)
        if text ~= "" then
            table.insert(parts, text)
        end
    end
    return table.concat(parts, "\n")
end

return Flows
