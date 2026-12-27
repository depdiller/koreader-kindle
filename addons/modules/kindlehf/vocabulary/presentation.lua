-- Presentation decisions shared by saved cards, comparisons and review.
-- The caller supplies the clock value, decoded source and quotation style.
local Presentation = {}

function Presentation.interval(seconds)
    if seconds <= 0 then return "now" end
    if seconds < 60 then return "seconds", seconds end
    if seconds < 3600 then return "minutes", math.floor(seconds / 60) end
    if seconds < 86400 then return "hours", math.floor(seconds / 3600) end
    return "days", math.ceil(seconds / 86400)
end

-- Re-read by identity after a write. If the card disappeared, keep the same
-- slot (or the final remaining card) instead of advancing twice.
function Presentation.position(cards, previous_id, previous_index, step)
    if #cards == 0 then return end
    for i, card in ipairs(cards) do
        if card.id == previous_id then
            return math.max(1, math.min(i + step, #cards))
        end
    end
    return math.max(1, math.min(previous_index, #cards))
end

local function nonempty(value)
    return value and value ~= "" and value or nil
end

function Presentation.citation(item, source, mark)
    local title = (source and nonempty(source[5])) or nonempty(item.book_title)
    local before, after = item.prev_context, item.next_context
    if before and not before:find("%S") then before = nil end
    if after and not after:find("%S") then after = nil end
    if not (before or after) then return nil, title, source end
    local selected = (source and nonempty(source[4])) or nonempty(item.highlight)
    local quote = mark(selected or item.word)
    -- Older rows may lack whitespace at the selection boundaries.
    if before then quote = before .. (before:match("%s$") and "" or " ") .. quote end
    if after then quote = quote .. (after:match("^%s") and "" or " ") .. after end
    return quote, title, source
end

return Presentation
