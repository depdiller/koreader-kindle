local T = require("ffi/util").template
local _ = require("koassistant_gettext")

local Pages = {}

--- Reconvert stored page summary using XPointers for font-size independence.
--- Returns the reconverted summary or the stored one if reconversion not possible.
--- @param data table Cache entry with scope_* fields
--- @param doc table|nil Document object with getPageFromXPointer method
--- @return string page_summary
function Pages.reconvertPageSummary(data, doc)
    if not data then return "" end
    if not doc or not doc.getPageFromXPointer then return data.scope_page_summary or "" end
    local start_xp = data.scope_start_xpointer
    if not start_xp then return data.scope_page_summary or "" end
    local new_start = doc:getPageFromXPointer(start_xp)
    local new_end
    local end_xp = data.scope_end_xpointer
    if end_xp then
        new_end = doc:getPageFromXPointer(end_xp)
        if new_end then new_end = new_end - 1 end
    else
        -- Last section: find last visible page (excluding hidden flows)
        local total = (doc.info and doc.info.number_of_pages) or 0
        if doc.hasHiddenFlows and doc:hasHiddenFlows() then
            for page = total, 1, -1 do
                if doc:getPageFlow(page) == 0 then
                    new_end = page
                    break
                end
            end
        else
            new_end = total
        end
    end
    if new_start and new_end then
        -- Convert to visible page numbers (excludes hidden flow pages like footnotes)
        if doc.getPageNumberInFlow then
            new_start = doc:getPageNumberInFlow(new_start)
            new_end = doc:getPageNumberInFlow(new_end)
        end
        return T(_("pp %1–%2"), new_start, new_end)
    end
    return data.scope_page_summary or ""
end

--- Get the current page number from a document object.
--- Handles both page-based (PDF) and flowing (EPUB) documents.
--- @param doc table Document object
--- @return number|nil current_page
local function getCurrentPageFromDoc(doc)
    if not doc then return nil end
    -- Guard: document must have pages (protects against unrendered documents)
    if not doc.info or not doc.info.number_of_pages or doc.info.number_of_pages == 0 then
        return nil
    end
    if doc.info.has_pages then
        -- PDF: not easily accessible without ui.view — fall back to xpointer
    end
    local xp = doc.getXPointer and doc:getXPointer()
    if xp and doc.getPageFromXPointer then
        return doc:getPageFromXPointer(xp)
    end
    return nil
end

--- Get the page range for a section X-Ray entry, using XPointers for accuracy.
--- Falls back to stored page numbers if XPointers not available.
--- @param data table Section cache entry with scope_* fields
--- @param doc table|nil Document object
--- @return number|nil start_page, number|nil end_page
local function getSectionPageRange(data, doc)
    if not data then return nil, nil end
    local start_page, end_page
    -- Try xpointer-based conversion first (font-size independent)
    if doc and doc.getPageFromXPointer then
        if data.scope_start_xpointer then
            start_page = doc:getPageFromXPointer(data.scope_start_xpointer)
        end
        if data.scope_end_xpointer then
            end_page = doc:getPageFromXPointer(data.scope_end_xpointer)
            if end_page then end_page = end_page - 1 end  -- end xpointer is exclusive
        elseif data.scope_start_xpointer then
            -- Last section: has start xpointer but no end → use last visible page
            local total = doc.info and doc.info.number_of_pages or 0
            if doc.hasHiddenFlows and doc:hasHiddenFlows() then
                for page = total, 1, -1 do
                    if doc:getPageFlow(page) == 0 then
                        end_page = page
                        break
                    end
                end
            else
                end_page = total
            end
        end
    end
    -- Fall back to stored page numbers
    if not start_page then start_page = data.scope_start_page end
    if not end_page then end_page = data.scope_end_page end
    return start_page, end_page
end

Pages.current = getCurrentPageFromDoc
Pages.range = getSectionPageRange

return Pages
