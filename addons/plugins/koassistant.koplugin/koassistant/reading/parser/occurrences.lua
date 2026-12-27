local Arabic = require("koassistant.reading.parser.arabic")
local Schema = require("koassistant.reading.parser.schema")
local Spans = require("koassistant.reading.parser.boundaries")

local Occurrences = {}

--- Categories excluded from chapter text matching
--- Event-based categories have descriptive phrases as "names" (not searchable entity names),
--- which produces misleading counts (e.g., "Chapter 5 describes..." matching common words)
Occurrences.excluded = {
    current_state = true,
    current_position = true,
    reader_engagement = true,
    conclusion = true,
    arguments = true,
    argument_development = true,
    timeline = true,
    findings = true,
    figures_data = true,
}

--- Count occurrences of a single item (name + aliases) in pre-lowered text.
--- Finds all match spans from name and aliases, merges overlapping spans,
--- and returns the total unique matches (union semantics, same as regex OR).
--- @param item table An X-Ray item entry (must have name/term/event and optionally aliases)
--- @param text_lower string Already-lowered text to search
--- @return number count Unique match count across name and all aliases (0 if not found or name ≤2 chars)
function Occurrences.countItemOccurrences(item, text_lower)
    local name = Schema.searchName(item)
    if not name or #name <= 2 then return 0 end

    local name_lower = name:lower()

    -- Collect all search terms
    local terms = {}

    -- Handle parenthetical names: "Theosis (Deification)" → "theosis" + "deification"
    local clean_name = name_lower:gsub("%s*%(.-%)%s*", "")
    clean_name = clean_name:match("^%s*(.-)%s*$") or clean_name  -- trim
    local paren_content = name_lower:match("%((.-)%)")

    terms[#terms + 1] = (#clean_name > 2) and clean_name or name_lower

    if paren_content and #paren_content > 2 and not paren_content:match("^%d+$") then
        terms[#terms + 1] = paren_content
    end

    local item_aliases = Schema.array(item.aliases)
    if item_aliases then
        for _idx, alias in ipairs(item_aliases) do
            if #alias > 2 then
                terms[#terms + 1] = alias:lower()
            end
        end
    end

    -- Normalize terms for Arabic diacritics matching
    for i = 1, #terms do
        terms[i] = Arabic.normalizeArabic(terms[i])
    end

    -- Arabic: also try matching without ال (definite article) on each word.
    -- "النادي" won't substring-match "ناديه" but "نادي" will.
    local term_count = #terms
    for i = 1, term_count do
        local t = terms[i]
        if Arabic.containsArabic(t) then
            local stripped = Arabic.stripArticle(t)
            if stripped ~= t and #stripped > 4 then
                terms[#terms + 1] = stripped
            end
        end
    end

    -- Collect all match spans from all terms
    local all_spans = {}
    for _idx, term in ipairs(terms) do
        local spans = Spans._collectMatchSpans(text_lower, term)
        for _idx2, span in ipairs(spans) do
            all_spans[#all_spans + 1] = span
        end
    end

    return Spans.countDistinct(all_spans)
end

--- Find all X-Ray items appearing in chapter text
--- @param categories table Localized categories with items
--- @param chapter_text string The chapter text content
--- @return table results Array of {item, category_key, category_label, count} sorted by count desc
function Occurrences.findItemsInChapter(categories, chapter_text)
    if not categories or #categories == 0 then return {} end

    local text_lower = Arabic.normalizeArabic(chapter_text:lower())
    local results = {}

    for _idx, cat in ipairs(categories) do
        if not Occurrences.excluded[cat.key] then
            for _idx2, item in ipairs(cat.items) do
                local count = Occurrences.countItemOccurrences(item, text_lower)
                if count > 0 then
                    table.insert(results, {
                        item = item,
                        category_key = cat.key,
                        category_label = cat.label,
                        count = count,
                    })
                end
            end
        end
    end

    -- Sort by mention count descending
    table.sort(results, function(a, b)
        return a.count > b.count
    end)

    return results
end

--- Find characters appearing in chapter text using fuzzy name+alias matching
--- @param data table Parsed X-Ray data
--- @param chapter_text string The chapter text content
--- @return table results Array of {item, count} sorted by mention frequency (descending)
function Occurrences.findCharactersInChapter(data, chapter_text)
    if not chapter_text or chapter_text == "" then return {} end

    local characters = Schema.getCharacters(data)
    if not characters or #characters == 0 then return {} end

    local text_lower = Arabic.normalizeArabic(chapter_text:lower())
    local results = {}

    for _idx, char in ipairs(characters) do
        local best_count = Occurrences.countItemOccurrences(char, text_lower)
        if best_count > 0 then
            table.insert(results, { item = char, count = best_count })
        end
    end

    -- Sort by mention count descending
    table.sort(results, function(a, b)
        return a.count > b.count
    end)

    return results
end

--- Find user highlights that mention an X-Ray item (by name, term, event, or aliases)
--- @param item table X-Ray item entry
--- @param annotations table User highlights
--- @return table matches Array of highlight text strings
function Occurrences.highlights(item, annotations)
    if not annotations then
        return {}
    end

    -- Build list of names to search for
    local names = {}
    local primary_name = Schema.searchName(item)
    if primary_name and #primary_name > 2 then
        table.insert(names, primary_name:lower())
    end
    if type(item.aliases) == "table" then
        for _idx, alias in ipairs(item.aliases) do
            if #alias > 2 then
                table.insert(names, alias:lower())
            end
        end
    end
    if #names == 0 then return {} end

    local matches = {}
    for _idx, annotation in ipairs(annotations) do
        local ann_text = annotation.text
        if ann_text and ann_text ~= "" then
            local text_lower = ann_text:lower()
            for _idx2, name in ipairs(names) do
                if text_lower:find(name, 1, true) then
                    table.insert(matches, ann_text)
                    break
                end
            end
        end
    end
    return matches
end

return Occurrences
