local Arabic = require("koassistant.reading.parser.arabic")

local Terms = {}

local SOFT_HYPHEN = string.char(0xC2, 0xAD)
local NBSP = string.char(0xC2, 0xA0)
local ZWSP = string.char(0xE2, 0x80, 0x8B)

function Terms.normalize(raw)
    if raw == "" then return "" end
    local lower = raw:lower():gsub(SOFT_HYPHEN, ""):gsub(NBSP, " "):gsub(ZWSP, "")
    return Arabic.normalizeArabic(lower)
end

function Terms.names(item, item_title)
    local search_name = item.name or item.term or item.event or item_title
    -- Strip parenthetical: "Theosis (Deification)" → "Theosis"
    search_name = search_name:gsub("%s*%(.-%)%s*", "")
    search_name = search_name:match("^%s*(.-)%s*$") or search_name
    -- Collect aliases as full terms
    -- Deduplicate: skip aliases that match the main search term
    local alias_terms = {}
    local search_lower = search_name:lower()
    if type(item.aliases) == "table" then
        for _idx, alias in ipairs(item.aliases) do
            if #alias > 2 then
                local clean = alias:gsub("%s*%(.-%)%s*", "")
                clean = clean:match("^%s*(.-)%s*$") or clean
                if #clean > 2 and clean:lower() ~= search_lower then
                    table.insert(alias_terms, clean)
                end
            end
        end
    end
    return search_name, alias_terms
end

function Terms.count(ch_text_lower, term)
    if not ch_text_lower or ch_text_lower == "" then return 0 end
    local tl = term:lower()
    local n, pos = 0, 1
    while true do
        local s = ch_text_lower:find(tl, pos, true)
        if not s then break end
        n = n + 1
        pos = s + #tl
    end
    return n
end

function Terms.pattern(search_name, alias_terms, arabicRegex)
    local function buildTerm(s)
        return arabicRegex(s)
            or s:gsub("([%.%+%*%?%[%]%^%$%(%)%{%}%|\\])", "\\%1")
    end
    local pattern = buildTerm(search_name)
    for _idx2, a in ipairs(alias_terms) do
        pattern = pattern .. "|" .. buildTerm(a)
    end
    return pattern
end

return Terms
