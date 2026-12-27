local Arabic = require("koassistant.reading.parser.arabic")
local Schema = require("koassistant.reading.parser.schema")
local Categories = require("koassistant.reading.parser.categories")

local Search = {}

--- Search characters/figures by query string
--- Matches against name, aliases, and description (case-insensitive)
--- @param data table Parsed X-Ray data
--- @param query string Search term
--- @return table results Array of {item, match_field} sorted by match quality
function Search.searchCharacters(data, query)
    if not query or query == "" then return {} end

    local characters = Schema.getCharacters(data)
    if not characters or #characters == 0 then return {} end

    local query_lower = Arabic.normalizeArabic(query:lower())
    local results = {}

    local normalize = Arabic.normalizeArabic
    for _idx, char in ipairs(characters) do
        local match_field = nil

        -- Check name (highest priority)
        if char.name and normalize(char.name:lower()):find(query_lower, 1, true) then
            match_field = "name"
        end

        -- Check aliases
        local s_aliases = Schema.array(char.aliases)
        if not match_field and s_aliases then
            for _idx2, alias in ipairs(s_aliases) do
                if normalize(alias:lower()):find(query_lower, 1, true) then
                    match_field = "alias"
                    break
                end
            end
        end

        -- Check description (lowest priority)
        if not match_field and char.description then
            if normalize(char.description:lower()):find(query_lower, 1, true) then
                match_field = "description"
            end
        end

        if match_field then
            table.insert(results, { item = char, match_field = match_field })
        end
    end

    -- Sort: name matches first, then alias, then description
    local priority = { name = 1, alias = 2, description = 3 }
    table.sort(results, function(a, b)
        return (priority[a.match_field] or 9) < (priority[b.match_field] or 9)
    end)

    return results
end

--- Search across all categories (name, term, event, description, etc.)
--- @param data table Parsed X-Ray data
--- @param query string Search query
--- @param opts table|nil Options: skip_description (bool) to search name+alias only
--- @return table results Array of {item, category_key, category_label, match_field}
function Search.searchAll(data, query, opts)
    if not query or query == "" then return {} end
    local skip_description = opts and opts.skip_description

    local categories = Categories.getCategories(data)
    local query_lower = Arabic.normalizeArabic(query:lower())
    local normalize = Arabic.normalizeArabic
    -- Arabic: also try ال-stripped query so "النار" finds "نار" and vice versa
    local query_stripped = nil
    if Arabic.containsArabic(query_lower) then
        local s = Arabic.stripArticle(query_lower)
        if s ~= query_lower and #s > 4 then query_stripped = s end
    end
    local results = {}

    for _idx, cat in ipairs(categories) do
        -- Skip singleton categories (not useful in search)
        if cat.key ~= "current_state" and cat.key ~= "current_position"
            and cat.key ~= "reader_engagement" and cat.key ~= "conclusion" then
            for _idx2, item in ipairs(cat.items) do
                local match_field = nil
                -- Check primary name/term/event
                local name = item.name or item.term or item.event or ""
                if name ~= "" then
                    local n = normalize(name:lower())
                    if n:find(query_lower, 1, true)
                        or (query_stripped and n:find(query_stripped, 1, true)) then
                        match_field = "name"
                    end
                end
                -- Check aliases
                local i_aliases = Schema.array(item.aliases)
                if not match_field and i_aliases then
                    for _idx3, alias in ipairs(i_aliases) do
                        local a = normalize(alias:lower())
                        if a:find(query_lower, 1, true)
                            or (query_stripped and a:find(query_stripped, 1, true)) then
                            match_field = "alias"
                            break
                        end
                    end
                end
                -- Check description/definition/significance
                if not match_field and not skip_description then
                    local desc = item.description or item.definition or item.significance or ""
                    if desc ~= "" then
                        local d = normalize(desc:lower())
                        if d:find(query_lower, 1, true)
                            or (query_stripped and d:find(query_stripped, 1, true)) then
                            match_field = "description"
                        end
                    end
                end
                if match_field then
                    table.insert(results, {
                        item = item,
                        category_key = cat.key,
                        category_label = cat.label,
                        match_field = match_field,
                    })
                end
            end
        end
    end

    -- Sort: name matches first, then alias, then description
    local priority = { name = 1, alias = 2, description = 3 }
    table.sort(results, function(a, b)
        return (priority[a.match_field] or 9) < (priority[b.match_field] or 9)
    end)

    return results
end

return Search
