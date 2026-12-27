local logger = require("logger")

local Passages = {}

--- Get highlights from the document (text only, no notes).
-- @param options table { max_count = 100, include_chapter = true }
-- @return table { formatted = "...", count = number, items = array }
function Passages:getHighlights(options)
    options = options or {}
    local max_count = options.max_count or 100
    local include_chapter = options.include_chapter ~= false

    logger.info("ContextExtractor:getHighlights called")

    local result = {
        formatted = "",
        count = 0,
        items = {},
    }

    if not self:isAvailable() then
        logger.info("ContextExtractor:getHighlights - not available (no document)")
        return result
    end

    -- Access annotations from the annotation module
    if not self.ui.annotation or not self.ui.annotation.annotations then
        logger.info("ContextExtractor:getHighlights - no annotation module or no annotations")
        return result
    end
    logger.info("ContextExtractor:getHighlights - found", #self.ui.annotation.annotations, "annotations")

    local lines = {}
    local count = 0

    for _, annotation in ipairs(self.ui.annotation.annotations) do
        if count >= max_count then
            break
        end

        if annotation.text and annotation.text ~= "" then
            count = count + 1

            local item = {
                text = annotation.text,
                chapter = annotation.chapter,
                pageno = annotation.pageno,
            }
            table.insert(result.items, item)

            -- Format the highlight
            local line = '- "' .. annotation.text .. '"'
            if include_chapter and annotation.chapter then
                line = line .. " (Chapter: " .. annotation.chapter .. ")"
            elseif annotation.pageno then
                line = line .. " (Page " .. annotation.pageno .. ")"
            end
            table.insert(lines, line)
        end
    end

    result.formatted = table.concat(lines, "\n")
    result.count = count

    return result
end

--- Get annotations (highlights with user notes attached).
-- @param options table { max_count = 100, include_chapter = true }
-- @return table { formatted = "...", count = number, items = array }
function Passages:getAnnotations(options)
    options = options or {}
    local max_count = options.max_count or 100
    local include_chapter = options.include_chapter ~= false

    local result = {
        formatted = "",
        count = 0,
        items = {},
    }

    if not self:isAvailable() then
        return result
    end

    if not self.ui.annotation or not self.ui.annotation.annotations then
        return result
    end

    local lines = {}
    local count = 0

    for _, annotation in ipairs(self.ui.annotation.annotations) do
        if count >= max_count then
            break
        end

        if annotation.text and annotation.text ~= "" then
            count = count + 1

            local item = {
                text = annotation.text,
                note = annotation.note,
                chapter = annotation.chapter,
                pageno = annotation.pageno,
            }
            table.insert(result.items, item)

            -- Format with note if available
            local line = '- "' .. annotation.text .. '"'
            if annotation.note and annotation.note ~= "" then
                line = line .. "\n  [Note: " .. annotation.note .. "]"
            end
            if include_chapter and annotation.chapter then
                line = line .. "\n  (Chapter: " .. annotation.chapter .. ")"
            elseif annotation.pageno then
                line = line .. "\n  (Page " .. annotation.pageno .. ")"
            end
            table.insert(lines, line)
        end
    end

    result.formatted = table.concat(lines, "\n")
    result.count = count

    return result
end

return Passages
