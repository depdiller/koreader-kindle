local Text = {}

local function appendWords(parts, block)
    for i = 1, #block do
        local span = block[i]
        if type(span) == "table" and span.word then
            parts[#parts + 1] = span.word
        end
    end
end

-- Some PDF backends expose blocks of positioned words instead of a string.
function Text.page(value)
    if type(value) ~= "table" then return value or "" end
    local words = {}
    for _, block in ipairs(value) do
        if type(block) == "table" then appendWords(words, block) end
    end
    return table.concat(words, " ")
end

-- X-Ray prefers the block's text if present. Its scan limit excludes the
-- spaces inserted between parts when joining the complete chapter.
function Text.appendChapterPage(parts, value)
    local first = #parts + 1
    if type(value) == "table" then
        for _, block in ipairs(value) do
            if block.text then
                parts[#parts + 1] = block.text
            elseif type(block) == "table" then
                appendWords(parts, block)
            end
        end
    elseif type(value) == "string" then
        parts[first] = value
    end
    local bytes = 0
    for i = first, #parts do bytes = bytes + #parts[i] end
    return bytes
end

-- Preserve the latest bytes and report the fraction of the original
-- reading interval still represented in the prompt.
function Text.finish(result, text, limit, start, stop, message)
    if #text > limit then
        local first = start + (stop - start) * (1 - limit / #text)
        result.coverage_start = math.max(0, math.floor(first * 100))
        result.coverage_end = math.max(1, math.ceil(stop * 100))
        result.truncated = true
        local notice = string.format(message, result.coverage_start, result.coverage_end)
        text = notice .. "\n\n" .. text:sub(-limit)
    end
    result.text = text
    result.char_count = #text
    return result
end

return Text
